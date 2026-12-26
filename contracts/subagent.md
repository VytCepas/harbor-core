# Subagent contract: roles, stop rules, the stop check

*harbor#445 item E, 2026-10-10. Files: `contracts/agents.tsv`, `context-rules/user/subagent-contract.{md,sh}`, `hooks/session-subagent-check/session-subagent-check.sh`.*

## What the hooks receive

Source: <https://code.claude.com/docs/en/hooks>, sections SubagentStart and SubagentStop (read 2026-10-10).

| Event | Payload beyond the common fields | Output that works |
|---|---|---|
| SubagentStart | `agent_id`, `agent_type`. The doc's example has nothing else. **No prompt, no brief.** | `hookSpecificOutput.additionalContext`, added to the subagent's context before its first prompt |
| SubagentStop | `stop_hook_active`, `agent_id`, `agent_type`, `agent_transcript_path`, `last_assistant_message`, `background_tasks`, `session_crons` | `systemMessage`; `decision:"block"` or `additionalContext` keep the subagent running |

`background_tasks` and `session_crons` are "scoped to the parent session, not the subagent". Each task has `id`, `type`, `status`, `description`, and per type `command`, `agent_type`, `server`, `tool`, `name`.

## Role injection: not built, by finding

A `ROLE: <role>` first line lives in the brief. SubagentStart does not receive the brief, so no hook can read the line and inject that role's contract. Every subagent gets the universal stop rules only. `agent_type` names the Claude Code agent type (`Explore`, `general-purpose`), not a Harbor role, so it cannot stand in. If the harness ever adds the prompt to the SubagentStart payload, selection becomes a lookup of `role` in `agents.tsv`.

Until then `agents.tsv` is the table a parent copies a role's row from when it writes a brief.

## agents.tsv

Tab-separated, header row first: `role model effort tools input output done_when must_not stop_rule`. Seed roles: build, review, audit, cold-read, consolidate, docs, explore, verify. `verify` checks a finished answer's claims against their sources; its method is the `audit-claims` skill. Model tiers follow the `agent-routing` skill; this table restates none of its text. Shape is held by `tests/session/agents/registry.test.sh`.

## Universal stop rules

The `subagent-contract` pack loads into every subagent and sends one of two forms (harbor#1706).

- **Short**, to a type known to load `CLAUDE.md` (`general-purpose`, `claude`, `claude-code-guide`, `statusline-setup`, `fork`, `workflow-subagent`): how to report; report once; a message saying the work is closed ends the role; stop own background work before reporting; no push, PR or merge unless the brief allows it.
- **Long**, to every other type (`Explore`, `Plan`, a custom or plugin agent, a workflow agent, an unread type): the short form, then the evidence, data and report-only rules and deliverables to the given path. A `CLAUDE.md` reader has these from the constitution.

`tests/session/agents/registry.test.sh` checks what each form delivers, and holds the pack's byte budget.

## The scratch directory

`context-rules/user/subagent-contract.sh` prints that text and then one line: the directory it made for this subagent with `mktemp -d` (harbor#1876). `$TMPDIR` is one directory for every session of the user, and agents told to use it removed each other's files. The directory is under the harness's temp root (`<CLAUDE_CODE_TMPDIR or /tmp>/claude-<uid>`), not the hook's `$TMPDIR`, which a sandboxed agent cannot write; without that root it is under `$TMPDIR`; when neither works the line carries the `mktemp` form. Harbor removes none of them: the script's header names what does. Held by `tests/context/injection-rule/agent-scratch.test.sh`.

## The stop check

`hooks/session-subagent-check/session-subagent-check.sh`, CHECKS id `session.subagent-stop`, advisory, exit 0 on every path. The same hook carries the subagent done gate, CHECKS id `session.subagent-done-gate` (harbor#1833, harbor/D-104): a report of code that nothing checked, warn by default, `decision:block` in block mode. It warns the operator through `systemMessage` (no non-blocking channel reaches the parent model) when:

- the agent's final message hashes the same as its previous stop (state: `$HARBOR_SESSION_STATE_DIR/agent-stop/<agent_id>`, default `~/.local/state/harbor`);
- a `background_tasks` entry with `status` "running" or "pending" has its launch receipt (`with ID: <id>`) in this agent's own transcript and is not the agent itself (a background agent's task id is its agent id, and fills its transcript). Because the array is parent-scoped, a task with no receipt, or no readable transcript, stays silent.

State files older than 7 days are removed on each stop. `log-exempt.tsv` keeps its `protocol` row for the script: stdout is hook JSON (channel 3), the permanent kind in `contracts/logging.md`, same as `reply-shape.sh`.

Falsifier: `sh tests/session/subagent/check.test.sh`.
