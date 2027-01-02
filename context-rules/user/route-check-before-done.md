---
order: 67
description: A commit, push or PR open names the check the session has not run since its last edit (audit-claims) and the review it has not run (audit-review-fanout)
class: route
event: PreToolUse
tool: Bash
when: payload-contains commit|push|pr create
once: match
run: route-check-before-done.sh
---

<!--
Moment: the call that ends a piece of work, the nearest hook to "about to claim done" (no hook runs on the reply itself).
The quality bench (harbor#1833) saw audit-review-fanout and audit-claims taken 0 of 3 as index text, and `verified_before_done`
measures whether a session checks its work after the last edit when its prompt does not tell it to.
Family: `git commit`, `git push` and `gh pr create` in command position (also after `-C <dir>` or `-c k=v`), read against the session
transcript in order: an edit with no test, check or script run after it names the check and audit-claims; a push or PR open with
no audit-review-fanout or gate-review mention names the review. Silent: dry runs, deletions, a quoted mention, a clean state
(a check ran after the last edit, a review is on record), no transcript, no jq. hold-push may speak on the same push: this note
names only what that one does not. once: match keys on the raw command.
Born warn. Falsifier: tests/context/injection-rule/route-design.test.sh (edit, no check, `git commit` fires; edit, pytest,
commit is silent; an edit after the pytest fires again).
Off switch: the controls.tsv row's mode to shadow; retire: delete this file and its script, the row, then reinstall the rules.
Control row context.route-check-before-done.
-->
