---
description: Before gh pr merge, hands the moment to the merge backstop (bin/govern-hook.sh)
class: route
event: PreToolUse
tool: Bash
when: cmd-prefix gh pr merge
once: never
run: merge-note.sh
---
