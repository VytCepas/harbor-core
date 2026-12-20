---
order: 92
description: The first CI status read of a session, in any repo, names the event-bus wait, so a verdict is waited for once instead of re-read
class: route
event: PreToolUse
tool: Bash
when: payload-contains gh pr checks|gh run watch
once: session
run: route-ci-wait.sh
---

<!--
Moment: the first CI read. Family: `gh pr checks` and `gh run watch` in command position (`gh run view` and `gh run list` are reads, not waits).
Silent: when ci-wait-on-the-bus speaks on the same call (one note, not two), a command already using ci-wait, and when the
owner (ci-wait on PATH, else the checkout's bin/ci-wait.sh) does not resolve.
Falsifier: a lone `gh pr checks 12` in any repo with no note where ci-wait resolves, or `gh pr list`, `gh pr create` or a
quoted mention with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-ci-wait.
-->
