---
order: 50
description: Lists the registered projects at session start, so repo scoping does not hide them
class: finding
event: SessionStart
when: always
once: session
run: project-pointer.sh
---
<!-- once: session, not never: about 4 KB re-sent at every resume and compaction otherwise (rev 7, SPEC item 13). Disable: delete this file and its script. -->
