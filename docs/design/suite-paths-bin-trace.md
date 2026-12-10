---
kind: design
owner: @VytCepas
status: unreviewed
---

# Narrowing `bin/*` in `contracts/suite-paths.txt` (harbor#150)

Why: 99 of the suites a one-file `bin/` change selected matched only because their
declaration carried the broad `bin/*` glob. A change to `bin/access-chrome-mcp.ts` alone
selected 126 suites (99 by declaration, 27 declared always) and chrome PRs ran ~25 min.

## Method (a suite is narrowed only when all five hold)

1. **Static trace.** Start at the suite file and follow every non-comment reference to a
   script by name or path (`. x`, `sh x`, `bun x`, `"$BIN/x"`, `cp bin/x`, an assignment
   that aliases a path) through the test's helpers (`tests/lib`, `fixture.sh`, stubs) and
   then through each bin script it reaches. Inside bin/ and hooks/ a mention counts only
   in command or alias position, not inside a message string, a comment or a `[ -f ]`
   probe; in tests every mention counts. A file that is only read (`sed`, `grep`, `cat`)
   is a leaf: listed, not followed.
2. **Tree readers stop the trace.** A suite whose trace reaches a script that reads the
   whole tree, or dispatches by a variable name, keeps `bin/*`: `lint-conventions.sh`,
   `lint-name.sh`, `harbor` (verb dispatch), `scope-system.sh`, `deploy-runtime-install.sh`,
   `member-install.sh`, `member-update.sh`, `drift-install.sh`, `standard-inventory.sh`,
   `standard-register.sh`, `standard-shape.sh`, `test-sandbox-make.sh`,
   `gate-register-derive.sh`, the format script that greps `check=` out of every bin script, `doc-index-generate.sh`,
   `standard-frozen-generate.sh`. A suite that itself scans bin/ (`registry.test.sh`,
   `mktemp-template.test.sh`) or builds its subjects at run time (`deny-hash.test.sh`,
   named in the header of `suite-paths.txt`) keeps it too.
3. **Sabotage run.** In a scratch copy, every bin/ file outside the traced set was replaced
   by a stub that exits 97, and the suite ran. It must pass with the same count as the
   unmodified copy. The method can go red: stubbing a traced file (`status-subagent-glyph.sh`,
   `admission-normalize.awk`) turned subagent 58/58 into 6 passed 52 failed and normalize
   204/204 into 7 passed 197 failed.
   **Equal counts alone do not prove a suite (harbor#1685).** `tests/admission/bash/fixture.sh` throws away its
   installers' exit codes: with `library-git-safe.sh` stubbed, both installers died and
   `c1-pipe-interpreter.test.sh` still passed 36/36. So each stub also appends its own name to a ledger file, and the
   ledger must be empty after the run: no file outside the set was executed or sourced, tolerated or not.
4. **Red proof on the selector.** With a traced file broken, the narrowed suite is still
   selected (`sh bin/test-suite-select.sh <suite>` exits 0) and goes red.

5. **A sharded suite narrows as one.** Every part of a suite split into parts must carry the
   main part's `suite-paths.txt` line (`tests/admission/baseline/shards.test.sh`), so a part
   is narrowed only together with all the others. `confinement.test.sh` traced clean but is a
   part of the baseline suite, and narrowing it alone turned hosted CI red on harbor#1536.

The trace is a static approximation: it cannot see a script run through a variable built
at run time, which is why rule 2 and the sabotage run exist. Over-selection stays the safe
direction (rule 1 of the header).

## Narrowed suites (traced bin/ files; counts: unmodified / every other bin file stubbed)

- `tests/admission/normalize/normalize.test.sh` — admission-normalize.awk; 204 / 204
- `tests/status/statusline/statusline.test.sh` — status-fleet-glyph.sh; 61 / 61
- `tests/status/statusline/machine.test.sh` — status-fleet-glyph.sh; 94 / 94
- `tests/status/statusline/subagent.test.sh` — status-fleet-glyph.sh, status-subagent-glyph.sh; 58 / 58
- `tests/status/statusline/row2.test.sh` — status-fleet-glyph.sh and the ci-runners / ci-governor family it renders, access.sh, secret, library-hub.sh, scope-roots.sh, event-bus.sh; 208 / 208
- `tests/gate/merge-check/merge-check.test.sh` — gate-merge-check.sh, gate-required-generate.sh, ci-lost-job.sh, policy-check.sh (reads `*.tsv`, not bin/), library-log.sh; 157 / 157
- `tests/drift/reference-check/skills.test.sh` — drift-reference-check.sh, doc-graph-generate.sh, doc-cited-paths.awk, access.sh, secret, library-hub.sh/fs/log, scope-roots.sh; runs on fixture trees; 44 / 44
- `hooks/failure-observe/failure-observe.test.sh` — library-admission.sh and what it sources (admission-decide, admission-normalize.awk, event-bus, memory, status-suggest), admission-observe.sh; 45 / 45
- `tests/admission/api-route/api-route.test.sh` — admission-api-route.sh plus the same library-admission set; 78 / 78
- `tests/context/peers/peers.test.sh` — context-peers.sh plus the same library-admission set; 35 / 35
- `tests/scope/marker/marker.test.sh` — scope-roots.sh, library-admission.sh set, access.sh, secret, library-hub.sh; 54 / 54
- `tests/memory/memory/memory.test.sh` — memory.sh, memory-lint.sh, library-admission.sh set, scope-roots.sh, access.sh, secret; 86 / 86
- `tests/audit/telemetry/e2e.test.sh` — admission-observe.sh, audit-collector(-check).sh, audit-otlp-receiver.py, audit-stream-export.py, audit-stream-lib.sh, library-admission.sh set; 28 / 28
- `tests/context/injection-rule/sweep.test.sh` — the engine's own bin/ set: library-git-safe.sh, govern-token.sh, library-admission.sh, admission-normalize.awk, admission-decide.sh; 3 / 3, ledger empty (harbor#1706)
- `tests/gate/approval/derive-red-proof.test.sh` — gate-register-derive.sh, library-log.sh, gate-classify.sh, library-gate.sh, library-fs.sh;
  runs on a fixture tree the deriver derives in full, so the rule-2 reader reads only the fixture (harbor#1706); 38 / 38

### harbor#1685 (2026-12-09)

The declared globs are the set the sabotage run kept, so a row is wider than its trace where a family glob is
(`bin/admission-*`, `bin/library-*`, `bin/gate-*`): a new guard or library selects these suites without a row edit.
Every ledger was empty. With only `library-admission.sh` stubbed, each of the 34 went red. Every bin/ file a run kept
still selects its suite (1,927 pairs), and `bin/hub-release.sh` selects none of them.

**The floor install set** is what `tests/admission/bash/fixture.sh` reaches: the guards, `admission-install.sh`,
`deploy-harden.sh`, and every file that installer copies. `admission-*`, `library-*`, `gate-*`, annotate-web.sh,
context-resolve.sh, deploy-fleet.sh, deploy-harden.sh, deploy-install-lib.sh, deploy-install-stamp.sh, deploy-restore.sh,
deploy-runtime-install.sh, eval-pass-score.sh, event-bus.sh, event-hook.sh, govern-hook.sh, pin-instructions.sh,
scope-roots.sh. Three points on it:

- `deploy-runtime-install.sh` is a stopper in rule 2, but here it is only read (`sed` takes its `FILES=` line): a leaf.
- `admission-install.sh` copies all of bin/ in `bin_build_check`, which runs only when the Go binary is built; `t_init`
  sets `HARBOR_ADMISSION_BINARY=0`, so it is not reached.
- A file that is copied and never run is a leaf. The installers printed and wrote the same with the other 257 bin/ files
  stubbed, and again with them unreadable (mode 000), so none of those is read either.

- `tests/admission/bash/baseline-surface.test.sh` — the floor install set; 492 / 492
- `tests/admission/bash/bash.test.sh` — the floor install set; 48 / 48
- `tests/admission/bash/c1-archive.test.sh` — the floor install set; 53 / 53
- `tests/admission/bash/c1-device.test.sh` — the floor install set; 34 / 34
- `tests/admission/bash/c1-find-spray.test.sh` — the floor install set; 26 / 26
- `tests/admission/bash/c1-miscellaneous.test.sh` — the floor install set; 36 / 36
- `tests/admission/bash/c1-pipe-interpreter.test.sh` — the floor install set; 36 / 36
- `tests/admission/bash/c1-r2-credential.test.sh` — the floor install set; 60 / 60
- `tests/admission/bash/c1-r2-miscellaneous.test.sh` — the floor install set; 45 / 45
- `tests/admission/bash/c1-r2-paths.test.sh` — the floor install set; 72 / 72
- `tests/admission/bash/c1-rm-home-root.test.sh` — the floor install set; 33 / 33
- `tests/admission/bash/cd-fold.test.sh` — the floor install set; 234 / 234
- `tests/admission/bash/config.test.sh` — the floor install set; 352 / 352
- `tests/admission/bash/destroy.test.sh` — the floor install set; 461 / 461
- `tests/admission/bash/exec.test.sh` — the floor install set; 449 / 449
- `tests/admission/bash/p13-residual.test.sh` — the floor install set; 67 / 67
- `tests/admission/bash/p14.test.sh` — the floor install set; 40 / 40
- `tests/admission/bash/state.test.sh` — the floor install set; 550 / 550
- `tests/admission/cloud/c1-non-gcp.test.sh` — `admission-*`, `library-*`; 40 / 40
- `tests/admission/cloud/cloud.test.sh` — `admission-*`, `library-*`; 277 / 277
- `tests/admission/confinement/covered.test.sh` — the floor install set; 37 / 37
- `tests/admission/deliverables/deliverables.test.sh` — `admission-*`, `library-*`; 221 / 221
- `tests/admission/destroy/c1-device.test.sh` — `admission-*`, `library-*`; 9 / 9
- `tests/admission/destroy/c1-miscellaneous.test.sh` — `admission-*`, `library-*`; 16 / 16
- `tests/admission/destroy/destroy.test.sh` — `admission-*`, `library-*`; 149 / 149
- `tests/admission/egress/c1-keys.test.sh` — the floor install set; 18 / 18
- `tests/admission/egress/egress.test.sh` — the floor install set; 517 / 517
- `tests/admission/egress/member.test.sh` — the floor install set; 45 / 45
- `tests/admission/mutation-tier/mutation-tier.test.sh` — `admission-*`, `library-*`, deploy-harden.sh, deploy-install-lib.sh, gate-verbs.sh, scope-roots.sh; 141 / 141
- `tests/admission/self-edit/self-edit.test.sh` — the floor install set; 141 / 141
- `tests/audit/triage/fc5.test.sh` — `admission-*`, `library-*`, `audit-triage*`; 40 / 40
- `tests/audit/triage/ledger.test.sh` — `admission-*`, `library-*`, `audit-triage*`; 55 / 55
- `tests/audit/triage/triage.test.sh` — `admission-*`, `library-*`, `audit-triage*`; 72 / 72
- `tests/eval/replay/replay.test.sh` — `admission-*`, `library-*`, `eval-replay*`; 68 / 68

### harbor#1706 (2026-12-09): tests/lint/name parts, `always` to their inputs

`lint-name.sh` is a stopper in rule 2 only where it judges a whole root. These parts run it on the `mini` copy
(`tests/lint/name/fixture.sh`), or with non-registry `--check`, `--list`, `--render`, `--parse`, and a
`--self-test --rule` that the usage check stops before any child runs, on harbor's tree, which read the registry and
fixtures alone. A `--rule` on a registry surface (`name.registry-*`) launches `--check registry` children that list
and census the whole root: a line adding one on harbor's tree to these five suites puts them back on `bin/*`. Three `--check registry` calls on harbor's tree (which list and
census the whole root) now judge a mini copy; `name.test.sh`'s real-tree self-test still runs those fixtures there.
The set: lint-name.sh and what it sources or runs (library-log, standard-register, standard-inventory), the files
mini copies (`admission-*`, library-admission, lint-conventions, access-desktop-helper.swift and -mcp.ts,
`docs/reference/checks.md`, `contracts/seams.tsv`, `contracts/required-checks.tsv`, `context-rules/*`, three hooks),
`standards/naming*`, `fixtures/naming/*` and the test helpers. The sabotage copy also deleted every other tracked
non-bin file; every ledger was empty. Stubbing library-log, standard-register, standard-inventory or lint-conventions
turned registers or findings red.

- `tests/lint/name/repo-verb.test.sh` — the set above; 18 / 18
- `tests/lint/name/controls.test.sh` — the set above; 60 / 60
- `tests/lint/name/findings.test.sh` — the set above; 45 / 45
- `tests/lint/name/self-test.test.sh` — the set above; 30 / 30
- `tests/lint/name/registers.test.sh` — the set above; 76 / 76

`tests/lint/name/modes.test.sh` and `private-overlay.test.sh` stay `always` here: on this branch each runs a full
`--self-test` on harbor's tree, whose registry fixtures list and census the whole root. Once their overlay checks run
on a mini copy (harbor#1749), they can be traced and narrowed by this same method.

## Not narrowed, and why

52 suites still select on any bin/ change (`grep -cE ' bin/\*( |$)' contracts/suite-paths.txt`).
Their trace reaches a tree reader
(rule 2) through a real chain: a fixture that runs `lint-conventions.sh` against `$T_ROOT`
(`tests/checks/lint-fixture.sh`), `hub.sh` -> `scope-repo.sh` -> `lint-conventions.sh`,
`library-admission.sh` -> `member-dispatch.sh` -> `deploy-harden.sh` -> `deploy.sh` ->
`deploy-runtime-install.sh`, and shared `fixture.sh` files that source them. Narrowing
those needs a different mechanism (a per-path exclusion the selector understands), not a
longer list here. `tests/access/chrome/mcp.test.sh` is one of them: it calls
`lint-name.sh --check`, and that script also lists the tracked files (`git ls-files`),
so it is a tree reader until someone proves the `--check` path does not.

The expensive ones, checked again for harbor#1685:

- `tests/admission/baseline/*` (16 parts, one line by rule 5): `status.test.sh` copies all of bin/, and `install.test.sh`
  runs `test-sandbox-make.sh`.
- `hooks/injection-rule/detector.test.sh` fed every tracked file to the detector. That sweep is now
  `tests/context/injection-rule/sweep.test.sh`, declared on the engine and the bin/ files it runs (harbor#1706);
  `sweep-changed.test.sh` runs always and sweeps only the changeset and the allowlist.
- `tests/gate/approval/classify.test.sh` runs `gate-register-derive.sh --check`. Its red-proofs, which copied all of bin/,
  are `derive-red-proof.test.sh` (harbor#1706), rebuilt on a fixture tree and narrowed below.
- `tests/alert/notify/notify.test.sh` and `tests/alert/probe/probe.test.sh` run `status-generate.sh`, which hashes every
  bin/ script; notify reaches it through `status-dashboard-generate.sh`, which also runs `lint-conventions.sh --list`.
- `tests/deploy/push/self-contained.test.sh` stages the whole core export.
- `tests/admission/remove/remove.test.sh`, `tests/deploy/install/renamed*.test.sh` and `tests/scope/pack/checks.test.sh`
  and `tests/deploy/deploy/standard.test.sh` run `deploy-runtime-install.sh`.
- `tests/admission/bash/gate.test.sh` runs `admission-verify.sh`, which runs `drift-install.sh`. The other
  `tests/admission/bash/` suites have rows of their own that always differed, so rule 5 does not tie them to it.
- `tests/lint/platform/calls.test.sh`, `tests/access/secret/seam.test.sh` and `tests/admission/stop/stop.test.sh` scan bin/.
- `tests/standard/rename/sandbox-home.test.sh` (harbor#1706) runs `standard-rename.sh`, which reads the whole tree.
  It also runs `lint-name.sh`, plus `drift-install.sh` through `admission-verify.sh` and `deploy-runtime-install.sh` through
  `b6.test.sh`. So by rule 2 it cannot be narrowed. Its row was never `bin/*`, and it is still narrower than rule 1 asks for.
  harbor#1706 only made the row follow rule 3: the 43 bin/ files the suite reads or runs (with the other 280 stubbed: 22 / 22,
  ledger empty). It also dropped `bin/floor-*` and `tests/floor/*`, which match no tracked file. A guard-family change can
  break it without touching a file the codemod rewrites. In the harbor#1754 review, a `library-admission.sh` change that judges `admission-*.sh` turned it
  18/4 while the real-tree b6 stayed 161/161, so `bin/admission-*`, `bin/library-admission.sh` and `tests/guards/*` stay.

Not tried for harbor#1685, 72 s together in `tests/suite-durations.tsv`, so a stopper there is not confirmed:
`hooks/injection-rule/{engine,packs,scope}.test.sh`, `tests/status/statusline/fleet.test.sh`,
`tests/worktree/worktree/worktree.test.sh`, `tests/context/govern-hook/govern-hook.test.sh`, `tests/admission/prod/prod.test.sh`.
