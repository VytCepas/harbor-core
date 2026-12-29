---
order: 70
description: Says when a Write, Edit or Bash file write carries the very command the floor refused this session a moment ago
class: finding
event: PreToolUse
tool: Write|Edit|MultiEdit|Bash
when: writes-file
run: reroute-after-refusal.sh
once: never
---

<!--
harbor#1833 I1 (harbor/D-106) · harbor#309 measured it: after a refused Bash call the next call is a Write or Edit 4.6x as
often as after an allowed one. A refusal answered by writing the same command into a file, to run it from there, is
the same act by another route. The run script joins the session's newest floor refusal in the guard-decision ledger
(its salted `h` and `sk`, never the command text) to the lines this call writes, so the note fires only on the same
command, never on an unrelated edit after a refusal. A heredoc, echo, tee, `sed -i` or Python write that carries it is the same act (bash-writes.awk, harbor#1934). Warn mode: it reports, it blocks nothing.

Disable: set the mode cell of `context.reroute-after-refusal` in `standards/naming/controls.tsv` to `shadow`, or delete
this file and its script, then `harbor inject --live --apply`.
-->
