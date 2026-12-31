---
order: 64
description: The first new script file of a session names the catalog search, so a chore Harbor already owns is not rebuilt by hand
class: route
event: PreToolUse
tool: Write|Bash
when: payload-contains file_path|.sh|.bash|.py|.js|.mjs|.ts|.rb|.pl|bin|scripts
when: writes-file
once: session
run: route-new-script.sh
---

<!--
Moment: the first write of a script that does not exist yet, by the Write tool or by a Bash redirect, tee or Python write (bash-writes.awk, harbor#1934). Family: a new path ending .sh .bash .py .js .mjs .ts .rb .pl, or
extensionless under bin/ or scripts/. Silent: an existing file (an edit), a test or spec file, a scratch path outside any git tree, a call
name-note already answers (one note, not two), and when the catalog is not installed.
Falsifier: a Write of a new `scripts/wait_for_ci.sh` with no note, or a Write to an existing script or a `*.test.sh` with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-new-script.
-->
