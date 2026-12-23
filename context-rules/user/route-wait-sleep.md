---
order: 88
description: A fixed sleep of 20 s or more outside a loop, the first of a session, names the bounded waits (wait-for, or none for own background work)
class: route
event: PreToolUse
tool: Bash
when: payload-contains sleep
once: session
run: route-wait-sleep.sh
---

<!--
Moment: the first fixed sleep. Family: a `sleep N` segment, N >= 20 s (s, m, h, d), in a command with no loop and no wait-for.
Silent: under 20 s (a settle pause), inside a loop (unbounded-wait-loop owns it), a sleep long-wait-process-exists already
answers (one note, not two), a quoted or echoed sleep, and when wait-for does not resolve.
Falsifier: `sleep 60 && gh pr checks 3` with no note, or `sleep 2`, `echo sleep 600` or a `while ... sleep` loop with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-wait-sleep.
-->
