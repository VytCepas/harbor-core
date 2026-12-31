---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-shim-install.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-shim-install.sh, lines 13-33 (before this edit)

```text
WHY. Nineteen symlinks point into harbor and nothing created them — each
script's help text prints the `ln -sfn` a reader is meant to type, so the set
on any box is whatever someone typed. A symlink target is a LITERAL: no
variable, no expansion, nothing the harbor#619 move can rewrite. So the move
breaks all nineteen at once, and re-creating them by hand needs a list that
did not exist until this file.

READ-ONLY BY DEFAULT, and --apply is narrow on purpose:
  - it writes only names that are IN the table;
  - it refuses to replace a REGULAR FILE, always, even with --apply. A shim
    name colliding with a real program is a collision to be told about, not
    one to resolve by deleting the other thing;
  - it reports symlinks it does not manage rather than touching or ignoring
    them. A link into a workload repo moves with the rest, and is not
    harbor's to install — silence about it is how it gets missed.

THE TABLE IS THE ONE OWNER of every link in it (harbor#708): runtime-install no
longer links idea, memory, gcx or gcloud. A link this run repoints is backed up,
as a link, into backups/shim-install/<TS>/ beside the run's log.
NO .harbor-manifest ROWS (install standard §3): it installs no file in a config dir, only links on
PATH that point at the checkout; deploy's snapshot records that directory instead (harbor#770).
```
