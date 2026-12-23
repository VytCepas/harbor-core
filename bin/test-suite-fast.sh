#!/usr/bin/env sh
# test-suite-fast.sh (harbor#1870) — the fast check loop: the fewest suites that cover the files this branch changed, run through
# test-suite-run.sh (its queue, timeouts and CPU slot), and how long that took.
#
#   sh bin/test-suite-fast.sh [<path>...]          run the covering suites of the changeset (or of the paths given)
#   sh bin/test-suite-fast.sh --plan [<path>...]   print each file, the suite that covers it and why; run nothing
#   --cap N   a file whose suites number more than N is left to CI (HARBOR_TEST_SUITE_FAST_CAP; default 20)
#
# WHY. `--select` answers "what must CI run" and over-selects by design: one bin/ file selects ~100 suites
# (`HARBOR_TEST_CHANGED=bin/x.sh sh bin/test-suite-select.sh --list`), so a session waits minutes per edit, or skips its
# tests. This answers "which suites are ABOUT these files", for the edit-test loop. It is not a gate and never replaces
# --select before a push: what it leaves out is printed, with the command that runs the rest.
#
# COVER, per changed file, the first rule that finds a suite (contracts/suite-paths.txt, tests/suite-durations.tsv):
#   1. the file is a suite (contracts/suites.txt)
#   2. its subject suites: those whose declaration names the file FIRST (the house shape: `<suite> <subject> <deps>...`)
#   3. a file under tests/: the suites of its own directory that declare it
#   4. the cheapest suite (recorded seconds) whose declaration names the file by its exact path
#   5. the suite whose matching glob is the most specific (longest text before its first `*`; a top-level `dir/*`
#      never counts), the cheapest on a tie
#   6. the selector's own suites for that one file (`HARBOR_TEST_CHANGED=<file> test-suite-select.sh --list`)
#   contracts/suite-paths.txt and contracts/suites.txt only register suites: they map to the suites whose lines changed
#   since the merge base (HARBOR_CI_BASE, default origin/main), never to the selector's run-everything answer.
#   A file whose suites number more than the cap is LEFT TO CI and named in one line; the rest still run. The changeset
#   is the selector's (`--changed`).
# Exit: test-suite-run.sh's; 0 with nothing to run; 2 usage; 3 nothing would run and a changed file was left to CI.
set -eu
case "$0" in */*) DIR="${0%/*}" ;; *) DIR=. ;; esac
DIR="$(CDPATH= cd -- "$DIR" && pwd)"
. "$DIR/library-log.sh"
log_init suite-fast
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$DIR/.." && pwd)}"
PLAN=0; CAP="${HARBOR_TEST_SUITE_FAST_CAP:-20}"
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    --plan) PLAN=1; shift ;;
    --cap) [ $# -ge 2 ] || { sed -n '4,6p' "$0" >&2; exit 2; }; CAP="$2"; shift 2 ;;
    --) shift; break ;;
    -*) sed -n '4,6p' "$0" >&2; exit 2 ;;
    *) break ;;
  esac
done
case "$CAP" in ''|*[!0123456789]*) printf 'suite-fast: --cap wants a whole number, got %s\n' "$CAP" >&2; exit 2 ;; esac
T0="$(date +%s)"
W="$(mktemp -d "${TMPDIR:-/tmp}/suite-fast.XXXXXX")"
trap 'rm -rf "$W"' EXIT

if [ $# -gt 0 ]; then printf '%s\n' "$@" > "$W/changed"
else HARBOR_SCOPE_ROOT="$ROOT" sh "$DIR/test-suite-select.sh" --changed > "$W/changed" 2>/dev/null || :; fi
sed 's#^\./##' "$W/changed" | grep -v '^[[:space:]]*$' | awk '!s[$0]++' > "$W/all" || :
# The two registries map to the suites whose own lines changed; everything else goes through the rules below.
: > "$W/reg"; : > "$W/files"
_mb="$(git -C "$ROOT" merge-base "${HARBOR_CI_BASE:-origin/main}" HEAD 2>/dev/null)" || _mb=""
while IFS= read -r _f; do
  case "$_f" in
    contracts/suite-paths.txt|contracts/suites.txt)
      if [ -n "$_mb" ]; then
        git -C "$ROOT" diff -U0 --no-color --no-ext-diff "$_mb" -- "$_f" 2>/dev/null \
          | awk -v mf="$ROOT/contracts/suites.txt" -v f="$_f" '
              BEGIN { while ((getline l < mf) > 0) { sub(/[ \t].*/, "", l); if (l != "" && l !~ /^#/) M[l] = 1 } }
              /^@@/ { h = 1; next } !h { next }
              /^[-+]/ { l = substr($0, 2); if (l ~ /^[ \t]*(#|$)/) next; split(l, a, /[ \t]+/)
                        if ((a[1] in M) && !(a[1] in seen)) { seen[a[1]] = 1; print f "\t" a[1] "\tits changed lines" } }' >> "$W/reg" || :
      fi
      grep -q "^$_f	" "$W/reg" || printf '%s\t-\tleft to CI: %s selects every suite (no base to diff its lines against, or none names a suite)\n' "$_f" "$_f" >> "$W/reg" ;;
    *) printf '%s\n' "$_f" >> "$W/files" ;;
  esac
done < "$W/all"
if [ ! -s "$W/all" ]; then log_head plan; log_note "no changed files: nothing to run"; log_end; exit 0; fi

# <TAB>-separated plan rows: <file> <suite or -> <rule>
awk -v mf="$ROOT/contracts/suites.txt" -v df="$ROOT/tests/suite-durations.tsv" -v sf="$ROOT/contracts/suite-paths.txt" '
  function g2re(g,   r, i, c) { r = "^"; for (i = 1; i <= length(g); i++) { c = substr(g, i, 1)
      if (c == "*") r = r ".*"; else if (c == "?") r = r "."; else if (c ~ /[.+(){}^$|\\]/) r = r "\\" c; else r = r c }
    return r "$" }
  function secs(s) { return (s in D) ? D[s] : 999999 }
  function dirof(p) { sub(/\/[^\/]*$/, "", p); return p }
  BEGIN {
    while ((getline l < mf) > 0) { sub(/[ \t].*/, "", l); if (l != "" && l !~ /^#/) M[l] = 1 }
    while ((getline l < df) > 0) { if (l ~ /^#/) continue; split(l, a, "\t"); D[a[2]] = a[1] + 0 }
    while ((getline l < sf) > 0) { if (l ~ /^[ \t]*(#|$)/) continue; n = split(l, a, /[ \t]+/)
      if (a[1] == "@no-suite" || a[2] == "always") continue
      ns++; S[ns] = a[1]; first[ns] = a[2]; ng[ns] = 0
      for (i = 2; i <= n; i++) if (a[i] != "") { k = ++ng[ns]; G[ns, k] = a[i]; R[ns, k] = g2re(a[i]) } } }
  { f = $0; got = ""
    if (f in M) { print f "\t" f "\tis a suite"; next }
    for (k = 1; k <= ns; k++) if (first[k] == f) { print f "\t" S[k] "\tsubject"; got = 1 }
    if (got) next
    if (f ~ /^tests\//) for (k = 1; k <= ns; k++) if (dirof(S[k]) == dirof(f))
      for (j = 1; j <= ng[k]; j++) if (f ~ R[k, j]) { print f "\t" S[k] "\tits directory'"'"'s suite"; got = 1; break }
    if (got) next
    b = ""; for (k = 1; k <= ns; k++) for (j = 1; j <= ng[k]; j++) if (G[k, j] == f) { if (b == "" || secs(S[k]) < secs(b)) b = S[k]; break }
    if (b != "") { print f "\t" b "\tcheapest suite naming it"; next }
    bl = -1
    for (k = 1; k <= ns; k++) for (j = 1; j <= ng[k]; j++) {
      g = G[k, j]; if (g == f || g ~ /^[^\/*]*\/\*$/ || g == "*") continue
      if (f ~ R[k, j]) { l = index(g, "*"); l = (l ? l - 1 : length(g))
        if (l > bl || (l == bl && secs(S[k]) < secs(b))) { b = S[k]; bl = l }; break } }
    if (b != "") { print f "\t" b "\tmost specific glob"; next }
    print f "\t-\tUNCOVERED" }' "$W/files" > "$W/plan"
cat "$W/reg" >> "$W/plan"

# Rule 6: what the selector itself runs for each file the rules above left out.
_all="$(grep -vE '^[[:space:]]*(#|$)' "$ROOT/contracts/suites.txt" | grep -c . || :)"
awk -F'\t' '$2 == "-" { print $1 }' "$W/plan" > "$W/left"
if [ -s "$W/left" ]; then
  awk -F'\t' '$2 != "-"' "$W/plan" > "$W/plan2"
  while IFS= read -r _f; do
    HARBOR_SCOPE_ROOT="$ROOT" HARBOR_TEST_CHANGED="$_f" sh "$DIR/test-suite-select.sh" --list 2>/dev/null | awk '$1 == "RUN" { print $2 }' > "$W/sel" || :
    _n="$(grep -c . "$W/sel" || :)"
    # Every suite (an unclassified path, or the selector's own input) is never a fast answer, whatever the cap.
    if [ "$_n" = 0 ] || [ "$_n" -ge "$_all" ]; then printf '%s\t-\tleft to CI: %s selects %s suites\n' "$_f" "$_f" "$_n" >> "$W/plan2"
    else awk -v f="$_f" '{ print f "\t" $0 "\tthe selector'"'"'s suites" }' "$W/sel" >> "$W/plan2"; fi
  done < "$W/left"
  mv "$W/plan2" "$W/plan"
fi
# The cap: a file whose suites number more than CAP is left to CI, in one row that says how many.
awk -F'\t' -v cap="$CAP" '{ r[NR] = $0; f[NR] = $1; if ($2 != "-") n[$1]++ }
  END { for (i = 1; i <= NR; i++) { x = f[i]
          if (n[x] > cap) { if (!(x in done)) { done[x] = 1; printf "%s\t-\tleft to CI: %s selects %d suites\n", x, x, n[x] } }
          else print r[i] } }' "$W/plan" > "$W/plan2"; mv "$W/plan2" "$W/plan"
cut -f2 "$W/plan" | grep -v '^-$' | awk '!s[$0]++' > "$W/suites" || :
NS="$(grep -c . "$W/suites" || :)"; NF="$(grep -c . "$W/all" || :)"; NU="$(awk -F'\t' '$2 == "-"' "$W/plan" | grep -c . || :)"
REC="$(awk -F'\t' -v sf="$W/suites" 'FILENAME == sf { q[$1] = 1; next } /^#/ { next } ($2 in q) { t += $1 } END { print t + 0 }' "$W/suites" "$ROOT/tests/suite-durations.tsv")"
if [ "$PLAN" = 1 ]; then
  awk -F'\t' '{ printf "%-60s %s (%s)\n", $1, $2, $3 }' "$W/plan"
  printf 'suite-fast: %s file(s) -> %s suite(s), %ss recorded; %s left to CI (cap %s)\n' "$NF" "$NS" "$REC" "$NU" "$CAP"
  exit 0
fi
log_head plan
awk -F'\t' '$2 == "-" { print $3 }' "$W/plan" | while IFS= read -r _why; do log_note "$_why"; done
if [ "$NS" = 0 ]; then
  if [ "$NU" != 0 ]; then
    log_fail "nothing would run here: every changed file was left to CI"; log_fix "sh bin/test-suite-run.sh --select"
    log_end || :; exit 3
  fi
  log_note "$NF file(s), no covering suite: nothing to run"; log_end || :; exit 0
fi
log_note "$NF file(s) -> $NS suite(s), ${REC}s recorded"
RC=0
# shellcheck disable=SC2046 # one suite path per word: suite paths carry no spaces (contracts/suites.txt)
HARBOR_SCOPE_ROOT="$ROOT" sh "$DIR/test-suite-run.sh" $(cat "$W/suites") || RC=$?
log_head done
log_note "$NS suite(s) in $(( $(date +%s) - T0 ))s wall, the runner exited $RC; before a push, \`sh bin/test-suite-run.sh --select\` runs what CI will"
log_end || :
exit "$RC"
