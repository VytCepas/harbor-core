---
order: 66
description: Logged-in browser work goes through harbor chrome first
class: route
event: PreToolUse
tool: mcp__claude-in-chrome__.*
when: always
once: session
---
Logged-in browser work on this box goes through `harbor chrome` first — Playwright
in the agent Chrome (contracts/browser-routing.md, row 4) — and Claude in Chrome is only
its fallback. `harbor chrome` is a CLI, not an MCP, so ToolSearch will never show it. If
the site is a vendor UI that is not yet in `contracts/browser-agent-hosts.txt`, the fix is
to add the host there in a reviewed PR, not to switch tools. An ad platform, a social
network or a shop admin in `contracts/browser-blocked-hosts.txt` is different: its own
rules bar AI agents, so no browser tool opens it, not even to read. Take its official API
or connector, or tell the person what to do there themselves.
