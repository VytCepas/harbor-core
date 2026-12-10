# Operator patches — CI edits a human applies by hand

**Since D-98 (2026-12-08) this is the second route, not the only one.** An agent
may edit a file under `.github/workflows/` after the operator's Yes: in auto mode
it asks with AskUserQuestion, the file's full path in backticks, and a "Yes"
opens that one file to the Edit and Write tools for 30 minutes
(`docs/decisions/0098-workflow-edits-ask.md`). Outside auto mode Claude Code's
own dialog asks.

A patch here is for what that does not cover: a change the operator wants to
apply later or elsewhere, or one written where nobody can answer. Shell commands
still may not write a workflow file, and GitHub refuses an agent's push of a
commit that touches one, so that push is the operator's.

The files below were written when `permissions.deny` covered
`.github/workflows/**`, so that an agent could not rewrite the gate that judges
it. They say so, and they stay as they are: prose plus exact replacement blocks.

## Why this directory exists rather than `build/`

The first two of these lived in `build/`, which is **gitignored**. That was
discovered on 2026-08-06 when lint rule C5 shipped an advisory naming
`build/governance-change-class.patch.md`: the file was present on the machine
that wrote it and existed nowhere else — not in CI, not in review, not in any
other clone. `build/`'s own ignore rule states the reason it cannot hold these:
*"build/ is generated output, never a source."* A patch someone writes, reviews
and applies is a source.

`build/governance-suite-manifest.patch.md` had the same defect and had carried it
since it was written; it is tracked here now.

## The rule these follow

A patch is not a `patch(1)` hunk. Hunks carry line numbers, which a hand cannot
get right and which an agent here was not permitted to generate mechanically —
the one time that was tried, the hand-written hunk header was wrong on both the
start line and the counts. Each file states what to replace and what to replace
it with, in full, plus what to check afterwards and **what failure to watch
for**.

## Applying one

Read it, apply the edit, then run whatever the file's "After applying" section
names. Several of these are observable: lint C5's advisory disappears when the
change-class patch lands, which is the proof it landed rather than a claim that
it did.
