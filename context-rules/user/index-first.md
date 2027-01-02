---
order: 99
description: The first tool call of a session that has not read the moment index names the index, so the lookup happens before the habit does
class: route
event: PreToolUse
tool: Bash|Read|Grep|Glob|Write|Edit|WebFetch|WebSearch|Skill|Agent
when: always
once: session
run: index-first.sh
---

<!--
Order 99: a deny ends the sweep, so it must come before this note spends its one key.
Moment: the first tool call, when the model picks its first method. Written down: the constitution's "look it up first".
Silent when no index resolves (docs/agent/INDEX.md up the tree from the cwd, else <config>/INDEX.md), when the call reads
it, and when the transcript shows a read. Falsifier: a first call with a resolvable index and no note, or a note once read.
Born warn; at block it is a hold-once (the key is spent on the deny, so the retry passes).
Off switch: delete this file and its script and reinstall the rules; control row context.index-first.
-->
