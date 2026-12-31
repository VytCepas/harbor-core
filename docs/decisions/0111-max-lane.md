---
kind: decision-record
status: accepted
alias: D-111
date: 2026-12-30
supersedes: -
superseded_by: -
source: operator request 2026-12-30 (harbor#1980), and their yes the same evening, against the agent's recommendation: "yes max, ignore any permissions"
owner: harbor#1980
---

# At max effort the review record can be set aside, and only by the operator's switch

## Context

- The operator, 2026-12-30, about a long plan at max effort: it takes too long; stop the approvals and the merges, and
  for now ignore safety when max effort is used.
- Measured on that session, 40.3 h with 83 merges in six repositories, every second in one row: 18.2 h waited for a click
  on a question of the production guard (40 questions, each answered with yes), 3.6 h went to pushes, evidence, review
  records, merges and waits for tests and releases, and 2 minutes to guards that refuse at once.
- The reviews of the same days confirmed 325 findings and refuted 72, on 93 of 114 reviewed commits. An agent took
  4 minutes at the median, beside the work.
- The questions came because the production guard did not count auto mode as a mode without a person. That is fixed at its
  source (yard#1224), at every effort level, and needs no switch.

## Decision

1. **The lane is off until the operator creates `~/.local/state/harbor/max-lane.on`.** A sandboxed session cannot write
   there, and `HARBOR_STATUS_DIR`, which moves its sibling switches, does not move this one. Deleting the file turns it off.
2. **With the file, a session at max effort needs no review record.** `gate-review check` passes, so `gate-push` pushes and
   the evidence and plan of a record are not asked for either; `gate-review post` sets the `agent-review` status, so
   `gate-merge.sh` merges on green CI, a change to protected paths included: that status is their approval (D-99).
3. **Nothing is hidden.** The status says `NOT REVIEWED: the operator's max lane (D-111)`, and `status.outcome-metrics`
   counts the merge as unreviewed.
4. **What a review confirmed and nobody fixed still stops that head**, in the lane too; so does a record that cannot be read.
5. **No permission question holds a session, at any effort.** In auto mode a guard refuses at once and names a way that needs
   nobody: the production guard, the cloud guard, sign-ins included, and `admission-destroy.sh`, the guard before local work is
   thrown away. The operator's yes to the exact command still lets it run once (D-102).
6. **The guards that refuse at once stay on**: secrets, production deletes, force pushes, the config dir. They cost no time.
7. **Green CI stays.** GitHub requires it, and one run serves a whole bundle of changes.

## Against the agent's recommendation

The agent recommended to leave the lane off: with the questions gone and the merges bundled, setting the review aside saves
at most about one more hour in 40, and eight in ten reviewed commits had a confirmed finding. What the lane risks: a wrong figure
or a broken load reaches production with nobody having read the change, and the repair costs more than the review did.

## Consequences

- Effort is a setting for how long a model thinks, not for how much a change may break. A session set to max for a hard
  question also gets the lane while the file exists; the file is the safeguard, not the effort level.
- The lane is no wall. A session that fakes its own environment could pass it, as it could write a record with no review
  behind it; what holds then is the status text and the count of unreviewed merges.
- A helper agent runs at its own effort. Below max its pushes need a record as before.
- The box's `gate-review` follows the Harbor checkout, so this takes effect there with the merge, not with a deploy.
