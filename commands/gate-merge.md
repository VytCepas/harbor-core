---
description: Check a PR against the merge backstop, and merge it through the gate when it passes
argument-hint: <pr-number>
allowed-tools: Bash(sh ~/port/harbor/bin/gate-merge-check.sh:*), Bash(gh pr view:*), Bash(gh pr checks:*)
---

Run the merge backstop for PR **$1**, then merge it if the verdict allows it.

!`sh ~/port/harbor/bin/gate-merge-check.sh $1 2>&1 | tail -30`

Branch protection, separately — a private repo on a free plan gets a 403 from
the protection endpoint and every rule silently stops applying, with nothing
turning red anywhere in the UI:

!`sh ~/port/harbor/bin/gate-merge-check.sh --protection 2>&1 | tail -12`

Report in this order:

1. **The verdict, first line.** May this merge, yes or no.
2. **Any red or cancelled check by name.** A *cancelled* run scores as failing
   against a required context and never clears — that is a real block with a
   misleading cause, and it has cost this repo a morning before.
3. **Whether protection is still enforcing.** If the answer is no, say so before
   anything else: every other check in this report is then advisory.

**A green verdict with protection on is the go-ahead.** The constitution asks no
operator for a merge. Run this as the whole command, alone, and report the merge
commit; `<config dir>` is what `cd "$HOME/.claude" && pwd -P` prints:

    <config dir>/bin/gate-merge.sh <owner/repo> $1

It re-checks the exact head, and it queues a PR that only the operator may merge.
It is the one merge command a session has: the floor refuses `gh pr merge` and
`gate-merge-check.sh --merge`.

**Stop at the report in four cases:**

- **The request was only the question** ("may it merge?").
- **A red or cancelled verdict.** Say what would have to change. An override is
  the operator's, from a terminal, and writes itself into the merge commit, where
  `--admin` leaves no record outside the audit log:
  `sh ~/port/harbor/bin/gate-merge-check.sh --merge $1 --force`.
- **Protection having silently stopped enforcing** (3 above). Then the verdict is
  advisory.
- **Another PR than the one named.** This command merges one.

The checks above are absolute paths on purpose: a slash command runs in whatever
cwd the session has, and `sh bin/…` resolved to nothing from anywhere but the
repo root.
