---
order: 55
description: The 20th listed tool call (core built-ins, no MCP) of an attended session with no title asks for one, written with the Write tool where the title hook reads it
class: route
event: PreToolUse
tool: Bash|Write|Edit|MultiEdit|NotebookEdit|Agent|Task|Skill|WebFetch|WebSearch|AskUserQuestion|ToolSearch
when: always
once: session
run: session-title-missing.sh
---

<!--
Titles were a memory note only, and 17 of 30 large sessions in a week never got one: a rule the
model must remember at close is the rule that gets dropped. The note waits for the session's 20th listed call, when the topic
is known and a short run is over; the script is silent once a title file exists, in a subagent, where no human can answer
(HARBOR_CONTEXT_NO_HUMAN), or when ~/.claude/session-title.off is set. At the first call it caused 44 dead Writes in 57 unattended runs.
hooks/session-title applies the file and owns the length the note states (TITLE_MAX).
Disable: delete this file and its script, then `harbor inject --live --apply`.
tool: is the core built-in tools that act, no MCP, not Monitor, SendMessage or TaskStop, and not Read, Grep or Glob (they would keep the engine wired on every read for a note that waits; harbor#1507).
-->
