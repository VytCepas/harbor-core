---
order: 89
description: A Write, Edit or Bash file write that adds pip, venv, pipx or an npm-family command to a build surface where uv or bun owns dependencies names the uv or bun form
class: route
event: PreToolUse
tool: Write|Edit|MultiEdit|Bash
when: payload-contains pip|venv|npm|npx|yarn|pnpm|package-lock.json
when: writes-file
once: never
run: toolchain-owner.sh
---

<!--
Moment: the Write, Edit or Bash file write (bash-writes.awk, harbor#1934) that puts the line into a Dockerfile, a workflow, a justfile, a Makefile, a shell script or
package.json's scripts. A repo declares its owners itself (toolchain-match.sh says how); an install the agent runs is the
admission layer's, and a line written into a file is invisible there until CI runs it. Lines the file already had, and
`uv pip`, `uv venv`, `bunx`, pip-audit-style names, comments and step names, are silent.
Born warn (a note naming the uv or bun form); a person promotes the controls.tsv row to block, which turns the same text
into a refusal. once: never, because each such line is its own miss.
The matcher is toolchain-match.sh beside this file: one matcher, so the write-time note and yard's repo gate cannot
disagree. Yard owns the canonical copy and the repo-wide gate; this pack is the write-time half only.
Test fixtures are exempt: a `fixtures/` directory anywhere under `tests/` or `test/`, and a `testdata/` directory anywhere. They hold sample build files, not the repo's build. A bare top-level `fixtures/` and any filename pattern (such as `*.fixture.yml`) are not exempt.
Falsifier: tests/context/injection-rule/toolchain-owner.test.sh (a `RUN pip install` written to a Dockerfile of a repo with
uv.lock fires; the same line where no owner is declared, or as `uv pip install`, is silent).
Off switch: the row's mode cell to shadow; retire: delete this file and its two scripts, the controls.tsv row, then
`harbor inject --live --apply`. Control row context.toolchain-owner.
-->
