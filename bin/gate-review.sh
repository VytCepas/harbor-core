#!/usr/bin/env sh
# gate-review.sh (harbor#1018, D-99) — the review fan-out's record: gate-push refuses a push no record covers, and
# gate-merge.sh, in a repo whose ship.config says `agent-review required`, refuses an unprotected head with no
# `agent-review` status and lands a protected one on it.
#
#   gate-review record <unfixed> <summary> [--evidence <file>] [--plan <PLAN.md> | --no-plan <why>] [--lens <lens>=<c>/<r>]...
#                                            audit-review-fanout ran on HEAD (committed); <unfixed> = confirmed
#                                            findings left unfixed, which must be 0 for the record to cover anything
#   gate-review lenses                       per lens, from this repo's log: lens, runs, confirmed, refuted
#   gate-review check [<rev>]                exit 0 when a record covers <rev> (default HEAD); stdout says which
#   gate-review tier [<rev>]                 the review tier of <rev>'s change against the default branch: `TIER TAB operator|product|docs
#                                            TAB lenses TAB risk` (D-107). docs needs no lens, product one, operator the full fan-out
#   gate-review route                        the record's full form, the one every gate tool names (GATE_RECORD_FORM)
#   gate-review post [<rev>] [<remote>]      set the `agent-review` commit status on <rev> from that record, in the
#                                            GitHub repo <remote> (default origin) is configured as
#
# COVERS. A record covers its own commit and any descendant whose change since it is at most 200 lines, added plus
# deleted, so fixing what the review found, or a red CI, needs no second review; a larger change does. A record for a
# commit already on the default branch covers nothing, and `record` prunes records over 30 days old. The record is
# the session's own word, as the review is: it guards the quality of what lands, never containment (D-99).
# EVIDENCE (harbor#1833, D-104; check gate.review-evidence). --evidence <file> binds the record to what the work printed: the
# file must hold a command line (`$ <command>`) with its exit code, or a suite verdict (`N passed, M failed`); prose is refused.
# Its copy (the first 256 KiB) sits beside the record as <sha>.evidence; the record keeps that copy's sha256 and the file's
# red/green verdict counts.
# --plan <PLAN.md> holds the evidence to the task's `## Validation` rows (contracts/task-plan.md): every row's command must
# appear in it, so the work is judged against what was agreed before it, not the summary. Nothing here runs a row (DE-54).
# No --evidence: HARBOR_GATE_REVIEW_EVIDENCE=block (the default, by the operator's decision of 2026-12-22) refuses, warn records
# with a WARN, off is silent.
# PLAN (check gate.review-plan). A record for a change that touches code (any tier but docs; an unjudgeable tier counts as code)
# names its plan with --plan, or says there was none with --no-plan '<why>', and the record keeps which. It fires here, at
# `record`, not in gate-push or the Stop gate: this is the one moment the plan, the evidence and the agent writing the record
# meet, and the fix is this same command with one more flag; gate-push only reads the record (`check` reports the plan cell)
# and a refused record leaves the push uncovered, so block here reaches every push. Also judged: --no-plan while this session
# (CLAUDE_CODE_SESSION_ID) has an active plan (status-tasks.sh plan), and a row whose command the evidence names but never
# shows run as a `$ <command>` line. HARBOR_GATE_REVIEW_PLAN=block (the default since 2026-12-22) refuses, warn records with a WARN, off is silent. A row is run only when a
# `$ ` line's command is the row's command word for word and an exit code or suite verdict follows it; the record keeps run/total.
# LENSES. --lens <lens>=<confirmed>/<refuted>, once per lens that ran, appends to <git-common-dir>/gate-review-lenses.tsv
# (at, sha, lens, confirmed, refuted); `lenses` sums it, so a lens that is mostly refuted can be seen and pruned.
# MAIN'S LINES ARE NOT THE CHANGE (harbor#1278): counted from the reviewed commit with main merged in, so a clean
# `git merge origin/main` is 0; an own edit or a conflict resolved by hand still counts.
# TIERS (harbor#1833, D-107). A change whose every path is a docs row of .agents/review-tiers.tsv (read from the default branch, so a head
# cannot lower its own tier) needs no record: `check` passes and `post` sets the status with that reason. Off: touch
# ~/.local/state/harbor/review-tier.off (every change then needs its record, as before). No operator step is added or implied.
# MAX LANE (harbor#1980, D-111). While the operator's switch file exists, a session at max effort needs no record: `check` passes and `post` sets
# a status that says nobody reviewed the head. A review of that head that left something confirmed unfixed still stops it. On: touch
# ~/.local/state/harbor/max-lane.on (the operator: a sandboxed session cannot write there). Off: rm it.
# Exit 0 ok, 1 not covered or refused, 2 usage.
set -u
# HERE is the real bin/: the ~/.local/bin/gate-review shim is a symlink, and library-log.sh sits beside the target.
_self="$0"
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")"
  case "$_sl" in /*) _self="$_sl" ;; *) _self="$(dirname "$_self")/$_sl" ;; esac
done
HERE="$(dirname "$_self")"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2   # stdout carries only check's answer
. "$HERE/library-log.sh"
log_init gate-review
. "$HERE/library-gate.sh"
DELTA=200
usage() { sed -n '2,47p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
# refuse <what> <fix> [exit]
refuse() { log_fail "$1"; log_fix "$2"; log_end || :; exit "${3:-1}"; }
EVMODE="${HARBOR_GATE_REVIEW_EVIDENCE:-block}"
case "$EVMODE" in off|warn|block) ;; *) EVMODE=block ;; esac
PLMODE="${HARBOR_GATE_REVIEW_PLAN:-block}"
case "$PLMODE" in off|warn|block) ;; *) PLMODE=block ;; esac
sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{print $1}'; }
# evidence_shape <file> → "red=N green=M" when the file holds a command with its exit code or a suite verdict; 1 when not.
evidence_shape() {
  awk '
    /^\$ [^ ]/ { cmd = 1 }
    /(^|[^a-z])(exit( code| status)?|rc) ?[:=]? ?[0-9]+/ { if (cmd) ex = 1 }
    match($0, /[0-9]+ passed, [0-9]+ failed/) { v = substr($0, RSTART, RLENGTH); sub(/^.* passed, /, "", v); if (v + 0 > 0) red++; else green++ }
    END { if (!ex && red + green == 0) exit 1; printf "red=%d green=%d", red, green }' "$1"
}
FIX="spawn audit-review-fanout's lenses on the branch in the background, keep working, fix what its verifiers confirm, commit, then: $GATE_RECORD_FORM"

store() {
  _gc="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$_gc" in /*) ;; *) _gc="$(pwd -P)/$_gc" ;; esac
  printf '%s/gate-review' "$_gc"
}
# The default branch as fetched: a record on it belongs to an earlier, merged change.
base() {
  _b="$(git rev-parse -q --verify refs/remotes/origin/HEAD 2>/dev/null)" \
    || _b="$(git rev-parse -q --verify refs/remotes/origin/main 2>/dev/null)" \
    || _b="$(git rev-parse -q --verify refs/remotes/origin/master 2>/dev/null)" || _b=""
  printf '%s' "$_b"
}
lines() { git diff --numstat "$1" "$2" -- 2>/dev/null | awk '{ n += ($1 == "-" ? 1 : $1) + ($2 == "-" ? 1 : $2) } END { print n + 0 }'; }
# since <record> <rev> <base> → lines changed from <record> to <rev> that the default branch did not bring: counted from
# <record> merged with <rev>'s merge-base on <base>. Main moved nothing since the review, no base, or no tree from
# merge-tree: the plain diff, as before.
since() {
  if [ -n "$3" ] && _mb="$(git merge-base "$2" "$3" 2>/dev/null)" && ! git merge-base --is-ancestor "$_mb" "$1" 2>/dev/null; then
    _mt="$(git merge-tree --write-tree --no-messages "$1" "$_mb" 2>/dev/null | sed -n 1p)"
    case "$_mt" in *[!0123456789abcdef]*|'') ;; *) lines "$_mt" "$2"; return ;; esac
  fi
  lines "$1" "$2"
}

# cover <sha> → "<record sha> <lines since> <summary>" for the closest record covering <sha>; 1 when none does.
cover() {
  _st="$(store)" || return 1; [ -d "$_st" ] || return 1
  _bs="$(base)"; _best=""; _bn=""
  for _f in "$_st"/*; do
    [ -f "$_f" ] || continue
    _r="${_f##*/}"
    case "$_r" in *[!0123456789abcdef]*|'') continue ;; esac
    IFS="$(printf '\t')" read -r _v _at _un _sum _ev _rest < "$_f" 2>/dev/null || continue
    case "$_v" in v1|v2) ;; *) continue ;; esac
    [ "$_un" = 0 ] || continue
    [ "$_r" = "$1" ] || git merge-base --is-ancestor "$_r" "$1" 2>/dev/null || continue
    [ -z "$_bs" ] || ! git merge-base --is-ancestor "$_r" "$_bs" 2>/dev/null || continue
    _n="$(since "$_r" "$1" "$_bs")"
    [ "$_n" -le "$DELTA" ] || continue
    if [ -z "$_bn" ] || [ "$_n" -lt "$_bn" ]; then _best="$_r"; _bn="$_n"; _bsum="$_sum"; _bev="${_ev%% *}"; fi
  done
  [ -n "$_best" ] || return 1
  printf '%s %s %s %s\n' "$_best" "$_bn" "${_bev:--}" "$_bsum"
}
# tier <sha> → the TIER line for the change from the default branch to <sha>; empty when it cannot be judged or the switch is off
tier() {
  [ ! -e "${HARBOR_STATUS_DIR:-$HOME/.local/state/harbor}/review-tier.off" ] || return 0
  _tb="$(base)"; [ -n "$_tb" ] || return 0
  _tm="$(git merge-base "$1" "$_tb" 2>/dev/null)" || return 0
  _tr="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
  GATE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/gate-review.XXXXXX")" || return 0
  git diff --no-renames --name-only "$_tm" "$1" -- >"$GATE_TMP/changed" 2>/dev/null || { rm -rf "$GATE_TMP"; return 0; }
  # an empty change list is unjudgeable, never "docs only": nothing is exempted on a failed diff
  [ -s "$GATE_TMP/changed" ] || { rm -rf "$GATE_TMP"; return 0; }
  gate_review_tier "$_tr" "$_tb" <"$GATE_TMP/changed" 2>/dev/null
  _trc=$?; rm -rf "$GATE_TMP"; return "$_trc"
}
# max_lane <sha>: 0 when <sha> may pass with no review (header, MAX LANE). HARBOR_STATUS_DIR does not move this switch: a session could point it at a
# folder it may write. A record of <sha> itself stops it unless its count reads 0: an empty or unreadable one says nothing about the findings.
MAX_SWITCH="$HOME/.local/state/harbor/max-lane.on"
MAX_SAYS="NOT REVIEWED: the operator's max lane (D-111)"
max_lane() {
  [ "${CLAUDE_EFFORT:-}" = max ] && [ -e "$MAX_SWITCH" ] || return 1
  _mr="$(store)/$1"; [ ! -e "$_mr" ] || [ "$(cut -f3 "$_mr" 2>/dev/null)" = 0 ]
}
# rev <rev> → its commit sha; the caller exits 2 when there is none (an exit here would end only the substitution)
rev() { git rev-parse -q --verify "${1:-HEAD}^{commit}" 2>/dev/null; }
s12() { printf '%s' "$1" | cut -c1-12; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  record)
    [ $# -ge 2 ] || usage
    _un="$1"; shift
    _evf=""; _plan=""; _noplan=""; _np=0; _lenses=""; _words=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --evidence) [ $# -ge 2 ] || usage; _evf="$2"; shift 2 ;;
        --plan)     [ $# -ge 2 ] || usage; _plan="$2"; shift 2 ;;
        --no-plan)  [ $# -ge 2 ] || usage; _np=1; _noplan="$(printf '%s' "$2" | tr '\t\n' '  ' | cut -c1-160)"; shift 2 ;;
        --lens)     [ $# -ge 2 ] || usage
                    printf '%s' "$2" | grep -Eq '^[a-z0-9][a-z0-9-]{0,39}=[0-9]{1,4}/[0-9]{1,4}$' || usage
                    _lenses="${_lenses:+$_lenses,}$2"; shift 2 ;;
        *)          _words="${_words:+$_words }$1"; shift ;;
      esac
    done
    _sum="$(printf '%s' "$_words" | tr '\t\n' '  ' | cut -c1-200)"
    case "$_un" in ''|*[!0-9]*) usage ;; esac
    [ -n "$_sum" ] || usage
    [ -z "$_plan" ] || [ -n "$_evf" ] || usage
    [ "$_np" = 0 ] || { [ -z "$_plan" ] && [ -n "$(printf '%s' "$_noplan" | tr -d ' ')" ]; } || usage
    _s="$(rev HEAD)" || refuse "no commit to record a review of" "git commit, then gate-review record again" 2
    git diff --quiet HEAD -- 2>/dev/null || refuse "uncommitted tracked changes: a record is bound to a commit" "commit what the review judged, then gate-review record again"
    _st="$(store)" || refuse "not inside a git repository" "cd <repo>" 2
    _evsha="-"; _evshape=""
    if [ -n "$_evf" ]; then
      [ -f "$_evf" ] && [ -r "$_evf" ] || refuse "no readable evidence file at $_evf" "save the commands and their output to a file, then --evidence <file>"
      _evshape="$(evidence_shape "$_evf")" || refuse "[check:gate.review-evidence] $_evf holds no command with its exit code and no suite verdict: prose is the session's word, not evidence" \
        "put each check in the file as '\$ <command>' followed by its output and 'exit <code>', or the suite's 'N passed, M failed' line"
      if [ -n "$_plan" ]; then
        _rows="$(sh "$HERE/status-tasks.sh" validation "$_plan" 2>/dev/null)" || refuse "no Validation rows in $_plan" "sh $HERE/status-tasks.sh validation $_plan"
        _miss="$(printf '%s\n' "$_rows" | cut -f1 | while IFS= read -r _c; do
          [ -n "$_c" ] && ! grep -qF -- "$_c" "$_evf" && printf '%s; ' "$_c"; done)"
        [ -z "$_miss" ] || refuse "[check:gate.review-evidence] the evidence does not carry these Validation rows of $_plan: $_miss" \
          "run each row's command, add it and its output to $_evf, then record again"
      fi
      _evsha="$(head -c 262144 "$_evf" | sha256)"   # the digest of the stored copy, capped at 256 KiB like it
    elif [ "$EVMODE" = block ]; then
      refuse "[check:gate.review-evidence] no --evidence: a record that is only the session's word is refused here (HARBOR_GATE_REVIEW_EVIDENCE=block)" \
        "gate-review record $_un '<summary>' --evidence <file with the red and green test output, or each command and its exit code>"
    elif [ "$EVMODE" = warn ]; then
      log_warn "[check:gate.review-evidence] no --evidence: this record is the session's word. Next time pass --evidence <file> (red and green test output, or the command and its exit code). Off: HARBOR_GATE_REVIEW_EVIDENCE=off"
    fi
    # gate.review-plan: the plan cell the record keeps, then the check itself (header, PLAN)
    _plcell="-"
    if [ -n "$_plan" ]; then
      # A row is RUN only when a `$ ` line's command is the row's command, word for word, and an exit code or a suite verdict
      # follows it before the next `$ ` line: a line that only mentions the command (`$ echo skipped: <cmd>`) is not a run.
      _rf="$(mktemp "${TMPDIR:-/tmp}/gate-review-rows.XXXXXX")" || refuse "could not write a temp file" "ls -ld ${TMPDIR:-/tmp}"
      printf '%s\n' "$_rows" | cut -f1 > "$_rf"
      _unrun="$(awk '
        function norm(x) { gsub(/[ \t\r]+/, " ", x); sub(/^ /, "", x); sub(/ $/, "", x); return x }
        # the line itself, and each of its && or ; segments (`$ cd repo && sh tests/x.test.sh` runs `sh tests/x.test.sh`)
        function close_block(   k, sg, j) { if (cmd != "" && shown) { ran[cmd] = 1; k = cmd; gsub(/&&|;/, "\n", k)
            j = split(k, sg, "\n"); while (j > 0) { ran[norm(sg[j])] = 1; j-- } } cmd = ""; shown = 0 }
        FNR == NR { if (NF) row[++n] = norm($0); next }
        /^\$ / { close_block(); cmd = norm(substr($0, 3)); next }
        /(^|[^a-z])(exit( code| status)?|rc) ?[:=]? ?[0-9]+/ || /[0-9]+ passed, [0-9]+ failed/ { shown = 1 }
        END { close_block(); for (i = 1; i <= n; i++) if (!(row[i] in ran)) printf "%s; ", row[i]; else r++
              printf "\n%d/%d\n", r, n }' "$_rf" "$_evf")"
      rm -f "$_rf"
      _plcell="plan:$(printf '%s\n' "$_unrun" | tail -n 1)"; _unrun="$(printf '%s\n' "$_unrun" | sed '$d')"
    elif [ "$_np" = 1 ]; then _plcell="no-plan:$_noplan"; fi
    if [ "$PLMODE" != off ]; then
      case "$(tier "$_s")" in *"docs$(printf '\t')0"*) _code=0 ;; *) _code=1 ;; esac
    else _code=0; fi
    if [ "$_code" = 1 ]; then
      _sp=""; [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] || _sp="$(sh "$HERE/status-tasks.sh" plan "$CLAUDE_CODE_SESSION_ID" 2>/dev/null)" || _sp=""
      _spr=""; [ -z "$_sp" ] || _spr="$(sh "$HERE/status-tasks.sh" validation "$_sp" 2>/dev/null | cut -f1 | awk 'NF { printf "%s`$ %s`", (n++ ? ", " : ""), $0 }')"
      _plw=""; _plf=""
      if [ -n "$_plan" ]; then
        [ -z "$_unrun" ] || { _plw="the evidence names these Validation rows of $_plan but does not show them run: not shown run: ${_unrun%; }"
          _plf="run each row's command exactly as the plan writes it and add it to $_evf as a '\$ <command>' line followed by its output and its exit code, then record again"; }
      elif [ "$_np" = 1 ]; then
        [ -z "$_sp" ] || { _plw="--no-plan, but this session has a plan at $_sp"
          _plf="gate-review record $_un '<summary>' --plan $_sp --evidence <file>, the file showing each row run: ${_spr:-its Validation rows}"; }
      elif [ -n "$_sp" ]; then
        _plw="this change touches code and the record names no plan, though this session has one at $_sp"
        _plf="gate-review record $_un '<summary>' --plan $_sp --evidence <file>, the file showing each row run as a command line and its output: ${_spr:-its Validation rows}"
      else
        _plw="this change touches code and the record names no task plan, so nothing holds the work to a check agreed before it"
        _plf="record again with --plan <PLAN.md> --evidence <file> (the file showing each '## Validation' row run as '\$ <command>' and its output), or with --no-plan '<why this work had no plan>'"
      fi
      if [ -n "$_plw" ]; then
        [ "$PLMODE" != block ] || refuse "[check:gate.review-plan] $_plw (HARBOR_GATE_REVIEW_PLAN=block)" "$_plf"
        log_warn "[check:gate.review-plan] $_plw. Next: $_plf. Off: HARBOR_GATE_REVIEW_PLAN=off"
      fi
    fi
    mkdir -p "$_st" || refuse "could not create $_st" "ls -ld $(dirname "$_st")"
    _now="$(date +%s)"
    [ -z "$_evf" ] || { head -c 262144 "$_evf" > "$_st/$_s.evidence.tmp.$$" && mv "$_st/$_s.evidence.tmp.$$" "$_st/$_s.evidence"; } \
      || refuse "could not copy the evidence under $_st" "ls -ld $_st"
    # Still tagged v1: the new cells (evidence, lenses, plan) ride after the summary, so a gate-push or gate-merge still running the
    # previous gate-review (installed before a deploy) reads the record as before instead of refusing every push.
    printf 'v1\t%s\t%s\t%s\t%s\t%s\t%s\n' "$_now" "$_un" "$_sum" "$_evsha${_evshape:+ $_evshape}" "${_lenses:--}" "$_plcell" > "$_st/$_s.tmp.$$" \
      && mv "$_st/$_s.tmp.$$" "$_st/$_s" || refuse "could not write the record under $_st" "ls -ld $_st"
    if [ -n "$_lenses" ]; then
      printf '%s\n' "$_lenses" | tr ',' '\n' | awk -F'[=/]' -v at="$_now" -v s="$_s" '{ printf "%s\t%s\t%s\t%s\t%s\n", at, s, $1, $2, $3 }' \
        >> "${_st%/*}/gate-review-lenses.tsv" 2>/dev/null || log_warn "could not append the lens counts to ${_st%/*}/gate-review-lenses.tsv"
    fi
    find "$_st" -type f -mtime +30 -exec rm -f {} + 2>/dev/null || :
    [ "$_un" = 0 ] || refuse "recorded $_un confirmed finding(s) left unfixed on $(s12 "$_s"): this record covers no push or merge" \
      "fix them, commit, then $GATE_RECORD_FORM"
    log_ok "recorded: $(s12 "$_s") reviewed, nothing confirmed left unfixed${_evf:+, evidence $(s12 "$_evsha") ($_evshape)}" ;;
  tier)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review tier <rev>" 2
    _t="$(tier "$_s")"; [ -n "$_t" ] || refuse "cannot judge the tier of $(s12 "$_s")" "git fetch origin; the default branch must be known"
    printf '%s\n' "$_t" ;;
  lenses)
    _st="$(store)" || refuse "not inside a git repository" "cd <repo>" 2
    _lf="${_st%/*}/gate-review-lenses.tsv"
    [ -s "$_lf" ] || { log_note "no lens counts yet: gate-review record ... --lens <lens>=<confirmed>/<refuted>"; log_end; exit 0; }
    printf 'lens\truns\tconfirmed\trefuted\n'
    awk -F'\t' 'NF >= 5 { r[$3]++; c[$3] += $4; f[$3] += $5 } END { for (l in r) printf "%s\t%d\t%d\t%d\n", l, r[l], c[l], f[l] }' "$_lf" | sort ;;
  check)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review check <rev>" 2
    case "$(tier "$_s")" in *"docs$(printf '\t')0"*) printf 'docs only: no review needed\n'; log_ok "[check:gate.push-review] $(s12 "$_s") changes docs only, so no review covers it or needs to (off: touch ~/.local/state/harbor/review-tier.off)"; log_end; exit 0 ;; esac
    _c="$(cover "$_s")" || { max_lane "$_s" || refuse "no review covers $(s12 "$_s")" "$FIX"
      printf '%s\n' "$MAX_SAYS"; log_warn "[check:gate.push-review] $(s12 "$_s"): $MAX_SAYS"; log_end; exit 0; }
    set -f; set -- $_c; set +f
    printf 'reviewed at %s, %s line(s) changed since\n' "$(s12 "$1")" "$2"
    _pc="$(cut -f7 "$(store)/$1" 2>/dev/null)"
    case "$_pc" in
      plan:*/*)  _pc="${_pc#plan:}"; _pc="plan: ${_pc%%/*} of ${_pc#*/} Validation row(s) run" ;;
      plan:*)    _pc="plan: ${_pc#plan:} Validation row(s) run" ;;
      no-plan:*) _pc="no plan: ${_pc#no-plan:}" ;;
      *)         _pc="no plan stated" ;;
    esac
    if [ "$3" = - ]; then log_ok "$(s12 "$_s") is covered by the review of $(s12 "$1"), no evidence (the session's word), $_pc"
    else log_ok "$(s12 "$_s") is covered by the review of $(s12 "$1"), evidence $(s12 "$3"), $_pc"; fi ;;
  post)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review post <rev> [<remote>]" 2
    _rm="${2:-origin}"
    case "$(tier "$_s")" in
      *"docs$(printf '\t')0"*) _d="docs only: no review needed (tier docs, risk low)" ;;
      *) if _c="$(cover "$_s")"; then set -f; set -- $_c; set +f
           _d="$(printf 'reviewed at %s, +%s line(s) since, 0 unfixed' "$(s12 "$1")" "$2")"
         elif max_lane "$_s"; then _d="$MAX_SAYS"
         else refuse "no review covers $(s12 "$_s"): nothing posted" "$FIX"; fi ;;
    esac
    _slug="$(slug_of_url "$(git config --get "remote.$_rm.url" 2>/dev/null)")"
    slug_valid "$_slug" || refuse "remote '$_rm' is not a GitHub repo: nothing posted" "git remote -v"
    gh api -X POST "repos/$_slug/statuses/$_s" -f state=success -f context=agent-review -f description="$_d" >/dev/null \
      || refuse "could not set agent-review on $_s in $_slug" "the caller needs statuses: write on $_slug; then gate-review post $_s $_rm"
    log_ok "agent-review set on $(s12 "$_s") in $_slug: $_d" ;;
  route) printf '%s\n' "$GATE_RECORD_FORM" ;;
  -h|--help) usage ;;
  *) usage ;;
esac
log_end
