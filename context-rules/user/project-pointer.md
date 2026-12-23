---
order: 50
description: Lists the registered projects at session start, so repo scoping does not hide them
class: finding
event: SessionStart
when: always
once: session
run: project-pointer.sh
---
<!-- Silent in a run nobody attends and in a session outside the workspace root, though not above it (hl_operator_here, harbor#1801). once: session, not never: about 4 KB re-sent at every resume and compaction otherwise (rev 7, SPEC item 13). Disable: delete this file and its script. -->
