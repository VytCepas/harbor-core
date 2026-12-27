---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-install-lib.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-install-lib.sh, lines 434-441 (before this edit)

```text
THE OLD NAME OF A RENAMED FILE (harbor#949). A box installed before a rename keeps the old name's copy and,
for a floor file, its B6 pin: B6 then checks a file no installer writes, install-drift reads it stale, and
the deploy that ships the rename fails its own verify and restores itself. The installer of the new name
leaves the old one as the checkout has it: the shim while renames.tsv keeps it, nothing once it is gone.
The shim, not a removal: LaunchAgents and notes still name old paths until standard-rename's box half
rewrites them. The checkout's link is copied as it is (cp -P); no link is made here (harbor#708).
A pinned copy is floor-install's (<pins> 1) and is never touched by another installer. Bytes in no commit
and not matching their pin are box-only work: kept with their pin, and named. Everything moved is backed up.
```

## bin/deploy-install-lib.sh, lines 488-493 (before this edit)

```text
THE HOOK COMMANDS OF A RENAMED FILE (harbor#961 W6). A box wired before a rename runs its guards under the old
names; the installer that ships the new ones merges its table additively, so both would be wired and every call
would run each guard twice, the old through its shim. So before the merge, a hook command word that is exactly
<cfg>/bin/<old> of a file this installer installs becomes <cfg>/bin/<new>, and an entry that is now the same
command as one before it in its matcher group is dropped (the first keeps its onFailure). A command naming
anything else, an operator's own hook among them, is untouched.
```
