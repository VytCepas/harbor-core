---
kind: decision-record
status: accepted
alias: D-108
date: 2026-12-22
supersedes: -
superseded_by: -
source: harbor#1848 (the path written there); the merge of the PR that lands it is the decision
owner: harbor#1848
---

# A new control names the clause it serves, or says why it serves none

## Context

- A new control could ship without saying which rule it serves, and nothing reported it: `policy-check.sh --trace-up` prints
  one total and no lint ran it. The clause register therefore drifted from what is enforced.
- Most of the older controls are lints that serve no clause, so a backfill would be mostly reasons nobody reads.

## Decision

1. **A control new since the base is named in the `enforced_by` of the clause it serves, or has a row with the reason in
   `policy/unclaused.tsv`.** `policy-check.sh --trace-up --added [BASE]` judges it from the merge-base, so a control main
   already has is never the branch's finding. No base is exit 3, never a pass.
2. **The lint `policy.control-traced` runs it, born `warn`.** "Could not look" prints as an advisory and is not counted as red.
3. **The older controls are not backfilled**, and `controls.tsv` gets no `clause` column: it would store the same link twice.

## Consequences

- `warn` reports and does not stop a merge. Promotion is a person's edit after 28 days, as for every control.
- Naming a control on a constitutional clause changes that clause's row, so it needs `amendment:approved`. A row in
  `policy/unclaused.tsv` does not.
- Off switch: the mode cell of `policy.control-traced` in `standards/naming/controls.tsv`.
- Falsifier: a later PR adds a control that serves a clause, no register names it, and the lint is silent.
