# Changelog

All notable changes to this project are documented in this file.

The format is Keep a Changelog and versions follow semver. `harbor version` prints the installed release
(`RELEASE_VERSION` in `bin/harbor`), held equal to the newest heading here by `tests/deploy/cli/cli.test.sh`.
Harbor deploys from `main`. A git tag is optional; when one is cut, `bin/ci-release-names.sh` holds it to its heading.
The release is not the contract version: `CONTRACT_VERSION` alone decides whether a pack fits.

- **major**: a pack, a member laptop or a wired hook must change to keep working (`CONTRACT_VERSION` rises).
- **minor**: new notes, checks, verbs or commands; a refusal or note that reads differently.
- **patch**: a fix with no new surface.

## [Unreleased]

- Retry cap (`context.retry-cap`, warn): the next push or CI wait on a PR whose CI went red on two heads since its last
  green, or the next suite run after the same suite failed on the same assertions twice in a row, gets a note to stop,
  report the two tries and ask. Its ledger is the event bus: `ci.verdict` from `ci-wait.sh` and `suite.verdict` from
  `test-suite-run.sh`, written only in an agent session (off: `HARBOR_CI_VERDICT_EVENTS=0`, `HARBOR_TEST_SUITE_VERDICT_EVENTS=0`).
- `sh bin/test-suite-fast.sh`: the fewest suites that are about the changed files, through the suite runner, with the
  wall time; `bin/library-log.sh` goes from 519 selected suites to 2.
- The constitution carries only what no guard, hook or skill reaches at the moment of use: 2,771 to 1,499 words, bold
  only on clause leads, no all-caps tier label (D-101). The rules for changing Harbor load from Harbor's `AGENTS.md`.
- Push, merge and branch or worktree cleanup need no operator question in the constitution's asking rules; deleting
  production data, the operator's written content or memory, and a Harbor deploy, are still asked.
- The operator's yes to a held call clears only that call. The question holds the exact command between backticks (another
  tool's call as its name and whole input in JSON, a click as its ref and lane), and the refusal prints that text. A yes is
  the bare word or a label from a closed list ("Yes, run it once"). A later no ends an earlier yes.
- An ask rule no longer holds a command that only prints or stores the matching words (`admission.ask-rule`).
- `harbor run eval.guard-sample`: how often each blocking rule is wrong, from a seeded sample a person judges (harbor#1851).
- The guard proof stops at 300 s and says what it left unproved; its floor target reads the suites' own rows (harbor#1852).
- The `member.tests` Stop check judges only files this session named, so a shared checkout no longer blames it for others' edits.
- TELOS, GOALS, BELIEFS and IDENTITY load on demand through the moment index's `telos` row, never at session start.

## [1.1.0] - 2026-12-15

How Harbor reaches a model: the route now arrives at the moment of the call, in any repo. No pack or member laptop has to
change (`CONTRACT_VERSION` stays 1). New notes and holds are born `warn`; a person promotes a row to `block`.

### Added
- `docs/agent/INDEX.md` and `~/.claude/INDEX.md`: one short table, the command for each moment, generated with the skill
  catalog. The note `index-first` names it at a session's first call.
- Notes that fire in any repo: `route-test-run`, `route-ci-wait`, `route-wait-sleep`, `route-pr-open`, `route-site-fetch`,
  `route-new-script`, `route-rename-delete` and `route-credential`.
- Holds, as warnings for now: `hold-push`, `hold-branch-delete` and `hold-draft-discard`.
- On PATH from any directory, once deployed: `ci-wait`, `test-suite-run`, `worktree`, `lint-pr`, `gate-merge-check` and `context-peers`.
- Checks: `skill.frontmatter-parses`, `drift.index-owners` and `admission.refusal-route`.
- `harbor version` prints the release.

### Changed
- The constitution opens with "Look it up first". A repo's own written rules can license a push or a merge, one line says what
  to do after a refusal, and there is a default for when nobody can answer. The five constitutional rules are unchanged.
- Rules about changing Harbor itself moved to `AGENTS.md`.
- Every refusal names what to do instead. With nobody to answer, it says to report the rule id and stop.
- Every note says whether it is a `[route]` (use this command) or a `[finding]` (a fact to report).
- The catalog is worded by plain situation, covers `commands/`, and has a row for merging.
- `test-suite-run` outside Harbor runs the repo's own test command, and never reports green for running nothing.

### Fixed
- Guards no longer fire on a command that is only mentioned.
- Operator-only text no longer reaches the model: the re-pin advisory, notices about unrelated sessions and billing figures. The
  title note waits, and stays silent when nobody is attending.
- Twelve skills' frontmatter, nine of which did not parse, so their trigger text was lost.
- The installer removes duplicate `event-hook.sh` groups from `settings.json`.
- `unbounded-wait-loop` on a filename containing "sleep", and `external-content-is-data` on the box's own `CLAUDE.md`.
