---
kind: design
owner: @VytCepas
status: unreviewed
---

# Tests and CI on this box

Everything an agent needs to run tests and read CI here without rediscovering it. Each claim names the command or
file that re-derives it; where none is named, the claim was observed in a session and says so.

## One CPU budget

Local suites and CI jobs share one Mac. `bin/ci-governor.sh` budgets cores for both (header: `sed -n 2,60p bin/ci-governor.sh`).

- `sh bin/ci-governor.sh run -- <cmd>` runs `<cmd>` once a local slot is free. **Waiting is expected**, not a hang; at its
  deadline it runs anyway and says so. `sh bin/ci-governor.sh status` shows the budget, the runners and the slots.
- A command you expect under 30 CPU-seconds: `run --cost <seconds> -- <cmd>` waits 20 s at most, then runs. `test-suite-run.sh`
  passes each suite's cost from `tests/suite-durations.tsv`. A push queues with `--first`, ahead of suites (harbor#1877).
- The Linux runners are Colima containers named `*-linux` (or `*-linux-<N>`), throttled live with `docker update --cpus`.
  Which classes yield to the rest is the `low_priority` list in the governor's header.
- It is the box's one budget owner, not only the cores' (harbor#1630): background pollers go through `ci-governor.sh admit`,
  memory pressure narrows `run` to one slot, the Colima VM's size is held in its config (`vm`), and `prune` clears docker and
  uv caches. A second scheduler for any of these is a second owner; extend this one instead.
- **Never kill another session's run.** An unscoped `pkill` by one session has killed another's suite runs before (exit 144,
  `xargs: Terminated`). Scope any kill to a pid you started.

## Colima and the runners start on demand

Operator decisions 2026-12-05 (nothing starts at login or boot) and 2026-12-07 (a waiting job starts them, without the operator): **Colima and the runners start only when a self-hosted job has waited over `HARBOR_CI_STANDBY_SEC` (120 s), harbor's own `public-ci` included, and the governor's idle-down (30 min) switches them off again.** `auto-up 0` in `.harbor-ci-runners` turns the start off. Why never at boot: measured 2026-12-05, right after boot the Colima VM took 114% CPU, ten
runner containers (`restart unless-stopped`) had started with it and one was already in a mutation job. `ci-runners.sh` carries the verbs
(`harbor runners` is the same script, one table row in `contracts/verbs.tsv`):

- `harbor runners down [--apply] [--force]` stops every runner container (`*-linux`, `*-linux-N`, `harbor-gate*`, governance ones included), then Colima.
  It refuses while a runner executes a job (docker's own process list, no network needed), naming it; `--force` ends the job. It leaves
  `cache/ci-runners-off.stamp` (when, and which containers). Containers are stopped before the VM so that they stay stopped whoever starts the VM next.
  Another container in the VM (a dev database) keeps the VM up: said, never stopped. `harbor runners down <repo>` is still the old verb that REMOVES one container.
- `harbor runners up [--apply]` starts Colima when docker does not answer, then creates or starts every runner, governance and gate ones too, and starts
  whatever the stamp names that is still stopped (an extra the fleet does not list), then drops the stamp. Both are a dry run until `--apply`.
- **The standby tick** (`ci-runners.sh tick`, every 300s) runs while the runners are off: the stamp stands, OR docker does not answer with no stamp (a VM that went down by itself; `status-fleet-snapshot-refresh.sh` tests the stamp, else one `docker ps -q`, and runs nothing while docker answers). It is one light read, not the drift read: one `gh api` read of the newest runs of each repo that was on self-hosted at the last full tick
  (the stamp keeps the list; the governance repo, `public-ci` jobs with `harbor-pool`, is always in it), and for an open run old enough its jobs. A self-hosted job queued over 120s (`HARBOR_CI_STANDBY_SEC`) is work waiting for runners that are off, and the tick runs `ci-runners.sh up --apply` once for it
  (starts Colima if docker is silent, every runner, drops the stamp; one `[check:ci.runners]` line). A failed start is recorded in `cache/ci-runners-autoup.json` and is not tried again for `HARBOR_CI_AUTOUP_BACKOFF` s (1800), and the glyph's `cache/ci-runner-alarm.json` raises `docker_down` (DOCKER DOWN, or RUNNER DOWN when docker answers) meanwhile; a hand-run `up --apply` that works clears both.
  While nothing waits it writes `cache/ci-runners-suggest.json` and the alarm cache's `stuck` count, and raises no docker alarm: the state is meant. A runner container running again drops the stamp; the full tick stays manual (`harbor runners up` for the hand route, `harbor run ci.runners` for the full tick). Measured 2026-12-05 against the live GitHub (org on self-hosted, 10 repos, nothing queued):
  0.82 CPU-s and 48 MB peak per standby tick, of which 0.34 s is the script's own start-up; with all 18 repos read it is 1.2 CPU-s. Re-measured 2026-12-07 (`/usr/bin/time -l`, live GitHub, docker stubbed silent, nothing queued over the limit): 0.31 CPU-s, 47 MB with the stamp's repo list; 0.35 CPU-s, 48 MB with no stamp, whose list is kept in `cache/ci-runners-standby.json` for 6 h (a fleet walk, ~0.96 CPU-s, only when it is older); the refresh script's `docker ps -q` before it is 0.02 CPU-s, 26 MB.
- **The kill-switch:** `auto-up 0` (or `off`) in `.harbor-ci-runners`, beside `idle-down`: the tick then only suggests, and an unstamped docker-down is the old full tick with its docker-down alarm again. Nothing starts at boot or login: no `RunAtLoad`, only a waiting job starts the VM.
- With the runners up and idle for `idle-down` minutes (config line, default 30, 0 off) the governor switches them off by itself (operator decision
  2026-12-05, `runners_auto_down=1` in `.harbor-ci-governor`, the default; `0` turns it off). Its clock starts on a tick that sees every runner idle with no core held, any tick that sees work clears it, and at the deadline a fresh
  probe and `down --apply` (which refuses a busy runner) decide. The governor itself never switches a stopped VM or runner on (only the standby tick above does;
  `ci-governor.sh vm resize` leaves a stopped VM stopped, and with `colima_auto=1` it may restart a RUNNING one to its held size).
  `ci-runners.sh tick` makes no idle suggestion: it had one, which needed a `cache/ci-queue.json` under 900s old, and only the manual `ci.queue` job writes that, so it
  almost never showed (removed, operator decision 2026-12-06).

**What off costs.** A repo whose `CI_RUNS_ON` is `self-hosted`, or whose workflow asks for the labels, queues its jobs while the runners are off, at most about 120s plus one 300s tick before the standby starts them (with `auto-up 0`, until the operator does).
`tick` does not switch a repo TO self-hosted while its runner is down (`do_switch` needs the runner online), so the minutes rule alone never strands CI; a repo
already on self-hosted waits for the start, and the suggestion file says so. `harbor runners up --apply`, or `gh variable delete CI_RUNS_ON -R <owner>/<repo>` for hosted minutes, ends it.

**The login job is the operator's step.** Homebrew's `sh.brew.colima` (`~/Library/LaunchAgents/sh.brew.colima.plist`, `colima start -f`, KeepAlive) starts Colima at
login and starts it again after `colima stop`, so while it is installed `down` cannot hold the VM off. `down`, `up` and `list` say so while the plist is there. In a terminal:
`harbor runners down` (nothing may be running), then `brew services stop colima` (removes the job), then `ls ~/Library/LaunchAgents | grep colima` shows nothing.
With the job gone, `status-network.sh` has nothing to pause or resume for it (it resumes only a job whose plist exists), so it does not bring it back. Put it back with `brew services start colima`.

## What a job in a runner can reach (harbor#1895)

Runner containers are reused between jobs and the image gives a job passwordless sudo, so everything a container can write
is a job's to write.

- **The job hook** is mounted read-only (`<events>/../hook` at `/gov-hook`). Each container has its own events folder
  (`<events>.d/<name>` at `/gov-events`), emptied when the container is created. The host opens no link or pipe there.
- **A public repo gets no runner and no `CI_RUNS_ON`:** `up`, `switch` and `list` name it. `switch` unsets one already on
  self-hosted. `up --apply` and `tick` set its container's restart policy to `no` and stop it once it is idle (a running
  job is not cut); `down <repo> --apply` removes it and its registration.
- **A repo whose visibility GitHub will not say** (read twice) gets no new runner or `CI_RUNS_ON` and keeps what it has,
  the `CI_RUNS_ON` and the running container included; `up` fails when its runner should have been created or started. An organisation's runner is not judged by this: keep "Allow public repositories" off on its runner
  group, which the App token cannot read (HTTP 403, observed 2026-12-24).
- **`harden NAME on|off`** (container, group or `all`; off without a row) creates with `no-new-privileges` and
  `--cap-drop ALL`. It ends `sudo`, so `playwright install --with-deps` in a self-hosted job fails under it. That the runner
  itself needs no capability is expected (it runs as a non-root user) and unproven until a hardened runner passes a job.
  The image change that would free such a job: run `playwright install-deps chromium` as root in `runners/linux/Dockerfile`,
  and drop `--with-deps` in the workflow on self-hosted runners.
- **An older container** is never recreated by itself: `list` shows it under OUTDATED, `tick` logs it once, `refresh --apply`
  replaces it. Until every one is replaced, the older ones still share the old folder and can rewrite each other's hook.
- **Not closed:** jobs in one container still share its filesystem and caches; a job's trigger line can claim another repo.

### One job per runner: designed, not built

1. `entrypoint.sh` registers with `config.sh --ephemeral`; the runner takes one job, deregisters and exits.
2. Containers are created with `--restart no`: restarting one would reuse its filesystem and an expired token.
3. A new verb replaces each exited runner (`rm`, then `create`: fresh token, filesystem and events folder), woken by the
   job's `done` line after `docker wait`, with `tick` as the backstop.
4. Between jobs no runner is registered, so `switch` (which needs one online), the drift report and the lost-runner alarm
   must read "being replaced" as healthy, with a time limit. `refresh` and `down` must not rely on a stored runner id.
5. Caches go with the container. A shared writable volume would give jobs a path to each other again, so bake what jobs
   need into the image, and rebuild it often enough that the runner does not self-update on each start.

Cost per job, estimated and **not measured**: about 10–20 s to replace and register the runner; 20–90 s more where a job
downloads its toolchain again; 30–60 s more when the image's runner is old enough to self-update.

## Suites and lint

- Suites, locally: `sh bin/test-suite-run.sh --select <suite-or-path>...`, the suites of the files you touched. The bare
  `--select` (the whole changeset; every uncertainty selects all) is what CI runs on GitHub-hosted runners. Locally it
  repeats that work: one `bin/` file selects ~111 suites, ~5,450 CPU-s (`HARBOR_TEST_CHANGED=bin/x.sh sh
  bin/test-suite-select.sh --list`). Flags: `sed -n 2,17p bin/test-suite-run.sh`.
  Never a hand-rolled `xargs` loop over the manifest (`contracts/suites.txt`): one ran nothing and reported green.
- Shards are split by `tests/suite-durations.tsv`. Refresh it from CI's own timings, not the Mac's: `sh bin/ci-suite-durations.sh`
  (median per suite over the last 20 harbor-core runs), then land the table as a PR (harbor#1706 item 13).
- Lint: `sh bin/lint-conventions.sh`.

## Where CI runs

A harbor PR is mirrored by `.github/workflows/public-ci.yml` (`bin/ci-mirror.sh`) to the public `VytCepas/harbor-core`, where
governance CI runs on GitHub-hosted `ubuntu-latest` runners (`governance.yml` takes them on any public repo). The result returns as the `public-ci` status on the PR head,
which is harbor's required check (`grep harbor contracts/required-checks.tsv`). Other repos' required checks are in the same file.

## Identity

Observed in a session, not derivable from the repo:

- Agent `gh` and `git` calls run as a GitHub App. A command the operator types with a leading `!` in Claude Code inherits
  `CLAUDECODE=1` and also runs as the App; `! /opt/homebrew/bin/gh ...` reaches the operator's own `gh`.
- The App is refused: pushing any commit that touches `.github/workflows/` (no `workflows` permission), even through `! git push`,
  so the operator pushes those from a real terminal; `gh workflow run` in some repos (HTTP 403 "Resource not accessible by
  integration"); reading repo Actions variables and runners, and branch protection (403); merging (branch protection wants the
  expected app or code owner, so merges go to the operator).
- Hand the operator exact commands in run order, each with the one clause saying why it is theirs.

## Nightly-only jobs

Jobs gated on a cadence input (for example mutation tests in idea-to-live) are dispatched with
`gh workflow run ci.yml --ref <branch> -f cadence=nightly`, in repos where the App may dispatch.

## A flipping local result is the machine

Observed: mutmut on macOS reported 1292 mutants as "segfault" (SIGSEGV, exit -11), and re-running one gave "survived" then
"segfault". A result that differs between identical runs is not a finding. Re-run in the repo's Linux CI before concluding.

## Claude Code sandbox

Observed: `git worktree add` and other `.git/config` writes need the sandbox off; reads of `.env.*` are denied
(`project-init upgrade` reads `.env.example`); `open` is blocked. A suite that clones the repo can fail only inside the
sandbox: rerun outside it before believing a red.

## Each repo's own instructions

Scaffolded repos carry a "Tests and CI" section in `AGENTS.md`. Some workload repos carry local-only `CLAUDE.md`
files. Harbor's is in [AGENTS.md](../../AGENTS.md).
