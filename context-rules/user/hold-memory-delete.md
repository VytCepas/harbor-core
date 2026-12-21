---
order: 97
description: Removing a memory file is held on every try until the operator's AskUserQuestion yes to that exact command, one run per yes
class: route
event: PreToolUse
tool: Bash
when: payload-contains projects|memory
once: never
run: hold-memory-delete.sh
---

<!--
Written down: harbor/D-102 (operator 2026-12-20): deleting memory is one of the few acts that still asks the operator.
Family: rm, rmdir, unlink or trash of a path under <config dir>/projects/<project>/memory, mv of such a path as a source (a move
into the store deletes nothing), `git [-C <dir>] rm` of one, and a find that deletes (its delete action, or an exec of rm) starting
at a store or a directory above one. A target is resolved against the directory an earlier `cd` in the chain moved to, else the
cwd; `~` is expanded; a glob anywhere below the projects dir counts, since it may reach a store. Silent: reads (cat, ls, grep, a
find that only lists), a path that only contains the word memory, a quoted or heredoc mention.
Asked, not noted (DE-44): `once: never`, so the identical retry is held again; only the operator's plain "Yes" (or a picked "Yes…" option with no condition) to an AskUserQuestion
quoting the whole command lets one run through (hl_question_yes in route-lib.sh), and a completed run spends it. Unattended,
it is a deny that asks nobody.
Not covered: a delete spelled through a variable, a script or another interpreter, a glob over the config dir itself, and an
Edit that empties a file. The
confinement already refuses a confined write under the config dir; this hold is for the unconfined call.
Falsifier: `rm ~/.claude/projects/x/memory/a.md` not denied at block, or let through twice on one yes; `cat` of the same path held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-memory-delete (born warn; block is a promotion, harbor/D-102).
-->
