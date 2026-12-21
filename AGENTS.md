# harbor

This box's own governance floor, guards, lint, context architecture and the access-card checker; the register itself is private.

Canonical instructions for **all** coding agents (and humans pairing with
them). Claude Code reads [CLAUDE.md](CLAUDE.md), which imports this file.

## Start here

- The constitution is already in your context: [policy/constitution.md](policy/constitution.md) is installed as the box `CLAUDE.md` (`harbor constitution`). Edit the source, never the installed copy.
- A repo carrying `.agents/config.yaml` is governed: its own rules win except the five, and only the guards [contracts/marker.md](contracts/marker.md) lists stand down. The other contracts are indexed in [contracts/README.md](contracts/README.md).
- Current state is `docs/how-to/handover.md`; counts are generated (`harbor status`). Neither ships in the exported core (`contracts/layers.tsv`).
- Names come from registers, not taste: `sh bin/lint-name.sh` decides, [standards/naming.md](standards/naming.md) explains.
- Access cards say how to reach each system and as whom; the format is [contracts/access-card.md](contracts/access-card.md), the cards are private (`$PORT_ROOT/harbor-private/access/`), and `harbor access` reads them.
- Adopting Harbor in an organisation (three repos, setup order, releases): [docs/how-to/adopt.md](docs/how-to/adopt.md).

## Key rules for agents

- **Precedence — `context: repo`** in [`.agents/config.yaml`](.agents/config.yaml). Scoped, not total: the five constitutional rules never yield. A stand-down happens only where [contracts/marker.md](contracts/marker.md) lists it, and a guard stands down only to a repo guard that is actually wired.
- **Verify the premise before you plan against it**, and show tool evidence before claiming done (CONSTITUTION №2).
- **Lint and suites** — run `sh bin/lint-conventions.sh` and the suite for each file you touch, and name each one you ran.
- **Commits** — `type(family): …` with a `Refs:` trailer. No AI or Co-Authored-By trailers (lint C2).

## Rules for changing Harbor

These load in Harbor sessions only, not from the constitution (D-101). Each bold lead here, the Don'ts aside, anchors a
`repo:harbor` row of `policy/clauses.tsv`. The cases behind them: [docs/explanation/case-law.md](docs/explanation/case-law.md).

### The constitution's own text

**The rules there are abstract; their cases are law.** No rule carries a date, a ticket, an absolute path or a
workload's name: the case behind a rule goes in `case-law.md` under the section named for it, a workload's in its
pack. Lint `doc.constitution-abstract` fails on a specific that comes back. A clause's bold lead is its anchor: change
it and its `policy/clauses.tsv` row follows in the same commit. What is absent by decision rather than oversight:
[docs/explanation/absent-by-decision.md](docs/explanation/absent-by-decision.md). Provenance and delivery:
[docs/reference/provenance.md](docs/reference/provenance.md). Why the always-on critique and asking rules are shaped as
they are: [critique-expanded.md](docs/explanation/critique-expanded.md), [grilling.md](docs/explanation/grilling.md).

### Fix the system, not your notes

**Encode the fix in infrastructure, not in a note.** When something fails, put the fix where it structurally lives.
Incidents, exemptions and the layer map: [docs/explanation/doc-truth.md](docs/explanation/doc-truth.md). Wiring
checklist: [docs/explanation/wiring-new-capability.md](docs/explanation/wiring-new-capability.md).

- **Don't state a fact that lives somewhere else — derive it.**
- **A magnitude that decides something carries the command that derives it.**
- **A rule with no mechanism is a wish.**
- **A rule that says *every* or *no* derives its scope rather than implying it.**
- **A mechanism that does not reach the moment of use is the same wish with more machinery.** A fix of that kind can
  regrow: `sh bin/memory-route.sh` names the repos whose sessions load no memory today.
- **Every check and every notifier is registered, or it is not built.** Its entry in one registry per box says how to
  disable it; everything it emits carries the id of that entry. The operator must be able to retire an obsolete check
  without reading its source.
- **A finding has a destination, named before the thing that finds it ships.** The report shows the delta and the ages,
  not the census.
- **Prefer a harness memo last, not first.**
- **Encoding a fix is a human-gated act.** The system may observe and propose; it may not promote its own
  observations into a guard, a hold, a lint rule or `permissions.deny` without a person approving. Narrow,
  deterministic self-repair is exempt; changing a rule is not. The exemption is a list, not a judgement.

### Don'ts, each tried and measured

What went wrong and the evidence, per number: `docs/reports/rejected-approaches.md` (development checkout only).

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

**Depth, not count.** One adapter is a hypothetical seam; two is a real one: do not introduce a seam until something
actually varies across it. Over the line mid-task, record the split, do not do it there.

**A split needs a real boundary and at least two external callers.** A boundary being real is not the same as a
boundary being worth crossing, and conflating them is how a tidy-looking refactor makes a codebase worse. Reality: do
the boundaries follow the substance? Value: symbols with at least two external callers. A split needs both. Why:
[docs/explanation/modularity.md](docs/explanation/modularity.md).

**The mechanism is `bin/lint-module-shape.sh`** (`--seam <file>`): it derives the census per file and says whether a
split of that file is earned, so no number is stated here.

### Ideal-state prompting

**Every prompt you write — a skill, an agent brief, a workflow stage — states the ideal state, not the procedure.** Say
what done looks like as testable outcomes, name the constraints, hand over good tools, then trust the model to find how.

**Four kinds of "how" are legitimate and must never be cut:** safety gates, verified gotchas, tool contracts,
output-format contracts. Test for any other procedural line: *would a smarter model make this unnecessary?* Yes: cut
it. Why: [docs/explanation/ideal-state-prompting.md](docs/explanation/ideal-state-prompting.md).

### Language by layer

**Language by layer, not by decree.** The security floor is pure POSIX `sh`, or Go built on the box and held byte-equal to its sh twin; the trio is Python;
vendored skill-tools are TypeScript on Bun. Match the layer you are in.

## Tests and CI

- **Suites, locally:** `sh bin/test-suite-run.sh --select <suite-or-path>...` runs only the suites of the files you touched. A bare `--select` (the whole changeset) is CI's job: one `bin/` file selects ~111 suites, ~5,450 CPU-s (`HARBOR_TEST_CHANGED=bin/x.sh sh bin/test-suite-select.sh --list`), on a Mac whose suites take one slot at a time. Run it bare only when asked or when CI cannot (flags: `sed -n 2,17p bin/test-suite-run.sh`). Never a hand-rolled `xargs` loop over `contracts/suites.txt`: one ran nothing and reported green.
- **Lint:** `sh bin/lint-conventions.sh`.
- **A test that cannot fail does not count:** break what it guards, watch it go red, restore it. [`skills/test-strength`](skills/test-strength/SKILL.md) is the method.
- **Where CI runs:** a harbor PR is mirrored (`.github/workflows/public-ci.yml`, `bin/ci-mirror.sh`) to the public `harbor-core` repo, where governance CI runs on GitHub-hosted `ubuntu-latest` runners (`governance.yml` takes them on any public repo). `public-ci` is the required check (`contracts/required-checks.tsv`).
- **Sandbox:** a suite that clones the repo can fail inside the Claude sandbox only; rerun outside it before believing a red.
- **Shared CPU, shared sessions:** waiting on `bin/ci-governor.sh` is expected, and another session's run is never yours to kill. The rest: [docs/design/ci-tests-on-this-host.md](docs/design/ci-tests-on-this-host.md).

## Claude Code specifics

This section applies only when the agent is Claude Code. The floor's hooks are
installed on the box, not wired in this repo (see [contracts/hooks.md](contracts/hooks.md)).
