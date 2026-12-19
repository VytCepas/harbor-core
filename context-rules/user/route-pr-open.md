---
order: 61
description: The first gh pr create of a session names the PR lint and the body shape, and that opening a PR is outward
class: route
event: PreToolUse
tool: Bash
when: payload-contains pr create|mr create
once: session
run: route-pr-open.sh
---

<!--
Moment: the first PR opened. Family: `gh pr create`, `glab mr create` in command position. Silent: `gh pr list|view|checks`,
a quoted mention, and when lint-pr does not resolve (PATH, else the checkout's bin/lint-pr.sh).
Falsifier: `gh pr create --title x --body-file b` with no note where lint-pr resolves, or `gh pr list` with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-pr-open.
-->
