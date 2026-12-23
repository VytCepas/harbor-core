---
kind: decision-record
status: accepted
alias: D-104
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (the yard review, "fix everything"), stream E of harbor#1833
owner: harbor#1833
---

# Done is agreed before the work and checked against evidence, at the turn, the subagent and the review

## Context

The constitution's top rule, never claim completion without tool evidence, had a detector and no teeth:

- `reply-shape` noticed a turn that wrote and cited no evidence, and told only the operator. Replayed over 7 days of real
  sessions it flagged 1136 of 1412 writing turns. A sample of 30 held 2 where a check would have helped: the rest were
  handoff notes, git bookkeeping, background waits and read-only commands its write test misread.
- A subagent's report, which a lead trusts, had no validator at all.
- "Done" was written by the builder after the code. `contracts/task-plan.md` held a free-text checklist; the `audit` role took
  "a done-when list" from whoever wrote the brief.
- A `gate-review` record was the session's word: no output, no exit code, nothing a second reader could re-open, and no
  measure of which review lens earned its cost.
- `proposal.sh list` had never shown a packet: nothing turned what the ledger observed into a proposal.

## Decision

1. **Validation rows at scope time.** A task plan created from 2026-12-21 carries `## Validation`, one row per outcome:
   a backticked command, `→`, what it must print. Without a row it is malformed (`status-tasks.sh list` names it, exit 1),
   and the template's placeholder row does not count. `status-tasks.sh validation <PLAN.md>` prints the rows. The `audit`
   role takes those rows as its input, never the author's summary.
2. **The done gate, at Stop and at SubagentStop** (checks `session.done-gate`, `session.subagent-done-gate`). One
   predicate (`reply-shape.sh --done-verdict`): the last code edit has no Bash, Agent or Task call after it, and the reply
   cites no command output, test result or diff and does not say the work is unverified. Block mode sends Claude, or the
   subagent, back once with the check to run; `stop_hook_active` stands it down on the continuation, so it never spends
   the harness's continuation cap. The evidence half of `reply-shape` moved into it; `reply-shape` keeps the length note.
3. **Born warn, because the measurement says so.** Replayed over 30 days of real transcripts (1312 code-edit turns, main
   and subagent): 12 flags, 3 of them compaction or cut-off boundaries rather than stops, and 8 of the 9 real stops false.
   Two exemptions drawn from those 8 (a reply of three words or fewer; "haven't run") leave 1 false of 2, in-sample and
   so optimistic. Both are over the 10% line the review set (F9). Block is a person's PR after 4 weeks of ledger fires
   with none accepted as false, as the controls register says of every new block. Each verdict is a ledger record
   (`session` / `done-gate`, `subagent-done-gate`), so that review has its data.
4. **A review record carries evidence** (check `gate.review-evidence`, born warn). `gate-review record --evidence <file>`
   needs a command with its exit code or a suite verdict, and keeps the file's digest, its copy and its red/green counts;
   `--plan <PLAN.md>` refuses evidence that misses a Validation row's command. Nothing runs a row from the plan (DE-54).
   `--lens <lens>=<confirmed>/<refuted>` logs each lens's verdicts; `gate-review lenses` sums them.
5. **The loop produces packets** (manual job `proposal.propose`). It reads the guard ledger and proposes one-cell mode
   edits: a warn check or admission row with a red proof, or a shadow row, that fired 5 times from 3 sessions with the
   first fire 28 days back and no override. At most 3 a run, built without touching the tree, written by
   `proposal.sh new --patch`. A person applies or refutes them; nothing applies itself.

## The trade-off

- The done gate's evidence test reads the reply's wording, which a rewrite satisfies. The transcript half (nothing ran after
  the edit) is a fact, the wording half is not; that is why block is not shipped on a predicate whose false rate is known
  to be high.
- A Validation row is ceremony on a small task. It is required only where a task plan already is: deep tasks that went
  through the scope round.
- The propose job's only "false" signal is an override record. A control can fire on correct work for weeks with nobody
  overriding it, so every packet's falsifier sends the reader to the fires before applying.
- None of this changes the box until the operator deploys it.

## Consequences

- `harbor run proposal.propose`, run on 2026-12-20 against the live ledger into a worktree, wrote 3 packets: `context.suggest-start` shadow to warn,
  `admission.ask-rule` and `admission.handover-shell` warn to block.
- After 4 weeks of done-gate records, the same job proposes its promotion if the numbers hold, or nothing if they do not.
