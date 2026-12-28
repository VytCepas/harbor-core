---
kind: decision-record
status: accepted
alias: D-101
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (AskUserQuestion round on harbor#1833, decisions 2 and 3)
owner: harbor#1833
---

# The constitution carries only what nothing else enforces, and push, merge and cleanup need no operator

## Context

Measured on 2026-12-20 with `sh bin/context-budget.sh`, in a Harbor worktree:

- A fresh session spent 51,264 B before the first word, 98% of the 52,000 B ceiling. The box `CLAUDE.md`
  (`policy/constitution.md`) was 17,060 B and 2,771 words, the largest single row.
- About 43% of those words were enforced elsewhere (a hook, a lint, a skill description, the moment index),
  repeated, or default behaviour (yard review `21-harbor-context.md` §2). The 269-word "When you change Harbor
  itself" section loaded in every repo.
- The text leaned on emphasis: about 87 bold spans and an all-caps tier label. Anthropic's prompting guidance for
  current Claude models says emphatic wording makes them overtrigger.
- The staged `MEMORY/TELOS/{TELOS,GOALS,BELIEFS}.md` and `MEMORY/IDENTITY.md` (12,706 B) would take the session to
  123% if injected at start.
- The asking rules made every push, merge and branch delete a question or a pasted command. The operator: they do
  not read these and it costs them time; ask only before deleting important production tables, their documents or
  memory.

## Decision

1. **The constitution keeps only what a model cannot see from code and what nothing reaches at the moment of use.**
   2,771 → 1,499 words, 17,060 → 9,322 B. Bold is kept only on each clause's lead, because that lead is the clause's
   anchor in `policy/clauses.tsv`. The all-caps tier label goes. The five constitutional rules stay as a list in the
   opening paragraph, since that list decides what holds inside a governed repo.
2. **Harbor-development rules load from Harbor's `AGENTS.md`**, not the box file. Their rows take binding
   `repo:harbor`. `bin/policy-check.sh --census` finds a `repo:harbor` lead in `AGENTS.md`, and flags one that comes
   back into the constitution (`policy.clause-wrong-file`). `--deployed` stops asking the box file for them.
3. **Asking:** push, merge and branch or worktree cleanup need no operator question or pasted command. Ask before
   deleting important production tables or data, the operator's documents or written content, or memory, and before
   a Harbor deploy. The guards on force-pushing a default branch and similar destruction stay. The text is
   mechanism-neutral; the floor changes that make it true are stream C's (harbor#1833). Until then ops.13 is
   `judgment`: `context.hold-push` still holds a raw push for a licence question, the opposite of the clause, so it no
   longer counts as the clause's control; `context.hold-branch-delete` stays on ops.14 for branches the session did
   not create, and stream C narrows it to spare merged ones. This revises D-97 and D-99 in part: their asks about
   pushes and merges go; D-99's Harbor deploy gate stays.
4. **TELOS, GOALS, BELIEFS and IDENTITY load on demand, never at session start.** The moment-index row for the
   `telos` skill ("need the operator's goals, beliefs, mission or identity") names the files, and the box's
   `INDEX.md` carries it once the skills are deployed. The skill stays `disable-model-invocation: true`. The
   memory-injection plan ("D" in `bin/context-budget.sh`) is rejected for these files, so `context-budget.sh` lists
   them as on demand and prints no projection of their injection.
5. **A retired clause's row and its enforcement pairs are deleted**, never reused, and this record names what took
   each over. Before this record, the registers said a retired clause keeps its row, but no mechanism let a row exist
   without prose.

## Where each cut line went

Clause ids are `policy/clauses.tsv` ids. "Enforced by" names the check that reaches the moment of use. "Folded" means
the text moved into another clause, whose row keeps the id.

| Clause (old lead) | Now | Enforced by, or why redundant |
|---|---|---|
| pre.3 Look it up first. | retired | `context.index-first` (PreToolUse, once per session) names the moment index at the first tool call |
| n1.4 Every element of the response is computable from this turn | retired | redundant: no hook-filled response field exists (`absent-by-decision.md`) |
| n2.5 A source that exists is not a source that supports the claim | folded into n2.2 | text kept in №2 rule 2 |
| n2.8 Appearance is not existence | folded into n2.6 | text kept in №2 rule 5 |
| n2.10 A test that cannot fail is worse than no test | retired | moment-index row "fix a bug or add behaviour" → `test-strength`; `check.rule-health --proof`; text in `verification-expanded.md` |
| n2.12 Your own team's documents are claims too | folded into n2.3 | text kept in №2 rule 3 |
| n2.13 An answer that decides something gets a second reader | retired | ambient `audit-claims` description plus its moment-index row; text in `verification-expanded.md` |
| n3.5 When in doubt, don't. | folded into n3.1 | text kept |
| crit.2–crit.6 (say what is wrong, name the alternative, then do the work, say so, materiality) | folded into crit.1 | text kept as one paragraph |
| ctx.1 Many skills are hidden from your listing | retired | `skill-catalog` ambient description ("the only route to them"); `skill.book-current` |
| ctx.2 The memory index is PARTIAL, and the store is searchable | retired | the header of `MEMORY.md` itself, loaded every session; moment-index row 1 (`memory <terms>`) |
| ctx.6 An investigation ends at a reproduced mechanism | folded into n2.9 | text kept in №2 rule 7 (now constitutional strength) |
| ctx.7 Look it up in the skill-catalog before choosing how | retired | `skill-catalog` ambient description triggers on choosing a tool, script, model or method; moment-index last row |
| ops.2 Tests and CI have one box-level guide | retired | `context.route-test-run`, `context.suite-run-through-runner`; moment-index row "run the tests" |
| ops.4 Markdown for prompts and docs | retired | redundant: model default |
| ops.12 No AI-attribution trailers | retired | `git.no-ai-attribution`, `git.commit-message-no-ai-attribution`, `lint.pr-no-ai-attribution` (commit and PR) |
| pre.1, fix.1–fix.9, deg.2, mod.1–mod.3, idl.1–idl.2, ops.1 (When you change Harbor itself) | moved to `AGENTS.md` | binding `repo:harbor`; `bin/policy-check.sh --census` reads their leads there |
| "If the environment looks wrong, read before acting" (no row) | cut | redundant: `docs/how-to/handover.md` and the repo's `CLAUDE.md` load or are named elsewhere |

Re-worded leads (the row followed, same id): n2.1, n3.2, n3.3, n3.4, n4.4, n5.1, n5.2, crit.1, ops.6, ops.9, ops.10,
ops.11, ops.13, deg.1. Most were "Never …" leads turned into the action to take. ops.6 and ops.13 changed meaning
(decision 3). In the moved set, pre.1, fix.2, fix.4, fix.5 and fix.7 take the wording `AGENTS.md` already used.

## The trade-off

- Each retired clause now depends on its mechanism reaching the moment. A disabled hook or a skipped moment-index
  read takes the rule with it. Before, the prose was a second net. Measured on one sample: the classification is the
  yard review's judgment, not an ablation (review C2, C16).
- Folding ctx.6 into n2.9 raises it from policy to constitutional strength.
- A Harbor-development session started from a directory outside Harbor gets `AGENTS.md` only when it reads files in
  Harbor. The constitution keeps a one-line pointer for that case.
- With no ask before a push or merge, a wrong change lands on the review fan-out and CI alone. In Harbor a merged
  change still does nothing until the operator deploys it. A pipeline repo's merge deploys to production.

## Consequences

- `sh bin/context-budget.sh`, Harbor worktree cwd: 51,264 B (98%) before → 43,938 B (84%) after, measured with
  `CLAUDE_CONFIG_DIR` pointed at a copy of the config dir carrying the new constitution. From `~/port`: 41,714 B (80%)
  → 33,976 B (65%). The core ratchet goes 20,916 → 12,990 B (`registries/context-ratchet.tsv`).
- Nothing changes on the box until the operator deploys: `sh bin/deploy.sh --only constitution` (the box
  `CLAUDE.md`) and `--only skills` (the installed `INDEX.md` with the telos row).
- Falsifier: a transcript sample after deployment in which a retired clause's behaviour regresses while its named
  mechanism did not fire.
