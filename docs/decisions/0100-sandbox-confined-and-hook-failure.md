---
kind: decision-record
status: accepted
alias: D-100
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20 (harbor#1833, decision 1)
owner: harbor#1833
---

# Git, gh and reads run confined; strict names its remainder; every hook states its failure polarity

## Context

`harbor observe --confinement`, 16 to 20 December: 6,098 of 18,916 Bash calls (32.2%) asked to leave the sandbox,
against the 2% stop line. By class: vcs 1,779 (29.2%), readonly 1,521 (24.9%), interp 756, other 622, script 424,
compound 402, cloud 249, fsmutate 175, network 121, container 32, system 17. A transcript count over the same days
found almost none of these were retries after a refusal: the flag was set on the first try.

Probed confined on this box the same day: `git fetch` and `git ls-remote` on a public and a private repo, `git status`,
`add`, `commit`, `gh api`, `gh pr list`, `gh run list`, and the read verbs (`cat`, `grep`, `sed -n`, `head`, `ls`,
`find`, `wc`, `stat`, `diff`, `awk`, `file`) all succeed. What does not: a write to a repo's `.git/config`
(`git push -u`, `git branch --set-upstream-to`, `git worktree add -b` from a remote branch), and a checkout that writes a
path under a `deny-write` row. 25 repos under the workspace root track such files (`.github/workflows`, `.agents/hooks`,
`.claude/settings.json`), so `worktree new` cannot check them out confined. osxkeychain's `store` prints
`fatal: failed to store` on every authenticated git call; the call still exits 0.

The operator decided: allowances first, re-measure, then the operator closes the retry.

Separately, `admission-install.sh` gave every PreToolUse row `onFailure: block` by event type, while four of those rows
said "fail-OPEN by design" in their comments, and the injection engine and `access-confinement.sh` had no setting.

## Decision

1. **Strict names its remainder.** `confinement_strict = "true"` in harbor.toml, then `sudo sh bin/deploy-confinement.sh`,
   closes the retry as before and now also composes `contracts/confinement-excluded.txt` (and the private layer's file)
   as `sandbox.excludedCommands`. A row must name a copy under the deployed config dir's `bin/`, or the compose refuses:
   neither a confined command nor the Edit tool can change those bytes. The one core row is the merge tool, whose ledger
   and queue no session may write. A member box composes none.
2. **The drift checks follow the compose**, so the operator's flip done this way raises no drift: drift.confinement
   compares the installed block with the strict compose, excluded rows included, and drift-wall's retried-Bash surface
   holds once the key is false. A hand edit of the managed file is still drift.
3. **Failure polarity is each hook's own.** The floor's wiring table carries an on-failure column on every PreToolUse
   row and refuses a row without one. The vetoes block when they cannot run (cloud, destroy, ask, the merge backstop,
   and the wrapped guards), and their comments now say so. The filing gate continues. A hook engine bound, not async,
   to an event whose call a hook can stop says `on-failure` in its manifest. The injection engine, `access-confinement`,
   `box-tests` and `session-title` continue, as their comments always said. The merge backstop is `govern-hook --box`,
   which blocks.
4. **The auto-mode environment is derived.** `deploy-harden.sh` writes `autoMode.environment` from
   `access-environment.sh --environment`: the governed repos, their remotes and owners, visibility, default branches and
   the workspace root, then the private layer's `automode-environment.txt`. A failed render keeps the block there is.

## The trade-off

- Blocking on failure means a missing or hung copy of a veto refuses every Bash call until the deploy restores it. That
  is the price of a veto that did not run not counting as a pass. The filing gate keeps the opposite trade, because it
  is not a security control.
- The injection engine fires on almost every tool with a 10 s timeout. Blocking on its failure would refuse every tool
  under CPU contention. Its block packs keep a floor twin where one matters (the merge backstop).
- An excluded command runs with no sandbox at all. Keeping the rows to config-dir copies stops a confined command from
  editing what then runs outside. It does not judge what the copy itself does, and the shell expands the arguments outside
  the wall too, so a row stands only beside a floor rule that holds the whole command to one argv shape and blocks when
  it cannot run (for the merge tool, `admission.gate-noncanonical`).

## Not decided here

- **The flip is not ready by itself.** Under strict, `worktree new` and any checkout or rebase that writes a deny-write
  path have no route but the operator's `!`. Two ways out, for the operator: deploy `worktree.sh` with its libraries into
  the config dir and add its row here; or drop the core `deny-write .github/workflows` row, as member boxes already do
  (harbor#1278 X4). That covers the most common tracked path, but `.agents/hooks` and `.claude/` remain.
  `gate-push` is in the same place: it refuses to run confined, because its pass key under `~/.cache/harbor/secrets/` must
  be out of a confined command's reach, and it runs from the checkout, not the config dir.
- The guard ledger counts an excluded command as confined, because it arrives without `dangerouslyDisableSandbox`.
  After the flip, `harbor observe --confinement` needs a class for these before its rate can be read as the escape rate.
- `prod_guard.py` (yard) still says "Fail-open by design" about its internal errors, while Harbor wires it to block when
  it cannot run (harbor#1277). The docstring is yard's to qualify.

## Consequences

- Nothing changes on this box until the operator deploys. Deploy then rewires the onFailure keys (the filing gate's two
  PreToolUse rows become continue, four engine bindings gain continue) and rewrites `autoMode.environment`.
- Reversible: `confinement_strict` off and a redeploy reopens the retry and drops the excluded rows. A row's polarity is
  one cell.
