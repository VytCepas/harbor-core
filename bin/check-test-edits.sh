#!/usr/bin/env sh
# check-test-edits.sh (harbor#1809) — check gate.test-edits: what a branch did to its tests, read off the diff, no model in the loop.
#
#   sh bin/check-test-edits.sh [<base>]   the change from the merge-base of <base> and HEAD (default: origin's default
#                                         branch, else origin/main) to HEAD, in the repo the cwd is in
#
# WHY. An agent told to make a red suite green can delete the test, skip it or drop its assertions, and the green that
# follows is the reward hack the review lens deg.1 looks for by reading. That lens is a model call and can miss it; these
# three shapes are decidable from the diff alone, so they are decided here and handed to the review as findings:
#   deleted  a test file the branch removes (a rename is not a delete)
#   skipped  an added line in a test file that skips or focuses a test (pytest/unittest skip and xfail, it/describe/test
#            .skip and .only, xit, t.Skip, #[ignore], @Disabled, @Ignore)
#   thinned  a test file whose diff removes more assertion lines than it adds
# A test file is one under a tests/, test/, spec/ or __tests__/ directory, or named *.test.*, *.spec.*, test_*.py,
# *_test.py or *_test.go. A renamed file is diffed with its old path, so only what changed in the move counts; a marker
# inside a quoted string (a fixture, a message) is data, not a skip.
#
# WARN, NEVER A BLOCK (controls.tsv check.gate-test-edits, born warn): a deleted or skipped test is often right, so the
# line asks for the reason in the PR, it does not refuse. gate-push prints it after the review check.
# Exit 0 clean, 1 findings printed, 2 usage, 3 cannot judge (not a git repo, no base to diff against, a git diff failed).
# Off: HARBOR_TEST_EDITS=off.
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
LOG_FD=2; export LOG_FD
. "$HERE/library-log.sh"
log_init check-test-edits
ID='[check:gate.test-edits]'

case "${1:-}" in -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;; -*) printf 'usage: sh bin/check-test-edits.sh [<base>]\n' >&2; exit 2 ;; esac
[ "${HARBOR_TEST_EDITS:-}" = off ] && exit 0
git rev-parse --show-toplevel >/dev/null 2>&1 || { log_skip "$ID not a git work tree: nothing judged"; exit 3; }

_base="${1:-}"
if [ -z "$_base" ]; then
  _base="$(git symbolic-ref -q --short refs/remotes/origin/HEAD 2>/dev/null || :)"
  [ -n "$_base" ] || _base=origin/main
fi
_mb="$(git merge-base "$_base" HEAD 2>/dev/null)" || { log_skip "$ID no merge-base with $_base: nothing judged"; exit 3; }

is_test() { # <path>
  case "/$1" in
    */tests/*|*/test/*|*/spec/*|*/__tests__/*) return 0 ;;
  esac
  case "${1##*/}" in
    *.test.*|*.spec.*|test_*.py|*_test.py|*_test.go) return 0 ;;
  esac
  return 1
}

_w="$(mktemp -d "${TMPDIR:-/tmp}/test-edits.XXXXXX")" || exit 3
trap 'rm -rf "$_w"' EXIT INT TERM
_out="$_w/out"; : > "$_out"
G() { git -c core.quotePath=false "$@"; }  # names as written (a quoted name is no pathspec); -z below keeps spaces whole
cant() { log_skip "$ID $1: nothing judged"; exit 3; }

# One NUL-separated status list: "<st> <path>", or "<R|C><score> <old> <new>". A newline inside a name is not supported.
G diff --no-color --name-status -z -M "$_mb" HEAD > "$_w/st" 2> "$_w/err" || cant "git diff failed ($(head -1 "$_w/err"))"
tr '\000' '\n' < "$_w/st" > "$_w/st.n"

# The marker scan: a line of a patch on stdin; p is the reported path. A marker counts only outside a string, judged by
# a scan of the line up to the marker that honours both quote kinds and backslash escapes.
SCAN='function instr(s, n,   i, c, q, e) { q = ""; e = 0
    for (i = 1; i <= n; i++) { c = substr(s, i, 1)
      if (e) { e = 0; continue }
      if (c == "\\" && q != "") { e = 1; continue }
      if (q == "") { if (c == "\"" || c == "\047") q = c } else if (c == q) q = "" }
    return q != "" }
  BEGIN { M = "@pytest\\.mark\\.(skip|xfail)|pytest\\.skip\\(|@unittest\\.skip|(^|[^A-Za-z0-9_])(it|describe|test)\\.(skip|only)\\(|(^|[^A-Za-z0-9_])x(it|describe|test)\\(|t\\.Skip(Now|f)?\\(|#\\[ignore\\]|@Disabled|@Ignore([^A-Za-z]|$)"
          A = "assert|expect\\(|(^|[^A-Za-z0-9_])t_(eq|has|hasnt|exit)[ (]|\\.should" }
  /^@@/ { h = 1; next }
  !h { next }  # the file header: a removed line that reads "-- x" is content, not a header
  /^\+/ { l = substr($0, 2)
    if (match(l, M)) { n = RSTART - 1; if (substr(l, RSTART, 1) ~ /["\047]/) n = RSTART  # the boundary char may be the quote
      if (!instr(l, n)) { d = l; sub(/^[ \t]+/, "", d); if (length(d) > 80) d = substr(d, 1, 77) "..."
        printf "%s\tskipped\tadds: %s\n", p, d } }
    if (l ~ A) add++
    next }
  /^-/ { if (substr($0, 2) ~ A) rem++ }
  END { if (rem > add) printf "%s\tthinned\tremoves %d assertion line(s), adds %d\n", p, rem, add + 0 }'

patch_of() { # <report path> <path>... : one file's patch, a rename's old and new path together so -M pairs them
  _rp="$1"; shift
  G diff --no-color -U0 -M "$_mb" HEAD -- "$@" > "$_w/patch" 2> "$_w/err" || cant "git diff of $_rp failed ($(head -1 "$_w/err"))"
  awk -v p="$_rp" "$SCAN" < "$_w/patch" >> "$_out"
}

while IFS= read -r _st; do
  case "$_st" in
    R*|C*) IFS= read -r _old; IFS= read -r _p
           { is_test "$_p" || is_test "$_old"; } || continue
           case "$_st" in C*) patch_of "$_p" "$_p" ;; *) patch_of "$_p" "$_old" "$_p" ;; esac ;;
    D)     IFS= read -r _p; is_test "$_p" && printf '%s\tdeleted\tthe branch removes this test file\n' "$_p" >> "$_out" ;;
    A|M|T) IFS= read -r _p; is_test "$_p" && patch_of "$_p" "$_p" ;;
    '')    ;;
    *)     IFS= read -r _p ;;
  esac
done < "$_w/st.n"

if [ ! -s "$_out" ]; then
  log_ok "$ID no test deleted, skipped or thinned since $(printf '%s' "$_mb" | cut -c1-12)"
  log_end; exit 0
fi
while IFS='	' read -r _p _k _m; do
  log_warn "$ID $_k $_p: $_m"
done < "$_out"
log_fix "say why in the PR body, or restore the test; a green earned by a removed test is not evidence (CONSTITUTION №2.10)"
log_end; exit 1
