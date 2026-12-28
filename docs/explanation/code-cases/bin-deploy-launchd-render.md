---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-launchd-render.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-launchd-render.sh, lines 10-14 (before this edit)

```text
WHY A TEMPLATE. launchd does not expand $HOME or ~, so a plist has to spell the home directory it runs under, and a
tracked plist that spells one is a tracked file that names its author's home (lint HP1, lint-leaks home-path). The
repo carries the plist with a placeholder instead and this fills it, so the file a person installs is the file
that was reviewed, with this machine's roots written in.

```

## bin/deploy-launchd-render.sh, lines 23-34 (before this edit)

```text
A TEMPLATE-ONLY BLOCK is dropped from the output. A comment that opens with `<!-- harbor:template-only` and runs to the
first `-->` documents the template to someone reading the repo file and is not part of what gets installed, so adding
or rewording one never makes an installed plist "differ" from its source. An unclosed block is an error, not a silent
truncation of everything after it.

WHAT THIS DOES NOT DO, ON PURPOSE. It writes to stdout and nowhere else. A session that can stand up its own scheduled job
can stand up anything (the floor blocks a redirect into LaunchAgents, a cp naming it, and `launchctl load|bootstrap`), so
installing stays the operator's act, from a terminal:
  sh ~/port/harbor/bin/deploy-launchd-render.sh ~/port/harbor/launchd/com.harbor.audit.triage.plist > ~/Library/LaunchAgents/com.harbor.audit.triage.plist
  launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.harbor.audit.triage.plist
Lint X9 renders the tracked plist before it compares it with the installed one, so a box whose plists were installed
this way reads as in sync.
```
