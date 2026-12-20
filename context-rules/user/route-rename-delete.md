---
order: 65
description: The first git mv or git rm of a session names the reference search (harbor refs in the Harbor checkout, git grep elsewhere)
class: route
event: PreToolUse
tool: Bash
when: payload-contains git mv|git rm|git -C
once: session
run: route-rename-delete.sh
---

<!--
Moment: the first rename or delete of a tracked path. One owner per tree: `harbor refs <path>` in the Harbor checkout (it builds
Harbor's own graph and cannot answer elsewhere), `git grep -n` in any other git tree. Silent: outside a git tree, `git rm
--cached`, a quoted or echoed mention.
Falsifier: `git mv src/a.py src/b.py` in a plain repo with no note, or `git rm --cached x` or `echo git mv` with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-rename-delete.
-->
