---
kind: decision-record
status: accepted
alias: D-98
date: 2026-12-08
supersedes: -
superseded_by: -
source: operator decision 2026-12-08
owner: harbor#1545
---

# An agent's edit of a workflow file is a Yes/No question, not a refusal

## Context

- `permissions.deny` refused every agent edit of `.github/workflows/**`, so a CI change was a patch file the operator
  applied by hand, or a deny entry they lifted.
- An ask rule alone would not replace it. In auto mode, where the operator works, an ask-matched call was measured
  running with no dialog (harbor#1545), so `bin/admission-ask.sh` denies it until the operator's quoted "Yes". That guard
  read no `Edit(<path>)` rule and was not wired for the file tools.

## Decision

1. **`Edit(//**/.github/workflows/**)` is an ask rule.** No other deny entry moves.
2. **In auto mode the operator's "Yes" opens one file for 30 minutes.** The question quotes the file's full path in
   backticks. The yes covers every edit of that file, because one CI change is often ten edits, and no other file. The
   last answer about a file counts, so a later "No" ends it, also when it names the file by a link or in another letter
   case. Outside auto mode Claude Code's dialog asks; with no human present the edit is denied.
3. **The deny comes back wherever the guard does not hold.** `bin/admission-deny.sh` writes the ask only when the target
   wires `admission-ask.sh` for every file tool, no settings file there switches hooks off, and the wired command, fired,
   refuses a workflow edit. Otherwise it keeps or restores the deny, and uninstall puts the deny back. While a settings
   file does not parse, or the matcher fails on it, the guard holds workflow files and no other edit.
4. **The shell side is unchanged:** `bin/admission-bash.sh` and the sandbox's deny-write row
   (`contracts/confinement-paths.txt`).
5. **A member box gets the same row and no yes of its own.** `member-dispatch.sh` decides, as for every other guard.

## The trade-off

- **A mistaken "Yes" lets an agent change CI on a branch.** The agent words the question, so the path in it is what to
  read. The merge is still the operator's: `.github/**` is protected in every repo (`gate_classify`,
  `bin/library-gate.sh`). A workflow that runs on `push` or `pull_request` runs from the branch, before any merge.
- A deny holds with the hooks off; this ask does not. `HARBOR_ADMISSION_DISABLE=1`, or a box that loses `jq`, leaves a
  workflow edit in auto mode to the classifier.
- B6 blocks a session when a deny entry is gone. A removed ask rule is an advisory there, and a failure in
  `bin/admission-verify.sh`.
- Claude Code adds `Edit` denies to its sandbox's write denies. Without this one, a shell command may write a workflow
  file in a writable folder outside the workspace root, which the sandbox row does not cover.

## Consequences

- A patch file in `patches/` is no longer the only route for a CI change (`patches/README.md`).
- GitHub still refuses an agent's push of a commit that touches a workflow file (`docs/design/ci-tests-on-this-host.md`,
  Identity), so that push stays the operator's.
- Claude Code's documentation says an ask rule prompts even when a hook allows the call. If auto mode does that for
  edits, the operator also sees a dialog per edit after the "Yes" (not measured).
- Reversible: make `WF_ROUTE` in `bin/admission-deny.sh` always `deny` and deploy the floor.
