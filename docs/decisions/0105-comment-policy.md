---
kind: decision-record
status: accepted
alias: D-105
date: 2026-12-20
supersedes: -
superseded_by: -
source: operator decision 2026-12-20, harbor#1833
owner: harbor#1833
---

# A comment is a short why with an issue ref; a comment that excuses a workaround is a finding

## Context

- Lauren Tan (AI Engineer, 14 Nov 2026): her team cut comments from 65,824 to 1,227 because coding agents used comments
  and markdown as escape hatches, writing a comment that justifies a workaround instead of fixing the code. The lever
  was a deterministic check, not another line of rules.
- Yard landed the same policy in ADR-032 (yard#1164): no forced docstrings, and a check that fails more than 3 added
  comment lines in a row unless the block says `comment-ok: <why>`.
- Harbor's memory rule was "1-3 lines of why + issue ref", and `bin/lint-comment.sh` flagged runs over 3 in
  sh, py, awk, rb, ts, js and mjs only (no Go), with no way to say a long block is deliberate and no look at
  what the comment sits beside.
- Measured 2026-12-20 (`sh bin/lint-comment.sh --census`): 28,503 comment lines against 188,707 code lines in the tracked
  sh, Go, Python and TypeScript sources (13.1%); added comment share fell from 23.6% (2026-07-22 to 2026-11-19)
  to 8.1% (since 2026-11-20).

## Decision

1. **One comment policy, a deterministic check.** A comment is one to three lines of why, with an issue ref where it
   records a constraint. `bin/lint-comment.sh` judges added lines, in sh, bash, py, awk, rb, ts, tsx, js, jsx, mjs, go and rs.
2. **`lint.comment-added`** (existing row): more than 3 added comment lines in a row. New: a line saying
   `comment-ok: <why>` in the block lets it through (Yard's marker, so the two repos read the same); linter directives
   (shellcheck, noqa, nolint, eslint-disable, @ts-*, type: ignore, go:) are not prose and do not count; a block that
   opens at line 3 or earlier is the file's usage block and is not judged for length.
3. **`lint.comment-excuse`** (new row, born warn): an added comment that justifies a workaround ("workaround", "hack",
   "for now", "temporary", TODO, FIXME, "because X doesn't", "ignore the …", "skip the …") with no issue ref, within two
   lines of an added suppression or skip (shellcheck disable, noqa, nolint, type: ignore, skip marks, `|| true`), or
   trailing one. A short why with an issue ref passes. The rule's message says to fix the cause.
4. **The off switch is the mode cell** of `standards/naming/controls.tsv`: `shadow` records without printing. Both rules
   stay `warn`. Block needs a person's PR after four weeks with no accepted false positive (naming §10.3).
5. **No mass deletion.** Existing comments stay; the 20 densest files are listed in the PR as follow-up work. Only
   added lines are judged.
6. **Measure with the tool:** `sh bin/lint-comment.sh --census [--top N]` (baseline and worst files) and
   `--commit SHA` (one commit's findings, for false-positive counts).

## Consequences

- Runs where it already ran: `lint.comment-conform` relays it in `bin/lint-conventions.sh`, which `hooks/pre-push`
  and CI run. Nothing new is wired; a deploy changes nothing until the operator deploys the checkout.
- A first keyword set matched "skip" and "ignore" anywhere and was 3 false positives of 3 findings over the last 200
  commits (prose describing a skip check). The shipped phrases are narrower and found 0 excuse findings in those 200
  commits, so the rule is untested on real positives: it stays warn.
- Cited: Tan, "All Code Is Slop (Except Mine)", AI Engineer, 2026-11-14; Yard ADR-032 (yard#1164).
