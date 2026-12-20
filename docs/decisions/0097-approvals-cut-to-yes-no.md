---
kind: decision-record
status: accepted
alias: D-97
date: 2026-12-07
supersedes: -
superseded_by: -
revised_by: D-101
source: operator decision 2026-12-07 (AskUserQuestion round)
owner: harbor#1018
---

# Approvals stay only for Harbor and the Flow repos, and every approval left is a plain Yes/No

Revises D-94 in part: a live client-system write no longer asks. Cuts operator approvals so agent loops develop
unattended.

## Context

- Agent loops stop on approvals that are not about Harbor or Flow: a calendar event, an ad-account apply, a confirmed
  browser click, a lockfile install. In auto mode an ask is a deny until the operator answers, so each one is a stopped
  loop.
- A protected merge or deploy took Claude Code's own dialog only: `bin/admission-ask.sh` let an AskUserQuestion "Yes"
  through for every ask rule except `gate-approve.sh`, so in auto mode the operator had to switch modes for that one call.
- Operator decision, 2026-12-07, in one AskUserQuestion round.

## Decision

1. **Approvals remain only for Harbor and the Flow repos.** Every other repo merges on green CI unattended. That is
   rolled out separately, per repo, through its `.agents/ship.config`.
2. **A Harbor protected merge or deploy takes an AskUserQuestion "Yes" in auto mode.** The operator's "Yes" to a
   question that quotes the exact `gate-approve.sh` call lets that call through once (30 min), as for every other ask
   rule. Outside auto mode the dialog still asks. The `Bash(<cfg>/bin/gate-approve.sh *)` ask rule stays: `gate_trust`
   requires it.
3. **Live client-system writes no longer ask.** Retired: `gads-write mutate … --apply`, `meta --write`,
   `stape-write set … --yes`, every `gcal-write` form, and `mcp__harbor_chrome__confirm_click`, which is an allow rule
   now and runs while settings.json names it in `allow` or `ask`. The retired rules are listed once
   (`IL_RETIRED_ASK` in `bin/deploy-install-lib.sh`); floor-deny removes them from an installed `settings.json` and never
   adds them back, whatever register still names them. Unchanged: `meta set-token` (a credential write), the
   `mcp__harbor_desktop__*` asks, the azimuth build `--apply` ask, the `cu` asks and the git asks.
4. **A lockfile install no longer asks; adding a package still asks, Yes/No.** `npm ci`, bare `npm install` and
   `npm i`, bare `bun install`, `uv sync`, bare `pnpm install` and `yarn install`, and the frozen-lockfile forms are allow
   rows of `contracts/verbs/packages.md`. `npm install <pkg>`, `bun add`, `uv add`, `uv pip install`, `pip install`,
   `brew install`, `cargo add`/`install`, `go get`/`install`, `gem install`, `pipx install` and `poetry add` still ask.
   The metered-network asks (`bin/status-network.sh`) are unchanged.

## Against the agent's recommendation

The operator chose item 3 and "every repo, colleagues' included" for item 1 against the agent's recommendation. The
risks, as stated when the choice was made:

- No reviewer stands between an agent loop and a client's live ad account, tag container or calendar: a wrong budget,
  a paused campaign or a deleted event lands at once.
- An agent merges into colleagues' repos on green CI, with no person reading the change first.

## Consequences

- A pack register that still marks one of the retired forms `ask` is stale: floor-deny warns and does not add it. The
  measurement pack's `verbs/gads-write.md`, `meta.md` and `stape-write.md`, and the mail-cal skill's calendar
  go-ahead rule, live in other repos and are aligned there.
- Outside auto mode Claude Code's own matcher still decides an ask rule, and there an ask outranks an allow, so a bare
  `npm install` may still show the dialog (not measured).
- Reversible: move a rule out of `IL_RETIRED_ASK` and flip its register row back to `ask`.
