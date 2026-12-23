---
kind: design
owner: @VytCepas
status: unreviewed
---

# Outcome metrics, CI cost, hook latency and the review tier (D-107)

Each number names the command that derives it; measured 2026-12-20 on this checkout unless said otherwise.

## Outcome metrics

`sh bin/admission-observe-report.sh --outcomes` (`harbor observe --outcomes`), or `harbor run status.outcome-metrics` for the receipt.

| Metric | Derive | First reading (30 days) | Research baseline |
|---|---|---|---|
| Survival of merged lines | `git blame --line-porcelain` at the base tip over each PR's added lines | 94.8% (96821 of 102129 lines, 60 PRs merged 2026-10-21..11-20) | agent changes ~75%, human ~85% (Anthropic) |
| Revert rate | `git log --format=%B` for `This reverts commit` | 0 of 60 PRs | none published; threshold 10% |
| Unreviewed merges | `gh api .../commits/<head>/statuses` (agent-review) and `.../pulls/<n>/reviews` | 3 of 60 PRs since D-99 (5.0%) | none; threshold 0 |
| Injected notes per session | `jq` over `guard-decisions.jsonl*`, g=inject, d≠shadow | 8.0 mean, p50 4, p95 5 (1436 notes, 180 sessions) | none; threshold p50 15 |

Limits, said once: "agent-written" is every merged PR (Harbor commits carry no AI trailer, lint C2); a renamed file stops counting
in survival, which makes it read low; survival is a high number here partly because most lines are tests and docs nobody rewrites,
so the trend matters more than the level.

## CI cost

`sh bin/ci-cost.sh slow`, `flakes`, `plan`. 600 suites, 13,154 CPU-s; 32 suites over 100 s hold 43% of it. The plan is a
proposal: split the three over 300 s (the member e2e pair and `standard/rename/sandbox-home`) into suites of at most 100 s,
keep suites with at most 20 trigger paths, narrow the trigger list of the rest.

## Hook latency

`sh bin/eval-hook-latency.sh hooks --runs 5` under `ci-governor.sh run`, against `contracts/hook-latency.tsv`: 53 ok, 0 over
budget. A Bash call runs 14 hooks (10 PreToolUse, 4 PostToolUse): summed p50 3.66 s, summed p95 4.91 s if run one after another
(an upper bound; the slowest single hook is `admission-bash.sh`, p50 1156 ms). Measured on a temp install, warm, not in a live session.

## The review tier

`sh bin/gate-classify.sh --tier . <paths>`; register `.agents/review-tiers.tsv`. See D-107.
