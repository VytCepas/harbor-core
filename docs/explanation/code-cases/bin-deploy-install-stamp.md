---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-install-stamp.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-install-stamp.sh, lines 8-34 (before this edit)

```text
WHAT HAPPENED. On 2026-08-04 a deploy was run from a `main` checkout before the
PR had merged. `git pull` said "Already up to date" — correctly — and both
installers then wrote OLDER guards over newer ones, silently removing four
security fixes that were already live. `floor-verify` still reported FLOOR IS
ON, because every check it makes was still true: the guards were present,
wired, and blocking. They were simply the previous versions.

Nothing compared the SOURCE against what was already installed. The dry run
printed `~ library-admission.sh (replace)` in both directions, so the one moment an
operator could have caught it told them nothing.

THE QUESTION IS NOT "IS THE SOURCE OLDER", IT IS "WOULD THIS REMOVE WORK".
Those differ, and only the second one is safe to gate on. A strict
ancestor check catches the 2026-08-04 shape (main strictly behind the branch)
and MISSES the commoner one: installing from a feature branch that never
received a fix `main` has. Both are the same loss. So the test is

  git rev-list --count <current>..<stamped>

— commits reachable from what is INSTALLED but not from what is about to be
installed. Non-zero means this deploy removes them, whatever the topology, and
the refusal names them.

WHY A STAMP AND NOT A CONTENT COMPARE. #115 lists three candidate fixes and
calls this one "the only one that answers reliably". A content compare cannot
tell an intentional edit from a regression, and mtimes on a `cp -R` are whatever
the copy left behind. What was deployed is a fact, so it is recorded as one.
```

## bin/deploy-install-stamp.sh, lines 116-122 (before this edit)

```text
AN UNREADABLE COUNT IS NOT ZERO. Found reviewing this file: the first cut
folded an empty or non-numeric answer into 0 and proceeded, which is the
permissive direction on an unknown — the exact shape this repo keeps
finding. Both commits are known to exist by the cat-file check above, so
this should be unreachable; if it is ever reached, saying so beats
inventing a verdict. It discloses rather than refuses because a git hiccup
must not block a legitimate deploy (§2.11).
```

## bin/deploy-install-stamp.sh, lines 134-152 (before this edit)

```text
A COUNT OF UNREACHABLE COMMITS IS NOT A COUNT OF LOST WORK (harbor#213).
`$_cur..$_old` counts commits reachable from the installed stamp and not from
the source, which for a squash-merging repo is every commit of whatever branch
the last install ran from — merged or not. Measured live 2026-08-13, this
refused `admission-install.sh --live --apply` with "would REMOVE 25 commit(s)"
while `git diff --stat origin/main <installed> -- bin/ hooks/` showed 24
insertions against 2653 deletions: main was the SUPERSET, and all 24 "unique"
lines were superseded earlier forms. The consequence was not cosmetic —
guard-cloud and guard-destroy gated nothing on the box for days, because the
only tool that installs them refused to run.

And the remedy it printed was `--allow-regression`, a flag whose name asserts
a rollback that is not happening. That is the flag a reader learns to pass
reflexively, after which the check protects nothing (§2.11).

So ask by CONTENT before refusing. gate-merged-check.sh is the shared predicate
(four sufficient tests, cheapest first, failing toward "absent"); the same
question is asked by worktree.sh and govern-hook.sh, and three copies of it
is harbor#213 one level up.
```
