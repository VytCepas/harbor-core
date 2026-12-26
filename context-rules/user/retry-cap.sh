#!/usr/bin/env sh
# retry-cap: the next push, CI wait or suite run after two reds says stop, report the two tries, and ask.
# owners: tool:ci-wait.sh tool:test-suite-run.sh
# The ledger is the event bus (ci.verdict, suite.verdict; contracts/event-kinds.tsv), this session's rows only.
# Off switch: delete this pack and reinstall the rules (control row context.retry-cap).
# FAIL-OPEN like every run: script: no jq, no session id, no bus or an unreadable one prints nothing.
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
SID="$(printf '%s' "$HL_P" | jq -r '.session_id // empty | strings' 2>/dev/null)" || exit 0
case "$SID" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
CAP=2   # two rounds, then a person (the accepted cap on CI retries)

# What this call attempts, one line each: `push [remote]`, `wait <owner/repo#n | pull URL>`, `suite` (any suite may run) or
# `named <suite>` (a run that names only these suites). A wait counts only through a tool that records its verdict on the
# bus (ci-wait); `gh pr checks` and gate-pr-wait record none, so a green they saw could never reset the count.
ACTS="$(hl_segs | awk -F'\t' '
  function base(w) { sub(/.*\//, "", w); return w }
  { w = $1; n = split($2, a, " ")
    if ((w == "sh" || w == "bash" || w == "dash" || w == "zsh") && n >= 1) { w = base(a[1]); for (i = 1; i < n; i++) a[i] = a[i + 1]; n-- }
    if (w == "git") { for (i = 1; i <= n; i++) { if (a[i] == "-C" || a[i] == "-c") { i++; continue } if (a[i] ~ /^-/) continue
        if (a[i] == "push") { rm = ""; for (j = i + 1; j <= n; j++) if (a[j] !~ /^-/) { rm = a[j]; break }; print "push " rm }; break } }
    else if (w == "gate-push" || w == "gate-push.sh") { rm = ""; for (j = 1; j <= n; j++) if (a[j] !~ /^-/) { rm = a[j]; break }; print "push " rm }
    else if (w == "ci-wait" || w == "ci-wait.sh") { if (n >= 1) print "wait " a[1] }
    else if ((w == "harbor" && a[1] == "event" && a[2] == "ci") ) { if (n >= 3) print "wait " a[3] }
    else if ((w == "event-bus.sh" || w == "event-bus") && a[1] == "ci") { if (n >= 2) print "wait " a[2] }
    else if (w ~ /^test-suite-(fast|run)(\.sh)?$/) {
      pl = 0; for (i = 1; i <= n; i++) if (a[i] == "--plan") pl = 1
      if (pl) next   # a --plan runs nothing: no attempt
      if (w ~ /fast/) { print "suite"; next }
      ns = 0; no = 0
      for (i = 1; i <= n; i++) { sub(/^\.\//, "", a[i]); if (a[i] ~ /^-/) { if (a[i] ~ /^(-j|--jobs|--list|--include|--shard|--results|--lint)$/) i++; continue }
        if (a[i] ~ /\.test\.sh$/) S[++ns] = a[i]; else no++ }
      if (ns > 0 && no == 0) { for (i = 1; i <= ns; i++) print "named " S[i] } else print "suite" } }')"
[ -n "$ACTS" ] || exit 0

# The ledger: this session's verdict rows, today and yesterday (UTC), oldest first.
DIR="${HARBOR_EVENT_DIR:-$HOME/.local/state/harbor/events}"
NOW="${HARBOR_TEST_NOW:-$(date -u +%s)}"
case "$NOW" in ''|*[!0-9]*) exit 0 ;; esac
day() { date -u -r "$1" +%Y-%m-%d 2>/dev/null || date -u -d "@$1" +%Y-%m-%d 2>/dev/null; }   # BSD, then GNU
set --
for _d in "$(day $((NOW - 86400)))" "$(day "$NOW")"; do
  if [ -n "$_d" ] && [ -f "$DIR/$_d.jsonl" ]; then set -- "$@" "$DIR/$_d.jsonl"; fi
done
[ $# -gt 0 ] || exit 0
# <kind> <subject> <exit> <hh:mm> <evidence k=v ...>
ROWS="$(grep -h -F -e "$SID" "$@" 2>/dev/null \
  | jq -r --arg s "$SID" 'select((.kind == "ci.verdict" or .kind == "suite.verdict") and (.data.session_id? // "") == $s)
      | [.kind, .subject, ((.data.exit // 1) | tostring), ((.ts // "") | .[11:16]), (.data.evidence // "")] | @tsv' 2>/dev/null)" || exit 0
[ -n "$ROWS" ] || exit 0

# CI: per PR, the reds since its last green, counted by distinct head (an empty sha is a head of its own).
# Prints <subject> <branch> <n> <tries>, for each PR at or over the cap.
CI="$(printf '%s\n' "$ROWS" | awk -F'\t' -v cap="$CAP" '
  $1 == "ci.verdict" { s = $2; br = ""; sha = ""; m = split($5, e, " ")
    for (i = 1; i <= m; i++) { if (e[i] ~ /^branch=/) br = substr(e[i], 8); if (e[i] ~ /^sha=/) sha = substr(e[i], 5) }
    if (!(s in seen)) { seen[s] = 1; order[++ns] = s }
    B[s] = br
    if ($3 == "0") { n[s] = 0; tries[s] = ""; ep[s]++; next }
    # A head that could not be read (sha empty) is never a second try: only distinct known heads count past one.
    if (sha == "") next
    k = s SUBSEP ep[s] SUBSEP sha
    if (!(k in H)) { H[k] = 1; n[s]++; tries[s] = tries[s] (tries[s] == "" ? "" : ", ") $4 " UTC on " substr(sha, 1, 8) } }
  END { for (i = 1; i <= ns; i++) { s = order[i]; if (n[s] >= cap) printf "%s\t%s\t%d\t%s\n", s, B[s], n[s], tries[s] } }')"

# Suites: per suite and checkout, the last two verdicts both red with the same signature. Prints <suite> <tries>.
SU=""
case "$ACTS" in *suite*|*named*)
  _top="$(git -C "${HL_CWD:-.}" rev-parse --show-toplevel 2>/dev/null)" || _top=""
  [ -n "$_top" ] && TREE="$(cd "$_top" 2>/dev/null && pwd -P | cksum | cut -d' ' -f1)" || TREE=""
  [ -z "$TREE" ] || SU="$(printf '%s\n' "$ROWS" | awk -F'\t' -v tree="$TREE" '
    $1 == "suite.verdict" { t = ""; g = ""; m = split($5, e, " ")
      for (i = 1; i <= m; i++) { if (e[i] ~ /^tree=/) t = substr(e[i], 6); if (e[i] ~ /^sig=/) g = substr(e[i], 5) }
      if (t != tree) next
      s = $2; if (!(s in seen)) { seen[s] = 1; order[++ns] = s }
      p1[s] = l1[s]; pt[s] = lt[s]; l1[s] = ($3 == "0") ? "" : g; lt[s] = $4 }
    END { for (i = 1; i <= ns; i++) { s = order[i]; if (l1[s] != "" && l1[s] == p1[s]) printf "%s\t%s UTC, %s UTC\n", s, pt[s], lt[s] } }')"
  # A run that names its suites is the next attempt only for those.
  case "$ACTS" in *suite*) ;; *)
    [ -z "$SU" ] || SU="$(printf '%s\n' "$SU" | HL_ACTS="$ACTS" awk -F'\t' 'BEGIN { m = split(ENVIRON["HL_ACTS"], A, "\n"); for (i = 1; i <= m; i++) if (A[i] ~ /^named /) N[substr(A[i], 7)] = 1 } ($1 in N)')" ;;
  esac ;;
esac

# Which of them this call is the next attempt for.
HIT=""
_br=""; _slug=""
case "$ACTS" in *push*)
  _br="$(git -C "${HL_CWD:-.}" rev-parse --abbrev-ref HEAD 2>/dev/null)" || _br=""
  # The repo the push goes to: the remote it names, else origin, as owner/repo of a github.com URL (https, git@ or ssh).
  _rm="$(printf '%s\n' "$ACTS" | sed -n 's/^push //p' | head -n 1)"
  _u="$(git -C "${HL_CWD:-.}" remote get-url "${_rm:-origin}" 2>/dev/null || git -C "${HL_CWD:-.}" remote get-url origin 2>/dev/null)" || _u=""
  _slug="$(printf '%s' "$_u" | sed -n -E 's#^(https://|ssh://git@|git@)github\.com[:/]([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)$#\2#p' | sed 's/\.git$//')" ;;
esac
if [ -n "$CI" ]; then
  # The attempt list goes through ENVIRON, never -v: macOS awk aborts on a newline in a -v value ("newline in string").
  HIT="$(printf '%s\n' "$CI" | HL_ACTS="$ACTS" awk -F'\t' -v br="$_br" -v slug="$_slug" '
    BEGIN { na = split(ENVIRON["HL_ACTS"], A, "\n") }
    { rp = $1; sub(/#.*/, "", rp)
      for (i = 1; i <= na; i++) { a = A[i]
        if (a ~ /^push/ && br != "" && br != "HEAD" && slug != "" && $2 == br && rp == slug) { print; next }
        if (a ~ /^wait /) { t = substr(a, 6); sub(/^https:\/\/github\.com\//, "", t); sub(/\/pull\//, "#", t); if (match(t, /^[^#]*#[0-9]+/)) t = substr(t, 1, RLENGTH)
          if (t == $1) { print; next } } } }')"
fi
MSG=""
if [ -n "$HIT" ]; then
  MSG="$(printf '%s\n' "$HIT" | awk -F'\t' '{ printf "%s%s red %d times since its last green (%s)", (NR > 1 ? "; " : ""), $1, $3, $4 }')"
  MSG="Stop retrying: CI on $MSG. Two rounds is the cap. Do not push or wait again: report what failed on each try (the failing checks and their first error) and what you changed between them, then ask the operator how to proceed."
fi
if [ -n "$SU" ]; then
  _s="$(printf '%s\n' "$SU" | awk -F'\t' '{ printf "%s%s (%s)", (NR > 1 ? "; " : ""), $1, $2 }')"
  MSG="${MSG:+$MSG }Stop retrying: the same assertions failed twice in a row in $_s. Two runs is the cap. Do not run it again unchanged: report the failing assertion, the two tries and what you changed between them, then ask the operator how to proceed."
fi
[ -n "$MSG" ] || exit 0
hl_route retry-cap "$MSG"
