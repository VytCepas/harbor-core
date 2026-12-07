---
kind: decision-record
status: accepted
alias: D-96
date: 2026-12-06
supersedes: -
superseded_by: -
source: operator decision 2026-12-06
owner: harbor#456
---

# Every merge removes that PR's own worktree and branch, whether or not its session is still there

Amends `housekeeping.clean`'s line "nothing scheduled ever passes --apply": one event rule now does, scoped to the
merged PR's own RECLAIM row.

## Context

- The post-merge cleanup was one ask in the `session-state` Stop hook of the session that OPENED the PR, run on that
  agent's `[cleanup-ok]`. A PR merge is server-side, so the ask could only fire on a later turn of that session.
- Measured 2026-12-06 from the event bus and the session records: 124 PRs got `pr.merged` from 2026-11-29 to
  2026-12-06, and the last `session-cleanup` run was 2026-11-28. 109 of the 124 opening sessions never had another
  turn after the merge; 10 did, but the ask reads only the last two day files of the bus and their `pr.opened` was
  older; 5 were in a `waiting-agents` turn, which skips the ask by design. The sweep that afternoon held 114 rows.
- Operator decision, 2026-12-06: clean up on every merge, chosen over widening the ask (still needs the session back)
  and over leaving it to the sweep batches.
- The full sweep is a manual job since 2026-12-05 (harbor#1689: only a job of at most 1 CPU-second and 64 MB runs by
  itself; `housekeeping.clean` measured over 64 CPU-s). Running it on every merge would undo that, so the operator
  chose, the same day, to scope the merge run to the one PR instead of making the full sweep an exception.

## Decision

1. **A default preset `event.merge-cleanup`** fires `bin/session-cleanup.sh` on every `pr.merged` (debounce 300 s per
   PR, at most 6 an hour). The handler starts its run detached and returns, so a slow GitHub read never holds the
   dispatcher, which runs one handler at a time.
2. **That PR only, unchanged predicates.** It runs `housekeeping-clean.sh --pr <owner/repo#N> --apply --live`: one
   `gh pr view`, the repo whose origin is that slug, and the worktree whose branch is that PR's head, judged by the
   `finished-worktrees` predicate. Clean, merged with every commit, no live session and no install link: the
   worktree and its local branch go. Anything else is a row it leaves. No other class, repo or PR, no re-record of
   the sweep count, never a remote branch, never `--force`. The pid file keeps runs from overlapping.
3. **The session ask stays** for a session that is still there; on its `[cleanup-ok]` it runs the full RECLAIM pass,
   as before.

## Consequences

- A merged PR's own worktree and branch go within minutes of the merge (the status tick that sees the merge runs
  every 300 s). The sweep count is refreshed only by `harbor run housekeeping.clean`, so `🧹N` can read high until
  then; landed branches with no worktree, empty session dirs and every DECIDE or RISK row still wait for that run. Remote branches still need each repo's
  `delete_branch_on_merge` (check `gate.repo-drift` reports the repos where it is off); closed-unmerged PRs stay
  DECIDE rows for the operator.
- Off: `harbor event on --off event.merge-cleanup`, or `touch ~/.local/state/harbor/cleanup-auto.off`, which stops
  both routes.
