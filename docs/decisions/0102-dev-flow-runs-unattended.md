---
kind: decision-record
status: accepted
alias: D-102
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (harbor#1833, AskUserQuestion round)
owner: harbor#1833
---

# Push, PR, merge and cleanup run without the operator; deleting prod data, their writing or memory asks, and the ask holds

Revises D-97 and D-99 in part. The review fan-out before the push (D-99 item 3) stays the approval; what goes is every
question and pasted command between a reviewed branch and its merge and cleanup.

## Context

The operator, 2026-12-20: "I need lighter versions for development that works without me pasting or approving all those
git stuff that I dont read anyway and it just takes time away from me, merge too. Cleaning too can be moved out.
Basically apart from deleting actual important prod tables or docs or memory should be asked me." And: "lets leave push
blockable including approvals".

Measured over the 7 days to 2026-12-20 (406 main sessions, from their transcripts; the guard ledger
`MEMORY/OBSERVABILITY/<host>/guard-decisions.jsonl`; the approval ledger `.helm-approvals/ledger.tsv`; GitHub):

- **Questions and pasted commands for git work.** 43 AskUserQuestion calls about a merge (37) or quoting
  `gate-approve.sh` (6), 5 about a branch or worktree delete; the operator typed 26 merge commands at the prompt
  (19 `gate-approve.sh merge`, 5 `gh pr merge`, 2 `gate-merge.sh`); 36 replies handed the operator a `!` command and
  19 asked them to paste one.
- **Harbor's merges went through the operator.** 17 of the 21 Harbor PRs merged in those days were merged by the
  operator's account, 4 by the App. The `agent merge wall` ruleset requires a code-owner review and has no bypass actor,
  so a PR touching a code-owned path cannot be landed by the App whatever its `agent-review` status
  (`gh api repos/VytCepas/harbor/rulesets/24778582`).
- **Notes that invite a question.** `hold-push` spoke 54 times and `hold-branch-delete` 15, both telling the agent to ask
  in one line when no licence was written down; `route-pr-open` said the same of a PR.
- **Holds an identical retry passed.** `hold-draft-discard` and `hold-branch-delete` were `once: match`: in block mode
  the first try was denied and the identical retry ran, an ask the model answered itself (DE-44).
- **The merge gate needs the sandbox off.** `gate-merge.sh` refuses inside the sandbox, which never opens the config
  dir its ledger lives in; once the operator closes the unsandboxed retry (harbor#1833 decision 1) it could not run at all.

## Decision

1. **A feature branch's push and PR need no yes, attended or not, in every repo.** `hold-push` and `gate-push-by-hand`
   point a raw push at `gate-push`; `route-pr-open` names the PR linter. None asks.
2. **Push stays blockable.** The floor refuses a push to the default branch and a force push; `gate-push` refuses a
   head no `gate-review` record covers (check `gate.push-review`); GitHub's rulesets refuse what they refuse.
3. **Merge on green CI and the `agent-review` status needs no yes** where ship.config says `agent-review required`
   (Harbor and the Flow repos already do). Once the retry is closed, `gate-merge.sh` runs outside the sandbox by
   D-100's row in `contracts/confinement-excluded.txt`; this decision adds `gate-approve.sh` beside it, so a deploy
   or protected merge the operator said yes to needs no prompt of their own.
4. **Cleanup needs no yes.** Deleting a merged or abandoned branch this session did not create gets a note asking for
   its tip sha, so the report can restore it; D-96's merge cleanup is unchanged.
5. **Still asked:** deleting production data (a warehouse table, a Cloud SQL instance or database, a bucket object, any
   ask-tier delete `bin/admission-cloud.sh` already judges, which stays the one decider of that class),
   discarding a mail draft the session did not create (`hold-draft-discard`), and removing a memory file
   (`hold-memory-delete`, new). In auto mode the prod-data ask is a deny on every try, the identical retry included,
   until the operator answers "Yes" to an AskUserQuestion that quotes the whole command; that yes lets one run through.
   The two holds read the same yes and no longer let an identical retry pass (`once: never`), but they ship at warn,
   a note on every try: Harbor's promotion rule keeps a control 28 days in a lower mode before block
   (`policy.promotion-too-early`, red in CI). Their block is a one-cell promotion of each row, in
   `standards/naming/controls.tsv` and `policy/enforcement.tsv`, once `sh bin/policy-check.sh --promotion` allows it.
6. **A Harbor deploy still needs the operator**, as D-99 item 6 said: the gate, `gate_trust` and `deploy-raw` are unchanged.

## What this revises

- D-97 item 2 (a Harbor protected merge takes an AskUserQuestion "Yes"): a merge with `agent-review` takes none; the
  "Yes" stays for a deploy and for a protected merge with no review.
- D-99 item 1 (no question in repos whose ship.config protects nothing or requires agent review): now every repo.

## The trade-off

- An agent can land a change to the guards that limit it on its own review, as D-99 already allowed; the buffer is
  still item 6, since a merged Harbor change does nothing until the operator deploys it. The pipeline repos have no
  such buffer: their merge deploys.
- The cloud guard and the asked holds read the operator's yes from the session transcript (`floor_question_yes` in
  `bin/library-admission.sh`, the reading `admission-ask.sh` gives an ask rule), with the quoted command held to whole
  words, so a yes to one id or file is not a yes to a shorter one.
- The operator's "docs" are covered as far as their written mail drafts and memory files go. A Claude Docs or
  Drive document delete has no rule here; that is follow-up work, not covered.

## Consequences

- Off switches: a hold's control row in `standards/naming/controls.tsv` (`context.hold-draft-discard`,
  `context.hold-memory-delete`) set to shadow; the cloud guard's row (`cloud-soft` and its kin) set to shadow; the
  gate exclusion goes with a recompose of the confinement. Push review: `touch ~/.local/state/harbor/push-review.off`.
- Nothing changes on the box until the operator deploys: the floor (`harbor deploy --live`) for the packs and the
  cloud guard, and `sudo sh bin/deploy-confinement.sh` for the exclusion once the retry is closed.
- Harbor's own merges stay with the operator until they add the App as a pull-request bypass actor of the
  `agent merge wall` ruleset, as `docs/design/approval-gate.md` already says; the App cannot change that ruleset.
