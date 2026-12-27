#!/usr/bin/env sh
# gate-merge-check.sh — refuse to merge a PR that has no green verdict (CI-3, harbor#150)
#
#   sh gate-merge-check.sh <pr>              exit 0 = safe to merge, 1 = refused
#   sh gate-merge-check.sh --merge <pr>      check, then merge only if it passes
#   sh gate-merge-check.sh --merge <pr> --force
#                                       merge past a red check; the override is written
#                                       into the merge commit. It does not lift the
#                                       amendment or the review refusal (harbor#1704)
#   sh gate-merge-check.sh --protection      is branch protection still there at all?
#   --required-only                     only the checks that BLOCK, not every check
#   --subject <text> --delete-branch --match-head-commit <sha>
#                                       passed through to `gh pr merge`
#   --squash | --rebase | --merge-commit
#                                       how to land it (default: a merge commit,
#                                       which is what this tool has always done —
#                                       harbor#267). The chosen one is printed.
#
#   HARBOR_SCOPE_REPO   owner/name (default: the checkout's remote, else this script's checkout). NOT a path
#   (bin/drift-renew-check.sh reads the same name as a path); a non-owner/name value is REFUSED, see repo().
#   HARBOR_GATE_BRANCH the protected branch (default: main)
#   HARBOR_GATE_REQUIRED_CHECKS  the local gate's declaration, rows repo<TAB>check name (default:
#   contracts/required-checks.tsv, then the private layer's via gate-required-generate.sh). Set, it is the only list read.
# Removed notes: docs/explanation/code-cases/bin-gate-merge-check.md
#
# Backstop for the day branch protection lapses (#150; protection has enforced since 2026-08-06). The lapse is
# silent: a private repo on a free plan answers 403 and every rule stops applying, hence --protection.
# `gh pr checks` is the oracle, not a reimplementation: it already scores a CANCELLED run as failing against a
# required context. Protection 403, or requiring nothing, gates on contracts/required-checks.tsv (harbor#1060).
# EVERY check is judged by default, not only the required ones: with --required it reported ok while a
# non-required check was red. --required-only keeps the narrow "what blocks" question.
# A ruleset's review rule is read from the rules endpoint, which an App token can read where protection 403s: a PR
# GitHub reports BLOCKED with fewer approvals on its head than the rule needs is refused before GitHub refuses it
# (harbor#1701, #1704). A ruleset's current_user_can_bypass is read too: when the merging identity may bypass every
# review-demanding ruleset (always or pull_requests_only), too few approvals is no refusal and the merge uses the
# admin path, only with --match-head-commit (harbor#1809).
set -eu
# $0 may be a PATH symlink (contracts/shims.tsv): follow it to the real bin/, where library-log.sh sits, as gate-push does.
_self="$0"; LINKED=0
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")" && [ -n "$_sl" ] || break
  LINKED=1
  case "$_sl" in /*) ;; *) case "$_self" in */*) _sl="${_self%/*}/$_sl" ;; esac ;; esac
  _self="$_sl"
done
case "$_self" in */*) MC_DIR="${_self%/*}" ;; *) MC_DIR=. ;; esac
MC_DIR="$(CDPATH= cd -- "$MC_DIR" && pwd)"
# The log goes to stderr, where the refusals always went (contracts/logging.md, LOG1).
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$MC_DIR/library-log.sh"

usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; }

BRANCH="${HARBOR_GATE_BRANCH:-main}"
DO_MERGE=0; FORCE=0; PR=""; MODE=check; SUBJECT=""; MATCH=""; DELETE=0; REQUIRED_ONLY=0
# STRATEGY (harbor#267): harbor's --merge means "do the merge", gh's --merge is the merge-commit strategy.
# The default stays merge-commit; --squash/--rebase/--merge-commit select, and the chosen one is printed.
STRATEGY=merge
[ $# -gt 0 ] || { usage; exit 0; }
# --subject keeps the repo's `Merge harbor#N: <what>` title instead of GitHub's default.
while [ $# -gt 0 ]; do
  case "$1" in
    --merge)         DO_MERGE=1 ;;
    # A second, different strategy is refused up front, not discovered as a gh argument error after the check passed.
    --squash|--rebase|--merge-commit)
      _s="${1#--}"; [ "$_s" = merge-commit ] && _s=merge
      if [ -n "${STRATEGY_SET:-}" ] && [ "$_s" != "$STRATEGY" ]; then
        printf 'merge-check: two merge strategies given (--%s and %s)\n' "$STRATEGY" "$1" >&2
        exit 2
      fi
      STRATEGY="$_s"; STRATEGY_SET=1 ;;
    --force)         FORCE=1 ;;
    --protection)    MODE=protection ;;
    --required-only) REQUIRED_ONLY=1 ;;
    --delete-branch) DELETE=1 ;;
    --subject)       shift; [ $# -gt 0 ] || { echo "merge-check: --subject needs a value" >&2; exit 2; }; SUBJECT="$1" ;;
    # passed through untouched: gh refuses the merge if the head is no longer this commit (harbor#1060)
    # a pin that is empty or not a full sha would be dropped or matched loosely, so it is a usage error, never a no-op
    --match-head-commit) shift; [ $# -gt 0 ] || { echo "merge-check: --match-head-commit needs a sha" >&2; exit 2; }
      printf '%s' "$1" | grep -Eq '^[0-9a-f]{40}$' || { echo "merge-check: --match-head-commit needs a full 40-hex sha, got '$1'" >&2; exit 2; }
      MATCH="$1" ;;
    -h|--help)       usage; exit 0 ;;
    -*)              printf 'merge-check: unknown flag: %s\n' "$1" >&2; exit 2 ;;
    *)               PR="$1" ;;
  esac
  shift
done

command -v gh >/dev/null 2>&1 || { echo "merge-check: gh is not installed" >&2; exit 2; }

# HARBOR_SCOPE_REPO is owner/name here but a PATH in bin/drift-renew-check.sh. A path 404s the protection endpoint
# and reads as "no rule", a confident wrong answer, so the shape is validated (one slash, no leading slash, no
# whitespace) rather than renamed. Run by its path it falls back to this script's own checkout: /harbor-merge runs from any cwd.
repo() {
  if [ -n "${HARBOR_SCOPE_REPO:-}" ]; then
    case "${HARBOR_SCOPE_REPO:-}" in
      */*/*|/*|*[[:space:]]*|*/)
        printf 'merge-check: HARBOR_SCOPE_REPO=%s is not owner/name.\n' "${HARBOR_SCOPE_REPO:-}" >&2
        printf '  This tool wants a GitHub repo id; bin/drift-renew-check.sh wants a PATH from the\n' >&2
        printf '  same variable name. Unset it here, or export HARBOR_SCOPE_REPO=owner/name.\n' >&2
        printf '' ;;
      */*) printf '%s' "${HARBOR_SCOPE_REPO:-}" ;;
      *)
        printf 'merge-check: HARBOR_SCOPE_REPO=%s is not owner/name (no slash).\n' "${HARBOR_SCOPE_REPO:-}" >&2
        printf '' ;;
    esac
    return 0
  fi
  _r="$(gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || printf '')"
  # through the PATH link the caller may stand in any repo: a PR number is never looked up in Harbor because the cwd has no GitHub repo
  [ -n "$_r" ] || [ "$LINKED" = 1 ] || _r="$(cd "$MC_DIR/.." 2>/dev/null && gh repo view --json nameWithOwner --jq .nameWithOwner 2>/dev/null || printf '')"
  printf '%s' "$_r"
}

# ── is the gate itself still there ──────────────────────────────────────────
if [ "$MODE" = protection ]; then
  R="$(repo)"
  [ -n "$R" ] || { echo "merge-check: could not determine the repository" >&2; exit 2; }
  # 200: rules exist, report the contexts (a typo'd context leaves the branch unmergeable). 403: plan lapsed. 404: no rule.
  _out="$(gh api "repos/$R/branches/$BRANCH/protection" 2>&1)" && _rc=0 || _rc=$?
  if [ "$_rc" -eq 0 ]; then
    _ctx="$(printf '%s' "$_out" | jq -r '.required_status_checks.contexts // [] | join(", ")' 2>/dev/null || printf '')"
    _strict="$(printf '%s' "$_out" | jq -r '.required_status_checks.strict // false' 2>/dev/null || printf '?')"
    if [ -z "$_ctx" ]; then
      log_fail "PROTECTION WEAK  $R/$BRANCH is protected but requires NO status checks"
      log_fix "require status checks on $BRANCH, or list them in contracts/required-checks.tsv (the local gate)"
      log_end || exit 1
    fi
    log_ok "protected  $R/$BRANCH"
    log_note "required: $_ctx"
    log_note "strict:   $_strict"
    log_end; exit 0
  fi
  case "$_out" in
    # A GitHub App installation token is refused by design: that says nothing about the plan.
    *"Resource not accessible by integration"*)
      log_fail "PROTECTION UNREADABLE  $R/$BRANCH protection is unreadable by this identity (a GitHub App token): HTTP 403, not a verdict on the repo"
      log_fix "run as a user token to read it; the gate is contracts/required-checks.tsv meanwhile"
      log_end || exit 1 ;;
    *"Upgrade to GitHub Pro"*|*403*)
      log_fail "PROTECTION GONE  $R/$BRANCH has NO branch protection: the API answers 403, a private repo on a free plan cannot carry rules"
      log_fix "list the required checks in contracts/required-checks.tsv; merge-check gates on it while GitHub cannot"
      log_note "nothing on GitHub reports this; the next red merge simply succeeds"
      log_end || exit 1 ;;
    *"Branch not protected"*|*404*)
      log_fail "PROTECTION ABSENT  $R/$BRANCH is reachable and carries no rule"
      log_fix "gh api -X PUT repos/$R/branches/$BRANCH/protection, or list the checks in contracts/required-checks.tsv"
      log_end || exit 1 ;;
    *)
      # UNKNOWN IS NOT OK: offline, unauthenticated or rate-limited is no evidence that the gate is up.
      log_fail "PROTECTION UNKNOWN  could not read $R/$BRANCH protection: $_out"
      log_fix "gh auth status; then re-run sh bin/gate-merge-check.sh --protection"
      log_end || exit 1 ;;
  esac
fi

# ── is this PR safe to merge ────────────────────────────────────────────────
case "$PR" in
  ''|*[!0-9]*) echo "merge-check: needs a PR number (see --help)" >&2; exit 2 ;;
esac
R="$(repo)"
[ -n "$R" ] || { echo "merge-check: could not determine the repository" >&2; exit 2; }

# WHICH GATE. GitHub's rule if it is readable and requires checks; else the tracked
# declaration for this repo, if it has rows; else neither (today's refusal).
_pout="$(gh api "repos/$R/branches/$BRANCH/protection" 2>&1)" && _prc=0 || _prc=$?
_pctx=""; _plist=""; GATE=none; GATE_WHY=""
if [ "$_prc" -eq 0 ]; then
  _pctx="$(printf '%s' "$_pout" | jq -r '.required_status_checks.contexts // [] | join(", ")' 2>/dev/null || printf '')"
  _plist="$(printf '%s' "$_pout" | jq -r '.required_status_checks.contexts // [] | .[]' 2>/dev/null || printf '')"
  [ -n "$_pctx" ] || GATE_WHY="branch protection requires no status checks"
else
  case "$_pout" in
    *"Resource not accessible by integration"*) GATE_WHY="protection unreadable by this identity (a GitHub App token), HTTP 403" ;;
    *"Upgrade to GitHub Pro"*|*403*) GATE_WHY="private repo on a free plan, HTTP 403" ;;
    # An org repo with no rule (the Flow forks): GitHub's exact 404 text, never any 404.
    *"Branch not protected"*) GATE_WHY="branch is not protected, HTTP 404" ;;
  esac
fi
RCFILE="${HARBOR_GATE_REQUIRED_CHECKS:-$MC_DIR/../contracts/required-checks.tsv}"
LISTED=""
if [ -r "$RCFILE" ]; then
  # With no list handed in, rows are core's then the private layer's (harbor#1149); a repo with no row has no local gate.
  _rcrows=""
  if [ -z "${HARBOR_GATE_REQUIRED_CHECKS:-}" ] && [ -f "$MC_DIR/gate-required-generate.sh" ]; then
    _rcrows="$(sh "$MC_DIR/gate-required-generate.sh" --core "$RCFILE" 2>/dev/null)" \
      || { _rcrows=""; log_warn "the private layer's required-checks.tsv does not compose with core's (or cannot be read), so only core's rows are read"; log_fix "sh $MC_DIR/gate-required-generate.sh   # names the line"; }
  fi
  [ -n "$_rcrows" ] || _rcrows="$(cat "$RCFILE")"
  LISTED="$(printf '%s\n' "$_rcrows" | awk -F'\t' -v r="$R" '$1 == r && $2 != "" { print $2 }')"
fi
if [ -n "$_pctx" ]; then
  GATE=github
  log_note "gate: GitHub branch protection"
  if [ -n "$LISTED" ] && [ "$(printf '%s\n' "$LISTED" | sort)" != "$(printf '%s\n' "$_plist" | sort)" ]; then
    log_warn "contracts/required-checks.tsv disagrees with branch protection for $R; file: $(printf '%s' "$LISTED" | paste -sd'|' - | sed 's/|/ | /g'); GitHub: $(printf '%s' "$_plist" | paste -sd'|' - | sed 's/|/ | /g')"
  fi
elif [ -n "$LISTED" ] && [ -n "$GATE_WHY" ]; then
  GATE=local
  log_note "gate: local (contracts/required-checks.tsv — GitHub protection unavailable: $GATE_WHY)"
fi

# gh exits non-zero both when a check fails and when nothing has reported, so the rows are the signal, not the
# status; captured so `set -e` survives.
if [ "$REQUIRED_ONLY" -eq 1 ] && [ "$GATE" != local ]; then
  CHECKS="$(gh pr checks "$PR" --repo "$R" --required 2>&1)" || :
else
  CHECKS="$(gh pr checks "$PR" --repo "$R" 2>&1)" || :
fi
# The required set is read separately so each row can be labelled.
if [ "$GATE" = local ]; then
  REQNAMES="$LISTED"
else
  REQNAMES="$(gh pr checks "$PR" --repo "$R" --required 2>/dev/null | cut -f1 || :)"
fi
REQROWS=0
while IFS= read -r _r; do [ -n "$_r" ] && REQROWS=$((REQROWS + 1)); done <<REQL
$REQNAMES
REQL

BAD=""
ROWS=0
while IFS= read -r _line; do
  [ -n "$_line" ] || continue
  ROWS=$((ROWS + 1))
  _name="$(printf '%s' "$_line" | cut -f1)"
  _state="$(printf '%s' "$_line" | cut -f2)"
  _url="$(printf '%s' "$_line" | cut -f4)"
  _tag=""
  printf '%s\n' "$REQNAMES" | grep -Fxq "$_name" && _tag=" [required]"
  [ "$GATE" = local ] && [ "$REQUIRED_ONLY" -eq 1 ] && [ -z "$_tag" ] && continue
  case "$_state" in
    # `skipping` is a job that did not run, not a failure (CONSTITUTION §2.11).
    pass|skipping) ;;
    *) # A JOB NO RUNNER EVER TOOK STILL REFUSES — nothing green exists to merge
       # A job no runner took still refuses but is labelled a re-run, not a failure (harbor#675; bin/ci-lost-job.sh).
       _lost=""
       case "$_state" in
         fail|cancel)
           _lrc=0; _re="$(sh "$MC_DIR/ci-lost-job.sh" "$R" "$_url" 2>/dev/null)" || _lrc=$?
           case "$_lrc" in
             0) _lost=" — LOST IN DISPATCH: no runner took it, nothing failed. Re-run: $_re" ;;
             3) _lost=" — REFUSED FOR BILLING: nothing failed. $_re" ;;
           esac ;;
       esac
       BAD="$BAD$(printf '\n  %-22s %-9s %s%s%s' "$_name" "$_state" "$_url" "$_tag" "$_lost")" ;;
  esac
done <<CHECKROWS
$CHECKS
CHECKROWS

# A required check must have reported (harbor#1073): `gh pr checks --required` lists only existing contexts.
# Local gate: `skipping` is no pass either; the GitHub gate scores skipped as met.
if [ "$GATE" != none ]; then
  if [ "$GATE" = local ]; then _need="$LISTED"; else _need="$_plist"; fi
  while IFS= read -r _n; do
    [ -n "$_n" ] || continue
    _sts="$(printf '%s\n' "$CHECKS" | awk -F'\t' -v n="$_n" '$1 == n { print $2 }')"
    if [ -z "$_sts" ]; then
      BAD="$BAD$(printf '\n  %-22s %-9s %s [required]' "$_n" missing 'never reported on this PR head')"
    elif [ "$GATE" = local ] && printf '%s\n' "$_sts" | grep -qx skipping; then
      BAD="$BAD$(printf '\n  %-22s %-9s %s [required]' "$_n" skipping 'a listed check must run and pass')"
    fi
  done <<LISTL
$_need
LISTL
fi

VERDICT=pass
WHY=""
if [ "$ROWS" -eq 0 ]; then
  # No rows is not a pass: nothing has reported yet, or the repo has no protection.
  VERDICT=refuse
  WHY="no required checks have reported on #$PR
  $CHECKS"
elif [ "$GATE" != local ] && [ "$REQROWS" -eq 0 ]; then
  # Rows but nothing REQUIRED is two cases (no rule: nothing gates; rule exists, run not there yet); `--required`
  # is empty for both, so the branch rule is the tiebreaker.
  VERDICT=refuse
  if [ -n "$_pctx" ]; then
    WHY="#$PR has $ROWS check(s) reporting, but none of the REQUIRED contexts has:
  waiting on: $_pctx"
  else
    WHY="checks are reporting on #$PR and NONE of them is required — nothing gates this merge"
  fi
elif [ -n "$BAD" ]; then
  VERDICT=refuse
  WHY="a check is not passing on #$PR:$BAD"
fi

# THE AMENDMENT GATE (harbor#1026). A PR that changes a constitutional clause (its row or its prose) is merged only with the
# `amendment:approved` label, which an agent cannot apply (the disposition-label refusal, harbor#855). --force does not lift it:
# an override of a red check is a person's call recorded in the commit; an amendment is the person's approval itself.
AMEND_REFUSE=""; AMEND_FIX="the operator applies the label amendment:approved after reading the diff; --force does not lift this"
# GitHub refuses a diff over 300 files (HTTP 406); the files API lists up to 3000, and a list at that cap may be cut short.
pr_files() {
  gh pr diff "$PR" --repo "$R" --name-only 2>/dev/null && return 0
  _pf="$(gh api "repos/$R/pulls/$PR/files" --paginate -q '.[].filename' 2>/dev/null)" || return 1
  [ "$(printf '%s\n' "$_pf" | grep -c .)" -lt 3000 ] || return 1
  printf '%s\n' "$_pf"
}
if _afiles="$(pr_files)"; then
  if printf '%s\n' "$_afiles" | grep -qxE 'policy/(constitution\.md|clauses\.tsv)'; then
    _ameta="$(gh pr view "$PR" --repo "$R" --json baseRefOid,headRefOid,labels 2>/dev/null || printf '')"
    _abase="$(printf '%s' "$_ameta" | jq -r '.baseRefOid // empty' 2>/dev/null || printf '')"
    _ahead="$(printf '%s' "$_ameta" | jq -r '.headRefOid // empty' 2>/dev/null || printf '')"
    _alab="$(printf '%s' "$_ameta" | jq -r '.labels[]?.name' 2>/dev/null || printf '')"
    _atmp="$(mktemp -d "${TMPDIR:-/tmp}/amend.XXXXXX")"; _aok=1
    for _side in base head; do
      if [ "$_side" = base ]; then _aref="$_abase"; else _aref="$_ahead"; fi
      mkdir -p "$_atmp/$_side/policy"
      for _af in constitution.md clauses.tsv; do
        [ -n "$_aref" ] && gh api "repos/$R/contents/policy/$_af?ref=$_aref" -H "Accept: application/vnd.github.raw" > "$_atmp/$_side/policy/$_af" 2>"$_atmp/err" && continue
        # A base without the file is a first publish: every clause is new, so the label is still asked (harbor-core#88).
        [ "$_side" = base ] && [ -n "$_aref" ] && grep -q 'HTTP 404' "$_atmp/err" && { : > "$_atmp/$_side/policy/$_af"; continue; }
        _aok=0
      done
    done
    if [ "$_aok" -eq 0 ]; then
      AMEND_REFUSE="the PR changes policy/ and its base or head could not be read, so whether a constitutional clause changed is unknown"
    elif _arc=0; _aout="$(sh "$MC_DIR/policy-check.sh" --amends "$_atmp/base" "$_atmp/head" 2>&1)" || _arc=$?; [ "$_arc" -eq 0 ]; then
      :
    elif [ "$_arc" -ne 1 ] || ! printf '%s\n' "$_aout" | grep -qF '[policy.amendment]'; then
      # A differing clause is exit 1 AND a named finding (bash exits 1 on a failed source too); anything else judged nothing, so no label answers it.
      AMEND_REFUSE="the amendment check did not run (policy-check.sh exited $_arc), so whether a constitutional clause changed is unknown"
      AMEND_FIX="harbor deploy --apply --live   # from a terminal: it installs policy-check.sh and library-log.sh beside this tool"
    elif ! printf '%s\n' "$_alab" | grep -qx 'amendment:approved'; then
      AMEND_REFUSE="the PR amends a constitutional clause and carries no amendment:approved label (a person applies it): $(printf '%s' "$_aout" | grep 'WARN:' | sed 's/.*\] //' | paste -sd';' - )"
    fi
    rm -rf "$_atmp"
  fi
else
  AMEND_REFUSE="the PR's changed files could not be read, so whether it amends the constitution is unknown"
fi

if [ -n "$AMEND_REFUSE" ]; then
  log_fail "REFUSED  $AMEND_REFUSE"
  log_fix "$AMEND_FIX"
  log_end || :
  exit 1
fi

# THE REVIEW GATE (harbor#1701). A ruleset's pull_request rule is invisible to the checks above, and protection 403s for
# an App token, so GitHub refused #1698 after a green verdict. A rule that wants a review, GitHub's BLOCKED and fewer
# approvers on the head than it needs is that refusal, said first; --force cannot lift what GitHub enforces. CODEOWNERS
# is not evaluated: an approval by a non-owner passes here and GitHub still refuses. An unreadable endpoint or state
# refuses nothing, but says so (harbor#1704).
REVIEW_REFUSE=""; REVIEW_NOTE=""
if ! _rrules="$(gh api "repos/$R/rules/branches/$BRANCH" 2>/dev/null)"; then
  _rrules=""; REVIEW_NOTE="review gate skipped: $R's rules on $BRANCH could not be read (gh api repos/$R/rules/branches/$BRANCH)"
elif ! printf '%s' "$_rrules" | jq -e 'type == "array"' >/dev/null 2>&1; then
  # A 200 that is not the rule list (a proxy page, an empty body) is unreadable too, not "no rule" (#1705 review).
  _rrules=""; REVIEW_NOTE="review gate skipped: $R's rules on $BRANCH were not a JSON list (gh api repos/$R/rules/branches/$BRANCH)"
fi
_rneed="$(printf '%s' "$_rrules" | jq -r '[.[]? | select(.type == "pull_request") | (.parameters // {})
  | (if .require_code_owner_review == true then "a code-owner review" else empty end),
    (if (.required_approving_review_count // 0) > 0 then "\(.required_approving_review_count) approving review(s)" else empty end)]
  | unique | join(" and ")' 2>/dev/null || printf '')"
# The approvers needed: the largest count any rule asks, and at least one when a code-owner review is asked.
_rmin="$(printf '%s' "$_rrules" | jq -r '[.[]? | select(.type == "pull_request") | (.parameters // {})
  | [(.required_approving_review_count // 0), (if .require_code_owner_review == true then 1 else 0 end)] | max] | max // 0' 2>/dev/null || printf '')"
case "$_rmin" in ''|*[!0-9]*) _rmin=1 ;; esac
# BYPASS: the merging identity may be a bypass actor on every ruleset that wants the review (the harbor-claude App on
# Harbor's and Flow's, where the agent review is the approval, D-99). Then the review is no refusal: the merge goes
# with --admin (gh refuses BLOCKED client-side), the head pinned. Unread or `never` on any one keeps the refusal.
REVIEW_BYPASS=0; ADMIN_NEEDED=0; _rnobyp=""
if [ -n "$_rneed" ]; then
  _rids="$(printf '%s' "$_rrules" | jq -r '[.[]? | select(.type == "pull_request") | select((.parameters.require_code_owner_review // false) == true
    or (.parameters.required_approving_review_count // 0) > 0) | .ruleset_id | select(. != null)] | unique | .[]' 2>/dev/null || printf '')"
  _rbyp=""
  for _rid in $_rids; do
    _rmode="$(gh api "repos/$R/rulesets/$_rid" --jq '"\(.current_user_can_bypass // "unread") \(.name // "")"' 2>/dev/null || printf 'unread')"
    case "${_rmode%% *}" in
      always|pull_requests_only) _rbyp="$_rbyp ${_rid}(${_rmode%% *})" ;;
      *) _rnobyp="ruleset $_rid '${_rmode#* }' (bypass: ${_rmode%% *})"; break ;;
    esac
  done
  # A review-demanding rule whose ruleset id is missing was never read: that is no bypass (fail closed).
  _rnoid="$(printf '%s' "$_rrules" | jq -r '[.[]? | select(.type == "pull_request") | select((.parameters.require_code_owner_review // false) == true
    or (.parameters.required_approving_review_count // 0) > 0) | select(.ruleset_id == null)] | length' 2>/dev/null || printf '1')"
  [ "$_rnoid" = 0 ] || _rnobyp="a review rule with no ruleset id (unread)"
  [ -n "$_rids" ] && [ -z "$_rnobyp" ] && REVIEW_BYPASS=1
fi
if [ -n "$_rneed" ]; then
  # GitHub computes the state lazily: the first read answers UNKNOWN, a later one the verdict (measured on #1697).
  _rtry=0
  while :; do
    _rmeta="$(gh pr view "$PR" --repo "$R" --json mergeStateStatus,headRefOid,reviews 2>/dev/null || printf '')"
    _rstate="$(printf '%s' "$_rmeta" | jq -r '.mergeStateStatus // empty' 2>/dev/null || printf '')"
    _rtry=$((_rtry + 1)); [ "$_rstate" = UNKNOWN ] && [ "$_rtry" -lt 3 ] || break
    sleep 1
  done
  # Approvers on the head, as GitHub counts them: each person's LATEST approve, request-changes or dismissal decides, so
  # a later request for changes cancels an approval; a comment does not (#1705 review). group_by keeps order within a person.
  _rappr="$(printf '%s' "$_rmeta" | jq -r '.headRefOid as $h
    | [.reviews[]? | select(.state == "APPROVED" or .state == "CHANGES_REQUESTED" or .state == "DISMISSED")]
    | group_by(.author.login // "") | map(last) | map(select(.state == "APPROVED" and .commit.oid == $h)) | length' 2>/dev/null || printf '')"
  case "$_rappr" in ''|*[!0-9]*) _rappr=0 ;; esac
  case "$_rstate" in
    BLOCKED) if [ "$_rappr" -ge "$_rmin" ]; then :
      elif [ "$REVIEW_BYPASS" -eq 1 ]; then
        ADMIN_NEEDED=1
        REVIEW_NOTE="review rule bypassed: $R's ruleset on $BRANCH requires $_rneed, #$PR has $_rappr approval(s), and this identity may bypass it:$_rbyp"
        # Classic protection can ask for its own review: no ruleset bypass covers it and an App token cannot read its
        # rules, only whether it is on. GitHub refused #1830 on it after this note alone (harbor#1866).
        if [ "$_prc" -ne 0 ] && [ "$(gh api "repos/$R/branches/$BRANCH" --jq '.protection.enabled' 2>/dev/null || :)" = true ]; then
          REVIEW_NOTE="$REVIEW_NOTE; classic branch protection is also on and its rules are unreadable to this identity, so GitHub still refuses if it asks for a review (Settings → Branches → $BRANCH)"
        fi
      else
        REVIEW_REFUSE="$R's ruleset on $BRANCH requires $_rneed and #$PR has $_rappr approval(s) on its head: GitHub reports it BLOCKED and will refuse the merge${_rnobyp:+; this identity cannot bypass $_rnobyp}"
      fi ;;
    ''|UNKNOWN) REVIEW_NOTE="review gate skipped: $R's ruleset on $BRANCH requires $_rneed, but GitHub's merge state for #$PR was still ${_rstate:-unreadable} after $_rtry read(s)" ;;
  esac
fi

if [ "$VERDICT" = pass ]; then
  log_ok "#$PR — $ROWS check(s) pass, $REQROWS of them required"
else
  log_fail "REFUSED  $(printf '%s\n' "$WHY" | sed -n 1p)"
  log_fix "re-run once the check passes; an override is the operator's, from a terminal, and is recorded: sh bin/gate-merge-check.sh --merge $PR --force"
  printf '%s\n' "$WHY" | sed 1d | sed 's/^ *//' | while IFS= read -r _wl; do [ -z "$_wl" ] || log_note "$_wl"; done
fi
[ -z "$REVIEW_NOTE" ] || log_note "$REVIEW_NOTE"
if [ -n "$REVIEW_REFUSE" ]; then
  log_fail "REFUSED  $REVIEW_REFUSE"
  log_fix "once per repo: add the harbor-claude App as a bypass actor on that ruleset (Settings → Rules), then re-run this same command; --force does not lift this"
  log_end || :
  exit 1
fi
log_end || :

[ "$DO_MERGE" -eq 1 ] || { [ "$VERDICT" = pass ] || exit 1; exit 0; }

if [ "$VERDICT" != pass ] && [ "$FORCE" -eq 0 ]; then
  printf '\n  not merging. Pass --force to override, and it will be recorded.\n' >&2
  exit 1
fi

# The override goes in the merge commit body, so `git log` can answer "was this merged red, and who decided?".
BODY=""
if [ "$VERDICT" != pass ]; then
  # A rebase creates no merge commit, so the --body override record has nowhere to land: refused, not dropped
  # (PR #270 review). --squash is fine.
  if [ "$STRATEGY" = rebase ]; then
    printf 'merge-check: --force cannot be recorded under --rebase.\n' >&2
    printf '  A rebase creates no merge commit, so the override note has nowhere to live\n' >&2
    printf '  and "was this merged red, and did someone decide that?" stops being\n' >&2
    printf '  answerable from git log. Use --squash or --merge-commit to override.\n' >&2
    exit 2
  fi
  printf '\n  OVERRIDING a refusal. This will be written into the merge commit.\n' >&2
  BODY="$(printf 'Merged over a merge-check refusal.\n\n%s' "$WHY")"
fi
printf '  strategy: --%s\n' "$STRATEGY" >&2
set -- "$PR" --repo "$R" "--$STRATEGY"
[ "$DELETE" -eq 1 ] && set -- "$@" --delete-branch
[ -n "$SUBJECT" ] && set -- "$@" --subject "$SUBJECT"
[ -n "$MATCH" ]   && set -- "$@" --match-head-commit "$MATCH"
[ -n "$BODY" ]    && set -- "$@" --body "$BODY"
# A bypassed review rule leaves GitHub's state BLOCKED, which gh refuses client-side without --admin; the server still
# enforces every rule this identity cannot bypass. Only with the head pinned, so the bypass covers one exact commit.
# --admin only when the approval shortfall is what blocks, and never over a refused verdict (--force): it would lift every
# rule this identity may bypass, not just the review.
if [ "$ADMIN_NEEDED" -eq 1 ] && [ "$VERDICT" = pass ]; then
  [ -n "$MATCH" ] || { log_fail "a bypassed review needs --match-head-commit <sha>: nothing is merged"; log_fix "re-run with --match-head-commit <the PR head sha> (gate-merge-stack passes it)"; log_end || :; exit 1; }
  printf '  review: bypassed (head pinned at %s)\n' "$MATCH" >&2
  set -- "$@" --admin
fi
gh pr merge "$@"
# Reached only when gh merged (set -e), so say so on the bus: rule event.merge-cleanup needs pr.merged, and its other
# producer, status-obligations, is a manual job since 2026-12-05 (#1689). emit always exits 0 (D-96).
_here="$MC_DIR"
[ -f "$_here/event-bus.sh" ] && sh "$_here/event-bus.sh" emit pr.merged "$R#$PR" --src gate-merge-check --repo "${R#*/}" >/dev/null 2>&1
exit 0
