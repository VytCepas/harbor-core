---
order: 93
description: A push or CI wait on a PR whose CI came back red twice, or a suite run after the same suite failed the same way twice in a row, gets a note to stop, report the two tries and ask
class: route
event: PreToolUse
tool: Bash
when: payload-contains push|ci-wait|event ci|event-bus|test-suite-run|test-suite-fast
once: never
run: retry-cap.sh
---

<!--
Moment: the next attempt after the second red. A push (git push, gate-push) to the PR's repo from its branch, once its
CI went red on two different known heads since its last green; a CI wait on such a PR through a tool that records its
verdict (ci-wait, `harbor event ci`; `gh pr checks` and gate-pr-wait record none, so a green they saw could not reset the
count, and they are not counted); a suite run (test-suite-run, test-suite-fast) while a suite's last two verdicts in this
session and checkout were red on the same assertions. A run that names its suites speaks only for those. A red that the
runner's rerun turned green (FLAKY) is recorded green. The ledger is the event bus: ci.verdict (bin/ci-wait.sh) and suite.verdict (bin/test-suite-run.sh), written
only when CLAUDE_CODE_SESSION_ID is set, read for this session over today and yesterday (UTC).
Why: retries are capped in accepted practice (two CI rounds, then a person), and nothing here stopped a session that
pushed the same red change again and again.
Not counted: a red read twice on the same head (one try, not two), or one whose head could not be read; a green between two reds resets the count; another
session's verdicts; a push refused by local pre-push checks (gate-push records no verdict).
A note, never a deny while the control row is warn (born warn). Block is the one-cell mode change of context.retry-cap.
Falsifier: a third push or wait on a PR with two reds on two heads and no note; or a note after a green, after a single
red, or for another session's or checkout's suite.
Off switch: delete this file and its script and reinstall the rules; control row context.retry-cap. The ledgers have
their own: HARBOR_CI_VERDICT_EVENTS=0, HARBOR_TEST_SUITE_VERDICT_EVENTS=0.
-->
