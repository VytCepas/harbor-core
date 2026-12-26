# The `.helm-*` state files — which ones a session may write

Added 2026-09-27 for harbor#779. Every `.helm-*` name in `bin/` is one row of the
table below, and lint **F14** holds the table to the code in both directions: a
name in `bin/` with no row fails, and so does a row no file in `bin/` names. The
same rule checks that the three enforcement layers name every **integrity** row and
nothing else.

## The classes

- **integrity**: a reader on the floor's side trusts the content, so a session must
  not write it. Three layers refuse the write: guard-bash (every write verb the
  `SURFACE` rules model, through `FILES`), guard-selfedit (Write, Edit, MultiEdit)
  and the B1 deny list (`Edit(~/.claude/<name>)`, or `<name>/**` for a directory).
  The writer that owns it is a hook, an installer run from a terminal, or the
  operator. Hooks run outside the Bash tool, so the guards never see their writes.
- **cache**: the reader only displays or reports it, or a session writes it by
  design. It gets no per-file protection. The general harbor#280 rule still refuses
  a shell redirect anywhere in the config dir outside `MEMORY/` and `projects/`.
- **scratch**: the name never lands in a config dir. It is a temp file under
  `$TMPDIR`, a temp sibling renamed over its target, or a test string. It has a row
  only so F14 can tell it apart from an unclassified name.

## The table

Paths are relative to the config dir (`<cfg>`) unless they say otherwise.

| name | where | class | reader that trusts it | writer that owns it | why |
|---|---|---|---|---|---|
| `.helm-apiroute` | `<cfg>/.helm-apiroute/` | integrity | admission-api-route.sh: the accepted copy a reroute is judged against | admission-api-route.sh (PostToolUse and SessionStart hook) | A session that writes the accepted copy blesses its own API reroute (admission-api-route.sh:42). |
| `.helm-apiroute-allow` | `<cfg>/.helm-apiroute-allow` | integrity | admission-api-route.sh | the operator, by hand | A session that writes it allows the reroute it is about to make (docs/explanation/admission-baseline.md, guard-apiroute). |
| `.helm-approvals` | `<cfg>/.helm-approvals/` (`ledger.tsv`, `approved/<queue id>`) | integrity | the gate tools: the ledger is the record of every approval and unattended merge; the runner takes `--approved` only while its one-shot token exists (docs/design/approval-gate.md) | gate-approve.sh and gate-merge.sh append the ledger; gate-approve.sh writes and removes the token (harbor#1018) | A session that writes it forges an approval record, erases a refusal, or forges the click's token. |
| `.helm-ship` | `<cfg>/.helm-ship/` | integrity | deploy-fleet.sh (the ship runner, harbor#1128): the last deployed commit per repo, which decides what a deploy's change is, and the rollback record that stops a retry | deploy-fleet.sh, run by the operator or the runner's own schedule (harbor#1018) | A session that writes it moves a repo's deployed sha so a protected change looks already deployed, or erases a rollback so a red plan is applied again. Kept out of deploy's snapshot set on purpose: a restore must not roll back the record of the deploy it undoes. |
| `.helm-baseline` | `<cfg>/.helm-baseline` | integrity | none in `bin/` since baseline-pin was retired (harbor#765) | none | Kept protected, so this table removes no existing protection. The install standard's prune retires the file. |
| `.helm-context` | `<cfg>/.helm-context/<session_id>`, `<cfg>/.helm-context/instructions.seen`, `<cfg>/.helm-context/<session_id>.peers`, `<cfg>/.helm-context/<session_id>[.<agent_id>].labelled`, and `<cfg>/.helm-context/instr-manifest.cache` | integrity | `floor_engine_stand_down` in library-admission.sh, for worklog-push.sh and memory-harvest.sh; admission-integrity.sh (B8) reads `instructions.seen` to decide which drifted instruction paths it names as new (harbor#1390) | context-resolve.sh (SessionStart hook); admission-integrity.sh (SessionStart hook) writes `instructions.seen` and `instr-manifest.cache` (B8 reuses that manifest while its stat-listing key holds, 124ey1kjcu0 P4) | A session that writes its own verdict decides whether the work-log and harvest engines record it. worklog-push.sh:19-21 treats the same forgery, made with a planted marker, as a defect. A session that writes `instructions.seen` keeps its own instruction-surface edit from being named, though it is still counted. A session that writes `instr-manifest.cache` under a key it computed could hide an instruction-surface edit from B8 entirely. |
| `.helm-deny-hashes` | `<cfg>/.helm-deny-hashes` | cache | admission-deny-hash.sh `--scan`, run on demand | admission-deny-hash.sh `--derive` | No guard consults it (admission-deny-hash.sh:31). A forged filter changes only what an on-demand scan prints. |
| `.helm-deny-terms` | `<cfg>/.helm-deny-terms` | cache | admission-deny-hash.sh `--derive` | the operator | The operator's input to that offline scanner. Keeping it secret is a read question, which this table does not cover. |
| `.helm-dispatch` | `<cfg>/.helm-dispatch/` | integrity | event-dispatch.sh: the follower obeys `rules/`, spawns only while `spawn.on` exists, holds the $5 day to `spend/` and dedups on `ledger` | event-dispatch.sh `on` from the operator's terminal, and its follower under launchd; both refuse inside a Claude session | A session that writes it turns the spawner on, writes the rule an agent runs, or resets the day's spend cap (harbor#1044 review r3 #1: six truncations let $6.50 through a $5 cap). |
| `.helm-floor-teeth` | `<cfg>/.helm-floor-teeth` | integrity | admission-integrity.sh (B6) and session-verdicts.sh | admission-deny.sh `--apply` | The hash of the deny list and the locks. Writable, it re-blesses a gutted deny list. |
| `.helm-govern-salt` | `<cfg>/.helm-govern-salt` | integrity | govern-token.sh `--token` and `--announce` (SessionStart and the inject hooks), drift-reference-check.sh REF-7 | govern-token.sh `--init`, once, by hand | The salt is what stops fetched text computing a governance token (govern-token.sh:21-25). A session that writes it knows every later session's token. |
| `.helm-install-stamp` | `<cfg>/.helm-install-stamp` | integrity | deploy-install-stamp.sh `--check` in deploy.sh's preflight (deploy.sh:173), drift-renew-check.sh, audit-triage.sh, admission-remove.sh, deploy-runtime-install.sh | deploy-install-stamp.sh `--write`, called by admission-install.sh and deploy-runtime-install.sh | A forged sha lets deploy's regression preflight pass a deploy that removes installed work (deploy-install-stamp.sh:2-33), or refuse a sound one. |
| `.helm-instructions.sha256` | `<cfg>/.helm-instructions.sha256` | integrity | admission-integrity.sh (B8) and drift-renew-check.sh | pin-instructions.sh `--apply` | Writable, a session injects into CLAUDE.md and then re-pins over its tracks. |
| `.helm-judge` | `<cfg>/.helm-judge` | integrity | session-verdicts.sh (SessionStart context), status-fleet-glyph.sh, drift-renew-check.sh | audit-triage-run.sh `--apply` (launchd `com.harbor.audit.triage`) | Its `crit` lines go into every new session's context with their repair text (session-verdicts.sh:136-148). Writable, a session hides a crit or plants an instruction for the next session. |
| `.helm-log-token` | `<cfg>/.helm-log-token` | integrity | none since harbor#1205: worklog-push.sh and idea read the store's `worklog-token` and only name this file; `secret adopt` moves it | nothing; memory-log-token-save.sh removes it | The old plaintext copy of the work-log push credential. |
| `.helm-obs-host` | `<cfg>/.helm-obs-host` | integrity | `floor_log_decision` in library-admission.sh (every guard), failure-observe.sh | admission-observe.sh (SessionStart hook) | It names the guard-decision ledger's partition. A forged value sends every guard's record to a partition that does not exist, so the ledger is blind until the next SessionStart (library-admission.sh:663-676). |
| `.helm-obs-salt` | `<cfg>/.helm-obs-salt` | integrity | `floor_obs_digest` in library-admission.sh (every guard's block path), admission-deny-hash.sh | admission-observe.sh (SessionStart hook) | Rewriting it un-links every recorded digest from its subject (admission-observe.sh:160-163). |
| `.helm-peers` | `<cfg>/.helm-peers/<session_id>` | integrity | context-peers.sh `--peers`, rendered into SessionStart context by context-resolve.sh; status-fleet-glyph.sh; housekeeping-clean.sh | context-resolve.sh (SessionStart and PostToolUse hook) | It is rendered into another session's system context (harbor#75). |
| `.helm-pins` | `<cfg>/.helm-pins/` | integrity | admission-integrity.sh (B6) | admission-install.sh and deploy-runtime-install.sh | The per-guard content pins that notice a gutted guard. |
| `.helm-props` | `<cfg>/.helm-props` | cache | status-fleet-glyph.sh and status-dashboard-generate.sh (statusline) | drift-renew-check.sh, from the fleet-snapshot job | A count on the statusline, rewritten at every refresh. |
| `.helm-renew` | `<cfg>/.helm-renew` | cache | status-fleet-glyph.sh and status-dashboard-generate.sh (statusline) | drift-renew-check.sh, from the fleet-snapshot job | A count on the statusline, rewritten at every refresh. |
| `.helm-replay` | `<cfg>/.helm-replay/` | cache | eval-replay.sh, and eval-pass-score.sh, which prints it beside the MAD gate and never in it (eval-pass-score.sh:129) | eval-replay.sh `--baseline` and `--labels`, run by a person or a session | A measurement a session is meant to build. |
| `.helm-sandbox` | `<cfg>/.helm-sandbox`, in a sandbox dir | cache | none in `bin/` | test-sandbox-make.sh | A marker in a throwaway dir. Nothing trusts it. |
| `.helm-snapshots` | `<cfg>/.helm-snapshots` | integrity | deploy-restore.sh (harbor#769) | deploy.sh | Writable, a session records a snapshot it forged. |
| `.helm-stop-gate` | `<cfg>/.helm-stop-gate/<session_id>` | integrity | admission-stop.sh (the Stop gate) | admission-stop.sh (Stop hook) | A key in the file means "already said" (admission-stop.sh:290-293). A session that writes its own key silences SG-1, SG-2 and SG-3 before they fire. |
| `.helm-suite-payloads` | `<cfg>/bin/.helm-suite-payloads` | integrity | audit-triage.sh (the judge's suite manifest) | deploy-runtime-install.sh | Anyone who can append to it can delete a finding from the judge (audit-triage.sh:700). It sits under `bin/`, so the `bin/` arm of all three layers covers it. |
| `.helm-sweep` | `<cfg>/.helm-sweep` | cache | status-fleet-glyph.sh (statusline) and housekeeping-clean.sh `--if-due` | housekeeping-clean.sh `--record` | A count on the statusline, rewritten at each record. |
| `.helm-sweep-keep` | `<cfg>/.helm-sweep-keep` | cache | housekeeping-clean.sh | the housekeeping skill, from a session, on the operator's "keep" (skills/housekeeping/SKILL.md:38) | A session writes it by design. |
| `.helm-sweep.jsonl` | `<cfg>/.helm-sweep.jsonl` | cache | the housekeeping skill | housekeeping-clean.sh `--record` | Rows for a person, rebuilt at each record. |
| `.helm-sweep.lock` | `<cfg>/.helm-sweep.lock` | cache | housekeeping-clean.sh `--record` | housekeeping-clean.sh `--record` | A lock. One older than 30 minutes is broken. |
| `.helm-watch` | `<cfg>/.helm-watch` | cache | status-fleet-glyph.sh and status-dashboard-generate.sh (statusline) | status-fleet-snapshot-refresh.sh | A count on the statusline, rewritten at every refresh. |
| `.helm-backfill` | `<repo>/.agents/config.yaml.helm-backfill.<pid>` | scratch | scope-marker-backfill.sh | scope-marker-backfill.sh | A temp sibling, renamed over a repo's config. |
| `.helm-cm1` | `$TMPDIR/.helm-cm1.<pid>` | scratch | lint-conventions.sh CM1 | lint-conventions.sh | A lint temp file. |
| `.helm-cm2fm` | `$TMPDIR/.helm-cm2fm.<pid>` | scratch | lint-conventions.sh CM2 | lint-conventions.sh | A lint temp file. |
| `.helm-cm2g` | `$TMPDIR/.helm-cm2g.<pid>` | scratch | lint-conventions.sh CM2 | lint-conventions.sh | A lint temp file. |
| `.helm-cm2i` | `$TMPDIR/.helm-cm2i.<pid>` | scratch | lint-conventions.sh CM2 | lint-conventions.sh | A lint temp file. |
| `.helm-f11` | `$TMPDIR/.helm-f11.<pid>` | scratch | lint-conventions.sh F11 | lint-conventions.sh | A lint temp file. |
| `.helm-harbor-state` | none | scratch | lint-port-paths.sh's self-test | none | A test string, never a file. |
| `.helm-peers-line` | `$TMPDIR/.helm-peers-line.<pid>` | scratch | context-peers.sh | context-peers.sh | A temp file. |
| `.helm-x7-payload` | `$TMPDIR/.helm-x7-payload.<pid>` | scratch | lint-conventions.sh X7 | lint-conventions.sh | A lint temp file. |

## Tools a session runs that write an integrity file

guard-bash reads the command text. A script's own write is not in that text, so
these pass by design, as harbor#114 records for every program the floor runs:

- `audit-triage-run.sh --live --apply` writes `.helm-judge`. The verdict comes from the
  judge's own run.
- `deploy-install-stamp.sh --write` writes `.helm-install-stamp`, through the installers.
  It records the checkout's `HEAD`.
- `govern-token.sh --init --live` writes `.helm-govern-salt` only when the file is
  absent, and it writes random bytes.
- `pin-instructions.sh --apply --live` writes `.helm-instructions.sha256`.
- `event-dispatch.sh on` and `dispatch` write `.helm-dispatch`. guard-bash refuses both verbs by argv
  (`event-dispatch-operator`), and the script refuses them itself when `CLAUDECODE` is set, which covers
  a script a session wrote that runs it (harbor#1044).

The residual is harbor#114's: a session can edit the repo copy of one of these
scripts and then run it. None of them was reclassified. Each file keeps its reader's
trust, and the refusal covers every write the guards can see.

## What this table does not decide

- **Reads.** Every class stays readable. `.helm-obs-salt` and `.helm-log-token` also
  carry a B1 `Read()` deny, which predates this table.
- **`touch`.** guard-bash models no `touch` on any surface, `settings.json`
  included, so a `touch` of an integrity file is allowed. That is harbor#794.
- **`backups/`** is a directory of snapshots, not a `.helm-*` file. guard-bash
  refuses writes into it (harbor#772) and guard-selfedit does too (harbor#787).
