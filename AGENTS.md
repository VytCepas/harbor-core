# harbor

This box's own governance floor, guards, lint, context architecture and the access-card checker; the register itself is private.

Canonical instructions for **all** coding agents and the humans pairing with them; Claude Code reads it through [CLAUDE.md](CLAUDE.md).

## Start here

- The constitution is already in your context: [policy/constitution.md](policy/constitution.md), installed as the box `CLAUDE.md` (`harbor constitution`). Edit the source, never the installed copy.
- A repo carrying `.agents/config.yaml` is governed: its own rules win except the five, and only the guards [contracts/marker.md](contracts/marker.md) lists stand down. Other contracts: [contracts/README.md](contracts/README.md).
- Current state: `docs/how-to/handover.md`; counts: `harbor status`; neither ships in the exported core (`contracts/layers.tsv`). Names: `sh bin/lint-name.sh` decides, [standards/naming.md](standards/naming.md) explains.
- Access cards (how to reach each system, as whom): `harbor access`; format [contracts/access-card.md](contracts/access-card.md). Adopting Harbor in an organisation: [docs/how-to/adopt.md](docs/how-to/adopt.md).

## Key rules for agents

- **Precedence — `context: repo`** in [`.agents/config.yaml`](.agents/config.yaml). Scoped, not total: the five constitutional rules never yield, and a guard stands down only where [contracts/marker.md](contracts/marker.md) lists it and a repo guard is actually wired.
- **Lint and suites** — run `sh bin/lint-conventions.sh` and the suite for each file you touch, and name each one you ran.
- **Commits** — `type(family): …` with a `Refs:` trailer. No AI or Co-Authored-By trailers (lint C2).

## Rules for changing Harbor

These load in Harbor sessions only (D-101). Each bold lead here, the Don'ts aside, anchors a `repo:harbor` row of
`policy/clauses.tsv`; the cases behind them: [docs/explanation/case-law.md](docs/explanation/case-law.md).

### The constitution's own text

**The rules there are abstract; their cases are law.** No rule carries a date, a ticket, an absolute path or a
workload's name: the case goes in `case-law.md` under the rule's section (lint `doc.constitution-abstract`). A clause's
bold lead is its anchor: change it and its `policy/clauses.tsv` row follows in the same commit. Background:
[absent-by-decision](docs/explanation/absent-by-decision.md), [provenance](docs/reference/provenance.md),
[critique-expanded](docs/explanation/critique-expanded.md), [grilling](docs/explanation/grilling.md).

### Fix the system, not your notes

**Encode the fix in infrastructure, not in a note.** Put the fix where it structurally lives:
[doc-truth.md](docs/explanation/doc-truth.md), [wiring-new-capability.md](docs/explanation/wiring-new-capability.md).

- **Don't state a fact that lives somewhere else — derive it.**
- **A magnitude that decides something carries the command that derives it.**
- **A rule with no mechanism is a wish.**
- **A rule that says *every* or *no* derives its scope rather than implying it.**
- **A mechanism that does not reach the moment of use is the same wish with more machinery.** `sh bin/memory-route.sh`
  names the repos whose sessions load no memory today.
- **Every check and every notifier is registered, or it is not built.** Its registry entry says how to disable it, and
  everything it emits carries that entry's id: the operator retires an obsolete check without reading its source.
- **A finding has a destination, named before the thing that finds it ships.** The report shows the delta and the ages,
  not the census.
- **Prefer a harness memo last, not first.**
- **Encoding a fix is a human-gated act.** The system may propose; promoting its own observation into a guard, a hold,
  a lint rule or `permissions.deny` needs a person. Narrow, deterministic self-repair is exempt, by a list.

### Don'ts, each tried and measured

Evidence per number: `docs/reports/rejected-approaches.md` (development checkout only).

- **Don't rely on standing text or a pointer to route an agent** (DE-41, DE-43). Name the tool at the moment of the call.
- **Don't word a catalog row by Harbor's own cases** (DE-42). Use the plain situation.
- **Don't answer an irreversible act with a note** (DE-44), **or let a note silence a hold** (DE-51).
- **Don't send operator text or a question to a run nobody attends** (DE-46).
- **Don't edit a shell script in place while anything may run it** (DE-47). Temp file, then `mv`; or the Edit tool.
- **Don't use `$(dirname …)` in a script a hook runs** (DE-48). Use `${0%/*}`.
- **Don't decide ownership by a file name** (DE-49), **or match a secret with no boundary before it** (DE-50).
- **Don't finish a fan-out without diffing each shared register against main** (DE-52).
- **Don't answer from Harbor when asked in another repo** (DE-53). Refuse and say so.
- **Don't let a verdict run code from what it judges** (DE-54).
- **Don't trust a Mac-only green for awk or the floor** (DE-55). Run the suite in the Linux runner image first.

### Module shape

**Depth, not count.** One adapter is a hypothetical seam; two is a real one. Over the line mid-task, record the split,
do not do it there.

**A split needs a real boundary and at least two external callers.** Both, not either:
[modularity.md](docs/explanation/modularity.md).

**The mechanism is `bin/lint-module-shape.sh`** (`--seam <file>`): it says whether a split of that file is earned.

### Ideal-state prompting

**Every prompt you write — a skill, an agent brief, a workflow stage — states the ideal state, not the procedure.**
Testable outcomes, constraints and good tools; then trust the model.

**Four kinds of "how" are legitimate and must never be cut:** safety gates, verified gotchas, tool contracts,
output-format contracts. Any other procedural line a smarter model would not need goes:
[ideal-state-prompting.md](docs/explanation/ideal-state-prompting.md).

### Language by layer

**Language by layer, not by decree.** The security floor is pure POSIX `sh`, or Go built on the box and held byte-equal to its sh twin; the trio is Python;
vendored skill-tools are TypeScript on Bun. Match the layer you are in.

## Tests and CI

- **Suites:** `sh bin/test-suite-fast.sh` for your changes (`--plan` to preview), `sh bin/test-suite-run.sh --select <suite-or-path>...` for named ones; a bare `--select` is CI's job. Never a hand-rolled loop over `contracts/suites.txt`: one ran nothing and reported green. Flags, where CI runs, shared CPU: [docs/design/ci-tests-on-this-host.md](docs/design/ci-tests-on-this-host.md).
- **A test that cannot fail does not count:** break what it guards, watch it go red, restore it ([`skills/test-strength`](skills/test-strength/SKILL.md)).
- **Sandbox:** a suite that clones the repo can fail inside the Claude sandbox only; rerun outside it before believing a red. Waiting on `bin/ci-governor.sh` is expected; another session's run is never yours to kill.

## Claude Code specifics

The floor's hooks are installed on the box, not wired in this repo ([contracts/hooks.md](contracts/hooks.md)).
