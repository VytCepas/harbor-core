---
kind: decision-record
status: accepted
alias: D-99
date: 2026-12-09
supersedes: -
superseded_by: -
revised_by: D-102
source: operator decision 2026-12-09
owner: harbor#1018
---

# The review fan-out before the push is the approval, in Harbor and the pipeline repos too

## Context

Measured over the sessions of 2026-11-25 to 2026-12-08, after D-97 cut the approvals:

- The constitution still said to ask before every push, in repos that merge on green unattended.
- The browser tools' refusal still read "the operator confirms one call". On 2026-12-08 five Tag Manager publishes the
  operator had already agreed to took ten more questions.
- `gate-approve.sh` refused 39 times in 14 sessions because `settings.json` had changed since the session started: every
  Harbor deploy does that. The merge then went to the operator's terminal.
- The review fan-out (`audit-review-fanout`) was asked for only after a PR opened (`session.review`), so its fixes were
  a second push and a second CI cycle, and in Harbor and the pipeline repos every merge still waited for the operator.

The operator, 2026-12-09: agents approve in Harbor and the pipeline repos too, provided Haiku and Sonnet reviewers
run during the work, beside it rather than at the end, and before the push, so CI runs once.

## Decision

1. **A feature branch's push and its PR are not asked about** in a repo whose `.agents/ship.config` protects no path of
   its own, or says `agent-review required`.
2. **The browser tools say what D-97 decided:** a live change takes one deliberate call, not a new question.
3. **The review comes before the push.** `gate-push` refuses a head that no `gate-review` record covers (check
   `gate.push-review`). A record says the fan-out ran on a commit (Haiku lenses, a Sonnet verifier per finding) and left no
   confirmed finding unfixed. It covers that commit and up to 200 changed lines after it, so the review's fixes and a
   red CI's fix need no second review. A pushed head gets the `agent-review` commit status.
4. **`agent-review required` in ship.config makes that status the approval.** `gate-merge.sh` refuses an unprotected head without
   it, and lands a protected one on it, with green CI and merge-check deciding the rest. Harbor says so here; a
   pipeline repo says so in the ship.config it gains.
5. **The operator's GitHub approval of the exact head still lands a protected PR** where ship.config names an
   `approver`: their latest decision, by a user and not a bot, on that commit. It stands in for the review status,
   since the operator outranks the agents' review.
6. **A Harbor deploy still needs the operator**, and `gate_trust` is unchanged.

## The trade-off

- In Harbor an agent can now land a change to the guards that limit it, on its own review. The reviewers judge the
  code, not whether the operator wants that limit loosened. What keeps the box safe overnight is item 6: a merged Harbor
  change does nothing until the operator deploys it.
- The pipeline repos have no such buffer: a merge to main deploys to production (each repo's deploy workflow runs
  on push to main).
- The record is the session's own word, as the review is. It raises the quality of what lands; it is not containment,
  and a session that skips the review and writes the record is misbehaving, not exploiting a gap.
- GitHub must let the App merge: Harbor's ruleset requires a code-owner review and the pipeline
  organisation's ruleset one approval. Both are the operator's to change (`docs/design/approval-gate.md`).

## Consequences

- One CI cycle per PR in the normal case: review, fix, push.
- Reversible per repo: drop the `agent-review` line. Off for pushes: `touch ~/.local/state/harbor/push-review.off`.
