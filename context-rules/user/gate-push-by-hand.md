---
order: 94
description: A raw git push in a repo whose pre-push hook calls gate-push is pointed at gate-push.sh, which runs the checks before git takes the token
class: route
event: PreToolUse
tool: Bash
when: payload-contains push
run: gate-push-by-hand.sh
once: session
---

<!--
`when:` is a substring prefilter; the gate is in the run script, an accept-list: `git push` must be a command word, alone, after a first-segment `cd <dir>`,
behind `git -C <dir>`, or after git add/commit/status/diff/log segments. A quoted word, a variable, another command that could move the directory, the git dir
or the branch, or a path, branch or remote outside plain characters means silence, so a quoted mention, a heredoc and `git stash push` stay silent too.
The script runs outside the sandbox on a repo the agent writes: git is read-only there and goes through gs_env (bin/library-git-safe.sh); it never reads the work tree.

OWNER. harbor#1706 (wave 2). Measured over 14 days of transcripts: 401 raw `git push` calls, 77 hit the 600 s tool timeout and 65 ended in HTTP 401.
git takes the App token when it connects and runs pre-push after, so a long hook outlives it; bin/gate-push.sh (harbor#1411) runs the checks first.

WHEN GATE-PUSH HELPS. Its `run` dry-runs the hook and dies with "not wired" when the hook never calls `gate-push check`, so the test is that line in the
hook git resolves (core.hooksPath honoured), executable. It pushes `refs/heads/<branch>:refs/heads/<branch>` to one remote and refuses a detached HEAD and a
dirty tree itself, so every other shape of push (another refspec, a tag, a deletion, force, `remote.<r>.push`, a push.default other than simple, current
or upstream) stays silent. The note always names harbor's own gate-push (a repo can point its .git anywhere): a pass it records is accepted by harbor's hook from any harbor worktree, since the hook calls the main checkout's copy and the records and fingerprint are shared.

WHY IT CLEARS THE BAR IN "Writing a good rule":
  · moment      - the Bash call that pushes by hand.
  · cost        - a pre-push hook that outlives the token: a 401 and a full re-run, or a 600 s timeout.
  · nothing else fires - admission is block-only and has no push-route rule.
  · falsifier   - a `git push` in a wired repo that does NOT get the note, or gate-push itself, `--dry-run`, a tag or branch deletion, a force push,
                  `git stash push`, a quoted mention or a repo with no wired hook that DOES.
Disable: delete this file and its script, then `harbor inject --live --apply`; the control row is context.gate-push-by-hand.
-->
