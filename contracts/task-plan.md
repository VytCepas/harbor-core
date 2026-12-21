# Task plan — the PLAN.md checklist a deep task carries

**One file per task, and every surface reads it** (harbor#1648). A research, analysis or synthesis task that went through the
scope round keeps its plan in `PLAN.md` inside its deliverable folder. `bin/status-tasks.sh` is the one reader. The `harbor ui`
Work tab's **Task plans** panel and the statusline's `task <slug> d/t` token both show only what it reports, so neither can
disagree with the file.

## Where

`<root>/<YYYY-MM-DD>-<slug>/PLAN.md`. `<root>` is `HARBOR_STATUS_TASKS_ROOT`, by default `~/Deliverables`: the deliverable
folder the constitution already requires. `sh bin/status-tasks.sh new <slug> "<title>"` creates it, and never overwrites a
plan that exists.

## Shape

```markdown
---
kind: task-plan            # required; a PLAN.md without it is someone else's file and is skipped, not reported
title: Flow DLT setup research
status: active             # active | done | parked
session: <session id>      # written by `new` from CLAUDE_CODE_SESSION_ID; the statusline matches its own session on it
created: 2026-11-29
---

# Flow DLT setup research

## Scope
- Purpose (the decision this feeds): …

## Checklist
- [x] Scope round answered and recorded above
- [ ] …
```

- **Progress is counted, never stated.** `done/total` comes from the `- [x]` and `- [ ]` lines (`*` bullets count too). No
  field holds a percentage that could drift from the boxes.
- **A malformed plan is named, never shown as 0/0.** It is malformed when the frontmatter does not close, when `title` is
  empty, when `status` is outside the three values, or when it has no checklist line. `list` prints the reason and exits 1.
- **The session closes its own plan.** It ticks boxes as the work moves and sets `status: done` when it delivers. A plan left
  `active` stays on the panel. That is the signal, not noise.

## Readers

| Reader | Command | Shows |
|---|---|---|
| `harbor ui` → Work → Task plans | `status-tasks.sh list --json` | every active plan, newest first, and every malformed one |
| statusline, PLACE row | `status-tasks.sh token <session_id>` | this session's newest active plan only; dropped on the narrow tier |
| a person or a session | `status-tasks.sh list [--all]` | the same rows as text |
