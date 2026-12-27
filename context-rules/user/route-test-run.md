---
order: 60
description: The first test-runner call of a session, in any repo, names the box's runner for it (the CPU governor; the suite runner in the Harbor checkout)
class: route
event: PreToolUse
tool: Bash
when: payload-contains test|pytest|jest|vitest|tox|nox|rspec|check|spec|verify|mocha|ctest|phpunit
once: session
run: route-test-run.sh
---

<!--
Moment: the first test run. Family: pytest, jest, vitest, tox, nox, rspec, phpunit, ctest, mocha, ava; npm|pnpm|yarn|bun|deno
test or run test*; go|cargo|dotnet|mix|swift|zig test; make|just|gradle|mvn test|check|verify; python -m pytest; a *.test.sh.
Owners: the suite runner (agent-tools.tsv) in the Harbor checkout, the CPU governor elsewhere (macOS only, where it is installed).
Silent: inside the governor or the runner, quoted or heredoc text, --help, a call suite-run-through-runner already answers
(one note, not two), and when no owner resolves. Falsifier: `pytest -q` in a plain repo with the governor installed and no
note, or `grep pytest`, `echo "npm test"` or `pytest --help` with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-test-run.
-->
