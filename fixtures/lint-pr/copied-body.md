**What:** Refs #1833. quality bench runs as the operator does (auto mode, no test-running suffix, Sonnet arms), a `verified_before_done` scorer, and two born-warn route packs for the design routes.
**Touches:** evals/quality (config, session, metrics, scoring, quality.toml, tests); context-rules/user/route-module-shape.* and route-check-before-done.*; controls, suites registers; docs/reports/evals.md; docs/decisions/0103.
**Breaks:** nothing; old arms keep bypassPermissions and the suffix, old logs render with n/a. Packs add no start-up bytes (budget-ceiling advisory identical on main and here).
**Tested:** selftest 108 passed; route-design.test.sh 22 passed (red-proofs seen); full lint-conventions rc=0; 2 live `real` sessions on the final scorer (verified_before_done 1.0, correctness 1.0).
**BPN:** packs only act after the operator deploys Harbor; promoting a row to block is the operator's call.
**Merge:** lead, serially. Refs: #1833
