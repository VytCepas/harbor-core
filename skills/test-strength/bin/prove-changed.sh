#!/usr/bin/env sh
# prove-changed.sh — can the tests fail on the code this change touches? Mutate the changed functions of each changed
# shell or Python file under bin/ and run only that file's suites; report KILLED, SURVIVED and COULD-NOT-LOOK per mutant.
#
#   sh skills/test-strength/bin/prove-changed.sh [--base <ref>] [--budget <seconds>] [--sites <n>] [bin/<file>...]
#
#   --base <ref>     the change is measured from the merge base with <ref> (default origin/main), working tree included
#   --budget <s>     wall-clock limit per file (default 600); mutants the limit leaves unrun are COULD-NOT-LOOK by name
#   --sites <n>      mutants per mutator class (default 6, the engine's ceiling 64)
#   bin/<file>...    judge these files instead of the changeset (each must be a changed-or-not .sh or .py under bin/)
#
# THE ENGINE IS prove.sh, NOT A SECOND ONE. This file only derives what a declaration may never store: which files
# changed, which lines are their changed functions (PROVE_LINES), and which suites judge them. It writes a throwaway
# .target per file into its workspace and runs `prove.sh --file <t> --bounded --per-mutant`, so the canary, the
# mandatory control, the read-only tripwire and the verdict vocabulary are the engine's own.
# CHANGED FUNCTIONS. A changed line (git diff -U0 from the merge base; an untracked file is changed whole) widens to the
# innermost function holding it: `name() {` to its `}` at the same indent for shell, `def` to the next line indented as
# far or less for Python. A changed line outside any function is a site by itself.
# THE SUITES. test-suite-select.sh decides which suites the file selects; of those, only the ones whose text names the
# file run (the rest select it by a glob and would multiply the cost without judging it): a suite whose suite-paths row
# names the exact path first, then the fastest, within 90 recorded seconds a run and 4 suites.
# A file no selected suite names is COULD-NOT-LOOK: there is nothing to measure it with.
# THE TREE. Suites find their root from their own path, so each target copies the checkout (tracked and untracked,
# not ignored) into the engine's workspace and the mutant is placed there. The checkout itself is never written.
# THE CONTROL. The file with one no-op line appended (`:` for shell, `pass` for Python) must stay green: a suite that
# refuses every byte change would otherwise score every mutant killed.
#
# Check test.changed-mutants, on demand, born warn: its mode is the controls.tsv cell (HARBOR_TEST_CHANGED_MUTANTS overrides
# it for one run). warn prints a WARN per file with a survivor or a mutant it could not look at and exits 0; block exits 1
# then; shadow or off runs nothing. Exit 2 usage. The root is HARBOR_SCOPE_ROOT, else this checkout.
set -u
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$HERE/../../.." && pwd)}"
HROOT="$(CDPATH= cd -- "$HERE/../../.." && pwd)"   # the selector and the duration register are this checkout's
MODE="${HARBOR_TEST_CHANGED_MUTANTS:-$(awk -F'\t' '$1 == "test.changed-mutants" { print $2; exit }' "$HROOT/standards/naming/controls.tsv" 2>/dev/null)}"
case "$MODE" in block|warn) ;; off|shadow) MODE=off ;; *) MODE=warn ;; esac
BASE="origin/main"; BUDGET=600; SITES=6; FILES=""
usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --base)   [ $# -ge 2 ] || usage; BASE="$2"; shift 2 ;;
    --budget) [ $# -ge 2 ] || usage; BUDGET="$2"; shift 2 ;;
    --sites)  [ $# -ge 2 ] || usage; SITES="$2"; shift 2 ;;
    -h|--help) usage ;;
    -*) usage ;;
    *) FILES="$FILES $1"; shift ;;
  esac
done
case "$BUDGET$SITES" in *[!0-9]*|'') usage ;; esac
if [ "$MODE" = off ]; then printf 'prove-changed: off (test.changed-mutants is shadow, or HARBOR_TEST_CHANGED_MUTANTS=off): nothing ran\n'; exit 0; fi
cd "$ROOT" || exit 2
MB="$(git merge-base HEAD "$BASE" 2>/dev/null)" || { printf 'prove-changed: no merge base with %s: pass --base <ref>\n' "$BASE" >&2; exit 2; }
if [ -z "$FILES" ]; then
  FILES="$( { git diff --name-only "$MB" -- bin; git ls-files -o --exclude-standard -- bin; } 2>/dev/null \
    | awk '/^bin\/[^\/]+\.(sh|py)$/' | sort -u | tr '\n' ' ')"
fi
[ -n "$(printf '%s' "$FILES" | tr -d ' ')" ] || { printf 'prove-changed: no changed shell or Python file under bin/ since %s\n' "$BASE"; exit 0; }
W="$(mktemp -d "${TMPDIR:-/tmp}/prove-changed.XXXXXX")" || exit 2
# An interrupt ends the run here, not after it: the engine in flight is stopped (its TERM trap kills its checker tree), the
# workspace goes, and the exit says so (130 INT, 143 TERM), so a run cut short never reads as measured.
PID=""
_stop() { [ -z "$PID" ] || { kill -TERM "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; }; rm -rf "$W"
  printf 'prove-changed: interrupted: nothing after this point was measured\n' >&2; exit "$1"; }
trap 'rm -rf "$W"' EXIT
trap '_stop 130' INT
trap '_stop 143' TERM HUP
# one copy of the checkout, staged into each target's workspace by the engine
mkdir -p "$W/tree"
git ls-files -co --exclude-standard -z | tar --null -cf - -T - 2>/dev/null | (cd "$W/tree" && tar -xf - 2>/dev/null)

# ranges <file> <kind> → the changed functions as a-b,c-d (PROVE_LINES)
ranges() {
  if git ls-files --error-unmatch -- "$1" >/dev/null 2>&1 && git cat-file -e "$MB:$1" 2>/dev/null; then
    git diff -U0 "$MB" -- "$1" | awk '/^@@/ { split($3, a, ","); s = substr(a[1], 2) + 0; n = (a[2] == "" ? 1 : a[2] + 0)
      if (n == 0) print s; else for (i = s; i < s + n; i++) print i }'
  else awk 'END { for (i = 1; i <= NR; i++) print i }' "$1"; fi > "$W/changed"
  awk -v kind="$2" '
    function ind(s) { match(s, /^[ \t]*/); return RLENGTH }
    NR == FNR { ch[$1 + 0] = 1; next }
    { L[FNR] = $0; n = FNR }
    END {
      for (i = 1; i <= n; i++) {
        s = L[i]; e = 0
        if (kind == "sh" && s ~ /^[ \t]*[A-Za-z_][A-Za-z0-9_.-]*[ \t]*\(\)/) {
          if (s ~ /\{.*\}[ \t;]*(#.*)?$/) e = i
          else { k = ind(s); for (j = i + 1; j <= n; j++) if (L[j] ~ /^[ \t]*\}/ && ind(L[j]) == k) { e = j; break } }
        } else if (kind == "py" && s ~ /^[ \t]*(async[ \t]+)?def[ \t]/) {
          k = ind(s); e = i
          for (j = i + 1; j <= n; j++) { if (L[j] ~ /^[ \t]*(#.*)?$/) continue; if (ind(L[j]) <= k) break; e = j }
        }
        if (e) { fs[++m] = i; fe[m] = e }
      }
      for (l in ch) { b = 0
        for (f = 1; f <= m; f++) if (l >= fs[f] && l <= fe[f] && (!b || fe[f] - fs[f] < fe[b] - fs[b])) b = f
        if (b) for (i = fs[b]; i <= fe[b]; i++) on[i] = 1; else if (l >= 1 && l <= n) on[l] = 1 }
      for (i = 1; i <= n + 1; i++) {
        if ((i in on) && !st) st = i
        if (!(i in on) && st) { printf "%s%d-%d", (c++ ? "," : ""), st, i - 1; st = 0 } } }' "$W/changed" "$1"
}
# suites <file> → the selected suites whose text names the file: those whose suite-paths row names the exact path first,
# then the fastest by tests/suite-durations.tsv, while their recorded seconds stay within 90 (one at least, 4 at most)
suites() {
  HARBOR_SCOPE_ROOT="$ROOT" HARBOR_TEST_CHANGED="$1" sh "$HROOT/bin/test-suite-select.sh" --list 2>/dev/null \
    | awk '$1 == "RUN" { print $2 }' | while IFS= read -r _s; do
      [ -f "$_s" ] && /usr/bin/grep -qF -- "${1##*/}" "$_s" 2>/dev/null || continue
      _x=1; awk -v s="$_s" -v p="$1" '$1 == s { for (i = 2; i <= NF; i++) if ($i == p) f = 1 } END { exit !f }' contracts/suite-paths.txt 2>/dev/null && _x=0
      _d="$(awk -v s="$_s" '$2 == s { print $1; exit }' "$HROOT/tests/suite-durations.tsv" 2>/dev/null)"
      printf '%s %s %s\n' "$_x" "${_d:-30}" "$_s"; done | sort -k1,1n -k2,2n \
    | awk '{ if (n >= 4 || (n > 0 && t + $2 > 90)) exit; n++; t += $2; print $3 }'
}

SUMMARY=""
for F in $FILES; do
  case "$F" in bin/*.sh) KIND=sh; SK=posix-shell; NOOP=':' ;; bin/*.py) KIND=py; SK=python; NOOP='pass' ;;
    *) printf 'prove-changed: %s is not a .sh or .py under bin/: skipped\n' "$F"; continue ;; esac
  [ -f "$F" ] || { printf 'prove-changed: %s is gone from the tree: skipped\n' "$F"; continue; }
  NAME="$(printf '%s' "${F#bin/}" | tr '.' '-')"
  LINES="$(ranges "$F" "$KIND")"
  [ -n "$LINES" ] || { SUMMARY="${SUMMARY}SKIP	$F: no changed line
"; continue; }
  SUITES="$(suites "$F" | tr '\n' ' ')"
  printf '\n=== prove-changed: %s  lines %s  suites %s\n' "$F" "$LINES" "${SUITES:-none}"
  if [ -z "$SUITES" ]; then
    SUMMARY="${SUMMARY}LOOK	$F: COULD-NOT-LOOK, no suite this file selects names it, so nothing can kill a mutant of it
"; continue
  fi
  # the run limit: three times the suites' recorded seconds, at least 120
  _rto="$(for _s in $SUITES; do awk -v s="$_s" '$2 == s { print $1 }' "$HROOT/tests/suite-durations.tsv" 2>/dev/null; done | awk '{ t += $1 } END { t *= 3; print (t < 120 ? 120 : int(t)) }')"
  cp "$F" "$W/$NAME.control" && printf '%s\n' "$NOOP" >> "$W/$NAME.control"
  {
    printf 'target        %s\nsubject-kind  %s\nlane          deep\ncost          %s\nsites         %s\n' "$NAME" "$SK" "$_rto" "$SITES"
    printf 'seed          %s/%s\nplace         $WORK/tree/%s\nstage         copy-tree %s/tree $WORK/tree\n' "$ROOT" "$F" "$F" "$W"
    printf 'checker-cmd   for s in %s; do sh "$WORK/tree/$s" >/dev/null 2>&1 || exit 1; done; exit 0\ngreen         0\nred           1\n' "$SUITES"
    sh "$HERE/prove.sh" --mutators | awk -v k="$SK" '$1 == k { printf "mutate        M%d  %s\n", ++n, $2 }'
    printf 'control       noop  file %s/%s.control\n  varies: trailing-noop\n  why: the file with one no-op line added must stay green, or the suites refuse any change and every kill is free\n' "$W" "$NAME"
  } > "$W/$NAME.target"
  PROVE_ALLOW_EXTERNAL=1 HARBOR_SCOPE_ROOT="$ROOT" PROVE_LINES="$LINES" PROVE_BUDGET="$BUDGET" PROVE_RUN_TIMEOUT="$_rto" PROVE_WORK="$W" \
    sh "$HERE/prove.sh" --file "$W/$NAME.target" --bounded --per-mutant > "$W/$NAME.out" 2>&1 &
  PID=$!; wait "$PID"; _rc=$?; PID=""   # waited on, not run in front: a signal reaches _stop at once
  cat "$W/$NAME.out"
  _k="$(awk '$1 == "MUTANTS" { print $2 + 0 " killed, " $4 + 0 " survived, " $6 + 0 " could-not-look"; exit }' "$W/$NAME.out")"
  # ok only for a run that finished green and listed its mutants; anything else is a finding, never a quiet pass
  _v="$(awk '$1 == "VERDICT" { print $2; exit }' "$W/$NAME.out")"
  _why="$(awk '$1 == "REASON" { sub(/^ *REASON +/, ""); printf " (%s)", $0; exit }' "$W/$NAME.out")"
  if [ "$_rc" = 0 ] && [ -n "$_k" ]; then SUMMARY="${SUMMARY}OK	$F: $_k
"
  elif [ "$_v" = SURVIVORS ]; then SUMMARY="${SUMMARY}SURV	$F: SURVIVORS, ${_k:-no mutant listed}$_why
"
  else SUMMARY="${SUMMARY}LOOK	$F: ${_v:-COULD-NOT-LOOK (exit $_rc)}, ${_k:-no mutant ran}$_why
"; fi
done
printf '\n=== prove-changed: summary\n'
printf '%s' "$SUMMARY" | while IFS='	' read -r _t _l; do
  case "$_t" in
    OK)   printf '  ok: %s\n' "$_l" ;;
    SKIP) printf '  skip: %s\n' "$_l" ;;
    LOOK) printf '  WARN [check:test.changed-mutants] %s. Nothing measured those mutants: give the file a suite that names it, or a longer --budget. Off: HARBOR_TEST_CHANGED_MUTANTS=off\n' "$_l" ;;
    SURV) printf '  WARN [check:test.changed-mutants] %s. A survivor is a change the suites cannot see: add the assertion that kills it (its diff is in the engine output above), or say why it is equivalent. Off: HARBOR_TEST_CHANGED_MUTANTS=off\n' "$_l" ;;
  esac
done > "$W/summary"
cat "$W/summary"
/usr/bin/grep -q 'WARN \[check:test.changed-mutants\]' "$W/summary" && [ "$MODE" = block ] && exit 1
exit 0
