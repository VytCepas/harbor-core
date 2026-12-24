---
order: 66
description: A write to a source file that is already 400 lines or more names the split judgment (lint-module-shape) and the existing-owner search, so a change neither bloats a file nor splits it without a real boundary
class: route
event: PreToolUse
tool: Write|Edit|MultiEdit|Bash
when: payload-contains file_path|.py|.js|.mjs|.ts|.sh|.bash
when: writes-file
once: match
run: route-module-shape.sh
---

<!--
Moment: the Write, Edit or Bash write to a source file that already exists and is long. Bash writes are read by bash-writes.awk
(harbor#1801); the `when:` lines keep a Bash call that writes no source from starting the script, and file_path passes the rest. The quality bench (harbor#1833) saw the design-quality
routes (lint-module-shape, harbor find) taken 0 of 3 as index text; E6 measured a route injected at the tool call at 4/4.
Family: an existing .py .js .mjs .ts .tsx .sh .bash file of 400 lines or more. Silent: a new
file (route-new-script owns it), a file under 400 lines, tests, fixtures, vendored trees, other file types, and when lint-module-shape
does not resolve (PATH, else the checkout's bin/lint-module-shape.sh). once: match keys on the file path: one note per file a session.
Born warn. Falsifier: tests/context/injection-rule/route-design.test.sh (a 450-line module fires; 50 lines, a test, a new file silent).
Off switch: the controls.tsv row's mode to shadow; retire: delete this file and its script, the row, then reinstall the rules.
Control row context.route-module-shape.
-->
