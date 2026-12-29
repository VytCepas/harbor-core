---
kind: decision-record
status: accepted
alias: D-103
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 ("inject design routes")
owner: harbor#1833
---

# The design-quality routes arrive at the tool call, born warn

## Context

The routing bench (2026-12-20, Haiku, the installed settings) saw the routes for a concrete named act taken every time and
the design-quality routes taken 0 of 3: skill-catalog, `harbor find`, audit-review-fanout, audit-claims, lint-module-shape.
The quality bench saw library reuse 0.00 in every arm for the same reason. E6 measured a route injected at the tool call
at 4/4 against 0/4 as standing text. The operator, 2026-12-20, chose to inject them.

## Decision

1. `route-module-shape`: a write to an existing source file of 400 or more lines names `lint-module-shape --seam` and
   `harbor find`.
2. `route-check-before-done`: a commit, push or PR open, read against the session transcript, names the check not run since
   the last edit (and audit-claims), and on a push or PR open the review not run (audit-review-fanout).
3. Both are born warn (`context.route-module-shape`, `context.route-check-before-done`). A person promotes a row to block.
4. The bench gains arms that run as the operator does (auto permission mode, no test-running prompt suffix, a Sonnet
   tier) and the scorer `verified_before_done`, so the effect of 1 and 2 is measurable.

## Consequences

- No hook runs on a reply, so "about to claim done" is reached at the commit or push, not at the final message.
- Library-first and the new-script note stay with their own packs.
