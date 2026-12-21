---
order: 93
description: A raw git push, in any repo, is held once per exact command with the licence test and the route (gate-push); the identical retry passes
class: route
event: PreToolUse
tool: Bash
when: payload-contains push
once: match
run: hold-push.sh
---

<!--
A hold, not only a note: a note arrives beside a push that has already gone. At block the first push is denied with the licence
test; `once: match` keys on the raw command, so the identical retry passes and a different push is held again. At warn it is the
same text as a note. Written to read right in both modes: it states the test, never "this was refused".
Licence: a yes in this conversation, the brief, or the repo's written rules (.agents/ship.config, AGENTS.md, CLAUDE.md, README).
Family: `git push` in command position, also after `-C <dir>` or `-c k=v`. Silent: --dry-run, a force push (the floor owns it),
a deletion (hold-branch-delete owns it), gate-push itself, `git stash push`, a quoted or heredoc mention.
In a repo whose pre-push hook calls gate-push it names the exact command gate-push-by-hand would, and that pack stays quiet
while this one is installed and not in shadow (one message per call).
Falsifier: a plain `git push -u origin feat` not held at block, or a dry run, `git stash push`, `echo "git push"` or the identical
retry held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-push (born warn).
-->
