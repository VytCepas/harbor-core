---
kind: generated-doc
owner: harbor#1010
status: generated
source: sh bin/skill-catalog.sh
---
<!-- generated-by: sh bin/skill-catalog.sh -->
# Moment index: the one command for each moment

Read this before your first tool call; come back to a row when its moment arrives. Each row names one owner.
**It does not resolve** when `command -v` fails, the path is absent, or the tool answers that it cannot work here
("not wired", "not a Harbor checkout"). Then use the row's fallback and say so in one line. Where this repo's own
AGENTS.md or CLAUDE.md names a tool for the moment, the repo wins; these rows fill what it leaves unsaid.
Generated from `contracts/agent-tools.tsv` and `contracts/skill-book-router.tsv` by `sh bin/skill-catalog.sh`: do not edit.
Anything not here: the `skill-catalog` skill (`grep -i '<the job, in its own words>'` over it).

| When you are about to… | Run | If it does not resolve |
|---|---|---|
| start a task, or wonder whether it was done before | `harbor memory <words>` | `grep -ril '<term>'` over the directory that holds MEMORY.md |
| work in a repo you do not know yet | `harbor find <term>` (Harbor checkout only) | read the repo's AGENTS.md, CLAUDE.md, README and justfile, Makefile or package.json before the code |
| run the tests of any repo | `test-suite-run --select [<suite-or-path>...]` | the repo's own test command, with a timeout; say what you ran |
| fetch a client site or a live page | `harbor browser probe <url>` | `curl`, and say the claim saw the server's HTML only |
| wait for a PR's CI | `ci-wait <owner/repo>#<n> --timeout 1800` | the repo's own watch script, else one `gh pr checks <n> --watch`, in the background; never a sleep loop |
| wait for anything else: a port, a build, a sync, a deploy | `wait-for -t 900 -i 30 -n <label> -- <predicate command>` | your own background job or agent: no wait, the harness wakes you |
| push a branch (no operator question needed) | `gate-push -u <remote> <branch>` | it says "not wired": the repo's own push script, else `git push -u <remote> <branch>` |
| open a PR: judge its title, body and branch first (`<l>` is `git diff --name-only origin/main...HEAD` in a file) | `lint-pr --title <t> --body-file <f> --branch <b> --files <l>` | the repo's PR template; a short labelled body; no AI-attribution trailer |
| ask whether a PR may merge | `gate-merge-check <pr>` | `gh pr checks <pr>` once, and say the gate was not run |
| merge a PR (run alone as the whole command, sandbox off) | `<config dir>/bin/gate-merge.sh <owner/repo> <pr>` | never `gh pr merge`; leave the PR open and say the merge gate did not resolve here |
| rename or delete a path or an id | `harbor refs <path-or-id>` (Harbor checkout only) | `git grep -n -- '<name>'`; deleting production data, the operator's written content or memory is ask-first |
| change a checkout another session may be using | `<config dir>/bin/worktree.sh new <branch>` | `worktree new <branch>` (the checkout's copy) |
| read an ad or vendor API with a stored key | `harbor access get <vendor> <path> [--query k=v ...]` | not registered: ask the operator; never put a key in a command or a URL |
| split a file into modules, or decide whether a large file should be split | `sh ~/port/harbor/bin/lint-module-shape.sh --seam <file>` | split only along a boundary whose parts each have at least two outside callers; otherwise record the idea and leave the file whole |
| start a vague, large or many-part ask | `/grilling` (`~/.claude/commands/grilling.md`) | one numbered question round, recommendation first; nobody to answer: state your defaults and do the reversible part |
| start a bug fix or new behaviour (its failing test comes before the code), cite a green test, or trust a test you just wrote | `test-strength` skill (read `~/.claude/skills/test-strength/SKILL.md`) | write the test first and watch it fail for the reported reason; for an existing test, break what it guards, watch it go red, restore |
| which account, which login, what am I allowed to touch | `access-ledger` skill (read `~/.claude/skills/access-ledger/SKILL.md`) | ask the operator which identity; never type a credential |
| hand work to a helper agent, or pick its model and effort | `agent-routing` skill (read `~/.claude/skills/agent-routing/SKILL.md`) | name the cheapest model that passes the check in the launch |
| give an answer that decides something: a number, exists or absent, a recommendation, "done" | `audit-claims` skill (read `~/.claude/skills/audit-claims/SKILL.md`) | mark each claim verified or not verified, with its source |
| review code, or check a change for security holes, before it is pushed or merged | `audit-review-fanout` skill (read `~/.claude/skills/audit-review-fanout/SKILL.md`) | the harness's `/security-review` for a security pass; otherwise say the diff was not reviewed |
| write for someone outside this session: a reply, a proposal, findings | `doc-deliverable-contract` skill (read `~/.claude/skills/doc-deliverable-contract/SKILL.md`) | answer first, then the evidence, short |
| choose a browser backend, or check what a page does in a browser | `access-browser` skill (read `~/.claude/skills/access-browser/SKILL.md`) | `curl` for the HTML, and say that is all the claim saw |
| anything not above, or about to write a new script, helper or module | `skill-catalog` skill (read `~/.claude/skills/skill-catalog/SKILL.md`) | first name the vetted library that already does it, or the existing controller (a register, a contract, an audit category) that should take it as a config row; a new controller only once a second case exists; write only the thin adapter, and say which you checked |
