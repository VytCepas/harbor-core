#!/usr/bin/env sh
# route-test-run: the first test run of a session, in any repo, names the box's runner for it.
# owners: tool:test-suite-run.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-test-run).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
case "$HL_CMD" in *ci-governor*run*|*test-suite-run*) exit 0 ;; esac

# Fire only where the runner is what runs: `pip install pytest`, `uv add --dev pytest` or `python -c 'import pytest'` install or import it.
HIT="$(hl_segs | awk -F'\t' '
  function runner(w) { return (w ~ /^(pytest|py\.test|jest|vitest|tox|nox|rspec|phpunit|ctest|mocha|ava)$/) }
  { w = $1; n = split($2, a, " "); f = (n >= 1) ? a[1] : ""; g = (n >= 2) ? a[2] : ""
    for (i = 1; i <= n; i++) if (a[i] == "--help") next
    if (runner(w)) { print w; exit }
    if (w ~ /^(npm|pnpm|yarn|bun|deno)$/ && (f == "test" || f == "t" || (f == "run" && g ~ /^test(:|$)/))) { print w " " f; exit }
    if (w ~ /^(go|cargo|dotnet|mix|swift|zig)$/ && f == "test") { print w " test"; exit }
    if (w ~ /^(make|just|gradle|gradlew|mvn|mvnw)$/ && f ~ /^(test|check|verify)$/) { print w " " f; exit }
    if (w ~ /^(python|python3)$/) for (i = 1; i < n; i++) if (a[i] == "-m" && a[i+1] == "pytest") { print w " -m pytest"; exit }
    if (w ~ /^(uv|poetry|pipenv)$/ && f == "run") {
      for (i = 2; i <= n && a[i] ~ /^-/; i++) ;
      if (i <= n && runner(a[i])) { print w " run " a[i]; exit }
      if (i < n && a[i] ~ /^python3?$/ && a[i+1] == "-m" && a[i+2] == "pytest") { print w " run pytest"; exit } }
    if (w ~ /\.test\.sh$/) { print w; exit }
    if (w ~ /^(sh|bash|zsh|dash)$/ && f ~ /\.test\.sh$/) { print f; exit } }')"
[ -n "$HIT" ] || exit 0
# A hand-run *.test.sh is suite-run-through-runner's: one pack speaks.
hl_other suite-run-through-runner.sh && exit 0

# The Harbor checkout has its own runner, derived from the tree the call stands in.
d="${HL_CWD:-$PWD}"; HROOT=''
while [ -n "$d" ] && [ "$d" != / ]; do
  if [ -f "$d/bin/test-suite-run.sh" ] && [ -f "$d/contracts/suites.txt" ]; then HROOT="$d"; break; fi
  d="${d%/*}"
done
if [ -n "$HROOT" ]; then
  if command -v test-suite-run >/dev/null 2>&1; then R='test-suite-run'; else R='sh bin/test-suite-run.sh'; fi
  hl_route route-test-run "Run Harbor's suites through its runner from the checkout root: \`$R --select <suite-or-path>\` (idle and hard timeouts, a CPU slot; \`--plan\` runs nothing). For the edit-test loop, \`sh bin/test-suite-fast.sh\` runs only the few suites about the files you changed and prints the time. Does not fit? Say why in one line and run yours."
  exit 0
fi

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
[ "$(uname -s 2>/dev/null)" = Darwin ] || exit 0
[ -f "$CFG/bin/ci-governor.sh" ] || exit 0
GOV="$(printf '%s' "$CFG/bin/ci-governor.sh" | sed "s#^$HOME#~#")"
hl_route route-test-run "Tests here share one CPU budget with CI: run the repo's own test command as \`sh $GOV run -- <command>\`; it waits for a slot, which is not a hang. Give it a Bash call of its own: beside other python or node code the floor refuses it. A run you expect under 30 CPU-seconds: \`run --cost <seconds> -- <command>\` waits 20 s at most. Does not fit? Say why in one line and run yours."
