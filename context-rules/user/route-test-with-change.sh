#!/usr/bin/env sh
# route-test-with-change.sh (harbor#1811) — the first write to a source file, with no test changed yet, says the test is part of the change.
# owners: -
# Off switch: the controls.tsv row's mode to shadow, or delete this pack and reinstall the rules (control row context.route-test-with-change).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0

# The one place a call becomes a written path; nothing below asks which tool it was.
written_file() {
  case "${HL_TOOL:-}" in Write|Edit|MultiEdit) printf '%s' "${HL_FP:-}" ;; esac
}

# Paths on stdin -> "test" or "source" TAB path; anything that is neither prints nothing. Code this repo did not write goes first, so
# a vendored test is no test of its own.
kind() {
  awk '{ p = "/" $0; b = p; sub(/.*\//, "", b)
    if (b !~ /\.(py|js|jsx|mjs|cjs|ts|tsx|mts|cts|go|rb|sh|bash)$/ || b ~ /^\./) next
    if (p ~ /\/(fixtures|testdata|node_modules|vendor|third_party|\.?venv|virtualenv|site-packages|dist|build)\//) next
    if (b ~ /\.(pb|min|config|generated)\.[a-z]+$|_pb2(_grpc)?\.py$|\.d\.ts$|^(__init__|setup)\.py$/) next
    if (p ~ /\/(tests?|__tests__|spec)\// || b ~ /^(test_|conftest\.py$)/ || b ~ /(^|[._])(test|spec)\.[a-z]+$/) { print "test\t" $0; next }
    print "source\t" $0 }'
}
has_test() { [ -n "$(kind | awk -F'\t' '$1 == "test" { print "y"; exit }')" ]; }
# <git arguments> -> 0 a test is among the paths, 1 none is, 2 git could not say. The pathspec only narrows what git looks at, a
# superset of kind()'s test shapes: a status of the whole tree stats every tracked file.
git_tests() {
  _g="$(GIT_OPTIONAL_LOCKS=0 git -C "$TOP" -c core.quotePath=false "$@" -- ':(glob)**/tests/**' ':(glob)**/test/**' \
    ':(glob)**/__tests__/**' ':(glob)**/spec/**' ':(glob)**/test_*' ':(glob)**/conftest.py' ':(glob)**/*_test.*' ':(glob)**/*_spec.*' \
    ':(glob)**/*.test.*' ':(glob)**/*.spec.*' ':(glob)**/test.*' ':(glob)**/spec.*' 2>/dev/null)" || return 2
  printf '%s\n' "$_g" | sed 's/^[ MADRCUT?!][ MADRCUT?!] //; s/.* -> //; s/^"//; s/"$//' | has_test
}
# A test has changed: spend this pack's own once-key, so the engine does not start it again this session.
settled() {
  if [ -n "${HARBOR_CONTEXT_LEDGER:-}" ]; then printf '%s\n' route-test-with-change >> "$HARBOR_CONTEXT_LEDGER" 2>/dev/null || :; fi
  exit 0
}

hl_init
command -v jq >/dev/null 2>&1 || exit 0
hl_more
F="$(written_file)"
[ -n "$F" ] || exit 0
case "$F" in /*) ;; *) F="${HL_CWD:-$PWD}/$F" ;; esac
D="${F%/*}"; while [ -n "$D" ] && [ ! -d "$D" ]; do D="${D%/*}"; done
TOP="$(git -C "${D:-/}" rev-parse --show-toplevel 2>/dev/null)" && [ -n "$TOP" ] || exit 0
# Judged by its path inside the repo: a checkout that itself lives under a tests/ directory is still source.
REL="$(git -C "${D:-/}" rev-parse --show-prefix 2>/dev/null)${F#"${D%/}"/}"
case "$(printf '%s\n' "$REL" | kind)" in source*) ;; *) exit 0 ;; esac
git -C "$TOP" check-ignore -q -- "$REL" 2>/dev/null && exit 0

# An edit that leaves the code lines as they were (comments, blank lines) has nothing to test.
case "$F" in *.py|*.rb|*.sh|*.bash) COMMENT='^#' ;; *) COMMENT='^(//|/[*]|[*])' ;; esac
printf '%s' "$HL_P" | jq -e --arg c "$COMMENT" '
  def code: [split("\n")[] | gsub("^\\s+|\\s+$"; "") | select(. != "" and (test($c) | not))];
  [.tool_input | (.edits // [.])[] | select(has("old_string"))] | length > 0 and all((.old_string | code) == ((.new_string // "") | code))' >/dev/null 2>&1 && exit 0

# The transcript first: it is cheaper than git status. It holds a test this session wrote under this top,
# even one committed since; both spellings of the top count, since git resolves links.
if [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ]; then
  grep -E '"name": ?"(Write|Edit|MultiEdit)"' "$HL_TP" 2>/dev/null | jq -r --arg a "$TOP/" --arg b "${F%"$REL"}" '
    (.message? // empty) | select(type == "object") | (.content? // empty) | select(type == "array") | .[]
    | select(.type == "tool_use" and (.name | test("^(Write|Edit|MultiEdit)$"))) | (.input.file_path // empty)
    | if startswith($a) then ltrimstr($a) elif startswith($b) then ltrimstr($b) else empty end' 2>/dev/null | has_test && settled
fi
# With no commit yet every test shows as new, so only the transcript can tell an old test from one this session wrote.
if git -C "$TOP" rev-parse -q --verify HEAD >/dev/null 2>&1; then
  git_tests ls-files || exit 0
  # Tracked tests first: the walk for untracked ones is the dearer half, and runs only when no tracked test changed.
  for _q in 'status --porcelain --untracked-files=no' 'ls-files -o --exclude-standard'; do
    # shellcheck disable=SC2086 # the words of a fixed git call
    git_tests $_q
    case $? in 0) settled ;; 1) ;; *) exit 0 ;; esac
  done
  # A test Bash wrote and committed is in neither place: ask the commits made since the session began.
  if [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ]; then
    _s="$(grep -m1 -oE '"timestamp": ?"[0-9TZ:.-]+"' "$HL_TP" 2>/dev/null | sed 's/.*"\([^"]*\)"$/\1/')"
    [ -z "$_s" ] || ! git_tests log --since="$_s" --format= --name-only || settled
  fi
else
  [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ] || exit 0
  git_tests ls-files -co --exclude-standard || exit 0
fi

hl_route route-test-with-change "No test has changed yet, and this repo has tests. A test for the change to ${F##*/} is part of the change, not an extra, even when the request names only the source file: add it to the repo's tests. For a fix, it fails on the old code for the reported reason; for a refactor, it pins the old behaviour at every branch and boundary. A check run once in the shell guards nothing afterwards. If the operator ruled tests out, or none can reach this, say so in the reply."
