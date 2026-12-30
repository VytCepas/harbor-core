#!/usr/bin/env sh
# status-outcome-metrics.sh (harbor#1833) — what the agents' merged work turned into, not what the guards decided (D-107).
#
#   sh status-outcome-metrics.sh [--days N] [--age N] [--repo DIR] [--base REF] [--max-prs N] [--json] [--receipt] [--config-dir DIR]
#   harbor observe --outcomes [same options]      the same report, through the observe verb
#
# Four numbers over a window (--days, default 30 days back from now), each with the command that derives it:
#   survival    of the lines the PRs merged AGE..AGE+DAYS days ago added, the share git blame still attributes to those PRs'
#               commits at the base tip. Derive: git log --first-parent --merges; per merge, git diff --numstat P1 M for the
#               added lines and git blame --line-porcelain <base> -- <file> for the ones left. A renamed file stops counting
#               (blame is by the path at the tip), so a rename-heavy window reads low, never high.
#   revert      of the PRs merged in the window, the share a later commit on the base reverted. Derive: git log --format=%B for
#               `This reverts commit <merge>` and `Revert "Merge pull request #N`.
#   unreviewed  of the PRs merged in the window, the share with no `agent-review` success status on the PR head (one that
#               says NOT REVIEWED, the max lane of D-111, is none) and no non-bot review. Derive: gh api repos/<slug>/commits/<head>/statuses and repos/<slug>/pulls/<N>/reviews.
#   notes       injected notes per session: guard-decisions records with g=inject and d not shadow, per distinct session key.
#               Derive: jq over <config>/MEMORY/OBSERVABILITY/*/guard-decisions.jsonl*.
# "Agent-written" is every merged PR: Harbor's commits carry no AI trailer (lint C2), so authorship cannot be read from them;
# the operator works through agents, so the figure is the whole merged history. Research baselines (docs/design/outcome-metrics.md):
# agent changes survive ~75%, human ~85%.
#
# THE DESTINATION. --receipt writes <config>/cache/checks/status.outcome-metrics.json: red when survival is under
# HARBOR_STATUS_SURVIVAL_MIN (75), unreviewed merges exceed HARBOR_STATUS_UNREVIEWED_MAX (0) among PRs merged since the review
# gate (D-99, 2026-12-09), reverts exceed HARBOR_STATUS_REVERT_MAX (10) or notes per session p50 exceed
# HARBOR_STATUS_NOTES_MAX (15). The daily `lint.findings` reconcile files a red receipt as the issue `check/status.outcome-metrics`
# and closes it when a fresh receipt is green. Run by hand: `harbor run status.outcome-metrics`. A metric with no data
# (no PR old enough, no ledger) says `n/a` and never trips a threshold.
# Test seams: HARBOR_TEST_NOW (epoch), HARBOR_STATUS_OUTCOME_REVIEW_FEED (file: pr <TAB> agent yes|no <TAB> human yes|no).
# Exit 0 reported · 1 a threshold tripped · 2 usage or no repository.
set -u
LC_ALL=C; export LC_ALL
case "$0" in */*) _SRC="${0%/*}" ;; *) _SRC=. ;; esac
_SRC="$(CDPATH='' cd -- "$_SRC" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh; stdout is the report
LOG_FD=2
. "$_SRC/library-log.sh"
log_init status-outcome-metrics
ID="status.outcome-metrics"
DAYS=30; AGE=30; REPO="${HARBOR_SCOPE_ROOT:-.}"; BASE=""; MAXPR=200; JSON=0; RECEIPT=0; CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
usage_err() { log_fail "$1"; log_fix "sh bin/status-outcome-metrics.sh --help"; log_end || :; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --days) [ $# -ge 2 ] || usage_err "--days takes a number"; DAYS="$2"; shift 2 ;;
    --age) [ $# -ge 2 ] || usage_err "--age takes a number"; AGE="$2"; shift 2 ;;
    --repo) [ $# -ge 2 ] || usage_err "--repo takes a directory"; REPO="$2"; shift 2 ;;
    --base) [ $# -ge 2 ] || usage_err "--base takes a ref"; BASE="$2"; shift 2 ;;
    --max-prs) [ $# -ge 2 ] || usage_err "--max-prs takes a number"; MAXPR="$2"; shift 2 ;;
    --config-dir) [ $# -ge 2 ] || usage_err "--config-dir takes a directory"; CFG="$2"; shift 2 ;;
    --json) JSON=1; shift ;;
    --receipt) RECEIPT=1; shift ;;
    -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;;
    *) usage_err "unknown argument: $1" ;;
  esac
done
for _n in "$DAYS" "$AGE" "$MAXPR"; do case "$_n" in ''|*[!0-9]*) usage_err "numbers are whole: $_n" ;; esac; done
git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1 || usage_err "not a git repository: $REPO"
command -v jq >/dev/null 2>&1 || usage_err "jq is required"
if [ -z "$BASE" ]; then
  for _b in refs/remotes/origin/HEAD refs/remotes/origin/main refs/heads/main refs/heads/master; do
    git -C "$REPO" rev-parse -q --verify "$_b" >/dev/null 2>&1 && { BASE="$_b"; break; }
  done
fi
[ -n "$BASE" ] || usage_err "no base branch found in $REPO"
G() { git -C "$REPO" "$@"; }
NOW="${HARBOR_TEST_NOW:-$(date +%s)}"
DAY=86400
WIN_FROM=$((NOW - DAYS * DAY))          # revert and unreviewed: merged since here
SV_TO=$((NOW - AGE * DAY))              # survival: merged between here minus DAYS days and here
SV_FROM=$((SV_TO - DAYS * DAY))
T="$(mktemp -d "${TMPDIR:-/tmp}/outcome-metrics.XXXXXX")" || usage_err "cannot make a temp dir"
trap 'rm -rf "$T"' EXIT INT TERM HUP

# every PR merge on the base's first-parent line: sha, epoch, parent1, parent2, PR number (0 when the subject has none)
G log --first-parent --merges --format='%H %ct %P %s' "$BASE" 2>/dev/null \
  | awk '{ n = 0; if (match($0, /#[0-9]+/)) n = substr($0, RSTART + 1, RLENGTH - 1); print $1 "\t" $2 "\t" $3 "\t" $4 "\t" n }' > "$T/merges"

# ── survival ──
awk -F'\t' -v a="$SV_FROM" -v b="$SV_TO" '$2 >= a && $2 <= b' "$T/merges" | head -n "$MAXPR" > "$T/sv.merges"
SV_ADD=0; SV_KEEP=0; SV_PRS=0
while IFS="$(printf '\t')" read -r _m _t _p1 _p2 _n; do
  [ -n "$_m" ] || continue
  G rev-list "$_p1..$_p2" > "$T/pr.commits" 2>/dev/null || continue
  [ -s "$T/pr.commits" ] || continue
  G diff --numstat "$_p1" "$_m" 2>/dev/null | awk -F'\t' '$1 != "-" && $1 > 0' > "$T/pr.files"
  _a="$(awk -F'\t' '{ s += $1 } END { print s + 0 }' "$T/pr.files")"
  [ "$_a" -gt 0 ] || continue
  _k=0
  while IFS="$(printf '\t')" read -r _ _ _f; do
    G cat-file -e "$BASE:$_f" 2>/dev/null || continue
    _c="$(G blame --line-porcelain "$BASE" -- "$_f" 2>/dev/null \
      | awk 'NR == FNR { c[$1] = 1; next } /^[0-9a-f]{40} [0-9]+ [0-9]+/ { if ($1 in c) k++ } END { print k + 0 }' "$T/pr.commits" -)"
    _k=$((_k + _c))
  done < "$T/pr.files"
  [ "$_k" -le "$_a" ] || _k="$_a"
  SV_ADD=$((SV_ADD + _a)); SV_KEEP=$((SV_KEEP + _k)); SV_PRS=$((SV_PRS + 1))
done < "$T/sv.merges"

# ── the window's PRs: revert and review ──
awk -F'\t' -v a="$WIN_FROM" '$2 >= a' "$T/merges" | head -n "$MAXPR" > "$T/win.merges"
WIN_PRS="$(grep -c . "$T/win.merges" | tr -d ' ')"
G log --format='%B' "$BASE" 2>/dev/null | awk '
  /^This reverts commit [0-9a-f]{40}/ { print substr($4, 1, 40) }
  /^Revert "Merge pull request #[0-9]+/ { match($0, /#[0-9]+/); print "pr" substr($0, RSTART + 1, RLENGTH - 1) }' | sort -u > "$T/reverted"
REV=0; UNREV=0; UNREV_N=0
SLUG=""
if [ -z "${HARBOR_STATUS_OUTCOME_REVIEW_FEED:-}" ]; then
  _u="$(G config --get remote.origin.url 2>/dev/null || :)"
  SLUG="$(printf '%s' "$_u" | sed -n 's#^.*github\.com[:/]\{1,\}\([A-Za-z0-9_.-]*/[A-Za-z0-9_.-]*\)$#\1#p; s#\.git$##' | head -1)"
  SLUG="${SLUG%.git}"
fi
GATE_EPOCH="${HARBOR_STATUS_GATE_EPOCH:-1796774400}"   # 2026-12-09 00:00 UTC: D-99, the review before every push
# a merge in the operator's max lane carries the status, and its description says that nobody reviewed it (D-111)
REVIEWED_JQ='[.[]|select(.context=="agent-review" and .state=="success" and ((.description // "")|startswith("NOT REVIEWED")|not))]|length'
REVIEW_SKIPPED=0
while IFS="$(printf '\t')" read -r _m _t _p1 _p2 _n; do
  [ -n "$_m" ] || continue
  if grep -qx "$_m" "$T/reverted" 2>/dev/null || { [ "$_n" != 0 ] && grep -qx "pr$_n" "$T/reverted" 2>/dev/null; }; then REV=$((REV + 1)); fi
  [ "$_t" -ge "$GATE_EPOCH" ] || continue            # before the gate existed nothing could have carried the status
  _ag=""; _hu=""
  if [ -n "${HARBOR_STATUS_OUTCOME_REVIEW_FEED:-}" ]; then
    _row="$(awk -F'\t' -v n="$_n" '$1 == n { print $2 "\t" $3; exit }' "$HARBOR_STATUS_OUTCOME_REVIEW_FEED")"
    [ -n "$_row" ] && { _ag="${_row%%	*}"; _hu="${_row##*	}"; }
  elif [ -n "$SLUG" ] && [ "$_n" != 0 ] && command -v gh >/dev/null 2>&1; then
    _ar="$(gh api "repos/$SLUG/commits/$_p2/statuses" --jq "$REVIEWED_JQ" 2>/dev/null)" || _ar=""
    [ -n "$_ar" ] \
      && { [ "$_ar" -gt 0 ] && _ag=yes || _ag=no; }
    [ -z "$_ag" ] || { [ "$(gh api "repos/$SLUG/pulls/$_n/reviews" --jq '[.[]|select(.user.type!="Bot" and (.state=="APPROVED" or .state=="COMMENTED"))]|length' 2>/dev/null || echo 0)" -gt 0 ] && _hu=yes || _hu=no; }
  fi
  if [ -z "$_ag" ] || [ -z "$_hu" ]; then REVIEW_SKIPPED=$((REVIEW_SKIPPED + 1)); continue; fi
  UNREV_N=$((UNREV_N + 1))
  [ "$_ag" = yes ] || [ "$_hu" = yes ] || UNREV=$((UNREV + 1))
done < "$T/win.merges"

# ── injected notes per session ──
NOTES=0; SESS=0; N_P50=""; N_P95=""
OBS="$CFG/MEMORY/OBSERVABILITY"
if [ -d "$OBS" ]; then
  find "$OBS" -type f -name 'guard-decisions.jsonl*' 2>/dev/null | while IFS= read -r _f; do cat "$_f" 2>/dev/null; done \
    | jq -rR --arg from "$(date -u -r "$WIN_FROM" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$WIN_FROM" +%Y-%m-%dT%H:%M:%SZ)" \
        'fromjson? | select(.ts >= $from) | "\(.sk)\t\(if .g == "inject" and .d != "shadow" then 1 else 0 end)"' 2>/dev/null \
    | awk -F'\t' '{ s[$1] += $2 } END { for (k in s) print s[k] }' | sort -n > "$T/notes"
  SESS="$(grep -c . "$T/notes" | tr -d ' ')"
  if [ "$SESS" -gt 0 ]; then
    NOTES="$(awk '{ s += $1 } END { print s + 0 }' "$T/notes")"
    N_P50="$(awk '{ v[NR] = $1 } END { print v[int(0.5 * (NR - 1) + 0.5) + 1] }' "$T/notes")"
    N_P95="$(awk '{ v[NR] = $1 } END { print v[int(0.95 * (NR - 1) + 0.5) + 1] }' "$T/notes")"
  fi
fi

pct() { awk -v a="$1" -v b="$2" 'BEGIN { if (b == 0) print "n/a"; else printf "%.1f", 100 * a / b }'; }
SV_PCT="$(pct "$SV_KEEP" "$SV_ADD")"; REV_PCT="$(pct "$REV" "$WIN_PRS")"; UN_PCT="$(pct "$UNREV" "$UNREV_N")"
N_MEAN="$(awk -v n="$NOTES" -v s="$SESS" 'BEGIN { if (s == 0) print "n/a"; else printf "%.1f", n / s }')"
FROM_D="$(date -u -r "$SV_FROM" +%Y-%m-%d 2>/dev/null || date -u -d "@$SV_FROM" +%Y-%m-%d)"; TO_D="$(date -u -r "$SV_TO" +%Y-%m-%d 2>/dev/null || date -u -d "@$SV_TO" +%Y-%m-%d)"
if [ "$JSON" = 1 ]; then
  jq -n --arg sv "$SV_PCT" --arg rv "$REV_PCT" --arg un "$UN_PCT" --arg nm "$N_MEAN" \
    --argjson svk "$SV_KEEP" --argjson sva "$SV_ADD" --argjson svp "$SV_PRS" --argjson rev "$REV" --argjson win "$WIN_PRS" \
    --argjson unr "$UNREV" --argjson unn "$UNREV_N" --argjson notes "$NOTES" --argjson sess "$SESS" \
    '{survival_pct:$sv, survival_lines_kept:$svk, survival_lines_added:$sva, survival_prs:$svp,
      revert_pct:$rv, reverted:$rev, merged:$win, unreviewed_pct:$un, unreviewed:$unr, review_judged:$unn,
      notes_per_session_mean:$nm, notes:$notes, sessions:$sess}'
else
  printf 'outcome metrics (window %s days, survival age %s days; base %s)\n' "$DAYS" "$AGE" "$BASE"
  printf '  survival    %s%%  %s of %s added lines still blamed to %s PR(s) merged %s..%s   (baseline: agent ~75%%, human ~85%%)\n' "$SV_PCT" "$SV_KEEP" "$SV_ADD" "$SV_PRS" "$FROM_D" "$TO_D"
  printf '  revert      %s%%  %s of %s PR(s) merged in the window were reverted\n' "$REV_PCT" "$REV" "$WIN_PRS"
  printf '  unreviewed  %s%%  %s of %s PR(s) since the review gate had no agent review and no human review%s\n' "$UN_PCT" "$UNREV" "$UNREV_N" \
    "$([ "$REVIEW_SKIPPED" -eq 0 ] || printf ' (%s not judged: no GitHub answer)' "$REVIEW_SKIPPED")"
  printf '  notes       %s per session (p50 %s, p95 %s): %s injected note(s) over %s session(s)\n' "$N_MEAN" "${N_P50:-n/a}" "${N_P95:-n/a}" "$NOTES" "$SESS"
fi

# ── the findings channel ──
: > "$T/finds"; rc=0
_ge() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a != "n/a" && a + 0 >= b + 0) }'; }
_gt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a != "n/a" && a + 0 > b + 0) }'; }
SMIN="${HARBOR_STATUS_SURVIVAL_MIN:-75}"
[ "$SV_PCT" = "n/a" ] || _ge "$SV_PCT" "$SMIN" || printf 'survival %s%% is under %s%%\n' "$SV_PCT" "$SMIN" >> "$T/finds"
_gt "$UN_PCT" "${HARBOR_STATUS_UNREVIEWED_MAX:-0}" && printf 'unreviewed merges: %s of %s\n' "$UNREV" "$UNREV_N" >> "$T/finds"
_gt "$REV_PCT" "${HARBOR_STATUS_REVERT_MAX:-10}" && printf 'revert rate %s%% is over %s%%\n' "$REV_PCT" "${HARBOR_STATUS_REVERT_MAX:-10}" >> "$T/finds"
[ -z "$N_P50" ] || ! _gt "$N_P50" "${HARBOR_STATUS_NOTES_MAX:-15}" || printf 'injected notes p50 %s per session is over %s\n' "$N_P50" "${HARBOR_STATUS_NOTES_MAX:-15}" >> "$T/finds"
[ ! -s "$T/finds" ] || rc=1
if [ "$RECEIPT" = 1 ]; then
  if [ "$rc" = 0 ]; then _st=green; else _st=red; fi
  set --; while IFS= read -r _s; do set -- "$@" "$_s"; done < "$T/finds"
  log_receipt "$(receipt_dir "$CFG")" "$ID" "$_st" "$@" || log_warn "no receipt could be written under $(receipt_dir "$CFG"), so the findings channel does not see this run"
fi
while IFS= read -r _s; do printf '  finding     %s\n' "$_s" >&2; done < "$T/finds"
log_end || :
exit "$rc"
