---
kind: decision-record
status: accepted
alias: D-99
date: 2026-12-09
supersedes: -
superseded_by: -
source: operator decision 2026-12-09
owner: harbor#1018
---

# A push is not asked where the merge is not, and a GitHub approval is the approval

## Context

Measured over the sessions of 2026-11-25 to 2026-12-08, after D-97 cut the approvals:

- The constitution still said to ask before every push, in repos that merge on green unattended.
- The browser tools' refusal still read "the operator confirms one call". On 2026-12-08 five Tag Manager publishes the
  operator had already agreed to took ten more questions.
- `gate-approve.sh` refused 39 times in 14 sessions because `settings.json` had changed since the session started: every
  Harbor deploy does that. The merge then went to the operator's terminal. The operator had already approved those PRs
  on GitHub, since Harbor's ruleset requires a code-owner review.

## Decision

1. **A feature branch's push and its PR are not asked about** in a repo whose `.agents/ship.config` protects no path of
   its own. Harbor and the Flow repos still ask.
2. **The browser tools say what D-97 decided:** a live change takes one deliberate call, not a new question.
3. **The operator's GitHub approval of the exact head is the approval.** `gate-merge.sh` merges a protected PR when the
   login on ship.config's `approver` line approved that head: their latest decision, by a user and not a bot, on that
   commit. Green CI and merge-check still decide the rest. With no `approver` line nothing changes.
4. **`gate_trust` is unchanged.** `gate-approve.sh` still refuses a session older than its settings.

## The trade-off

- A protected Harbor merge now takes one approval where it took two. The one left is the one GitHub enforces: a push
  dismisses it, and the App's own review cannot give it.
- A session that reached the operator's own GitHub login could approve as them. It could already merge as them; the
  settings deny rules on that login are a refusal, not a wall (`docs/design/approval-gate.md`).

## Consequences

- A Harbor deploy still needs the operator.
- Reversible: drop the `approver` line from `.agents/ship.config`.
