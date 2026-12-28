---
kind: decision-record
status: accepted
alias: D-110
date: 2026-12-25
supersedes: -
superseded_by: -
source: operator decision 2026-12-25, harbor#1427
owner: harbor#1427
---

# Labels keep the names in use

## Context

- D-30 made every label `<axis>:<value>`, so `label-axes.tsv` held a new name beside each label in use, and the label sync
  planned a rename in every governed repo (2 to 13 each, 2026-12-25). None was applied.
- Issues, scripts and workflows in those repos read the names in use: `bug`, `tech-debt`, `P0-critical`, `theme:*`.
- Operator decision, 2026-12-25: change the register to the names already in use instead of renaming labels on GitHub.

## Decision

1. **The register names a label as GitHub carries it.** `label-axes.tsv` has one name per label and no second-name column, so
   the sync has nothing to rename. This revises the label half of D-30 and the `type:`, `priority:` and `P0-critical` part of D-50.
   Issue titles (D-30) and `area:<local term>` (D-50) stand.
2. **The axis is a column, not part of the name.** Axes, cardinality, globs and meanings stay; the family axis is the theme axis,
   and no `family:` label is derived from `terms.tsv`.
3. **A row is `ok` or `local`.** `ok` is the standard's own set, created in a repo that lacks it. `local` is accepted where a repo
   carries it and never created in another: `epic`, `P1-high`, `area:*`, GitHub's own defaults.
4. **`status:*` stays retired, except `status:needs-info`.** The issue's own state or a `blocked:*` label carries the rest.
   `status:needs-info` is in use: Yard's scaffolded issue workflow sets it and its pull-request check reads it, so it is `local`.

## Consequences

- `bin/lint-name.sh --check label <name>` judges a name against the register (`name.label`, born `warn`).
- The sync only creates `ok` labels and, with `--remove-retired`, removes retired ones. Renaming a label needs a new decision.
- harbor#1427 condition 1 loses its renames, and harbor#978 condition 4 (no label without a `:`) no longer applies.
- Falsifier: the sync plans a rename, or `--check` reports a label that a repo's open issues carry and no retired row names.
