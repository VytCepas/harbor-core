---
order: 95
description: Deleting a branch this session did not create (local force-delete or on a remote) gets the restore note once per exact command; cleanup needs no yes (harbor/D-102)
class: route
event: PreToolUse
tool: Bash
when: payload-contains branch|push
once: match
run: hold-branch-delete.sh
---

<!--
Ownership is derived from this session's transcript: a branch it created (checkout -b, switch -c, branch <b>, worktree add -b,
worktree.sh new) is its own to clean up; any other is the operator's. A transcript that cannot be read, or a branch name outside
plain characters, fails toward the note. Since harbor/D-102 (operator 2026-12-20) branch cleanup needs no yes: the note asks for
the tip sha that restores the branch, never for a person.
Family: `git branch -D` (or -d with --force), `git push <remote> --delete|-d <b>`, `git push <remote> :<b>`.
Silent: `git branch -d` (git refuses an unmerged branch itself), own branches, a quoted or heredoc mention.
A note at warn (its shipped mode), a deny at block; `once: match` lets the identical retry through and notes a different branch.
Falsifier: `git push origin --delete main-fix` for a branch the session never created drawing no note, or a note that asks
a person instead of naming the tip sha; the same for one it created with `git switch -c main-fix` drawing a note.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-branch-delete (warn).
-->
