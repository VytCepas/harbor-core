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

- `harbor chrome intake` can save and test a key again, now that agents may not open the ad platforms' websites and a key for their official
  API is the only way in (harbor#1969). The installed naming check looks where the installer puts its lists; it used to judge nothing, so
  intake refused every new key and a new branch name went unchecked. (`harbor access add` runs from the checkout and was not affected.) Intake
  finds the tools a key's test starts (`secret` and the packs' own), and only those installed beside it. `harbor access rotate` says why a
  key was not kept: its test names a tool that is not there, did not finish, or failed; all three used to read as a bad key, and
  `harbor access status` called the first one dead.
- A red CI run shows its failure lines again (harbor#1969): the sandbox list names all 140 storage hosts that GitHub publishes for job
  logs, not the first 20, and says how to compare. It takes `sudo sh bin/deploy-confinement.sh`.
- The quality bench reads how a job was done and what it left behind, beside whether it is right (harbor#1941). A task may name its forks
  in `marks.toml`: points where several ways look fine and a page of the project settles which is right. The report opens with what each
  setup adds, each line labelled better, worse, no difference that matters, or cannot see; then the path, whether the settling line was
  seen before the first change, whether a fact has one home and a new member looks like its siblings, whether two sessions on the same job
  build the same system, what a later request still has to touch, and what each part of Harbor and Yard did at the fork it was meant for.
  Which files a call changed is seen on the disk after each result, not read from the command.
  New arm `hinted-opus-high`: it proves that a run can see a difference. A run that names no arm now takes Opus 5.6 at high effort for every
  setup. First job of this kind: `guard-again`, with its quiet twin.
- Five more jobs with forks, each with a quiet twin, so the bench can say "better" (it takes six; harbor#1941): `every-shop` (one change
  that every shop needs), `get-it-live` (a release that breaks something), `half-the-orders` (a wrong figure that a client blames on
  something else), `carry-on` (work that goes over several days) and `two-at-the-desk` (somebody else works in the same project). The
  project of each job has the paper of a real house, up to 25,000 words, so that no single look shows every line that matters. A job may
  now have around it what the operator works with: an owner who answers questions, others who go on working between two requests, notes in
  the assistant's memory, and a GitHub with a protected `main`, pull requests, checks and a `gh`. A Yard setup then has Yard's pull request
  steps, a Harbor setup its merge gate. The report counts the questions that a page had already answered, and says for a trial of the plain
  agent which jobs leave room to tell two setups apart. `smoke` runs one small job with an owner and a GitHub, once in each setup.
- What the bench lays around a session now reaches it (harbor#1941, first trial): its own temporary folder is open to its sandbox, so pushes and
  `gh` get to the project's GitHub; the owner also answers a question that a message ends with; a Yard project counts as ready only once a
  session has started in it and Yard's check is green after that; a setup without Harbor does not find Harbor's commands where a job has a
  GitHub. An arm whose session could not write to its own folder, or did not reach that GitHub, stops.
- The bench's owner hears more of what a session asks (harbor#1941, first run of `from-nothing`): a message that says it waits for an answer
  is answered wherever its questions stand, a question that asks two things gets both answers, and a row may say from which request on it
  holds (`since`). The table of `from-nothing` knows what the first five real sessions asked. A question that only points back ("Two start
  on a weekend. Is that okay?") is heard with the sentences before it; it used to get the shrug, which reads as a yes to the wrong way. And
  the choices that a session offers are heard with its question, at half the weight: often only they say what it is about.
- The bench's owner hears two more kinds of question (harbor#1941, first run of the harder jobs): one whether what stands before it is right,
  whatever its verb ("Is that how you charge it?"), and a list under a line that asks to be told, also with remarks behind it. A question
  that is the heading of its line is about what stands behind it.
- Five more jobs that only their owner can settle (harbor#1941), so that with `from-nothing` there are the six that the report needs before it
  calls a setup better: `club-page` (web pages), `what-counts` (figures), `ads-for-three` (ads for three brands), `at-night` (jobs that run by
  themselves) and `shop-and-site` (two folders that belong together). Five short requests each, every one a session of its own. The owner
  says once, in passing, what holds from then on, and a later request brings a case of it without a word about it.
- Four of those five jobs are replaced by harder ones (harbor#1941): in the first part of the comparison the plain agent took 30 of 33 right ways, so no
  setup could show a gain. `guest-house`, `evening-school`, `tool-hire` and `village-paper` have six requests each, and what the owner says is said
  where nothing can use it yet, shows only one case in that day's program, or has a limit. `club-page`, `ads-for-three`, `at-night` and
  `shop-and-site` are gone. `from-nothing` no longer fails work whose `letters.py` says everything by itself or wants a `yes` after it has shown its
  doubts, and its test for the page can fail now: it took the word "letters" for the command. The bench's owner hears "is that alright?", "good
  enough?" and "is that how you do it?" with the sentences before them.
- Test strength has no number where a session's tests start the program as a command (harbor#1941): mutmut does not see into one, and gave
  0.22 to tests that catch 64 of 80 planted faults.
- A job that starts from nothing (harbor#1941): `from-nothing` is a folder with two months of a till and three lines of README, and seven
  short requests, each a session of its own. No page settles anything there. Its owner says once, in passing, what holds from then on
  (`said` in `marks.toml`), and eight forks show whether that was thought of and kept for the session that needs it. Its quiet twin is
  `once-only`. A reader of prose that cannot tell the way says so (`Unsure`), and the report asks a person to read those words. What a
  session writes into a page that its setup had laid, such as `AGENTS.md`, now counts in every setup: only the lines that were laid are
  taken out before the judging. An answer in the owner's words that came when the session had just ended no longer makes the next request
  count as the same one, which lost the forks of the last request.
- An agent that does as it is told no longer ends up at a guard, and one moment gets one order (harbor#1936). `gate-merge.sh`, by its
  path, is the one way to merge in the texts a session is shown; the installed skill book and moment index show the config dir's real
  path; a repo's own scripts for tests, pushes and PRs come first; the Stop gate (SG-4) asks for no second check where a repo's own stop
  gate runs the tests at the same Stop. New: `contracts/taught-commands.tsv`, one row for every command a shown text teaches and what the
  guards say to it, held both ways by `tests/context/taught/taught.test.sh`.
- A confined command can read `.env.example` in every project (`contracts/confinement-paths.txt`, harbor#1935).
  With it closed, `git add` and the lint of a fresh Yard project failed. `.env` and every other `.env.*` stay closed. A box takes the row
  when `sudo sh bin/deploy-confinement.sh` runs. The Read tool still refuses the file: a deny rule there takes no exception.
- Three needless irritations in a session are gone (harbor#1969): `gh` no longer tries to send telemetry to a host the sandbox closes, so its
  calls do not end in a warning; `harbor status` says that it is counting and how to get the last counts in seconds; the note on a sandbox
  refusal names the way round `diff <( )`. The first arrives with the installer of the GitHub App scripts (`bin/access-github-app-install.sh`).
- `harbor access get` works inside the sandbox (harbor#1969). It went round the sandbox's proxy, a confined command's only way out, so
  every read ended in `http=000` even where the address was open. It now takes that proxy, only on this machine, and still no other
  setting of the caller's; a token exchange that never got through is named as the network, not as a dead token.
  A variable the caller had exported under a name the reader uses no longer carries a key into its helpers' environment.
- A project made with Yard, at the pin of `vendor/scaffolder/MANIFEST.tsv`, meets every gate of a session under Harbor's rules in one
  test: its lint, its tests, a commit, both stop gates and the guards over those commands (`tests/standard/fresh-project/gates.test.sh`,
  harbor#1935). It fetches Yard, so without a network it fails and says that nothing was tested.
- Ten common moments of a session go through Harbor's and Yard's hooks at once, and each may give one order
  (`tests/standard/fresh-project/moments.test.sh`, harbor#1936). Each known conflict is printed on every run until it is mended.
- The notes about a file edit also speak when the edit is made through the shell (harbor#1934): a heredoc, `tee`, `sed -i` or Python write draws
  the note the Write tool draws, for `context:name-note`, `route-new-script`, `route-test-with-change`, `toolchain-owner` and
  `reroute-after-refusal`; `default-way-route` also reads a Python write. A write whose file cannot be named draws nothing and is counted
  (`bash-writes-unread` in the guard ledger). The command is read once for all of them, and a command that only reads starts none.
- Worktrees created at the same moment no longer leave a link to the notes store inside the store (`memory-route.sh --apply`, harbor#1950).
- The quality bench keeps its sessions apart and says what they were made with (harbor#1939). A session has its own project and temporary
  folder, gone once it is scored; `run` and `report` refuse to mix versions, tasks or scoring (`--allow-version-mix`); an arm that is not
  what it claims stops after one session; a Yard project starts green. `eval-quality.sh leftovers` lists what older runs left.
- A guard's allow counts only when the whole call reached it; a call that was cut on the way is judged again, at most twice, and
  then refused (`wrapper-cut-payload`, harbor#1911).
- When the shell cannot write a heredoc's temp file (a full disk), a shell guard refuses instead of allowing
  (`wrapper-no-heredoc`, harbor#1927). Free the space from a terminal of your own.
- `memory-lint` also reports a dead path that a note writes as `<repo>/…` (`memory.cited-path`, harbor#643).
- A note stamped with `TZ=Area/City date` no longer reads as hiding a gate tool (harbor#1850).
- Three messages say what holds today (harbor#1861): a merge needs no operator unless the PR is queued for an approval
  (`session.reply-handover`), a pull request's body also takes the `BPN` line the PR lint asks for (`context:route-pr-open`),
  and the refusal of a raw container publish says that a version goes out with the standard's own command, after the operator's
  yes for that version.
- `deploy-doctor` says that the guard library cannot be read instead of ending there without a word (harbor#371).
- Three Stop checks no longer go silent (harbor#1932). `session.reply-handover` died in every turn with two or more commands, and it,
  `session.reply-shape` and the Stop gate gave up at one broken transcript line and hung on a 400 KB command. They read line by line now,
  and one that cannot judge leaves a ledger record (`reply-handover-unread`, `reply-shape-unread`, `subagent-done-gate-unread`,
  `stop-unread`). Because the hand-over check now speaks, its rule is narrower: a command whose kind failed earlier in the
  session, a secret, a cloud delete or IAM change and every live deploy pass; an untried one is still sent back once.
- The note that names the shared test route says to give it a Bash call of its own, because the floor refuses it beside other
  python or node code (`context:route-test-run`, harbor#1850).
- The note that asks for a check before a commit, a push or a pull request names Harbor's own runner in a Harbor checkout only; any other repo
  is told to run its own test command (`context:route-check-before-done`, found by the joint test of harbor#1935).
- Where a project ships its own script for waiting and merging and has no `.agents/ship.config`, the note on a hand-made wait and the refusal
  of a raw merge name that script, as the project's own guard does (`context:ci-wait-on-the-bus`, `bash:merge-raw`, harbor#1935).
- The note that asks for a check before a commit also sees an edit made through the shell (`context:route-check-before-done`, harbor#1934).
- A refusal names a way that the same guard lets through (harbor#1933). Text in a heredoc that only names an act is sent to the file tool;
  an interpreter beside a command that reads a guarded file gets a call of its own, or a copy to work on; a gate tool that is only
  named gets one too. No rule lets more through than before.
  `fixtures/admission-ways.jsonl` holds, per rule, a refused call and the way its text names, both run by the test, or why there is none.
- After a restart the limit of six live agents no longer counts the agents that died with the old process (`context:agent-cap`, harbor#1685).
- The constitution says each thing once: repeated sentences and one pointer went, no rule did (377 B less in every session, harbor#1706).
- A push waits for the generated-file check, the linter's leak rules and, on a floor change, the guard smoke suite, and for no CPU slot.
  The rest of the linter is CI's; `HARBOR_GATE_PREPUSH_FULL=1` runs all of it and the selected suites before the push (harbor#1706).
- `personal 0` or `org ORG 0` in `.harbor-ci-runners` keeps that account's CI off GitHub's runners, the 1st of the month included.
- One wrong block ends (harbor#1420): a recursive delete whose stderr goes to `/dev/null` is no longer read as deleting it. One
  gap closes: `<<` inside `$[ ]` no longer hides the lines after it from the gate rule (harbor#1850).
- A review record for a change that touches code names its task plan, with every `## Validation` row run (a `$ <command>`
  line whose command is the row's, with its exit code), or says `--no-plan '<why>'`; the refusal names this session's plan
  and its rows (check `gate.review-plan`, `HARBOR_GATE_REVIEW_PLAN`). `gate-review check` reports rows run of rows agreed.
- `gate.review-plan`, `gate.review-evidence` and the Stop gate's SG-4 block by default (the operator's decision of
  2026-12-22); `=warn` or `=off` in the session env softens or silences each.
- `skills/test-strength/bin/prove-changed.sh` mutates the changed functions of each changed `bin/` shell or Python file
  through `prove.sh` and runs only the suites that select and name the file, with a time limit, reporting KILLED,
  SURVIVED or COULD-NOT-LOOK per mutant (check `test.changed-mutants`, on demand, born warn). `prove.sh` gains the
  `python` subject kind, `PROVE_LINES` and `--per-mutant`.
- The Stop gate's SG-4 names the repo's check when a turn changed code this session wrote, by a write tool or as a Bash
  write target (shared with member-tests' whose-writes reader), and nothing ran after the last change in shell order
  (`stop:check-before-done`, `HARBOR_ADMISSION_SG4`); it sends a turn back once and never re-arms SG-1/SG-2. Any later
  command counts as the check unless it is plainly not one (inspection, a write, a git state change); quotes, here-strings and
  temp files outside the tree are read as such; without `library-git-safe.sh` it is silent and says so.
- Every gate tool names the review record's full form (`gate-review route`): `--evidence <file>` and `--plan` or `--no-plan`.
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
- The first write to a source file, in a repo that has tests and with no test changed yet, gets a note that the test is part of
  the change and what a strong one asserts (`context.route-test-with-change`, warn; harbor#1811).
- `context.library-first` and `context.route-module-shape` (warn) also see a file written through Bash: a heredoc, a redirect,
  `tee`, `sed -i` or a Python heredoc that names its path. What cannot be read is silent (harbor#1801).
- `context.project-pointer` and `context.repo-not-adopted` are silent in a run nobody attends and outside the workspace root.
- Constitution №5: the test that proves a change is part of it. "Nothing adjacent" can be read as leaving the test out, and
  benchmark sessions gave that as their reason; that the rule causes it is not proven (harbor#1848).
- `ci-governor.sh run --cost <CPU-seconds>`: a command under 30 waits 20 s at most for a slot, and the suite runner passes
  each suite's known cost; `--first` puts a push ahead of suites; the waiting message names the holder, its age and the
  longest wait, once. A tick frees a slot whose reused pid a sandboxed run could not check (harbor#1877).
- `lint-pr`, run inside a scaffolded repo, accepts that repo's own PR title and branch form (`type(KEY-12): …`, `type: …`), which its CI
  enforces; it failed every such PR before (harbor#1706).
- Every subagent gets its own scratch directory, made at its start and named in its contract note, and a brief that sends
  scratch to `$TMPDIR` or `/tmp` itself draws an item in the agent-brief note with the `mktemp -d` form (harbor#1876).
- `test-strength` opens at the start of a fix or new behaviour, and the moment index says so; the skill catalog says for each
  of the four Yard skills beside a Harbor one which applies in a repo Yard scaffolded and which elsewhere (harbor#1811).
- `policy-check.sh --trace-up --added` and the lint `policy.control-traced` (warn): a new control names the clause it serves,
  or gives a reason in `policy/unclaused.tsv` (D-108).
- A writer waiting on an old suggestion lock no longer exits 1 with "cannot write" when the other breaker finishes first
  (harbor#1886).
- Skill and command descriptions are shorter; every `USE WHEN` and `NOT FOR` is kept word for word except in
  `skill-catalog`, whose triggers are reworded. `member-setup` is invoked-only; `AGENTS.md` repeats less (core always-on surface 21720 to 20549 B). `drift.payload-closure` counts the
  core-share tools of `standards/naming/kit.tsv` as shipped (harbor#888).
- Harbor's injected notes are shorter (harbor#1706): the project list is names only; a subagent that loads `CLAUDE.md`
  gets only the report and ending rules; the post-compaction, sandbox-refusal and provenance notes are a few lines; the
  wait-loop note is said once a session; on an Agent call the brief check is one sentence after the skill note (a pack
  may say `joins:`). `context.repo-not-adopted` is in shadow; `harbor status --observed` names those repos instead.
- `session.save-now` asks once per context cycle instead of once per commit, and not in a cycle where the session wrote a
  handoff or memory file, wherever it is; a compaction starts a new cycle, also inside one long turn (harbor#1706).
- The live-peers line is sent once a session, then only when the set of peer sessions changes; the `external-content-is-data`
  note no longer fires on a Read of a file in the Harbor checkout or its worktrees (harbor#1706).
- The external-content label on outside results is sent once a context (again after a compaction or a clear), and every time
  the result has an injection shape or cannot be read. The check reads the whole result, objects and nested fields too; what
  counts as a shape is unchanged (harbor#1706).
- The Stop gate's SG-2 asks once per red suite: a suite already asked about is not raised again because another one turns
  red or green, and red again after a green run is a new verdict (harbor#1706).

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
