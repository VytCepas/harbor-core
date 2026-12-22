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
   neither a confined command nor the Edit tool can change those bytes. A member box composes none. The rows:
   - the merge tool, whose ledger and queue no session may write;
   - the deployed `worktree.sh`, because `new` checks out, and `retire` deletes, the files most repos track under the
     deny-write rows (`.claude/`, `.agents/hooks`), and it links the memory store in the config dir. That copy acts on the
     working directory's repo and starts a tree only from the commit the remote serves for the base branch, so a ref a
     confined command rewrote cannot choose what is checked out; a repo with no origin is refused. It fills the tree with
     `read-tree`, so no git hook runs outside the wall, and takes one name, never two.
2. **The other dev git acts run confined, with no operator step.** `gate-push` pushes from inside the sandbox when its
   pass key is out of reach: the pre-push hook runs its checks during the push, and no upstream is set. Fetch,
   commit, status, `gh` and the read verbs needed nothing. The deny-write rows are right for tracked files: each guards a
   path that runs code outside the sandbox or judges the agent, so a checkout that writes one takes a route instead of a
   loosened row. A branch that must take main's change to such a path is redone on a fresh tree (the route above) with
   its own commits cherry-picked, which writes only the files they change.
3. **The ledger counts a route as a route.** `deploy-confinement.sh` writes each excluded row into the marker, and the
   guard ledger (sh and Go alike) records a call one covers as `c=excluded`, in the shape Claude Code takes out of the
   sandbox: one command, no substitution, chain, pipe or redirect. `harbor observe --confinement` counts it among the
   calls and never among the escapes, so the 2% stop line measures only the retry.
4. **The drift checks follow the compose**, so the operator's flip done this way raises no drift: drift.confinement
   compares the installed block with the strict compose, excluded rows included, and drift-wall's retried-Bash surface
   holds once the key is false. The marker's excluded rows are compared too. A hand edit of the managed file is still drift.
5. **Failure polarity is each hook's own.** The floor's wiring table carries an on-failure column on every PreToolUse
   row and refuses a row without one. The vetoes block when they cannot run (cloud, destroy, ask, the merge backstop,
   and the wrapped guards), and their comments now say so. The filing gate continues. A hook engine bound, not async,
   to an event whose call a hook can stop says `on-failure` in its manifest. The injection engine, `access-confinement`,
   `box-tests` and `session-title` continue, as their comments always said. The merge backstop is `govern-hook --box`,
   which blocks.
6. **The auto-mode environment is derived.** `deploy-harden.sh` writes `autoMode.environment` from
   `access-environment.sh --environment`: the governed repos, their remotes and owners, visibility, default branches and
   the workspace root, then the private layer's `automode-environment.txt`. A failed render keeps the block there is.

## The trade-off

- Blocking on failure means a missing or hung copy of a veto refuses every Bash call until the deploy restores it. That
  is the price of a veto that did not run not counting as a pass. The filing gate keeps the opposite trade, because it
  is not a security control.
- The injection engine fires on almost every tool with a 10 s timeout. Blocking on its failure would refuse every tool
  under CPU contention. Its block packs keep a floor twin where one matters (the merge backstop).
- An excluded command runs with no sandbox at all. Keeping the rows to config-dir copies stops a confined command from
  editing what then runs outside. Claude Code keeps a call sandboxed when it carries a substitution, a chain, a pipe, a
  redirection or a command name from a variable, so only the plain command leaves. Each copy checks its arguments (the
  worktree tool takes one name, validated as a branch); the merge tool's argv is also held by `admission.gate-noncanonical`.
- The worktree tool's memory-route step reads the worktrees git lists, and a confined command can add an entry there. The
  most it gains is a link to the operator's own memory store under the key of a folder it already controls.
- A confined `gate-push` runs the checks inside the push, so a pre-push that outlives the hook-minted GitHub token ends in
  an HTTP 401 and is repeated. Outside the sandbox it keeps its fast path.
- Before the flip, a confined `worktree.sh retire` of a tree that holds deny-write files unregisters it and leaves the
  files (probed). The excluded row ends that; until then the retry is the route.

## Not decided here

- `prod_guard.py` (yard) still says "Fail-open by design" about its internal errors, while Harbor wires it to block when
  it cannot run (harbor#1277). The docstring is yard's to qualify.

## Consequences

- Nothing changes on this box until the operator deploys. Deploy then rewires the onFailure keys (the filing gate's two
  PreToolUse rows become continue, four engine bindings gain continue), installs `worktree.sh` and `memory-route.sh` in
  the config dir, and rewrites `autoMode.environment`.
- The flip stays the operator's, in this order: deploy this change; set `confinement_strict = "true"` in harbor.toml;
  `sudo sh bin/deploy-confinement.sh`; then read `sh bin/drift-confinement.sh` (green) and `harbor observe --confinement`.
- Reversible: `confinement_strict` off and a redeploy reopens the retry and drops the excluded rows. A row's polarity is
  one cell.
