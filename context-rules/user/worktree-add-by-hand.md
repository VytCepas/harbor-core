---
order: 93
description: A direct git worktree add is pointed at bin/worktree.sh new, which works outside the sandbox and links the memory store
class: route
event: PreToolUse
tool: Bash
when: payload-contains worktree add
run: worktree-add-by-hand.sh
once: session
---

<!--
`when:` is a substring prefilter; the gate is in the run script: `git worktree add` must be a command word, so a quoted
mention, a heredoc and `git worktree list` stay silent.

OWNER. harbor#1706 (wave 1, C4). Measured over 14 days of transcripts: 1,059 direct `git worktree add` against 10 uses of
`bin/worktree.sh new`, and 113 of the direct calls failed halfway in the sandbox (`.git/config` and `.git/worktrees` are read-only).

WHY IT CLEARS THE BAR IN "Writing a good rule":
  · moment      - the Bash call that adds a worktree by hand.
  · cost        - a half-made worktree: branch created, upstream not set, no memory store link.
  · nothing else fires - admission is block-only and has no worktree rule.
  · falsifier   - a `git worktree add` command that does NOT get the note, or `git worktree list`, a quoted mention or
                  `worktree.sh new` itself that DOES.
Disable: delete this file and its script, then `harbor inject --live --apply`; the control row is context.worktree-add-by-hand.
-->
