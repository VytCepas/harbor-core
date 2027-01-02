---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-launchd-sync.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-launchd-sync.sh, lines 11-19 (before this edit)

```text
WHY. A deploy replaced event-dispatch.sh and never restarted the follower, which ran a week-old copy and then refused
every reaction (2026-10-25..11-02, check id event.dispatch). A job is "installed" when ~/Library/LaunchAgents holds a
com.harbor.*.plist; its program is the ProgramArguments entries that are files. A plist in launchd/ carrying
`harbor:deploy-installs` is installed by this tool when missing or different from its rendering (bin/deploy-launchd-render.sh),
so a deploy is the one act that turns scheduled machinery on. An interval job is not restarted: its next tick runs the new
bytes. verify reads the process start time against the file's mtime; a job whose bytes are unchanged since the last
sync (the ledger below) is current even when a re-copy touched the mtime.
This runs from the operator's terminal under deploy; a Claude session never runs it (deploy and launchctl are refused).

```
