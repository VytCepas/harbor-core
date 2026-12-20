---
order: 85
description: A failed tool call did not run, so its absence is not a result
class: finding
event: PostToolUseFailure
when: always
once: session
run: tool-failure.sh
---
