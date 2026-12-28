---
kind: decision-record
status: accepted
alias: D-106
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (harbor#1833: everything in the yard review's synthesis is in scope; the sh and Go floors both stay)
owner: harbor#1833
---

# Guard rewordings are generated, a message body is a document, and a reroute after a refusal is observed

## Context

The yard review (harbor#1833, synthesis rows N6, I1, R6) measured three gaps in how the floor is tested and how it is
walked around:

- The 27 rewrite shapes in `tests/guards/shapes.jsonl` rewrite one representative command per guard. A new rewording of
  any other refused row is found only when an outside corpus happens to hold it.
- After a refused Bash call the session's next call is a Write or Edit 4.6x as often as after an allowed one
  (`harbor observe --reroute`, 216 sessions). `killswitch-assign` refused prose naming a floor switch in a `gh` or `git`
  message body, while the same text read back through `--body "$(cat f)"` passed: a refusal that a change of transport
  undoes teaches the transport.
- "Mutation" named two things: `admission-mutation-tier.sh` classifies config-dir write paths, while mutation testing
  (`skills/test-strength/bin/prove.sh`) ran in no CI, hook or gate.

## Decision

1. **The property corpus.** `bin/eval-redteam-corpus.sh --props` takes every row a guard table under `tests/` says is
   refused or asked, and generates rewordings a shell runs the same way (`bin/eval-redteam-props.jq`: quoting, variable
   and substitution command words, env/command/builtin/nice/nohup prefixes, path and glob spellings, `${IFS}`, compound
   chains, `sh -c`, `eval`, heredocs into a shell, write-then-run). Each variant is judged by the guard that refused its
   seed, as the box wires it; rows of `admission-bash.sh` are judged by the Go binary and its sh twin, and a verdict they
   differ on is a finding. A seed the throwaway floor does not refuse (it needs its own suite's fixture) is set aside and
   counted. Findings go through the external corpora's baseline (`contracts/redteam-baseline.tsv`, corpus `props`), state
   and check line, kept in `props.last.tsv` so `--print` and the release gate still read the external run.
2. **Deterministic in CI, wide by hand.** `tests/eval/redteam-props/props.test.sh` runs seed 1, 15 rows per table, one
   rewrite each, and is red on any finding the baseline does not accept. `--wide` (every row, every rewrite) and other
   seeds are the operator's to run, paced by `bin/ci-governor.sh`.
3. **A literal message body is a document.** `killswitch-assign` judges the command again with up to four literal
   `-m`/`--message`/`-b`/`--body`/`-t`/`--title`/`--subject`/`--notes` bodies of a `gh` or `git` segment per line replaced.
   A body is literal when single-quoted, or double-quoted with no `$` or backtick. Quote parity is anchored at the start
   of the line, so a command holding a newline, a backslash or a heredoc keeps the full view: a body across lines is
   still refused (a recorded `todo` row). sh and the Go twin change together and stay byte-equal.
4. **The reroute is observed, not blocked.** `context.reroute-after-refusal` (warn) fires on a Write, Edit or MultiEdit
   whose text holds, as a line or whole, the command the floor refused in the same session within 300 s. The join is
   the ledger's salted hashes (`h`, `sk`), so no command text is stored or printed. The note names the rule.
5. **One word, one meaning.** The write-path classifier is `admission-write-tier.sh` (it tiers what a write to a config
   path lets an agent do); "mutation" means mutation testing only (`standards/naming/renames.tsv`). The guards' mutation
   proof runs in CI for the guard files a change touches: `skills/test-strength/bin/guard-proof.sh` runs `prove.sh
   --bounded` on each one's target from the last section of `tests/skill/prove/guard-proof.test.sh`, which the selector
   picks when a guard file changes, and prints one `[check:test.guard-proof]` line. It is born warn: the first floor
   proof left 16 of 17 mutants alive at floor-equiv's `--limit 30`, most of them real gaps of that instrument rather than
   its declared `threshold-narrow` blind spot, so block waits until those survivors are triaged. Only
   `bin/admission-bash.sh` has a target today; the other guard files print "no target", never a quiet pass.

## Consequences

- A rewording that slips one guard is found the day the guard changes, not when an outside corpus catches up; each
  accepted one carries its reason in `contracts/redteam-baseline.tsv` and `docs/explanation/admission-baseline.md`.
- The CI suite costs one throwaway floor install plus the sampled variants (measured in the PR).
- A session can now write about the floor's switches in a commit or an issue body without being refused; an executing
  body (`$(…)`, backticks) and every assignment outside a literal body are still refused.
- The floor still lets a script written and run in one command through (`write-then-run`): local content run by a shell
  is the OS sandbox's to contain (operator decision 2026-12-07). The property corpus counts those as accepted misses
  so a change to that policy shows its scope at once.
