---
order: 95
description: Deleting a branch this session did not create (local force-delete or on a remote) is held once per exact command; the identical retry passes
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
plain characters, fails toward holding. Written down: the constitution's ask-before list names deleting branches.
Family: `git branch -D` (or -d with --force), `git push <remote> --delete|-d <b>`, `git push <remote> :<b>`.
Silent: `git branch -d` (git refuses an unmerged branch itself), own branches, a quoted or heredoc mention.
Same text as a note at warn and as a deny at block; `once: match` lets the identical retry through and holds a different branch.
Falsifier: `git push origin --delete main-fix` for a branch the session never created not held at block, or the same for one it
created with `git switch -c main-fix` held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-branch-delete (born warn).
-->
