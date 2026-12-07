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
- The Linux runners are Colima containers named `*-linux` (or `*-linux-<N>`), throttled live with `docker update --cpus`.
  Which classes yield to the rest is the `low_priority` list in the governor's header.
- It is the box's one budget owner, not only the cores' (harbor#1630): background pollers go through `ci-governor.sh admit`,
  memory pressure narrows `run` to one slot, the Colima VM's size is held in its config (`vm`), and `prune` clears docker and
  uv caches. A second scheduler for any of these is a second owner; extend this one instead.
- **Never kill another session's run.** An unscoped `pkill` by one session has killed another's suite runs before (exit 144,
  `xargs: Terminated`). Scope any kill to a pid you started.

## Colima and the runners are manual

Operator decision 2026-12-05: nothing here starts at login or boot. Measured that morning, right after boot the Colima VM took 114% CPU, ten
runner containers (`restart unless-stopped`) had started with it and one was already in a mutation job. `ci-runners.sh` carries the verbs
(`harbor runners` is the same script, one table row in `contracts/verbs.tsv`):

- `harbor runners down [--apply] [--force]` stops every runner container (`*-linux`, `*-linux-N`, `harbor-gate*`, governance ones included), then Colima.
  It refuses while a runner executes a job (docker's own process list, no network needed), naming it; `--force` ends the job. It leaves
  `cache/ci-runners-off.stamp` (when, and which containers). Containers are stopped before the VM so that they stay stopped whoever starts the VM next.
  Another container in the VM (a dev database) keeps the VM up: said, never stopped. `harbor runners down <repo>` is still the old verb that REMOVES one container.
- `harbor runners up [--apply]` starts Colima when docker does not answer, then creates or starts every runner, governance and gate ones too, and starts
  whatever the stamp names that is still stopped (an extra the fleet does not list), then drops the stamp. Both are a dry run until `--apply`.
- While the stamp stands, `ci-runners.sh tick` (every 300s) is one light read, not the drift read: one `gh api` read of the newest runs of each repo that was on self-hosted at the last full tick
  (the stamp keeps the list; the governance repo is always in it), and for an open run old enough its jobs. A self-hosted job queued over 120s (`HARBOR_CI_STANDBY_SEC`) is work waiting for runners that are off. It writes
  `cache/ci-runners-suggest.json` (`suggest: "up"`, `text`, `command`) and the glyph's `cache/ci-runner-alarm.json` (`stuck`, so `CI NO RUNNER n`), and does NOT raise DOCKER DOWN or RUNNER DOWN: the
  state is meant. A runner container running again drops the stamp; the full tick stays manual (`harbor run ci.runners`). Measured 2026-12-05 against the live GitHub (org on self-hosted, 10 repos, nothing queued):
  0.82 CPU-s and 48 MB peak per standby tick, of which 0.34 s is the script's own start-up; with all 18 repos read it is 1.2 CPU-s.
- With the runners up and idle for `idle-down` minutes (config line, default 30, 0 off) the governor switches them off by itself (operator decision
  2026-12-05, `runners_auto_down=1` in `.harbor-ci-governor`, the default; `0` turns it off). Its clock starts on a tick that sees every runner idle with no core held, any tick that sees work clears it, and at the deadline a fresh
  probe and `down --apply` (which refuses a busy runner) decide. Neither switches a stopped VM or runner on: `up --apply` stays the
  operator's, and `ci-governor.sh vm resize` leaves a stopped VM stopped (with `colima_auto=1` it may restart a RUNNING one to its held size).
  `ci-runners.sh tick` makes no idle suggestion: it had one, which needed a `cache/ci-queue.json` under 900s old, and only the manual `ci.queue` job writes that, so it
  almost never showed (removed, operator decision 2026-12-06).

**What manual costs.** A repo whose `CI_RUNS_ON` is `self-hosted`, or whose workflow asks for the labels, queues its jobs while the runners are off.
`tick` does not switch a repo TO self-hosted while its runner is down (`do_switch` needs the runner online), so the minutes rule alone never strands CI; a repo
already on self-hosted waits, and the suggestion file says so. `harbor runners up --apply`, or `gh variable delete CI_RUNS_ON -R <owner>/<repo>` for hosted minutes, ends it.

**The login job is the operator's step.** Homebrew's `sh.brew.colima` (`~/Library/LaunchAgents/sh.brew.colima.plist`, `colima start -f`, KeepAlive) starts Colima at
login and starts it again after `colima stop`, so while it is installed `down` cannot hold the VM off. `down`, `up` and `list` say so while the plist is there. In a terminal:
`harbor runners down` (nothing may be running), then `brew services stop colima` (removes the job), then `ls ~/Library/LaunchAgents | grep colima` shows nothing.
With the job gone, `status-network.sh` has nothing to pause or resume for it (it resumes only a job whose plist exists), so it does not bring it back. Put it back with `brew services start colima`.

## Suites and lint

- Suites, locally: `sh bin/test-suite-run.sh --select <suite-or-path>...`, the suites of the files you touched. The bare
  `--select` (the whole changeset; every uncertainty selects all) is what CI runs on GitHub-hosted runners. Locally it
  repeats that work: one `bin/` file selects ~111 suites, ~5,450 CPU-s (`HARBOR_TEST_CHANGED=bin/x.sh sh
  bin/test-suite-select.sh --list`). Flags: `sed -n 2,17p bin/test-suite-run.sh`.
  Never a hand-rolled `xargs` loop over the manifest (`contracts/suites.txt`): one ran nothing and reported green.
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
