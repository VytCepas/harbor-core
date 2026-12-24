---
kind: decision-record
status: accepted
alias: D-107
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (fix everything the yard review found)
owner: harbor#1833
---

# Outcome metrics, CI cost and a middle review tier

## Context

The yard review (2026-12-20) found Harbor measures what its guards decide, not what the merged work turns into; CI cost
has no flake ledger and no list of its slowest suites; hook latency was never measured live; and review has two tiers
(protected: the full fan-out; everything else: the full fan-out too), so a docs change costs what a guard change costs.

## Decision

1. **`harbor observe --outcomes`** (`bin/status-outcome-metrics.sh`, check `status.outcome-metrics`, manual job) reports survival of
   merged lines (git blame at the base tip), revert rate, unreviewed-merge rate and injected notes per session. Each
   carries its deriving command in the tool's header. The destination is the findings channel: a red receipt that the
   daily `lint.findings` reconcile files as `check/status.outcome-metrics`.
2. **The flake ledger** (`bin/ci-cost.sh`, check `ci.flake-ledger`): every FLAKY label of `test-suite-run.sh` is also a row.
   `ci-cost.sh slow` lists the slowest suites with CPU-s; `ci-cost.sh plan` prints a split/skip plan for the suites over 100 s
   and applies nothing.
3. **A middle review tier** (`.agents/review-tiers.tsv`, `gate-classify.sh --tier`, `gate-review.sh tier`): protected paths keep
   the full fan-out, any other path gets one reviewer lens, docs-only changes need no lens and no record. The register is read
   from the default branch, so a head cannot lower its own tier. Its risk column is the vocabulary `contracts/risk-tiers.tsv`
   is written in. **It adds no operator step:** the operator's 2026-12-20 decision is that development merges run without
   them; this only lowers what an agent owes.

## Consequences

- A docs-only push no longer waits for a review record; code pushes still need one (one lens by the skill's tier note).
- Survival below the 75% research baseline, any unreviewed merge since D-99, a revert rate over 10% or a notes p50 over 15 per
  session turns the receipt red. The thresholds are env knobs (`HARBOR_STATUS_*`) and are to be re-set after a month of data.
- Off switches: `HARBOR_CI_FLAKE_LEDGER=off`; `~/.local/state/harbor/review-tier.off`; not running `harbor run status.outcome-metrics`.
- Nothing here changes until the operator deploys: the box's `gate-review` shim follows the checkout; `harbor deploy` installs the rest.
