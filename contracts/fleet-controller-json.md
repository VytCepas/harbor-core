# `--json` output seam (L2 Fleet → L0 Helm)

Helm's statusline (**L0-5**), OBSERVABILITY FLEET section (**L0-6**), WORK log (**L0-7**), and the Pulse fleet tile (**E2**) all consume orchestrator `--json`. A field rename would otherwise break Helm at runtime, in a different repo, with no failing test.

## Consumed verbs (each needs a versioned JSON Schema + golden fixture)
- `projects-orchestrator snapshot --json` → the fleet board (health / branch / ci / tests / drift / cost / running). **Consumers read this from a cache file, never live per statusline tick** — `_cmd_snapshot` fans out a full-fleet scan per invocation (REVIEW F6).
- `projects-orchestrator events --json --since <cursor>` → guard/usage events
- `projects-orchestrator audit --json --digest` → governance deltas (new / resolved)
- **Cost** → sourced from `snapshot --json`'s existing cost field (**unmetered ≠ 0**). `[!]` Corrected 2026-07-23 (REVIEW F4): **no `cost` subcommand exists** (`__main__.py` specs list has no entry; `cost.py` is an internal render helper) **and `work --list --json` is explicitly disabled** (`json_flag=False`). A standalone `cost --json` is NET-NEW scope in OC-1 — build it only if the snapshot field proves insufficient, and freeze it here first.

## Contract rules
- Each schema carries its version (**`x-schema-version`**); of the payloads only the audit digest repeats it, as `schema_version`.
- **Producer** (orchestrator repo) ships the schema + golden fixtures + a producer-side test that the emitted JSON validates.
- **Helm vendors** the schemas and runs a freshness check exactly like the descriptor seam.
- **Exit codes are part of the contract** (never-raise; nonzero-without-json ⇒ Helm degrades to `fleet: unknown`).
- **Additive-only** within a version; a breaking change bumps the version and lands lock-step.

_Owner: **OC-1** (fleet). Consumers: L0-5 / L0-6 / L0-7 / E2 (helm)._

## Measured state — 2026-12-25

- **Fleet ships** `schemas/snapshot.v1`, `events.v1`, `audit-digest.v1`, `audit-v1` and `watch-v1`. `snapshot --json`
  is a bare array.
- **Harbor holds a copy** of what it reads, the snapshot, audit and watch schemas
  ([schemas/](./schemas/)); `check.seam-fresh` compares each with Fleet's ([seams.tsv](./seams.tsv)). No events copy:
  add one with its reader.
- **The cache** is written by the manual `harbor run status.fleet-pass`, not on a timer. A tool that acts on the list
  takes it only when under 1 h old, else asks Fleet (`fleet_list`, `bin/library-fs.sh`).
- **Readers degrade on shape, not on types:** an invalid cache renders `fleet: unknown`
  (`tests/status/statusline/fleet.test.sh`); a well-formed array with wrong field types is not caught.
