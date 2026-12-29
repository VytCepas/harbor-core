---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-harden.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-harden.sh, lines 6-19 (before this edit)

```text
Safe · idempotent · backup-first · cross-platform (macOS + WSL). Syntax verified
against code.claude.com/docs/en/settings: deny overrides allow and applies in
EVERY permission mode. This script touches nothing but settings.json, its backup
and the two baselines B6 reads (.sec0-baseline.sha256, and .helm-floor-teeth where
the floor already pinned one). Token rescope and the POSIX shell-injection guard
are separate (see docs/how-to/harden-the-host.md and workstream B).

Writes the way admission-deny.sh does: temp file, jq-validated, then moved into place
(this used to be `jq . > settings.json`, a truncate in place), then the teeth and
baseline re-pinned from the file just written, so B6 is not left drifted. Adding
`.env` for the first time (harbor#816) adds a top-level key, which the baseline's
`keys` field already tracks — the re-pin below covers it with no separate step.
NO .harbor-manifest ROWS (install standard §3): settings.json and the baselines are state, not a
file installed from the repo, and the baselines are B6's own store.
```
