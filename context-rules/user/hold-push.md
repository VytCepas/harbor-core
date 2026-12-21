---
order: 93
description: A raw git push, in any repo, is pointed at gate-push once per exact command; a feature-branch push needs no yes (harbor/D-102)
class: route
event: PreToolUse
tool: Bash
when: payload-contains push
once: match
run: hold-push.sh
---

<!--
A hold, not only a note: a note arrives beside a push that has already gone. At block the first push is denied with the route; `once: match` keys on the raw command, so the identical retry passes and a different push is held again. At warn it is the
same text as a note. Written to read right in both modes: it states the route, never "this was refused".
No licence test since harbor/D-102 (operator 2026-12-20): a feature branch's push needs no yes, attended or not. What stays
refused is the floor's (a push to the default branch, a force push), gate-push's review gate (gate.push-review) and GitHub's rulesets.
Family: `git push` in command position, also after `-C <dir>` or `-c k=v`. Silent: --dry-run, a force push (the floor owns it),
a deletion (hold-branch-delete owns it), gate-push itself, `git stash push`, a quoted or heredoc mention.
In a repo whose pre-push hook calls gate-push it names the exact command gate-push-by-hand would, and that pack stays quiet
while this one is installed and not in shadow (one message per call).
Falsifier: a plain `git push -u origin feat` not held at block, or a dry run, `git stash push`, `echo "git push"` or the identical
retry held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-push (born warn).
-->
