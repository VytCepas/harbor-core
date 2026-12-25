# harbor — Claude Code entry point

@AGENTS.md

The line above is an import and stays bare: a link, backticks or a code fence load nothing. `AGENTS.md` is the
source of truth; Claude-only details go in its `## Claude Code specifics`.

## Compact Instructions

When compacting this conversation, preserve:
- The GitHub issue number being worked on (e.g. `#954`)
- Files modified in this session (list by path)
- Test results: pass/fail count and any failing test names
- Unresolved errors or lint failures
- Any decisions made that are not yet committed to `docs/` or `contracts/`
