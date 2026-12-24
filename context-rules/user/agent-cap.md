---
order: 96
description: A session may hold at most 6 live subagents; the 7th Agent call is denied
class: finding
event: PreToolUse
tool: Agent|Task
when: always
once: never
run: agent-cap.sh
---

<!--
harbor#1685 (P7): "max 6 agents per session" was a memory note, and nothing enforced it. Measured
from the event bus, 1–5 Dec 2026: 749 subagent starts in 30 sessions, a peak of 9 live at
once, and 3 sessions at 7 or more, each of which lagged the box for every other session.

`when: always` with the real gate in the run script, because the count is read from the
event bus (hook.subagent-start without a hook.subagent-stop for the same agent, this session,
the last 2 hours), not from the call. `once: never`: every call over the cap is denied.

A DENY, NOT A NOTE: a note arrives after the 7th agent has already started. The reason
names the live agents, so the session can wait for one or stop the least critical.
Disable: delete this file and its script, then `harbor inject --live --apply`.
-->
