---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/lint-conventions.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/lint-conventions.sh, lines 1-26 (before this edit)

```text
!/usr/bin/env sh
GOVERNANCE (harbor#3 follow-on) — enforce the conventions in standards/naming.md
and the house style the floor scripts already follow.

WHY THIS EXISTS: an audit on 2026-07-25 found harbor had NO CI, NO active git
hooks, and exactly ONE continuously-enforced rule (the work-log gitleaks
pre-push gate). Everything else — including contracts/README.md's claim that
"a CI freshness check fails if a consumer's vendored copy drifts" — was prose.
A convention nobody checks is a suggestion; this file is what makes them real.

  sh lint-conventions.sh            # check, exit 1 on any violation
  sh lint-conventions.sh --list     # show the rules and their status
  sh lint-conventions.sh --ids      # each rule's id and the deprecated letter id it succeeds

RULE IDS ARE <family>.<slug> (D-10, harbor#957): the first word of each `rule "…"` line, and
permanent (D-19). The letter ids they replaced (F1, X5, …) are deprecated, never reused: a
rule's letter is its function's suffix, `rule_F1() {`, so `--only F1` still runs
admission.kill-switch-first. A rule born after harbor#957 has no letter: its function is
named after its id (`rule_lint_id_one_meaning`). Output, LINT_REDLOG and the finding records
carry the id; lint.id-one-meaning holds the map to one meaning per id.
DELIBERATELY ONE FILE (docs/explanation/modularity.md): a flat list of independent
rules. Same argument as floor-test.sh — no rule can affect another, so a
split relocates lines without shrinking any blast radius.

Every rule states a CHECKABLE assertion and prints the offending path. Adding
a rule here is how a convention becomes binding.
```

## bin/lint-conventions.sh, lines 73-86 (before this edit)

```text
── the finding record (harbor#590, contracts/finding.md) ────────────────────
Every ADVISORY line is printed beside `_adv <ID> <subject>…`, and lint FL2 fails a line that is
not. The SUBJECT IS SUPPLIED HERE, NEVER PARSED FROM THE MESSAGE: a repo-relative path, a skill or
repo name, a `kind:name` — never a count, a size or a date, which stay in the message as evidence.
`bin/lint-test.sh is 1983 lines` changes on every commit, so G1's subject is the path alone and an
accepted G1 re-opens only when the set of files changes. `-` marks a line that continues the one
above it and adds no subject.

COST: with HARBOR_LINT_FINDINGS_OUT unset — every push, every CI run — it is one `[ -z ]` per line and
writes nothing. bin/lint-findings.sh sets it, once a day at most, to reconcile the census into issues.
LINT_REDLOG (harbor#577): bad and _adv append the rule id to it, so a run of the lint suites names
every rule that went red at least once. bin/lint-rule-health.sh reads it; unset, it costs one [ -z ].
NOT A HARBOR_* KNOB, deliberately: it can never change a verdict (a failed append is swallowed),
so it must reach every suite's linter, and t_init clears inherited HARBOR_* to keep knobs out (C10).
```

## bin/lint-conventions.sh, lines 119-143 (before this edit)

```text
── --only <ID> · run exactly one rule (harbor#537) ──────────────────────────
WHY THIS EXISTS: every rule ran on every invocation, and the lint suite (then bin/lint-test.sh) calls
this file ~39 times. Re-measured 2026-09-17 for harbor#531: the suite took
1,371 s and 78% of it was three arms asking a WHOLE-TREE lint a question about
one rule — X7 alone paid 7 whole-repo runs for 679 s. It also made §2.10
unreachable in practice: watching ONE rule go red meant running all 78.

AN UNKNOWN ID IS A HARD ERROR, never a quiet run of nothing. `--only X7x`
selecting zero rules and exiting 0 would report "0 violations" about a rule
that never ran, which is the same false green the `drift.renew-check` tokens exist
to keep apart: "I could not look" must not render as "nothing is wrong".

AND `--help` IS ANSWERED FOR REAL, WHICH IT WAS NOT BEFORE. Rule S4 requires
every hand-invocable bin/*.sh to answer the flag, and it matches a `case`
PATTERN rather than the word, precisely so a script that only TALKS about the
flag cannot pass. This file passed anyway, and measured 2026-09-20 on 8ea3d70
the pass came from ONE line — a comment inside rule CU1 quoting a DIFFERENT
script's arms, `help` is spelled `""|-h|--help|help`. Strip comments and the
file matched S4's pattern zero times, while `sh lint-conventions.sh --help`
printed `78 rules, 14 violation(s)`: it ran the whole linter. S4's own regex
does not self-match — `--help\)` is not `--help)` — so this is the comment
case from the guard-satisfied-by-its-own-comment class, not self-reference.
Until now it cost a silently ignored flag; with unknown options refused it
would cost `exit 2` on `--help`, so the flag is handled here rather than
grandfathered. S4's blind spot is a separate defect and is NOT fixed here.
```

## bin/lint-conventions.sh, lines 170-180 (before this edit)

```text
BOTH SKILL HOMES (2026-07-30). `vendor/skills/` holds vendored upstream skills;
`skills/` holds the ones Harbor authors, and it was created outside every rule
in this file — N1, N2, V1 and T6 all globbed `vendor/skills/` alone, so the
first Harbor-authored skill could have had any directory name, any frontmatter
key, and no SKILL.md at all, and this linter would have reported 0 violations.
A new tracked home is not governed because it looks like the governed one.

V1 is deliberately NOT extended: it asserts every skill has a PROVENANCE row,
and a Harbor-authored skill has no upstream to cite. skills/README.md makes
that argument, and forcing a row would make vendor/skills/PROVENANCE.md lie
about its own contents — which K1 exists to prevent.
```

## bin/lint-conventions.sh, lines 183-191 (before this edit)

```text
THERE WAS A THIRD HOME AND IT IS GONE, 2026-09-06. `plugins/<name>/skills/<skill>/`
was added here on 09-05 because a plugin skill was invisible to N1, N2 and N3 —
measured on a fixture: moved to `skills/atlas/`, T10 fired immediately; left under
`plugins/`, nothing did. That patch treated the symptom. The tier itself was the
defect: SEVEN of eight gates could not see it (context-budget, skill-catalog,
freshness, doctor, status-gen, skills-install, skills-collide all grep `plugins/`
zero times), so teaching one linter about it left six holes open. atlas moved to
`skills/atlas/` and the tier is retired — see docs/explanation/no-authored-plugins.md and
lint rule X6, which fails if it comes back.
```

## bin/lint-conventions.sh, lines 195-201 (before this edit)

```text
── shared across rules ──────────────────────────────────────────────────────
HOISTED BY harbor#537, AND ONLY WHAT IS GENUINELY SHARED. Each definition
below was measured to be used by a rule other than the one it sat in, so with
one function per rule `--only X7` would have run against an undefined helper.
Twelve of them; everything else stayed in the single block that reads it. The
prose explaining each one stays with the rule that owns the question — the
pointer is the symbol name, which greps to both places.
```

## bin/lint-conventions.sh, lines 207-214 (before this edit)

```text
_export_tree <dev-path>...: this tree does not carry the dev layer, as far as <dev-path>... can tell (harbor#1149).
True when contracts/layers.tsv lists every argument as a dev row and none of them is on disk or in the index; no layers.tsv,
or an argument it does not list as dev, is never an export. The arguments are WITNESSES, not "any dev path", and the choice
is load-bearing: core tells an adopter to write docs/how-to/handover.md (hooks/session-state/session-state.sh) and docs/reports/rejected-approaches.md (contracts/memory-format.md),
so a tree holding either is still the export and must not turn the two rules below red with a fix the export cannot run
(status-plan-generate.sh needs docs/reports/platform-build-tickets.md). The index counts as well as the disk, so a witness deleted from a dev
checkout and not yet committed stays red there. Used by the two rules whose subject is a generated dev-layer file
(doc.status-generated, doc.plan-generated).
```

## bin/lint-conventions.sh, lines 246-249 (before this edit)

```text
The admission guards (harbor#961 W6): what bin/guard-*.sh was, the guards and their library, under the family
names. Every bin/admission-*.sh but the fail-closed wrapper and the tools that share the family (W7 brought six), plus
bin/library-admission.sh and any bin/guard-*.sh that is a file; never a rename shim (a symlink at an old name),
which is the same file again.
```

## bin/lint-conventions.sh, lines 296-303 (before this edit)

```text
_justfile_bin_paths — every bin/ path the justfile names, one per line, sorted and unique. THE ONE
PARSER for the justfile: S5 asks whether each path resolves, C8 asks which tools a recipe runs
(harbor#474). Two parsers would disagree about the same file.
AWK, NOT grep -o AND NOT sed: this box's grep is a ugrep wrapper, so a negative rested on it is not
evidence (F3's note), and BSD sed has no ERE alternation to express the leading boundary this needs.
THE BOUNDARY IS LOAD-BEARING AND ITS ABSENCE WAS S5's FIRST FINDING. Without it `#!/usr/bin/env sh`
inside a recipe body matched, and S5 reported `bin/env` as a missing path — a §2.11 false positive
on its first run. `bin/` must start a word.
```

## bin/lint-conventions.sh, lines 314-328 (before this edit)

```text
── the shellcheck pass · shared by F12 and F13, computed at most once ───────
HOISTED BY harbor#537, AND THE ORDERING BUG IT FIXED IS THE REASON IT MOVED.
F13 read F12's `$_F12RAW` directly, on purpose: re-running the tool over ~180
files for one more pattern would roughly double the slowest rule in this file
(~50 s of a ~115 s whole-repo lint). That worked only while every rule ran, in
order, on every invocation. Once each rule became a function, `--only F13`
died on `_F12RAW: unbound variable` — found by diffing 78 isolated runs
against the whole-tree run, NOT by the suite, which had never run one rule on
its own. The coupling is now a CALL rather than a position: whoever asks first
pays, everyone after reads the memo, and a full run still invokes the tool
exactly once.

THE MEMO IS A GLOBAL, NOT A `$( )`. A command substitution runs in a subshell,
so a cache written inside one is thrown away on return and every caller would
quietly pay again — with the right answer, which is what makes it invisible.
```

## bin/lint-conventions.sh, lines 330-333 (before this edit)

```text
_sc_scope — the scripts F12 and F13 judge, into $_sc_files. F12's -nt/-ot arm
(harbor#811) reads the same list, so the two halves cannot disagree on scope.
The hook engines (D-88, harbor#1272): hooks/<e>/<e>.sh, never the .test.sh beside them, as the renderer defines them. A rule over
bin/*.sh that would lose a moved engine reads these too, so the move narrows no rule.
```

## bin/lint-conventions.sh, lines 351-363 (before this edit)

```text
The tool's own exit status is non-zero whenever it reports ANYTHING, and this
rule cares about one family, so the verdict is the filtered output.

NEITHER COMMENT ABOVE MAY BEGIN WITH THE TOOL'S NAME, and that is not style.
A comment whose first word is that name is parsed as a DIRECTIVE; a prose
sentence after it is a parse error, and the parse error ABORTS THE FILE. Two
such sentences sat at lines 556 and 596 of this very file, and the second was
invisible until the first was fixed, because the abort is serial. Measured
2026-09-16: a bash array planted at line 600 of this file drew ZERO findings
with them in place and SC3030 + SC3054 with them reworded. So F12 -- the rule
that greps for exactly SC3xxx -- read clean over 61 of this linter's 76 rules
because its instrument had stopped, not because the code was POSIX. The arm
below is what makes a re-break loud instead of silent.
```

## bin/lint-conventions.sh, lines 374-379 (before this edit)

```text
THE CACHE (2026-12-07): a full pass is ~210 CPU-s over ~970 files, paid by every lint run of every session though few
files change between runs. One file's gcc output depends only on its bytes, the tool's version, these flags (no -x:
nothing sourced is followed), SHELLCHECK_OPTS and the .shellcheckrc files, so a file is checked once per content under
one key of those: <cache>/<key>/<blob id>, holding its lines with the path cut off. Only a chunk whose run exited 0 or 1
(findings or none) is stored: a crashed run is never cached as clean. Output is still the files' lines in list order,
byte-for-byte the uncached pass. LINT_CACHE=off (or an unusable cache dir, or no git) is the uncached pass.
```

## bin/lint-conventions.sh, lines 458-486 (before this edit)

```text
── N3 · a NOT FOR handoff names a skill that exists (harbor#273) ───────────
THE DEFECT, AND IT WAS SHIPPED BY A DEPLOY. On 2026-08-22 twelve skills were
renamed PascalCase -> kebab-case, which is what N1 above requires. Two
`description:` lines still handed off to the old names — `(use RedTeam)` and
`(ExtractWisdom)` — and N1 cannot see that: it checks a skill against its own
directory, never against the names it POINTS AT.

Why the description and not the body. `skill-catalog` renders the description, and
most skills on this box are hidden from the model's listing, so a `NOT FOR`
clause is the routing an operator actually follows. A name in the body is prose
the reader meets after opening the file; a name in the description is a
signpost, and a signpost to nothing is worse than none.

WHY THIS IS A RULE AND NOT A ONE-OFF EDIT. The two references were fixed in the
same commit as this rule, and without the rule the next rename re-opens the
class silently — the reference lives in a different file from the thing renamed,
so nothing about the rename looks wrong. That asymmetry is the whole argument.

NARROWLY SCOPED, BECAUSE THE WIDE VERSION WAS MEASURED AND REJECTED. Rewriting
every PascalCase skill name anywhere in the sources touched 209 lines across 29
files and mangled prose — `# Fabric` became `# fabric`, "When to Use Fabric CLI
Directly" lost its capital — because those strings are also ordinary English and
product names. So this reads ONLY the parenthesised names inside a `NOT FOR`
clause of a `description:`, and only flags one that looks like a skill
reference: PascalCase or kebab-case with no spaces. A parenthetical like
`(Research)` names a skill nothing provides, and is a block since the operator's
decision of 2026-10-29 (harbor#1010): the target is looked up in harbor, a registered
pack and the installed skills, so a cross-repo target passes and a typo stays red. Where
nothing outside harbor can be listed (CI), an unresolved target is noted, not judged.
```

## bin/lint-conventions.sh, lines 552-555 (before this edit)

```text
── N2 · no NEW bespoke frontmatter keys ────────────────────────────────────
The harness reads a fixed key set; anything else is dead weight that invites
per-repo divergence. version:/effort: are upstream legacy — recorded as known,
so the rule catches NEW inventions rather than re-flagging the backlog.
```

## bin/lint-conventions.sh, lines 575-585 (before this edit)

```text
── N4 · every name passes the naming registry's own lint (warn, harbor#950) ──
standards/naming.md is the standard and standards/naming/*.tsv its registry; bin/lint-name.sh judges
every tracked name against them. This rule only RUNS it and relays its findings: a second spelling
of the grammar here would be the copy the registry exists to remove. Warn like every naming rule
(§10.3): the legacy names are exemptions that only shrink, so what prints is what a branch added.
A lint that could not judge (missing, or exit above 1) is a VIOLATION: "I could not look" must not
read as "nothing is wrong".
THE RED LOG CARRIES name.* IDS, NEVER N4, FOR A NAMING FINDING (harbor#950). Each rule is promoted to
block on its own 4-week record (§10.3), so lint-name.sh writes its own rule ids to LINT_REDLOG and
the relay below writes none: under one N4 id the record would say nothing per rule. N4 is red in the
log only when it could not judge, through bad().
```

## bin/lint-conventions.sh, lines 609-625 (before this edit)

```text
── standard.names-added · every path the branch adds passes bin/lint-name.sh (warn, harbor#968) ──
N4 judges the whole tree, so what it prints mixes what a branch added with what the legacy list never covered.
This asks the narrower question on its own record: of the paths THIS branch adds against its base, which break
the grammar? It RUNS `bin/lint-name.sh --added` and relays its findings, as N4 does, so the grammar stays in
the registry and one spelling of it exists. It exists so the backlog of legacy names stops growing while the
rename waves wait. Warn; promoting it to block is a person's PR (standards/naming.md §10.3, D-64), and nothing
here moves it.
THE RED LOG CARRIES standard.names-added FOR AN ADDED PATH THAT BROKE THE GRAMMAR, through _adv: that is the
rule's own record (lint-name.sh also writes the name.* rule ids it went red on). N4 records none of its own
because its findings are not one rule's; this rule's are, and its 4 weeks are counted from this id.
A lint that exits above 1 could not judge and is a VIOLATION, as in N4: an unreadable registry or private overlay
exits 3 too, and must not be taken for a missing base. A lint that is not in the tree is skipped by name, because
N4 on the same tree already makes that a VIOLATION and a second one would count it twice. A tree that is not git
has no branch to ask about, and one with no base to compare against (a shallow clone, no origin/main) could not
look: that is said as an advisory, never silence, so a missing base never reads as "no path was added". THE
MISSING BASE IS TOLD FROM THE OTHER EXIT-3 CAUSES BY lint-name.sh's `no base to compare against` FAIL line; if that
wording moves, a missing base turns into a VIOLATION, which is loud, never a silent pass.
```

## bin/lint-conventions.sh, lines 653-659 (before this edit)

```text
── module.graph-conform · the reference graph passes bin/lint-module.sh (warn, harbor#996) ──
Builds the graph into a temp file (never build/graph.tsv: a stale one is exactly what this must not judge)
and RUNS bin/lint-module.sh on it, relaying its findings as advisories like N4 does: the rules, their modes
and their ids are lint-module.sh's and controls.tsv's, so a second spelling here would be the copy the
registry exists to remove. Cost: one doc-graph-generate.sh build, about 9 s on the box. Without python3 the graph
cannot be built, and that is said as an advisory, never silence: "could not look" must not read as clean.
A tree that carries neither tool is not a harbor checkout and is skipped, as the fixture trees are.
```

## bin/lint-conventions.sh, lines 691-695 (before this edit)

```text
── doc.refs-conform · the entry docs pass bin/doc-refs.sh (warn, harbor#996 E1) ──
RUNS bin/doc-refs.sh on this tree and relays its findings as advisories, as N4 and module.graph-conform do: the
rules, their modes and their ids are doc-refs.sh's and controls.tsv's, so a second spelling here would be the copy
the registry exists to remove. A citation it could not look at (a sibling checkout absent in CI, a shallow clone)
is counted NOT JUDGED in its summary line, which is printed when there is no finding. A tree without the tool is skipped.
```

## bin/lint-conventions.sh, lines 719-724 (before this edit)

```text
── standard.shape-conform · every instance carries its kinds.tsv shapes (warn, harbor#996 G2) ──
Builds the graph into a temp file (never build/graph.tsv: a stale one is what this must not judge) and RUNS
bin/standard-shape.sh on it, relaying its findings as advisories as module.graph-conform does: the rule, its mode
and its id are standard-shape.sh's and controls.tsv's. Cost: a second doc-graph-generate.sh build (about 9 s of CPU on the
box) and one catalog listing (under 1 s). Without python3 no graph is built, and that is an advisory, never silence.
A tree that carries neither tool is not a harbor checkout and is skipped, as the fixture trees are.
```

## bin/lint-conventions.sh, lines 817-831 (before this edit)

```text
EXEMPT, with reasons — encoded so the rule does not flag correct design:
  library-admission.sh   — SOURCED, so `set -eu` would leak into every caller
  library-log.sh     — SOURCED, the same reason (harbor#771)
  deploy-install-lib.sh — SOURCED, the same reason (the install standard, harbor#765)
  library-fs.sh      — SOURCED, the same reason (harbor#618)
  ci-runners-*-lib.sh — SOURCED by ci-runners.sh, which holds the strict mode (harbor#1060 split)
  library-gate.sh    — SOURCED, the same reason (harbor#1018)
  audit-stream-lib.sh  — SOURCED, the same reason (harbor#1181)
  library-alert.sh   — SOURCED, the same reason (harbor#618)
  library-hub.sh     — SOURCED, the same reason (harbor#1278)
  library-git-safe.sh — SOURCED, the same reason (harbor#1278)
  library-board.sh   — SOURCED, the same reason (harbor#1278; operator yes 2026-11-08)
  library-pack-version.sh — SOURCED, the same reason (harbor#1278)
  library-clipboard.sh — SOURCED, the same reason (harbor#1597)
  worklog-*.sh   — contractually fail-open ("every path exits 0"); -e would abort
```

## bin/lint-conventions.sh, lines 840-851 (before this edit)

```text
EXTENSIONLESS EXECUTABLES ARE SCRIPTS TOO (2026-07-30). Every rule in this file
globbed `bin/*.sh`, so `bin/gcx` and a second extensionless tool — a gcloud identity selector and
a credentialed API client, the two most security-relevant tools added since the
floor — were governed by nothing. S2 saw them (it globs bin/*) and passed them
on the filename alone. Coverage that depends on a filename extension is coverage
nobody chose.

A NON-sh INTERPRETER IS ALLOWED, WITH A REASON IN THE HEADER. This is S1's own
"documented exceptions only" applied where the exception is legitimate rather
than grandfathered: a zsh tool needs `emulate -L zsh`, `setopt` and process
substitution for its leak-free token path, and rewriting that in POSIX sh to
satisfy a linter would trade a verified control for a green check.
```

## bin/lint-conventions.sh, lines 895-930 (before this edit)

```text
── S4 · every hand-invocable bin/ script answers --help (harbor#140) ───────
THE DEFECT. Harbor had no way to learn what a script does except opening it:
27 of 55 non-exempt scripts answered nothing, and the failure is not aesthetic.
A caller that cannot ask a tool what it does reads the tool's SOURCE, which is
how a caller ends up depending on an internal that was never a contract — and
a --help is a paragraph where a script can be 600 lines.

IT IS ALSO A HAZARD, NOT ONLY A GAP, and that is what made it urgent. Measured
2026-08-20: a sweep of `bin/*.sh --help` ran past FIVE MINUTES before it was
killed, because a script with no argument parser does not ignore --help — it
does its work. Five of the twenty-seven were mutators. harbor#140 records the
sibling shape: a script that READS STDIN on --help, which is a hang in CI or in
a hook rather than a missing message.

So the convention S4 enforces is not "has a usage() somewhere". It is a --help
case, and the fix shipped with this rule puts it immediately after strict mode
in every one of the 27, ahead of any work.

── THE EXEMPTIONS, WRITTEN DOWN RATHER THAN IMPLIED ───────────────────────
harbor#140 asks for exactly this: an exemption is a decision, and a silent one
is indistinguishable from an oversight.

  *-test.sh      a suite is invoked by CI through contracts/suites.txt and by
                 `harbor lint`, never typed at a prompt. Its name IS its
                 surface, and 53 of them would make this rule noise.
  the hook list  invoked by the HARNESS with a JSON payload on stdin, never by
                 a person. A --help case on one is dead code at best; on a
                 guard it is a branch in the security floor's hot path, which
                 is ~790 invocations per suite run.
  library-admission.sh   sourced, not executed. It has no argv at all. library-log.sh too
                 (harbor#771): a --help arm there would answer the CALLER's $1.
  replay-worker  spawned by eval-replay.sh as a background pipeline, same argument.

NOT EXEMPT, DELIBERATELY: the installers and the pinners. They are the scripts
an operator runs by hand least often and therefore remembers least, and they
are the ones where guessing at an invocation is expensive.
```

## bin/lint-conventions.sh, lines 944-963 (before this edit)

```text
A `case` PATTERN, not a mention. `--help` appears in prose, in a printed
remedy and inside a usage() body all over this repo, so grepping for the word
would pass a script that only ever TALKS about the flag — the same
false-negative shape F9 exists for one layer up.

COMMENTS ARE STRIPPED FIRST (harbor#579). The pattern alone still passed
bin/lint-conventions.sh, which did not answer the flag: its one match was a
comment inside rule CU1 quoting how bin/cu's dispatcher spells ITS help arms.
Whole-line comments go, and so does a trailing ` #…` — a `case` arm puts
`--help)` before any comment on its line, so cutting at a space-hash cannot
remove the arm, while `${#v}` and `$#` carry no space and survive.

A MATCHER OVER SOURCE CANNOT CLOSE "DOES IT ANSWER THE FLAG". Only running
the script can, and running all of them is not free: #140 measured a sweep
past five minutes because a script without a parser does its work on
--help, and #144 owns the mutators among them. So this rule proves the arm
exists, and the running proof lives where it is cheap — tests/lint/conventions/conventions.test.sh
runs this linter with --help and fails if it prints a report.
A tool on the install standard answers it through il_parse (bin/deploy-install-lib.sh), whose own arm is
held to this rule by the install-lib suite: the call AND the source line, or il_parse is undefined.
```

## bin/lint-conventions.sh, lines 973-985 (before this edit)

```text
── S5 · the justfile names scripts that exist (harbor#140) ─────────────────
S4 makes each script self-describing; this keeps the INDEX of them honest.
harbor#140's own words: "without it the justfile rots the first time someone
adds a script and does not add a recipe" — the rot that actually bites first is
the other direction, a recipe still naming a script that was renamed or
deleted, because `just --list` keeps printing it and reads as a working
surface. One deterministic check, no judgement: every bin/ path a recipe names
must resolve.

NOT A COMPLETENESS CHECK. Requiring a recipe per script would make the justfile
a second copy of bin/, which is the copy T2 exists to prevent, and it would
make adding an internal helper a two-file change for no gain. The justfile is
curated on purpose — what an operator TYPES, not what exists.
```

## bin/lint-conventions.sh, lines 1004-1022 (before this edit)

```text
── S6 · a script that was executable stays executable (harbor#574) ───────
NOTHING IN THIS REPO READ A FILE MODE. A one-line comment edit to
bin/drift-install.sh went through a temp file, `mv` did not carry the mode,
and 100755 -> 100644 rode 8/8 CI checks, 78 lint rules and four suites. Every
caller ran it as `sh <path>`, so nothing exercised the bit, and the only place
the change was ever visible was a `git diff` the operator happened to read.

THE EXPECTATION IS DERIVED FROM HISTORY, NOT A LIST. bin/*.sh splits 95/71
between the two modes, so "every script is 755" would go red on 71 files and
be switched off in a day (§2.11), and a list of the 95 is a copy that drifts.
What a branch must not do is LOSE a bit its base had: the base's own mode is
the expectation, per file. A file that still opens with `#!` declares that it
is run, so a lost bit on one is a defect; a file with no shebang is sourced,
and dropping its bit is a deliberate change this rule leaves alone.

THE BASE IS THE MERGE-BASE, NOT origin/main. Diffing against main's tip would
read a bit main GAINED after this branch forked as a bit this branch LOST —
a false positive on every stale branch. The diff runs to the WORKING TREE, so
`just lint` sees an uncommitted `mv` too; in CI the tree is the commit.
```

## bin/lint-conventions.sh, lines 1034-1040 (before this edit)

```text
RENAMES ARE FOLLOWED (Codex on #693). With --no-renames a `git mv` that
also dropped the bit is a deletion plus an addition, and neither record
carries the 100755 -> 100644 pair, so the loss was invisible. -M pairs
them into one R record whose LAST field is the new path. An unstaged
plain `mv` is still invisible here — its destination is untracked until
it is added — and is seen the moment it is committed, which is the tree
CI and pre-push judge.
```

## bin/lint-conventions.sh, lines 1102-1105 (before this edit)

```text
── F5 · every floor_block call site carries a <rule>.<shape> id ───────────
Without one the record logs `unclassified` and the block is invisible to
`admission-observe-report.sh` — a rule that fires and cannot be counted, which is the
exact condition harbor#41 exists to end. Silent, so it needs a mechanism.
```

## bin/lint-conventions.sh, lines 1109-1120 (before this edit)

```text
THE SCOPE IS EVERY GUARD, NOT THREE NAMED ONES (harbor#588). The title says
"every floor_block", and a hand list of three files is a copy of a fact the
tree already holds: a fourth guard that called floor_block with no id would
have passed. The set is now the admission guards (_admission_guards) — library-admission.sh defines the
function and admission-cloud.sh / admission-destroy.sh decide through
permissionDecision, so today they contribute zero call sites, not a gap.

WHOLE-LINE COMMENTS ARE DROPPED FIRST, because widening the scope brought in
prose: admission-cloud.sh:66, admission-destroy.sh:48 and three lines of library-admission.sh
say "floor_block" in a comment, and #588 first counted those five as
unchecked CALL SITES. They are sentences. Counted as calls they would have
made this rule fire on documentation — the false positive §2.11 names.
```

## bin/lint-conventions.sh, lines 1137-1145 (before this edit)

```text
── F16 · a refusal prints its narrowest true remedy, not the kill-switch ──
floor_block printed `HARBOR_ADMISSION_DISABLE=1 claude` under every one of ~110
rules: turn all of them off to get past one (harbor#482). The narrow remedy
for one refused call is a `!` command, which is not a tool call. The blanket
hatch is the TRUE remedy in exactly two places, named here with why:
  admission-integrity.sh  the SessionStart gate refuses the SESSION; relaunching is the only door in
  admission-hook.sh       fail-closed: no guard can evaluate ANY call, so a per-call remedy is none
THE SCOPE IS DERIVED: every admission guard plus every file admission-install.sh's
GUARDS line installs, so a new floor file is in scope the day it is pinned.
```

## bin/lint-conventions.sh, lines 1162-1171 (before this edit)

```text
── G1 · large files carry their reason, and new ones stay small ───────────
See docs/explanation/modularity.md. The point is NOT to forbid large files — the floor
guards are deliberately monolithic (F1 needs the kill-switch as the first live
line; B6 hash-pins each file; per-rule files would add a fork per rule, and
DE-09 records that a fork regression turned SessionStart into a fail-OPEN
bypass). The point is that the permission must be ARGUED in the file's own
header, so it cannot spread by imitation.
300 lines: above p75 (176) and below p90 (425) of bin/*.sh, so it flags the
outliers and nothing routine. ADVISORY — a size threshold is a smell, and
promoting a smell to a build failure is how a linter gets routed around.
```

## bin/lint-conventions.sh, lines 1177-1187 (before this edit)

```text
NON-COMMENT LINES, because the rule was penalising the header it exists to
require. It counted every line, so a file that answered G1 properly — a long
WHY block above the code, which docs/explanation/modularity.md and this whole repo
ask for — crossed the threshold BECAUSE it was well documented. eval-replay.sh and
eval-replay-corpus.sh were advised on for months while carrying exactly the
explanation the rule wanted; measured 2026-08-01, they are 375 and 328 total
lines but 207 and 183 lines of actual code.

A rule whose easiest fix is "delete the comments" is teaching the wrong
lesson. The exemption header still works and is still the answer for a file
that is genuinely long; this just stops the counter mistaking prose for size.
```

## bin/lint-conventions.sh, lines 1190-1206 (before this edit)

```text
The reason must appear in the header block, not anywhere in the file: a
justification buried at line 800 is not one the next reader will find.

THE HEADER IS THE LEADING COMMENT BLOCK, NOT A FIXED 40 LINES (harbor#578).
`head -40` repeated the defect the counter above already paid for, one line
down: bin/lint-test.sh (now tests/checks/) named its exemption at line 54 of a long WHY block, so
G1 advised on it BECAUSE its header was thorough. The window is now derived
from the file's own shape — every line from the top until the first line
that is neither a comment nor blank — so a long header is read whole and a
reason written after the first line of code still does not count.

ONE LINE OF CODE BELONGS TO THE PREAMBLE, AND ANOTHER RULE PUT IT THERE. F1
requires a guard's kill switch to be its FIRST live line, so bin/admission-bash.sh
opens with it at line 2 and argues its size at line 16. The first cut of this
window stopped at line 2 and advised on admission-bash.sh — a rule obeying F1 was
penalised by G1. So the kill-switch line is skipped when it sits in the first
three lines, which is exactly where F1 puts it, and nowhere else.
```

## bin/lint-conventions.sh, lines 1212-1218 (before this edit)

```text
ADVISORY, printed like X2/X3 — NOT `bad`. docs/explanation/modularity.md says in
so many words that "promoting a smell to a build failure is how a linter
becomes something people route around", and the first version of this rule
contradicted the doctrine it was written to enforce. It caught that by
firing on bin/eval-replay.sh at 311 lines, which is the rule working: a file
crossed the line as it grew, and the right response is a note to carry into
the next PLANNING session, not a mid-task split under a full context window.
```

## bin/lint-conventions.sh, lines 1224-1229 (before this edit)

```text
── F4 · a test must never point a guard at the operator's LIVE config ─────
A guard invoked without CLAUDE_CONFIG_DIR resolves its config dir to
$HOME/.claude. Three invocations in floor-test.sh had done exactly that since
they were written; it stayed harmless only because nothing in the floor wrote
anything, and OBSERVE-1's mutation pass turned it into a real escape into the
operator's MEMORY tree within minutes (DEAD-ENDS DE-13).
```

## bin/lint-conventions.sh, lines 1232-1277 (before this edit)

```text
THE RULE'S OWN JUSTIFICATION MOVED, and the message moved with it. It used to
say "would hit live ~/.claude", which harbor#343 made false: the ledger sink now
follows the WRITER's location, not the caller's environment. Measured after
rebasing onto it — both offending suites, no CLAUDE_CONFIG_DIR, ZERO new records
in the live ledger. A matcher fixed while its stated purpose is stale is how a
rule turns into documentation, so the purpose is restated rather than inherited.

What is still true: floor_config_dir() reads CLAUDE_CONFIG_DIR, and guard-bash
and guard-selfedit build CFG_RE from it. A suite spawning a guard without it has
its SURFACE rules evaluated against the operator's real ~/.claude, so the
verdict depends on the machine rather than on the fixture. Hermeticity, not
contamination — a weaker consequence than the old one, and a real one.

harbor#348. This rule was LIVE but blind to the one shape that actually occurs,
and it checked 4 of 42 suites. Four defects, and fixing any one alone leaves the
escape hidden:

  1 · THE FILE LIST WAS HAND-WRITTEN — floor-test, normalize-test, marker-test,
      stop-guard-test. The destroy and cloud guard suites were not on
      it, and both fire a guard with no CLAUDE_CONFIG_DIR. Now derived from
      bin/*-test.sh, so a new suite there is covered BY DEFAULT. Suites under tests/
      spawn guards through tests/admission/helper/lib.sh, whose t_init exports a sandbox config dir.

  2 · STAGE 2 REQUIRED THE GUARD FILENAME ON THE SPAWN LINE, and every suite
      assigns the path once (`GUARD="$DIR/admission-destroy.sh"`) then spawns through
      the variable. The filename line has no `sh "$`, the spawn line has no
      filename, so the two conditions never co-occurred. Measured: with the
      original matcher, a PLANTED literal-path escape fires and a planted
      variable-form escape does not. Variables assigned a guard path are now
      collected and their spawns matched too.

  3 · COMMENTS WERE MATCHED. The awk printed comment lines unjoined to close a
      continuation exploit (a `#` line ending in `\` widened the exemption over a
      whole block) but never EXCLUDED them, so prose quoting the shape tripped the
      rule. They are now dropped outright — which closes the exploit too, since a
      dropped line cannot join anything.

  4 · THE SPAWN TARGETS ARE DERIVED FROM THE GUARDS THAT EXIST, not from a
      `guard-[a-z]+\.sh` pattern. recover-test.sh spawns `sh "$STUB"` where
      STUB="$SB/guard-stub.sh" — a heredoc-written fake whose whole body is
      `exit 2`, which sources no guard-lib and cannot write a record. A pattern
      match calls that an escape; asking "is this one of OUR guards" does not,
      with no allowlist and no stub-detection heuristic to rot. A guard added to
      bin/ later is picked up automatically.
NO NAMED EXEMPTION LEFT. lint-test.sh held F4's own planted escapes as strings and
was exempt by name; it moved to tests/checks/ (harbor#667), outside this scan.
```

## bin/lint-conventions.sh, lines 1328-1345 (before this edit)

```text
ANY TOKEN BEFORE THE GROUP, NOT ONLY `.*` (harbor#588). The pattern used to be
`\.\*\(\^\|`, so `[a-z]+(^|foo)` — the same caret in the same place — passed.
The group is mid-pattern whenever the character before its `(` is part of the
pattern: anything but a quote or blank (the pattern's own start), `/` (an awk
regex literal's start — admission-stop.sh:187 opens `/(^|\/)bin\/…/`), `|` (the
start of an alternative) or `(` (the start of an enclosing group). A RUN of
opening parens is skipped to the character before it (Codex on #693), so
`a((^|b))` is still mid-pattern. NOT HANDLED: `a(b|(^|c))`, where the `|` is
inside a group a token already consumed — telling that apart needs a parser,
not a character class. Comment
lines are dropped first: admission-bash.sh:2225 quotes `(^|` in prose, and the
first run of the widened pattern flagged both of those — neither is a defect.

THE BSD HALF DID NOT REPRODUCE ON 2026-09-24. /usr/bin/grep here is
`2.6.0-FreeBSD` on macOS 26.6.2, and `.*(^|q)a` matches `ab` under it, with
and without -i. The rule still earns its line: after a token that CONSUMES
a character, as in `[a-z]+(^|`, the caret can never match in any grep, so the
branch is dead code wherever it runs, whichever grep runs it.
```

## bin/lint-conventions.sh, lines 1356-1385 (before this edit)

```text
THE MECHANISM BEHIND A FIX THAT DID NOT PROPAGATE. `stat -f` means "format" to
BSD stat and "file system status" to GNU stat, so on Linux the first call PRINTS
a block of filesystem fields to stdout and THEN fails — and `a || b` evaluated
in ONE expression appends b's answer to that garbage. bin/alert-probe.sh:93 states the
rule ("VALIDATE THE OUTPUT, NEVER THE EXIT CODE") after a review reported it
there, and bin/skill-collision-verify.sh followed it. FOUR other live call sites never
did, and were found on 2026-09-06 only because a Linux box happened to run the
suites: `harbor fresh` aborted part-way through its own report, skills-install
could not install ANY skill, wf-progress lost the liveness verdict it exists to
give, and save-log-token-test went red for the box rather than the code.

Three hand-propagations and a miss is the argument for this rule existing. A
rule with no mechanism is a wish (docs/explanation/doc-truth.md), and until now this one
was a comment in one file hoping to be read by the author of the next.

THE DISCRIMINATOR IS THE INTERVENING ASSIGNMENT, NOT THE PRESENCE OF `||`.
bin/status-fleet-glyph.sh:588 and :757 are CORRECT and must stay green:
`if mt="$(stat -f …)" || mt="$(stat -c …)"` runs two SEPARATE captures and the
second overwrites the first, so the garbage never survives the line. The broken
shape has no `="$(` between the two calls, which is precisely what lets one
capture hold both answers. Checked in that order, so a whole-line grep — which
matches `_m="$(stat -f …` at the START of the broken line too — cannot be used.

tests/drift/reference-check/reference-check.test.sh IS EXEMPT BY PATH, WITH THE REASON. It carries the
broken idiom as harbor#226's own probe FIXTURE, and a suite proving the trap is
detected must be able to write the trap down. Named rather than globbed to
`*-test.sh`, because bin/save-log-token-test.sh:74 (now tests/hooks/) held a REAL instance of this
defect and a blanket suite exclusion would have gone on missing it. If a second
file ever needs the fixture, add it here with its own reason — do not widen this
to a glob.
```

## bin/lint-conventions.sh, lines 1406-1409 (before this edit)

```text
THE PROBE MUST NOT BECOME THE FINDING (harbor#226, and it happened here on the
first run). This message named BOTH spellings in one line, so the rule reported
its own text at bin/lint-conventions.sh:554. It now names the first only; the
comment block above carries the full explanation and is skipped as comment.
```

## bin/lint-conventions.sh, lines 1416-1445 (before this edit)

```text
WHY ONLY SC3xxx, AND NOT THE WHOLE TOOL. Measured 2026-09-06 over 166 scripts:
at its defaults it reports 3,132 findings here, and ~97% of them are this
repo's house style rather than defects — 1,969 SC2015 (`test && ok || bad`, the
idiom every suite is written in), 467 SC2016 (single-quoted awk and ERE
programs), 169 SC1007 (`CDPATH= cd`), and SC1087 on `"$E[2m"` and `"$GH_ALIAS_SET[^;&|]*"`,
where a POSIX `$VAR` followed by a literal `[` is read as a bash array. Gating
on all of that would be a rule nobody could keep green, i.e. a rule that gets
switched off (§2.11). Gating on nothing was the status quo, and it cost a suite.

SC3xxx IS THE SUBSET THAT PAYS. It is exactly "this construct is not in POSIX
sh", which is the class the GNU/BSD runner split exists to catch and the class
a `#!/bin/zsh` tool is grandfathered out of by being honestly `#!/bin/zsh`. Measured on
the same 166 files: SC3xxx findings = ONE (`test '>'` in admission-install.sh,
removed in the same pass), so this rule starts from a baseline of ZERO. A
ratchet at zero is enforceable; one at "1, with an exemption" is the shape that
grows.

IT WOULD HAVE CAUGHT A REAL DEFECT, which is the only argument that matters.
bin/normalize-test.sh (now tests/admission/normalize/) carried one `$'…'`; dash could not parse the file, the
suite reported ZERO assertions on every dash box while docs/generated/status.md claimed 173,
and status-gen wrote that zero into the file. shellcheck flags it as SC3003 at
exactly that line. Nothing in shellcheck's output catches the `stat -f` dialect
(F11's class) — checked, not assumed — so these two rules are complements and
neither subsumes the other.

ADVISORY WHEN THE TOOL IS ABSENT, and LOUD about it, in the idiom X7 already
uses: a rule that silently passes because its instrument is missing is worse
than no rule. bin/deploy-doctor.sh probes shellcheck as `degraded` for the same reason.
This becomes a real gate on the runner the moment governance.yml's preflight
installs it, which is a workflow change and the operator's to make.
```

## bin/lint-conventions.sh, lines 1450-1455 (before this edit)

```text
A PARSE ABORT IS A SKIPPED FILE, AND SKIPPED READS AS CLEAN. SC1072/SC1073 mean
the tool gave up partway, so the SC3xxx grep above returns empty for every line
after that point and F12 passes on a file it never finished reading. That is the
false-negative shape from No.2.10 one layer down: the instrument, not the guard.
Baseline on 2026-09-16 over all 180 files in scope: ONE, in this file, fixed in
the same commit -- so this arm starts from zero and any hit is a regression.
```

## bin/lint-conventions.sh, lines 1465-1469 (before this edit)

```text
HEREDOC, NOT A PIPE, and this is the same trap F10 two rules down is written
around: `printf | while read` puts the loop in a SUBSHELL, so every `bad` call
inside it increments a FAIL that dies with that subshell, and the linter exits
0 while printing violations. Caught while writing this rule — the third time
in this pass that running a thing beat reasoning about it.
```

## bin/lint-conventions.sh, lines 1498-1539 (before this edit)

```text
── F13 · an apostrophe inside a single-quoted program (harbor#299) ─────────
ONE APOSTROPHE IN A COMMENT INSIDE A SINGLE-QUOTED awk OR jq PROGRAM CLOSES THE
QUOTE, and the shell then parses the rest of the program as shell code. harbor#299
measured it twice in bin/status-fleet-glyph.sh on 2026-08-24 — the second time inside a
comment WARNING about the first — and it happened again in THIS file on 2026-09-16,
from the word "item's" in the comment above T12's awk program.

harbor#299 SAYS `sh -n` CATCHES IT SO IT CANNOT REACH MAIN. That holds for an ODD
number of apostrophes and fails for an EVEN number, which is the case worth
gating. Measured 2026-09-16 on a two-apostrophe fixture:

  sh -n                   rc=0   passes
  the linter at -S error  rc=0   passes — SC1011 is a WARNING, not an error
  running it              prints NOTHING where it should print field1=a

The quoting re-balances, every gate in this repo stays green, and the program
silently receives different text. THAT one reaches main.

SHELLCHECK ALREADY HAS THE PARSER, WHICH IS WHY THIS IS NOT A NEW ONE. harbor#299
proposes a rule that finds the blocks itself. Three attempts at that here measured
81% false positives, then 462 hits, then 12 — each an artefact of an incomplete
shell model: inline closers, then unquoted `#` comments, then heredoc bodies, whose
contents are not shell at all. A rule built on a model that wrong is the false
positive §2.11 forbids. SC1011 comes from a real parser, it points at the
APOSTROPHE with a line and column rather than at an EOF 150 lines later — which is
harbor#299's actual complaint — and its baseline across all 180 files in scope on
2026-09-16 is ZERO. A ratchet at zero is enforceable.

IT SHARES F12's SHELLCHECK RUN ON PURPOSE. Re-running the tool over ~180 files for
one more pattern would roughly double the slowest rule in this file. It shares it
through `_shellcheck_raw` at the top, which computes once and memoises — NOT, as
it did until harbor#537, by reading a variable F12 happened to have set earlier in
the same pass. That version was correct only because every rule always ran, in
order: `--only F13` met an unset `$_F12RAW` the first time one rule ran alone.

DECLARED AT COLUMN 0, AND THAT IS NOT COSMETIC. bin/status-generate.sh counts rules with
`grep -c '^rule "'` — anchored, no leading space — because harbor#117 made it the
single answer to "how many lint rules are there". The first cut of this rule sat
INSIDE F12's if/else and was declared in both branches, so the repo briefly held
three answers: 77 in docs/generated/status.md, which cannot see an indented declaration at all,
78 at runtime, and 79 to a static scan allowing indent. T1 stayed GREEN throughout,
because status-gen's number never moved. An indented rule is an invisible rule.
```

## bin/lint-conventions.sh, lines 1563-1572 (before this edit)

```text
THE MECHANISM BEHIND harbor#221's FIX. The projection that decides what B6
watches in settings.json is written out by deploy-harden.sh and admission-deny.sh
and read back by admission-integrity.sh — seven literal copies of one jq program
across three files. A fact copied seven times drifts silently, and here the
drift is not cosmetic: if a WRITER pins one shape and the GUARD computes
another, the hashes never match, B6 reports drift at every SessionStart
forever, and the operator learns to scroll past the one gate that would have
told them their deny list had been emptied. §2.11, with the whole file behind
it. A rule with no mechanism is a wish (docs/explanation/doc-truth.md), so this is the
mechanism: they are compared as strings, and any disagreement is a violation.
```

## bin/lint-conventions.sh, lines 1595-1598 (before this edit)

```text
Any file that SOURCES guard-lib has $FLOOR_GREP in scope and must use it —
a bare grep there resolves to whatever is first in PATH. The audit found
admission-integrity.sh doing this inside the kill-switch presence check, where a
grep-resolution difference decides whether the gate blocks the session.
```

## bin/lint-conventions.sh, lines 1601-1606 (before this edit)

```text
TEST HARNESSES ARE EXEMPT, and not merely for convenience. A test asserting
on what a guard produced must use the plain `grep` in its own PATH: if it
used $FLOOR_GREP it would inherit whatever the guard inherited, and a
FLOOR_GREP misconfiguration would make the guard and its test agree by
construction instead of being caught. The rule protects RULE MATCHING inside
guards, where grep resolution decides a security verdict.
```

## bin/lint-conventions.sh, lines 1617-1620 (before this edit)

```text
── D1 · the config dir is resolved, never hardcoded ───────────────────────
baseline-pin.sh WRITES the pointer into ${CLAUDE_CONFIG_DIR:-…}; deploy-restore.sh
read it from $HOME/.claude unconditionally, so the two halves of RECOVER
disagreed about which dir they meant.
```

## bin/lint-conventions.sh, lines 1628-1631 (before this edit)

```text
A word boundary after .claude — otherwise .claude-sandbox and
.claude-recover-test match. And `LIVE=`/`LIVE_DIR=` is the legitimate idiom
for NAMING the live dir in order to refuse it; what is forbidden is READING
or WRITING state through a hardcoded path.
```

## bin/lint-conventions.sh, lines 1782-1820 (before this edit)

```text
── D6 · a printed command is one its own gate accepts ─────────────────────
THE HALF D2 CANNOT SEE (harbor#142). D2 checks the code that DECIDES: that a
mutator has a --live gate, that the gate compares resolved paths, that it reads
a flag and not $1. Nothing checked the strings a tool PRINTS — and on 2026-08-06
three refused commands were live in the deployed tooling, each found by hand
while doing something else:

  admission-install.sh:220  post-apply hint printed `<live path> --apply --with-b6`
  admission-install.sh:197  invoked  pin-instructions.sh --apply "$DIR"  on live
  admission-verify.sh:164   printed  pin-instructions.sh --apply         (defaults live)

harbor#51 → harbor#95 → these. Every time it was fixed at the one site somebody
noticed, and harbor#95's own Done-when asked for this rule and never got it.
The cost is not the wasted paste: a tool that teaches a command its own gate
refuses trains the operator to delete the gate, and these are the gates between
"I meant the sandbox" and a rewritten live config.

WHAT COUNTS AS A VIOLATION. A FULL INVOCATION of a live-gated mutator with
--apply — printed to the operator OR executed by the script — whose target is
neither an explicit --live nor a computed spelling (`_target_spelling`, `$_hint`,
`$_vt`, …). Both halves, because admission-install.sh:197 was the executed kind and
it failed silently on every live install, which is worse than a wrong hint.
`Re-run with --apply.` is deliberately NOT a violation — it respells no target,
so it cannot teach a wrong one (prod-guard-install.sh:137 is correct for exactly
that reason).

THE GUARDED FORMS ARE CORRECT AND MUST NOT BE FLAGGED. Harbor's idiom is a
two-branch choice: `--live --apply` when the target resolves to live, `$DIR
--apply` otherwise. A false positive here would be a defect under CONSTITUTION
§2.11 — the gate that blocks ordinary work is the gate that gets deleted — so a
`$DIR`-target line is accepted when, within TWO lines, there is either a sibling
--live form or a `_phys`-against-$LIVE_DIR comparison that licenses it.

TWO LINES, AND THE NUMBER IS LOAD-BEARING. The defect at admission-install.sh:197
had a `_phys "$DIR" = _phys "$LIVE_DIR"` comparison three lines below it — for a
different decision entirely (which floor-deny spelling to run). A ±3 window
accepted the defect it was written to catch. So the window is tight and the
convention is that a guarded call sits adjacent to its guard; where that reads
badly, spell --live and the window stops mattering.
```

## bin/lint-conventions.sh, lines 1830-1835 (before this edit)

```text
A SCRIPT WHOSE TARGET CAN NEVER BE LIVE needs no --live spelling. test-sandbox-make.sh
refuses the live dir unconditionally — there is no `--live)` in its arg loop to
open it — so `admission-install.sh "$DIR" --apply` is the ONLY correct form there,
and demanding --live would be a §2.11 false positive on a script forbidden to
reach live at all. Keyed on the shape (a _phys compare against $LIVE plus no
--live escape), not on a message string.
```

## bin/lint-conventions.sh, lines 1837-1842 (before this edit)

```text
Candidate lines: an echo/printf that names a gated mutator AND --apply.
NOT `printf … | while read`. bad() increments FAIL in the CURRENT shell, and a
pipeline puts the loop in a subshell where that increment is discarded — the
rule would print VIOLATION and the script would still exit 0. That is the
"green test that cannot fail" shape CONSTITUTION §2.10 exists for, in a rule
written to close a green-suite blind spot. Redirect from a file instead.
```

## bin/lint-conventions.sh, lines 1868-1871 (before this edit)

```text
── D7 · one interface, parsed once (the install standard, harbor#765) ────────
`[--apply] (--live | --dir PATH) [--accept-loss] [-h]` is parsed in bin/deploy-install-lib.sh and nowhere
else. A second parser is how `<sandbox> --live --apply` wrote live (the last word won), how a typo
became a target, and how CLAUDE_CONFIG_DIR chose the dir a restore overwrote (review 2026-09-27 §2).
```

## bin/lint-conventions.sh, lines 1901-1917 (before this edit)

```text
── D3 · exit-code polarity ────────────────────────────────────────────────
`exit 2` (deny) belongs in exactly one place: floor_block(). An open-coded
exit 2 in a PostToolUse or SessionStart hook is a silent no-op — the guard
would look like it denies and would not.
── D4 · no deny entry the harness never consults ──────────────────────────
Harbor shipped 24 `Write(<path>)` deny entries — every credential store, every
live config surface — for five days. The harness accepts them, never consults
them, and warns at startup; the permissions reference is explicit: "Claude Code
checks file permissions against `Edit(path)` and `Read(path)` rules only" for
path rules, and `Edit` covers every file-editing tool. They were invisible
because each was PAIRED with a working `Edit(p)` twin, so the list did its job
while half of it was decoration — and a half-inert control reads exactly like a
whole one. floor-test asserts the same property over the derived entry set; this
rule catches it at the source, in any writer, before it can be applied.

A BARE tool name with no path (`"Write"`) is a different rule and IS consulted
at the tool level, so the pattern below requires a `(`.
```

## bin/lint-conventions.sh, lines 1932-1952 (before this edit)

```text
── D5 · a Read deny does not cover every writer ────────────────────────────
THE INVERSE OF D4, and the gap D4 is structurally unable to see. D4 asks "does
every entry a writer emits get consulted?"; it never asks "is every path worth
denying denied for every tool that can change it?". harbor#88 was filed about
that inverse and looked at the wrong half of the list.

The harness's rule, quoted from code.claude.com/docs/en/permissions (read
2026-08-02): file permissions are checked against `Edit(path)` and `Read(path)`
only; an `Edit` deny "covers all file-editing tools"; and a `Read` deny "also
blocks the Edit tool on the same path, including creating a new file there.
Write and NotebookEdit aren't covered, so add an `Edit` deny rule for paths no
tool may change."

So Read-without-Edit is a WRITABLE secret. Fired on this machine before the
rule was written: `Write` created a file at a path carrying `Read(//**/.env)`,
while `Edit` on the same path was refused. Seven paths were in that state.

ONE DIRECTION ONLY, deliberately. Edit-without-Read is a posture, not a defect:
settings.json, ~/.claude/bin/** and the pins are meant to be readable and not
writable, and admission-verify.sh reads them by design. Requiring the reverse twin
would make this rule demand that Harbor blind itself to its own controls.
```

## bin/lint-conventions.sh, lines 1979-2001 (before this edit)

```text
── TS1 · the TypeScript tool tree stays zero-setup and writes nothing ──────
D1 (harbor#6) adds the repo's FIRST first-party TypeScript. It sits in the Bun
skill-tool layer, not the floor layer (AGENTS.md § Language by layer —
"language by layer, not by decree"), and two properties are what make it safe
to keep in a governance repo. Neither is self-evident from reading the code,
and both are one line away from being false:

(a) NO INSTALL STEP. There is no package.json, no tsconfig, no lockfile and no
    node_modules — `bun tools/memory/memory-engine.ts` is the whole build. A
    single off-disk import ends that, and it ends it silently: the code still
    runs on the machine that has the package cached. The import allowlist is
    the mechanism; without it, "zero-setup" is a claim in a README.

(b) THE INDEX IS NEVER PERSISTED. contracts/memory-format.md fixes the derived
    graph/BM25 layer as "rebuilt in-memory at query time. No DB is the source
    of truth." A cache is the obvious optimisation and it is exactly what the
    contract forbids, so the ban is checked here rather than trusted — a rule
    with no mechanism is a wish. A tool that genuinely must write belongs in
    bin/ (POSIX sh, where the write rules already are), or this rule gets
    amended deliberately with the reason in its header.
AMENDED for harbor#737: a tools/<x>/ with BOTH a package.json and a bun.lock (installed by the operator's `bun install`)
may import what its package.json names, and nothing else; `bun` is the runtime's own module, as `bun:` is.
The write ban (b) is not amended.
```

## bin/lint-conventions.sh, lines 2036-2039 (before this edit)

```text
process.stdout/stderr.write is OUTPUT, not a filesystem write, and a CLI that
streams results is the normal case. Excluded explicitly: a rule that fires on
the ordinary way to print gets switched off, and a disabled rule protects
nothing (policy/constitution.md §2.11).
```

## bin/lint-conventions.sh, lines 2047-2056 (before this edit)

```text
── CLI1 · the harbor verb surface matches its contract ─────────────────────
harbor#42: four documents called Helm "the environment + the `harbor` command"
while no ticket defined a subcommand. Now that the verbs exist, the failure mode
moves: a renamed script, a verb added to the dispatcher and not the contract, or
a new bin/*.sh nobody classified. All three are silent.

THREE CHECKS, and the second is why bin/harbor may embed its own table at all:
contracts/cli.md argues that a recovery command must not parse a markdown file
out of a repo checkout to print --help. The equality assertion here is what makes
the embedded copy safe — remove it and the contract becomes decoration.
```

## bin/lint-conventions.sh, lines 2075-2082 (before this edit)

```text
NOT `printf | while read … bad`. This was reported by the review bot on PR #62
and left unfixed: a pipeline runs its right-hand side in a SUBSHELL, so `bad`
incremented a FAIL that died with the subshell — the linter printed a CLI1
violation for a verb pointing at a deleted script and still exited 0. That is
the third shape of the same defect in this file (K1's first cut, and the trap
TS1's header names), which is why it is now fixed everywhere it appears rather
than only where it was noticed.
A here-doc, not `for _pair in $_d_pairs`: a pair holds a space once a verb carries fixed words.
```

## bin/lint-conventions.sh, lines 2095-2105 (before this edit)

```text
(2b) THE `--json` COLUMN, which this rule did not compare (2026-08-14).
(1)+(2) above assert verb=script and stop there, so column 3 of the two tables
could disagree indefinitely — and the disagreement is not cosmetic: bin/harbor
REFUSES `--json` with exit 2 for any verb whose column says `no`, so the column
IS the behaviour. A table saying `yes` where the dispatcher says `no` documents
a machine-readable output that cannot be obtained through the front door; the
reverse promises a passthrough that then produces nothing parseable.

This is CLI1's own argument applied one column over: the document is a second
copy of a list that lives in code, and the equality assertion is the only thing
that makes a copy safe. The verb=script half had it; this half did not.
```

## bin/lint-conventions.sh, lines 2117-2121 (before this edit)

```text
AND THE COLUMN MUST PARSE AT ALL. `[ "$a" != "$b" ]` is vacuously satisfied when
both sides come back EMPTY, which is exactly what a changed row format would do
to those two seds — the same way a variable rename silently emptied floor-test's
recovery-path scan on this branch. An assertion that cannot fail is worse than
none, so the count is asserted too (№2.10).
```

## bin/lint-conventions.sh, lines 2139-2144 (before this edit)

```text
Scope: HOOK scripts only. exit 2 is the ordinary usage-error code for a CLI
tool (deploy-restore.sh, test-sandbox-make.sh), which is not what this rule is about.
memory-harvest.sh (harbor#6) is a SessionStart hook, so it is in scope for
both loops. A hook whose FILENAME escapes this glob is a fail-open contract
nothing checks: it may exit non-zero on a bad day and the harness treats that
as a blocked event, in a script whose entire job is to be invisible.
```

## bin/lint-conventions.sh, lines 2167-2173 (before this edit)

```text
── V1 · vendored-copy freshness (the check contracts/README long claimed) ──
HONEST SCOPE, stated so this claim does not outrun the code a third time:
this is a MANIFEST check, not a content diff against the upstream remote. It
proves the vendored set and its provenance agree — a skill added or removed
without updating vendor/skills/PROVENANCE.md fails. A true content diff needs the pinned
upstream clone, which CI does not have; vendor/skills/PROVENANCE.md documents that manual
re-sync, and V2 below asserts the pin is at least declared.
```

## bin/lint-conventions.sh, lines 2181-2192 (before this edit)

```text
A ROW, NOT A SUBSTRING ANYWHERE IN THE FILE (harbor#447). This was a bare
grep over the whole of vendor/skills/PROVENANCE.md, and the file carries narrative on
purpose — so a skill named in a prose paragraph satisfied a rule that claims
to check it is LISTED. Measured 2026-09-16: with every table row deleted, V1
still passed for 18 of 28 vendored skills, because the surrounding prose
mentions the name. Same shape as the memory note `guard-satisfied-by-its-own-
comment`, and the same fix: read the structure, not the bytes.

It is a FALSE NEGATIVE, which is why nothing ever went red and nobody looked.
Restricting to `^|` is strictly stronger and costs nothing today: all 28
tracked skills carry a row, verified before the change, so no legitimate work
is blocked (§2.11).
```

## bin/lint-conventions.sh, lines 2197-2213 (before this edit)

```text
── THE REVERSE WALK — a row whose directory is gone (harbor#7) ───────────
The rule's title has said "and vice versa" since it was written and only
ever checked one direction, which made the missing half invisible in the
exact way this repo keeps re-finding: the name promises the guarantee, so
nobody re-reads the body. What it leaves undetectable is a DELETION — and
deletion is precisely what the skills unification does 25 times over. A
vendored skill removed without its PROVENANCE row leaves the document
asserting an upstream lineage for a directory that no longer exists, and
vendor/skills/PROVENANCE.md's re-sync clause is the only written route back to upstream
fixes, so a lying row is worse than a missing one.

THE FIRST COLUMN OF THE PER-SKILL TABLE, NOT EVERY BACKTICKED WORD. This
document also discusses skills in prose and names upstream ones Harbor never
took; matching those would fire on correct text. The table rows are
`| <name> | <verdict> | ...`, so the walk is anchored to that shape and the
header and separator rows are dropped by the same predicate that requires a
lowercase kebab first field.
```

## bin/lint-conventions.sh, lines 2257-2263 (before this edit)

```text
── M1 · ONE marker implementation, never a private re-walk ────────────────
contracts/marker.md freezes one detect-and-defer spec across three REPOS, and
harbor was already violating it inside a single repo: the two work-log hooks
each walked the tree themselves with `[ -e "$d/.agents" ]` — the forgeable
predicate floor_in_repo was hardened away from after the 2026-07-24
marker-forgery finding — while the guards used the hardened one. A planted
zero-byte `.agents` file silently stopped work-log sync.
```

## bin/lint-conventions.sh, lines 2272-2275 (before this edit)

```text
COMMENT LINES ARE NOT CODE. First run of this rule flagged both files it had
just fixed, because their comments quote the old predicate verbatim to
explain what was wrong with it. A rule that fires on its own documentation
is the cry-wolf failure this repo keeps working to avoid.
```

## bin/lint-conventions.sh, lines 2282-2312 (before this edit)

```text
── M2 · every governed-repo stand-down is declared, and the five never yield ─
harbor#581, decided 2026-09-22 (A): inside a governed repo the repo wins on
workflow, conventions and tooling, and the constitution's five rules never
yield. The deferral is only as scoped as the code that performs it, so the
code's stand-down sites are what is checked, not the prose.

WHAT IT READS. Every non-comment call to floor_in_repo, floor_repo_wires or
floor_engine_stand_down in bin/'s shell scripts, against the table under "What
stands down inside a governed repo" in contracts/marker.md. Both directions: a
call with no row is an undeclared stand-down, and a row with no call is a stale
claim that reads as coverage. A `constitutional` row is an exception to (A) and
must name the ticket that owns it.

ONE STAND-DOWN PER FILE AND FUNCTION. A row names a file and a function, not a
line, so a second call in a declared file would inherit the first one's tier
and pass — a new constitutional stand-down hiding behind a `report` row. So a
file that calls any of them twice fails, and the table stays exact.

A SHELL SCRIPT IS `*.sh` OR A SHELL SHEBANG. bin/ carries extensionless
entrypoints (bin/harbor, bin/gcx) and so do hooks/ and worklog/; a scan keyed on
the suffix read past all of them. Both scans below use _m2_shells.

WHY bin/ AND NOTHING WIDER. All three live in bin/library-admission.sh, and a
script can only call them by sourcing it. That premise is checked below rather
than assumed: a shell script outside bin/ that sources library-admission.sh fails this
rule until the scan is widened.

WHAT IT CANNOT DO. Whether a row's tier is TRUE is judgement — a №3 guard
declared `project` passes. The rule makes the declaration explicit and
reviewable, not correct. A stand-down that bypasses all three is invisible
here; M1 is what keeps marker-based stand-downs on floor_in_repo.
```

## bin/lint-conventions.sh, lines 2391-2408 (before this edit)

```text
── F14 · every .helm-* name in bin/ is classified, and the layers agree ─────
harbor#779: 13 of the box's 20 .helm-* state files were session-writable,
the salts, the Stop-gate state and the install stamp among them, because
nothing said which of them the floor trusts. contracts/control-plane-state.md says it
now, one row per name, and this rule holds that table to the code.

BOTH DIRECTIONS, as M2 does: a name in bin/ with no row is unclassified, and
a row no file in bin/ names reads as coverage it does not have.

THE THREE LAYERS NAME EXACTLY THE INTEGRITY ROWS. guard-bash's FILES line,
guard-selfedit's is_protected() and floor-deny's ADD list are each a copy of
the integrity set. A row missing from one of them is the #779 defect again,
and a name a layer protects that the table calls cache is a table that lies.
A row that lives under <cfg>/bin/ is covered by each layer's bin/ arm instead.

WHAT IT CANNOT DO. Whether a row's class is right is judgement. Text in a
layer is not behaviour either: tests/guards/bash.state and selfedit.jsonl fire
the real guards per row, and floor.install-test the applied deny list.
```

## bin/lint-conventions.sh, lines 2478-2493 (before this edit)

```text
── F15 · no script a hook runs resolves its own directory through $(dirname) ─
harbor#813: `DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"` is the SESSION's cwd when the
inner $(dirname) yields nothing (a failed fork under process pressure, or dirname off PATH), and
the script then sources ./library-admission.sh from whatever repo the session stands in. harbor#810 moved
the guards to `${0%/*}`, which forks nothing; this holds every script a hook runs to the same.

THE SET IS DERIVED, NEVER LISTED, from what the installers wire:
  wired   every argv word of a floor_hooks table row, every "/bin/sh $DIR/bin/X" (or "/bin/sh $V"
          with V="$DIR/bin/X") an installer composes as a harness command, and the run: and spoke:
          scripts of every box pack an installer that names context-rules/user installs;
  closed  what those execute or source (`.`, sh, bash, exec) through a path ending in a file
          beside them or in bin/, outside a quoted string: a hint that only NAMES a command runs nothing.
  declared a hook the box runs that no installer wires (worklog-push) is a row in
          contracts/hooks-external.tsv, read here as one more wiring.
A repo pack's scripts (context-rules/<repo>) are out: they run the session repo's own code, so a file
planted beside them has the same author. The behaviour is pinned by floor-test B9c.
```

## bin/lint-conventions.sh, lines 2591-2595 (before this edit)

```text
── C3 · every test suite is actually wired into CI ────────────────────────
contracts/README.md claimed `bin/marker-test.sh` runs in "CI + on demand"
within ten minutes of the file being written, and it did not — the same
claim-without-mechanism that made this whole linter necessary. A suite nobody
runs is a suite that is already broken; this makes the claim checkable.
```

## bin/lint-conventions.sh, lines 2598-2621 (before this edit)

```text
THE GUARANTEE IS UNCHANGED — no suite sits silently outside CI. What changed is
where the list lives. Requiring each suite to be NAMED in governance.yml made
adding one a human round-trip forever, because the floor holds
.github/workflows/** (an ask per file since D-98) to stop an agent rewriting the
gate that judges it (harbor#61). contracts/suites.txt is tracked, agent-editable and
not a workflow file.

BOTH DIRECTIONS, or the list rots: a new suite missing from the manifest is the
original defect, and a manifest line naming a deleted file is a suite CI thinks
it is running and is not.
CI is defined in the shared section at the top (harbor#537) — another rule reads it.
_MAN is defined in the shared section at the top (harbor#537) — another rule reads it.
_man_list is defined in the shared section at the top (harbor#537) — another rule reads it.
AND EVERY *.test.sh: a D-88 engine's suite and 157 others are dot-named, and a new unlisted one sat outside
CI with this rule green (harbor#1272, measured adding a probe engine).
EVERY *-test.sh IN THE TREE, NOT ONLY bin/ (harbor#695). The loop was
`"$ROOT"/bin/*-test.sh`, so a skill's own suite was invisible to the rule that
promises no suite sits outside CI: a skill's bin/*-preflight-test.sh plants
broken fixtures and no job ever ran it, with this rule green. A suite in bin/
is listed by NAME; anywhere else, by its path from the repo root, which
bin/test-suite-select.sh --run resolves the same way.

ONE PREFIX IS EXEMPT, AND IT IS DATA: evals/ holds the benchmark's tasks and the
fixtures they ship with. The benchmark runs them, never a gate on this repo's code.
```

## bin/lint-conventions.sh, lines 2647-2651 (before this edit)

```text
A MANIFEST NOBODY READS IS DECORATION. Until the operator lands the workflow
patch that iterates it, the old per-suite wiring is still what actually runs,
so accept EITHER shape and never less than one of them. Dropping this half
early would let a suite fall out of CI while the linter stayed green — exactly
the silence C3 exists to prevent.
```

## bin/lint-conventions.sh, lines 2673-2677 (before this edit)

```text
Since governance.yml moved to a self-hosted runner, "is this binary present"
is answered in two places: preflight fails the run, deploy-doctor.sh tells you what
breaks without it. Two hand-maintained lists of the same fact drift silently
and read correctly the whole time — the T-rule failure mode, in shell. This
does not merge them; it makes the divergence a build failure.
```

## bin/lint-conventions.sh, lines 2693-2699 (before this edit)

```text
── C5 · every suite declares which changes select it (CI-2, harbor#150) ────
The declarations decide which suites DO NOT RUN, and a defect there is silent
in the one direction that matters: the run comes back green and shorter, which
reads as an improvement rather than as coverage going away. So the list is
checked the same way C3 checks the manifest — BOTH DIRECTIONS, because a suite
with no declaration is one nobody decided about, and a declaration naming a
suite that no longer exists is a narrowing nobody can see is dead.
```

## bin/lint-conventions.sh, lines 2707-2710 (before this edit)

```text
HEREDOCS, NOT PIPES, throughout: `bad` increments FAIL, and a `| while` loop
runs in a subshell where that increment is discarded — the rule would report
every violation on stderr and still exit 0. C3 above is shaped this way for
the same reason.
```

## bin/lint-conventions.sh, lines 2747-2750 (before this edit)

```text
NOT A VIOLATION, because the workflow edit is an operator round-trip by design
(an agent edits .github/workflows/** only on the operator's Yes, D-98). But an inert table that reads
as a working one is how a repo ends up believing it has a control it does not,
so it is reported every run until the patch lands.
```

## bin/lint-conventions.sh, lines 2756-2775 (before this edit)

```text
── C6 · every prove target is gate-shaped ─────────────────────────────────
WHAT GOES WRONG WITHOUT IT. `skills/test-strength/bin/prove.sh` refuses a
declaration that is not gate-shaped — no control, a control copied from the
seed, a mutator name that does not exist — but it only refuses it WHEN SOMEONE
RUNS IT. The real sweep is operator-invoked or scheduled, not per-PR, so a
declaration that loses its control in an edit would sit green in the tree
until the next full run, and the run before it would still be quoted.
C6 is the same set of rules paid for at lint speed, on every change.

THE MUTATOR LIST IS READ, NEVER RESTATED. `prove.sh --mutators` is the only
listing of the library; a copy of it here would be a second source of truth
for a fact that changes when the engine changes, which is the T-rule failure
mode this whole file exists to prevent.

WHAT IT DELIBERATELY DOES NOT ASSERT. That every checker in the repo has a
target — that is unmeetable today and a guard that blocks ordinary work gets
switched off. The census lives in `prove.sh --coverage`, which reports and
does not fail. And it cannot assert that a control is a GOOD control: it
checks that `varies:` and `why:` exist, never that they are true. A reviewer
reads those; no lint can.
```

## bin/lint-conventions.sh, lines 2804-2810 (before this edit)

```text
THE KIND LIST IS READ, NEVER RESTATED — the same rule this file already
states for the mutator library, and it was missed here once: the engine
grew `trigger-routing`, this line still named two kinds, and a lawful
target became a lint violation while the engine ran it happily. Two
spellings of one predicate drift in silence, and the copy always reads
correct. `tests/lint/conventions/suites.test.sh` pins the pair against the engine so a third
kind cannot reintroduce the divergence.
```

## bin/lint-conventions.sh, lines 2840-2843 (before this edit)

```text
AT LEAST ONE CONTROL, AND EVERY CONTROL CARRIES ITS TWO REASONS. An
over-broad rule that refuses everything kills every mutant and scores a
flawless recall; only a valid-but-unusual legitimate input can see it,
and a mutant sweep can never generate one.
```

## bin/lint-conventions.sh, lines 2916-2936 (before this edit)

```text
THE RULE ALREADY EXISTED IN PROSE AND FAILED TWICE ANYWAY. library-admission.sh's own
comment says "EVERY GUARD THAT LOGS MUST BE NAMED HERE" and records guard-cloud
and guard-destroy filing 745 decisions as g=other before anyone noticed. It then
happened again to guard-deliverables, whose 1,805 records were the ENTIRE `other`
bucket on this box when this rule was written -- so the catch-all that exists to
reveal an unknown writer contained no unknown writer at all, and could not have
revealed one. Two instances of one defect against a written rule is the
definition of a rule with no mechanism, so here is the mechanism.

BOTH DIRECTIONS, for C3's reason exactly. A token passed but not listed is the
original defect: silent coercion to `other`, and a guard the census cannot see.
A token listed but never passed is the dead dispatch arm the census exists to
find -- an enum entry that outlived its guard reads, to every consumer, as a
guard that is installed and has simply never fired.

LITERAL CALL SITES ONLY, and *-test.sh is excluded on purpose. A suite proving
the coercion path works MUST pass a token that is not in the enum, so scanning
them would make this rule fire on the one file whose job is to falsify it --
a guard that blocks correct work gets switched off (§2.11). A `$VAR` token is
skipped for the same reason in the other direction: it is not knowable here,
and guessing would be a finding the author cannot act on.
```

## bin/lint-conventions.sh, lines 2943-2951 (before this edit)

```text
COMMAND POSITION, NOT MERE PRESENCE, and the first draft of this rule proves
why. Matching the bare name anywhere on a non-comment line reported three
violations on its first run -- `refused` and `refuses` from audit-triage.sh
PROSE ("...means floor_log_decision refused every write"), and `but` from THIS
RULE'S OWN MESSAGE STRING, which the linter scans along with everything else.
Every one of them was a token nobody could act on, in a file nobody had
broken. So the name must open a command: at line start, or straight after a
`;`, `{`, `&&`, `||`, `(` or `!`. Prose is preceded by a word or a quote and
is excluded by construction rather than by a list of exceptions.
```

## bin/lint-conventions.sh, lines 2982-3015 (before this edit)

```text
── C8 · a tool nothing runs is a DECLARED state, never a silent one ────────
harbor#466, generalised from #462. `bin/drift-reference-check.sh` was built for a
real defect on 2026-08-03, was correct about what it watched, and NOTHING EVER
RAN IT — no hook, no plist, no CI job, only a line in docs/how-to/handover.md naming a
command a human types. Nobody typed it. Sixteen scripts were in that state and
none of them was visible as being in it.

docs/reference/checks.md registers what is SCHEDULED. This registers the opposite: what is
built, asserts something, and is wired to nothing. Both directions, like C3 —
a tool that quietly loses its last caller must show up here, and a line for a
tool that has since GAINED one is a stale entry nobody can see is dead.

THE PREDICATE, AND WHAT IT DELIBERATELY IS NOT. "Called" means: some file that
is not a test names this script in COMMAND POSITION — after `sh`/`bash`/`exec`,
or as the tail of a path. A mention is not a call (lint-module-shape.sh encodes the
same distinction, for the same reason), and a TEST calling a tool is not a
caller at all — CI proving the instrument works while nothing points it at the
real subject IS the #466 defect, so counting a suite as a caller would make
the rule endorse exactly what it exists to catch.

The surface is what runs ITSELF: CI, launchd, hooks, inject packs, and other
non-test scripts. It also reads the two places an operator's typing becomes a
call to a bin/ tool: the dispatcher `bin/harbor` (its VERBS rows are wirings,
and it has no extension, so it is named by path) and the `justfile` (its
recipes, through S5's parser, _justfile_bin_paths; harbor#474). `commands/` and
`plugins/` are deliberately NOT on it.

ONE PREDICATE ANSWERS BOTH DIRECTIONS, which is what makes the rule fixable.
If the two halves asked the question differently, a script could be "idle" to
one and "called" to the other, and then BOTH a manifest line and its absence
would be violations — a false positive with no edit that clears it, which is
the shape No.2.11 says gets a gate switched off. Here the manifest is exactly
the complement of the predicate, so every violation names one line to add or
one to delete.
```

## bin/lint-conventions.sh, lines 3029-3034 (before this edit)

```text
ONE awk over the whole surface, driven from the TOKENS on each line rather
than from the 92 names: the name-driven shape is 92 × every line of every
file, on a linter that runs at every commit. `-print0`/`xargs -0` because a
path is not a word.
hooks/ prose is not a call: its READMEs quote commands for a reader (D-88, harbor#1272). context-rules keeps its .md,
whose run: lines are real calls.
```

## bin/lint-conventions.sh, lines 3057-3061 (before this edit)

```text
A SCRIPT NAMING ITSELF IS NOT A CALLER, and this was measured wrong on
the first run: every tool with a `usage()` heredoc quoting its own
invocation came back CALLED, including the five #466 names by name.
"One caller is the file talking to itself through a longer path" —
lint-module-shape.sh says it about symbols; it is truer about whole files.
```

## bin/lint-conventions.sh, lines 3066-3074 (before this edit)

```text
A BARE NAME INSIDE ANOTHER SCRIPT IS ALSO A WIRING, and requiring
command position there was measured wrong on the first run: it called
`worklog-push.sh` idle while it runs at Stop on every box,
because deploy-runtime-install.sh carries it in a PAYLOAD list (`FILES="…"`)
and session-verdicts.sh checks it in a `for h in …` — neither of which
is an invocation and both of which are wirings. The relaxation is
confined to bin/ scripts and the dispatcher, whose VERBS rows are the
same wiring (harbor#474): a plist or a workflow naming a script it does
not run is noise, a script doing so is not.
```

## bin/lint-conventions.sh, lines 3083-3086 (before this edit)

```text
A sweep that found NOTHING did not run. Every tool would then read as idle —
a hundred violations that say nothing about the repo and everything about a
broken surface list. B9's rule: "I could not look" must never render as an
answer, and here the wrong answer is loud rather than quiet, which is worse.
```

## bin/lint-conventions.sh, lines 3118-3166 (before this edit)

```text
── C9 · every rule in this file has been watched go red ───────────────────
§2.10 ONE LEVEL UP. "A test that cannot fail is worse than no test" is usually
said about a suite; it is equally true of a lint rule. Measured 2026-09-16, before
this pass: 32 of the 54 ids that could then fire were never mentioned anywhere in
bin/lint-test.sh — and that count uses the most generous predicate available (any
word-mention of the id), so it is a LOWER bound on what has never been watched
fail. Both halves of that pair MOVE, so do not read them here: the live pair is
printed by `sh bin/lint-conventions.sh` and tracked on harbor#517. It stood at
30 of 55 once this pass armed V1, C9 and F12.

EVERY RULE THE DISPATCHER RUNS, NOT EVERY RULE THAT CALLS `bad` (harbor#625).
This first counted ids appearing as `bad <ID>`, on the argument that an
advisory-only rule has no red state to watch. It has one: its advisory, which is
its whole output. G1 was the cost. #578 measured one of its advisories in seven
to be false, and C9, the rule that exists to surface an untested rule, could not
see G1 at all. The universe is now the `rule_<ID>() {` definitions, the same list
`--only` dispatches from, so the denominator matches a whole run's tally line.

THE TWO DEFECT CLASSES SEPARATE CLEANLY, which is why this is worth a rule rather
than a note. V1 (0 mentions) was measured 64% INERT — it passes for 18 of 28
vendored skills with every table row deleted, because its predicate is a substring
search the file's own prose satisfies. C8 (10 mentions) and D2 (16 mentions) also
had defects that day, and both were SCOPE errors: C8 cannot see `bin/harbor` or the
justfile, D2 keys on the apply flag rather than the write. Tested rules fail by
being wrong; untested rules fail by being inert. The first kind gets found because
somebody hits it. The second never goes red, so nobody looks.

A VIOLATION SINCE harbor#577, AT ZERO. It was advisory while most of the set failed it
(§2.11: a rule that reddens CI wholesale on arrival gets reverted wholesale). harbor#588
red-proved the last 11, so the baseline is zero and the ratchet is "no rule lands without
an arm". No exemption list: one would be the hand-kept copy this rule exists to refuse.
A rule that genuinely cannot be red-proved would need its reason written next to an arm.
THE PREDICATE IS STILL A MENTION, not an assertion: a comment naming the id satisfies it
(harbor#517 records this as a lower bound), so it forces the author to open the redproof
suite, and does not prove the arm can fail.

DERIVED ON BOTH SIDES, NEVER A LIST. An exemption list here would be the eighth
instance of the pattern this estate measured seven times on 2026-09-16 — a
hand-kept copy of a derivable fact, every one of which had diverged or gone inert.
The ids come from the `rule_<ID>() {` definitions in this file; the ids exercised come
from the suite. Both sides move when the code moves.

IT COUNTS ITSELF, and the first cut of this comment claimed otherwise — it said
`bad lint.rule-has-test` never appears below, and it does, in the else-branch where the linter
cannot read itself or its suite. That branch is right: a C9 that cannot compare is
a hard failure, not an advisory. So the comment was wrong about the code five lines
under it, which is the defect this whole sweep is about, committed by the person
writing the rule against it. C9 therefore appears in its own list until it has an
arm, like everything else, and tests/lint/conventions/c9.test.sh gives it one.
```

## bin/lint-conventions.sh, lines 3210-3224 (before this edit)

```text
── lint.id-one-meaning · one id per rule, one rule per id (harbor#957) ─────────
WHY THIS EXISTS: 23 of the 93 letter ids meant something else as well. K1 was this file's
constitution-path rule, docs/generated/plan.md's security-floor workstream, and in docs/explanation/admission-baseline.md the kill-switch check
that is F1's; check.sh's T1-T7 are now test.<slug> ids. A grep-first reader landed on the wrong
meaning in 1 of 3 sampled ids (research 11b §2.3). The ids are now <family>.<slug> (D-10), and
this rule holds what makes one id one meaning, on the linter it is pointed at (the C9 trick, so a
fixture can plant a bad one):
  - every `rule_<fn>() {` has a `rule "<id> …"` line under it — the dispatcher runs the map, so a
    function the map misses would silently never run;
  - no two rules share an id, or a deprecated letter, and no letter is also a current id;
  - an id is lowercase kebab segments joined by `.`, the first a family or lint subject registered
    in standards/naming/terms.tsv;
  - no id is also one of bin/lint-name.sh's (the controls.tsv rows whose engine it is): `sh
    bin/lint-name.sh --list` lists both, and one list may not hold one id twice.
What the words in an id may be (aliases, abbreviations) is bin/lint-name.sh's to judge, under N4.
```

## bin/lint-conventions.sh, lines 3258-3261 (before this edit)

```text
── C10 · a suite never inherits a HARBOR_* knob (harbor#773) ───────────────
CI's HARBOR_STATUS_SUITE_COUNTS cost floor.status-test 4 passes. t_init now clears every HARBOR_* but
T_PASS_ENV; this finds what that misses: a knob a suite runs through T_PASS_ENV or off the harness
(a), and a knob a suite reads after t_init emptied it (b). Static: a program reached through another is not seen.
```

## bin/lint-conventions.sh, lines 3434-3440 (before this edit)

```text
── T1 · docs/generated/status.md is generated and current ────────────────────────────────
The T rules exist because of one measured failure: on 2026-07-26 a sweep found
contracts/README.md claiming "18 rules" and "492 assertions" (actual 21, 573),
docs/reference/provenance.md claiming "19 skills" (actual 28), and docs/reports/qa-plan.md §6 listing risks
as OPEN that §7 of the SAME FILE said had shipped. None was a lie when written.
They rotted because a count in prose is a COPY of a fact that lives in the
code, and copies drift silently while reading correct.
```

## bin/lint-conventions.sh, lines 3456-3480 (before this edit)

```text
THE HALF THAT FAILS SILENTLY. An assertion keyed on an English phrase from a
tool's output has two directions and only one is safe:
  grep -q 'phrase' && ok || bad   → a reword makes it go RED. Loud, visible, fine.
  grep -q 'phrase' && bad || ok   → a reword makes it PASS. The property stops
                                    being checked and the suite still prints green.
harbor#95's WIRE-2 is how this is known: it grepped for `To apply`, a phrase that
existed only on the dry-run path, so the post-apply hint went unread for months
while the assertion stayed true and the property was false (harbor#142).

WHAT MAKES A NEGATIVE ONE SAFE is a POSITIVE assertion on the SAME phrase in the
same file: if the wording changes, the positive goes red first and the negative
can never be silently keying on a phrase nothing produces. That is the "prove the
red state is reachable" idiom the suites already claim — this rule is what makes
the claim true rather than a habit. floor-test's B8-ABSENT block was safe only by
PROXIMITY (its positive twin sat 17 lines above); it now names the phrase once in
a variable, and token equality below covers both spellings.

ONLY PIPELINE-FED GREPS. A grep whose target is a FILE is reading source, not
prose — `grep -v '^#' worklog-push.sh | grep -qE 'git add (-A|--all|\.)' && bad`
is a legitimate negative assertion on CODE SHAPE, and a reword of any message
cannot affect it. harbor#145's own list included it by mistake, which is the
discrimination this rule has to get right or it becomes noise.
tests/ suites (harbor#667) spell the pair `t_hasnt … 'phrase'` / `t_has … 'phrase'`.
harbor#961 W2 moved tests/*/*-test.sh to tests/<family>/<subject>/<aspect>.test.sh; the moved ones stay read, derived
from renames.tsv. The rest of tests/*/*/*.test.sh was never read by this rule (a scope gap reported on #961, not widened here).
```

## bin/lint-conventions.sh, lines 3485-3504 (before this edit)

```text
Phrase (literal or "$VAR") from every pipeline-fed `grep -q` whose assertion
reaches `&& bad` within two lines — the negative direction.
SAME-LINE FIRST, AND `--` IS PART OF THE INVOCATION. Both gaps were found by
review on PR #237, and each one hid a real instance of exactly what F9 exists to
catch. The first pass stored the phrase and ran `next`, so a `grep -q 'x' && bad
|| ok` written on ONE line — the canonical form in replay-test.sh:259 — lost the
only evidence that the assertion was negative and was never considered. And the
extractor required the pattern to follow `grep -q` directly, so the equally
ordinary `grep -q -- '── floor-verify · --live'` (floor-test.sh:4012) did not
parse as an assertion at all. A rule blind to two of the three spellings its
subject is written in is worse than no rule: it reports the property as checked.
LINE CONTINUATIONS ARE JOINED FIRST, or the rule is a false-positive machine.
The house style splits an assertion over two lines — `… | grep -q 'x' \` then
`  && ok || bad "…"` — so the phrase and its verdict never share a line. Scanned
raw, that made the POSITIVE control invisible and F9 reported four suites that
were already correct (`LIVE IS NEWER`, `B6 installs LAST`). A rule that fires on
the sanctioned shape is the §2.11 defect it is written to prevent: it gets
switched off, and then it protects nothing. Both halves — the negative scan and
the positive check — read the joined text, so the rule sees the assertion the way
the shell does rather than the way the file is wrapped.
```

## bin/lint-conventions.sh, lines 3532-3548 (before this edit)

```text
PROSE ONLY, AND THE FILTER IS THE RULE. Without it this fired on eight
negative assertions keyed on REGEXES and single tokens — `(src|href)="https?:`,
`^IDENTITY.md$`, `CANARY`, `GX` — none of which is a wording anybody could
reword. That is the false-positive class §2.11 calls a defect, produced by the
rule written to catch it, so the discriminator is harbor#145's own: two or more
words. A regex metacharacter disqualifies it — a pattern is a contract, a
sentence is not. A "$VAR" reference stays IN scope: naming the phrase once is
the sanctioned fix, and token equality still proves the positive control.

CASE AND PUNCTUATION ARE NOT THE TEST — also from PR #237's review, and it cost
two more misses. Keying on a lowercase-to-lowercase word boundary excluded
`REFUSING TO REPORT` (replay-test.sh) because it SHOUTS, and
`── floor-verify · --live` (floor-test.sh) because its words are separated by a
rule character and a flag. Both are wordings a message rewrite invalidates,
which is the only property that matters here. So the count is over WORDS: a
token with two or more letters in it, after punctuation is stripped. Two such
tokens is prose; one is a token, and `CANARY`, `GX` and `--check` stay out.
```

## bin/lint-conventions.sh, lines 3559-3566 (before this edit)

```text
THE KEY IS THE VARIABLE, WHEN THERE IS ONE. A phrase like "$_FV_HDR--live"
is a named wording plus a literal argument, and no positive assertion can
ever say `--live` IS present — that is the bug being guarded. What must not
rot is the wording, and the wording is the variable: reword floor-verify's
header and $_FV_HDR's definition changes, so every positive assertion using
it goes red first and the negative cannot drift onto a dead phrase. So when
the phrase carries a $VAR, the positive control is required on that token,
not on the whole string. A phrase with no variable is checked whole, as before.
```

## bin/lint-conventions.sh, lines 3572-3575 (before this edit)

```text
A positive assertion on the same token, anywhere in the file: the token inside a
t_has needle or a grep -q pattern whose verdict is `&& ok`. A line that merely holds
it — an ok message, a t_has label — passed before and kept a dead negative green
(review-sim 2026-11-14 #7).
```

## bin/lint-conventions.sh, lines 3606-3632 (before this edit)

```text
THE SAME ARGUMENT AS T1, FOR THE OTHER GENERATED DOCUMENT, and it was unguarded.
doc-index-generate.sh --check has existed since harbor#173 and NOTHING ran it: not a CI
job, not a rule here, not a suite. A staleness gate nobody invokes is a gate.

MEASURED 2026-08-14, and the demonstration is this very commit: adding two suites
and one hook wiring made docs/index.html stale in three derived tables, `--check`
exited 1, and no gate anywhere noticed. The page's tables are DERIVED from the
repo at build time — lint rules, CLI verbs, rule packs, suites, CI jobs,
contracts, skills — so every change to any of those rots it silently while it
keeps reading perfectly. That is T1's lesson exactly, one document over.

WHY HERE AND NOT IN CI. patches/doc-generate-check.patch.md proposes a
step in .github/workflows/governance.yml, which is agent-denied by design — so
that patch has waited for an operator keystroke while the page kept drifting. The
linter is the surface that already owns "a generated document is current" (T1),
runs on every commit through hooks/pre-commit, and needs no keystroke. When the
operator applies the patch, CI gains a second, independent check; this one is not
made redundant by that, because pre-commit catches it a push earlier.

FULL --check, NOT A FAST VARIANT, because there is no equivalent: docs-gen has no
--check-fast, and the reason T1 needs one does not apply. Measured at 2.15s on
this box, against status-gen's full check, which ran three suites and took minutes
until harbor#117 cached their counts on content (0.33s warm, 4:48 cold). A
rule that costs two seconds on every commit is affordable; if it ever stops being
so, the fix is a --check-fast in doc-index-generate.sh, not dropping the gate.
SINCE harbor#1197 THE PAGE IS NOT COMMITTED, so the rule above no longer asks "is it fresh": --check builds it to a temp
path and fails on a build error or an unknown <!--gen:NAME--> hole, which is what a committed copy could not show anyway.
```

## bin/lint-conventions.sh, lines 3637-3665 (before this edit)

```text
── H1 · a colour token defined for light is redefined in every dark branch ──
MEASURED 2026-08-31. bin/status-dashboard-generate.sh defines `--unk:#6b6b68` in `:root`
and its dark block redefines every OTHER token. So the "unknown"/"unavailable"
status text rendered a light-ground grey on a #151514 dark ground — 3.42:1,
under the 4.5:1 AA floor — while its light-mode twin `--dim` gets #9a9a96 for
6.47:1. Same generator, one name absent from one block.

WHY ONLY A MECHANISM CATCHES THIS CLASS. In LIGHT mode `--unk` and `--dim`
hold the same hex, so the omission renders identically and emits no signal at
all. Reading the source does not show it either: the dark block is a wall of
correct-looking redefinitions with one name missing from the middle of it.
Set arithmetic finds it; eyes do not. That is the whole argument for the rule
over a note telling someone to be careful.

VALUE-TYPED, NOT "every token" (No.2.11 — a false positive is a defect, and a
guard that blocks ordinary work gets switched off). docs/index.html defines
`--serif` and `--mono` as font stacks in the same `:root`; redefining those for
dark would be wrong, not right. The rule keys on the value BEING a colour,
which is decidable from the text.

A FILE WITH NO DARK BRANCH IS NOT A VIOLATION. A page may commit to one visual
world deliberately. This rule judges parity between branches that exist; it
never rules on whether a page ought to have a dark mode.

WHY A BRACE-DEPTH STACK AND NOT A PROXIMITY GREP. "prefers-color-scheme within
N characters before a :root" reads correctly on all three of our surfaces
today and is wrong in principle — a dark media block that CLOSES before a
light `:root` would be mis-attributed. Enclosure is what the rule means, and
brace depth is what decides enclosure.
```

## bin/lint-conventions.sh, lines 3672-3676 (before this edit)

```text
A *-test.sh IS EXEMPT AS A CLASS, the way D2 exempts one. A suite proving
this rule can fail must contain CSS that fails it, so H1 read its own
fixtures as defects and turned the linter permanently red the moment the
arms landed — six violations against deliberately broken paint. Fixture data
is not a surface anyone renders.
```

## bin/lint-conventions.sh, lines 3678-3681 (before this edit)

```text
A FILE THAT EMITS A STYLESHEET, not one that merely mentions :root. Without
the <style> half this rule scanned its own source — this file quotes both
`:root` and a `--token:#hex` pair in the rationale above — and awk then
brace-counted shell code and choked on the box-drawing rule separators.
```

## bin/lint-conventions.sh, lines 3684-3687 (before this edit)

```text
ONE parse, captured. The first cut of this rule ran the same awk twice —
once to print and once to count — which is two copies of a parser that drift
apart silently and make the report disagree with the verdict. It is also the
exact shape T2 exists to stop, three hundred lines up in this same file.
```

## bin/lint-conventions.sh, lines 3735-3738 (before this edit)

```text
Report and tally both read the SAME capture, and the tally is taken outside
any pipeline: a `while read` on the right of a pipe runs in a subshell, so a
FAIL incremented in there is discarded and the gate prints violations while
reporting green.
```

## bin/lint-conventions.sh, lines 3745-3754 (before this edit)

```text
── T2 · no other document restates a countable fact ───────────────────────
The structural half, and the one that actually prevents recurrence. Checking
copies harder does not help; the fix is that there is only ever one copy.
A document that wants to cite a count links to docs/generated/status.md instead.

Scoped to the counts docs/generated/status.md owns, and only in the numeral form that rots —
"21 lint rules". Prose like "every lint rule" or "the rule count" is fine, and
so is a historical statement inside a dated record: docs/explanation/admission-baseline.md's pass tables and
the git log are ACCOUNTS OF THE PAST and must keep their numbers, or the
project loses the evidence its own conclusions rest on.
```

## bin/lint-conventions.sh, lines 3757-3763 (before this edit)

```text
`[[:space:]]+`, not a literal space (edge pass 2026-08-29): `7  floor guards`
with two spaces walked past the rule while `7 floor guards` was caught, and a
reflowed paragraph or a markdown table cell produces exactly that. A rule whose
coverage depends on whitespace count is a rule that reports clean for the wrong
reason. A newline is deliberately NOT included — grep is line-oriented here, so
a count split across two lines is out of reach of this shape either way, and
pretending otherwise in the pattern would be the more misleading of the two.
```

## bin/lint-conventions.sh, lines 3780-3790 (before this edit)

```text
── T4 · no document names a GitHub repo that does not exist ───────────────
The doc-truth sweep's single most common high-severity class. Line 3 of the
ticket file named `VytCepas/helm` — a repo that was never created and never
will be after the 2026-07-25 no-fork decision — while §A of the SAME FILE
said so thirty lines below. A reader who stops at the summary gets the
opposite of the plan of record.

Checked against a static allowlist of repos known to exist rather than by
calling `gh`: the linter runs offline, in CI, and on a pre-commit hook, and a
network round-trip in any of those is a flake waiting to happen. Adding a repo
here is a deliberate act, which is the point.
```

## bin/lint-conventions.sh, lines 3793-3810 (before this edit)

```text
FIXED 2026-08-02 (harbor#86). This was a hand-maintained COPY of a fact that
lives on GitHub: the rule is named for existence and was implemented as
membership of a string typed into this line. So a real repo read as
nonexistent until a human edited it — which is what happened to a workload repo on
the day it was created, in the same lint run where cite-verify had already
fetched it and got 200. It failed the other way too, and more quietly: a
deleted or renamed repo stayed on the list forever, and T4 kept certifying
every document that named it.

The existence proof now comes from docs/reference/citations.md, which is the file whose job
is to hold verified external facts — each row records the URL, the HTTP
status, the fetcher, and the date. Only rows with a 2xx/3xx status count.
A lint rule must work offline and in CI, and this keeps it offline: the
network round-trip already happened, in bin/doc-cite-verify.sh, and was written
down. NOTE the asymmetry that column exists for — these repos are PRIVATE, so
they answer 200 to an authenticated `gh` and 404 to a bare `curl`; an
existence check that ignored the VIA column would call every one of them
missing.
```

## bin/lint-conventions.sh, lines 3813-3824 (before this edit)

```text
The residual: repos that exist and that no document cites by URL, so there is
nothing for docs/reference/citations.md to hold. Adding a row for one of these would be
inventing a citation to satisfy a lint rule, which is the failure the file
exists to prevent. They are contracts/repos-uncited.txt (harbor#999), so a repo rename edits data, not this rule.

A workload repo id WAS ON THIS LIST FOR ONE HOUR on 2026-09-15 and is deliberately not any
more. The tree was renamed ~/oldname -> ~/<newname> and the GitHub repo was not, so for
that hour `VytCepas/oldname` was the live remote for a directory called <newname> and a
document naming it honestly had to say `oldname`. The repo has since been renamed too
and every live pointer repointed, so the entry would now be certifying a name
nothing uses — which is the second failure mode this rule's own header describes:
a deleted or renamed repo that stays on the list forever.
```

## bin/lint-conventions.sh, lines 3829-3833 (before this edit)

```text
Trailing sentence punctuation is stripped: `.` is in the name character
class (repos like `foo.bar` exist), so a repo named at the END OF A SENTENCE
captured its full stop and read as a different, nonexistent repo. Found by
the first red-green fixture this rule ever had, 2026-08-02 — the real tree
happened to contain no such sentence, so the rule had been passing on luck.
```

## bin/lint-conventions.sh, lines 3837-3849 (before this edit)

```text
A line that NEGATES the repo ("there is no VytCepas/helm") is the fix, not
the defect — so only flag when no negation is present on that line.
A TRAILING BOUNDARY, or `<owner>/helm` matches `<owner>/helm-<suffix>` and the
memory store's perfectly good lines trip a rule aimed at a repo that does not exist.
Same substring-matching class this linter exists to catch elsewhere, and it
took ten minutes to reintroduce here.
`\.?` before the boundary: the SECOND half of the end-of-sentence bug. The
extraction above strips a trailing full stop, but this confirmation grep
still required a non-name character after the repo, and `.` is a name
character — so `VytCepas/<repo>.` extracted cleanly and then matched
nothing, and the rule reported no violation for a repo it had just
decided did not exist. A dot is a boundary only when what follows it is
not part of a name, which keeps a genuinely dotted repo name intact.
```

## bin/lint-conventions.sh, lines 3856-3867 (before this edit)

```text
── T5 · the CLI is `harbor`; nothing describes a `helm` command ───────────
Decided 2026-07-26 (standards/naming.md §6.4). Helm stays the LAYER name — a helm
is where you steer from, which is exactly what L0 is — but the BINARY is
`harbor`, because `helm` collides and not theoretically: yard's
prod_guard.py:50 already classes `helm uninstall|delete` as a destructive
operation, and that guard ships in templates/base/ to every scaffolded repo.
A `helm` CLI with an uninstall subcommand would be blocked by Harbor's own
guard, everywhere.

This rule exists because the binary DOES NOT EXIST YET. The decision is free
today and expensive later, so it needs something holding it in place for the
months before anyone writes the CLI.
```

## bin/lint-conventions.sh, lines 3870-3896 (before this edit)

```text
NARROWED 2026-08-02 (harbor#83). The rule flagged any backticked `helm <verb>`,
which it cannot distinguish from THE KUBERNETES PACKAGE MANAGER — a real
third-party binary Harbor's own corpus guards (`prod_guard`'s deny table
carries a helm-uninstall rule, and that command is one of the four used to
verify the B10 install behaviourally). So the true, load-bearing sentence
"…and `helm uninstall` returns ask" was unwritable, and the workaround was to
describe the command in prose instead. §2.11: a false positive that pushes a
writer toward VAGUER text, in the documents where precision is the point, is a
defect — not safety.

The subject is Harbor's own verb surface, and that list is already frozen in
contracts/cli.md under CLI1. Derive it rather than restating it.

BUT DERIVING IT IS NOT ENOUGH, and the ticket (#83) was wrong about this: it
proposed keying on Harbor's verbs and named `install`/`uninstall`/`upgrade`/
`list` as "a different program". Five of Harbor's eleven verbs — install,
uninstall, status, verify, lint — are ALSO Kubernetes helm verbs, so that
predicate re-flags the exact sentence the ticket was filed about. Measured
before believing it.

So subtract the other program's verb set. What survives is the set that can
only mean Harbor: doctor, fresh, cite, observe, dash, restore. `helm observe`
is the confusion this rule exists to catch; `helm status` is genuinely
ambiguous from the token alone and is deliberately NOT flagged — §2.11, a rule
that cannot tell must not guess in the direction that costs the writer
precision. "the `helm` command" still fires regardless of verb, which is the
phrasing the naming decision was actually about.
```

## bin/lint-conventions.sh, lines 3919-3924 (before this edit)

```text
── T8 · every upstream hook has a disposition ─────────────────────────────
The 2026-07-26 coverage sweep found 73 capabilities neither built, ticketed
nor declined, and wrote that finding into a COMMIT MESSAGE. Two days later the
answer to "is the backlog recorded?" was no. docs/reference/coverage.md is the file version;
this rule keeps it complete. The point is that a gap must be VISIBLE, not that
it must be closed — an OPEN row passes, a missing row does not.
```

## bin/lint-conventions.sh, lines 3942-3950 (before this edit)

```text
── T7 · every external citation is on the verified list ───────────────────
Offline half of the UrlVerificationProtocol taken from upstream Research
(docs/reference/provenance.md). bin/doc-cite-verify.sh does the network half by hand; this asks
only "was this URL ever verified at all", which is the question that catches a
hallucinated citation. Fixtures (attack payloads, template placeholders) are
not citations and are skipped by pattern. `_fx` below is the ONE definition of
that list: bin/doc-cite-verify.sh reads this very line out of this file rather than
keeping its own copy, because it kept one and the copy drifted the moment #255
widened this rule alone. Edit it here; nothing else defines it.
```

## bin/lint-conventions.sh, lines 3953-3993 (before this edit)

```text
A URL CONTAINING A GLOB IS A PATTERN, NOT A SOURCE (harbor#255). Capturing
`skills/reporting-apis` forced a docs/reference/citations.md row for
`https://mcp.facebook.com/*` — the value inside a `deniedMcpServers` config
example. doc-cite-verify.sh then fetched it and got a 404, because a wildcard path
cannot resolve by construction, and the only way to clear the gate was to record
a non-fact in a table whose entire value is that its last column is a human
judgement about whether content supports a claim.

`*` IS THE DISCRIMINATOR, AND IT IS THE ONLY ONE THAT IS MECHANICAL. The ticket
proposed skipping code spans instead; that was measured and rejected — the glob
sits in INLINE backticks in prose, exactly like every real citation in this tree
and every row in docs/reference/citations.md itself, so a rule that skipped inline code would
ignore the glob and silently stop watching most of the corpus. That is
harbor#212's shape: a check satisfied by markup. A `*` in the path says
"pattern" with no semantics required.

WHAT IS DELIBERATELY NOT FIXED: bare hostnames in prose (`Windsor.ai`,
`claude.ai`) are product names as often as sources, and nothing mechanical
separates them. The existing table already answers that by ANNOTATION — several
rows read "an endpoint, not a source" — and three rows added for #251 say the
same. Left as a judgement in the column built for judgements, not guessed at
here. The fenced-block half is also left alone: the hostname pass skips fences
and the URL pass does not, which is a real inconsistency and fixes nothing
observable today, so it is recorded on #255 rather than changed under it.
`<NAME>` AND `$1` ARE PLACEHOLDERS, THE SAME CLASS AS THE GLOB ABOVE and added
for the same reason (2026-09-15). Consolidating the ACCESS cards into this repo
brought documents whose `use:`/`check:` lines are RUNNABLE COMMANDS, so the URL
pass — which does not skip code the way the hostname pass does — extracted
command operands as citations. Three could never verify by construction:
`admin.shopify.com/store/<handle`, `api.example.com/api$1`, and a URL carrying a
shell quote. Recording a non-fact in docs/reference/citations.md to clear a gate is the failure
that table exists to prevent, which is exactly what harbor#255 said about the
glob. The fence inconsistency itself is still the deferred fix, not this.
AN OAUTH SCOPE IS A URN THAT LOOKS LIKE A URL, and it is the same class as the
glob and the placeholder above (2026-09-15). `https://www.googleapis.com/auth/
cloud-platform` is an IDENTIFIER in a consent request — it is never fetched,
there is nothing at the other end to read, and a row in docs/reference/citations.md claiming
it was verified as a source would be exactly the non-fact that table exists to
keep out. Anchored on the `/auth/` path so it cannot swallow a real
googleapis.com endpoint, which is a genuine citation and must stay checked.
_fx is defined in the shared section at the top (harbor#537) — another rule reads it.
```

## bin/lint-conventions.sh, lines 4023-4054 (before this edit)

```text
BARE HOSTNAMES TOO (harbor#82). The extractor was `https?://`, so a source
written as `help.example.com` or `s.pinimg.com/ct/core.js` was invisible —
the doc cited a source and nothing ever asked whether it was read. That
trains exactly the wrong habit: the sloppier the citation, the less scrutiny.

THE FALSE-POSITIVE SURFACE WAS MEASURED BEFORE THIS LANDED, and the first cut
was unusable: 37 hits, 25 of them phantoms. `permissions.deny` matched as the
host `permissions.de`, `storage.buckets.delete` as `storage.buckets.de`,
`edit.container` as `edit.co` — because the pattern had no RIGHT-HAND
boundary and stopped happily in the middle of a dotted identifier. With the
boundary and an email exclusion the same corpus yields 12 hits, all of them
real hostnames. §2.11: a T7 that fires on `permissions.deny` gets the rule
switched off, and a disabled rule protects nothing.

Deliberately narrow TLD list. It omits every extension this repo uses as a
FILE suffix even where that is a real TLD — `.sh` (library-admission.sh) and `.md`
(README.md) are both country TLDs and both would fire on half the tree.
A ROUTE IS AN ADDRESS, NOT A CITATION, AND IT ALREADY HAS ITS OWN VERIFIER.
Consolidating the ACCESS cards into this repo put 65 findings into a rule that
asks "was this URL read as a SOURCE?" — the wrong question for an address
book. A card's `use:`/`check:`/`upgrade:` line names where a system LIVES, and
`skills/access-ledger/bin/check-routes.sh` is the instrument that verifies
exactly those fields, including an opt-in mode that RUNS them. Coverage moves;
it does not vanish. Card PROSE is still scanned, which is the half that can
hold a real source — stape's helpdesk article and price page are in
docs/reference/citations.md precisely because this carve-out leaves them visible.

THE FIELD LIST IS READ OUT OF THE CHECKER, NEVER COPIED. check-routes.sh owns
the card schema; a second copy here would drift the first time a field is
added — the same reason doc-cite-verify.sh reads `_fx` out of this file instead of
keeping its own. An unreadable list yields an EMPTY pattern and therefore NO
carve-out: the failure direction is stricter, never looser.
```

## bin/lint-conventions.sh, lines 4071-4075 (before this edit)

```text
DISPATCH.md's first line reads "generated by check-routes.sh --dispatch
— do not edit; edit the route cards", and ACCOUNTS.md's the same for
--accounts. Their table rows are the cards' own route and `account:`
fields rendered into columns, so every URL in them is already covered
above; the prose around the tables is NOT skipped.
```

## bin/lint-conventions.sh, lines 4117-4123 (before this edit)

```text
── T6 · a "not taken" list must not name something we took ────────────────
docs/reference/provenance.md's not-taken list was copied from docs/reports/platform-epic.md §6 TRIM and then
I1-ext vendored seven of the names on it. Nobody noticed for two days, because
a not-taken list is only ever read to STOP looking at something.

Same class as T2: prose restating a fact that lives on disk. The fact here is
`vendor/skills/<slug>` existing, so check the prose against the disk.
```

## bin/lint-conventions.sh, lines 4131-4135 (before this edit)

```text
Only BACKTICKED names count as claims. The section also discusses names in
prose ("it previously named PrivateInvestigator, which is vendored"), and a
rule that fired on those would fire on its own correction note. So the
convention is: a not-taken claim is a backticked name, and nothing else.
PascalCase → the kebab-case directory convention (standards/naming.md).
```

## bin/lint-conventions.sh, lines 4144-4159 (before this edit)

```text
── T6b · every vendored asset has an intake row (A4) ──────────────────────
T6 catches a not-taken list naming something we took. This is the same claim
from the other side: an asset TAKEN and not recorded. Both leave the reader
with a wrong picture of what upstream owes us, and neither is visible by
reading — a 29th vendored skill with no row looks exactly like 28 with rows.

The check lives in bin/lint-adoption.sh because A4's own falsifier calls it
too. One mechanism, two callers; a second copy here would be the drift T2 is
about, in the file that enforces T2.

SCOPED TO A ROOT THAT ACTUALLY VENDORS. lint-test points the linter at fixture
repo roots that have no vendor/skills at all, and an unguarded call reported
"no vendor/skills" as a violation on every one of them — a false positive on
~39 invocations, which §2.11 counts as a defect rather than as safety. The
guard is the subject's existence, not a fixture opt-out: this repo has the
directory, so the rule is live exactly where the claim can be wrong.
```

## bin/lint-conventions.sh, lines 4171-4174 (before this edit)

```text
── T3 · every repo path a document cites resolves ─────────────────────────
K1 does this for policy/constitution.md alone. The same sweep found ~/.claude/CLAUDE.md
named as "the sole root constitution" by TWO documents, for a file that has
never existed — so the class is not constitution-specific.
```

## bin/lint-conventions.sh, lines 4177-4194 (before this edit)

```text
TWO WIDENINGS, 2026-08-02 (harbor#6). Both were fail-open, and both were found
by needing the rule to cover a link this workstream actually writes:
  1. `../path` was never extracted at all — only `./path` was. Every contract
     in contracts/ points UP at the repo root (a ../docs/reports/rejected-approaches.md link), so the
     directory whose links are most load-bearing was the one directory whose
     links this rule did not read.
  2. The extractor was `sed -n 's/.*](...)/\1/p'`, and `.*` is greedy: on a
     line carrying two links it captured only the LAST one. A dangling first
     link on a two-link line was invisible. grep -o returns every match.
THE SWEEP IS EVERY TRACKED MARKDOWN FILE (harbor#1149), because that is what this rule's title says. It was a list of
globs, and the list was the defect twice: docs/README.md linked ../docs/generated/status.md, a dev-layer file the export does not
carry, and docs/ was not on it; then the glob list still left ~500 exported files unread (vendor/skills, skills/,
commands/, inject.d/, patches/), so a dev link planted in a skill or an injected session note stayed green. The link
resolves in the dev checkout and dangles in the export, which is why tests/deploy/push/self-contained.test.sh runs this rule
over the staged export and a core document NAMES a dev-layer file (contracts/layers.tsv) in code font, never links it.
The set comes from git when ROOT is a checkout, so untracked output (build/, a scratch note) is not judged; a root with
no git (a throwaway fixture) falls back to every *.md under it. _t3_deliberate is the one file that cites a dead path ON
PURPOSE, as the input of a memory-tool test; a new deliberate dead citer is added here, by name, on purpose.
```

## bin/lint-conventions.sh, lines 4207-4211 (before this edit)

```text
`set -f` around the loop ONLY, never file-wide: this linter's other rules
iterate `"$ROOT"/bin/*.sh`, which IS pathname expansion and must keep working.
Scoped here because a markdown link target containing a glob character would
otherwise be expanded against the working directory — the same defect fixed
in bin/memory.sh, surviving in a third file.
```

## bin/lint-conventions.sh, lines 4226-4263 (before this edit)

```text
── X2 · the LIVE install must not drift from the repo ─────────────────────
X1 guards the dev SANDBOX against staleness. Nothing guarded the live config,
and the coverage sweep found five of nine scripts in ~/.claude/bin already
behind harbor/bin — including BOTH halves of the documented recovery path.

That one is not cosmetic, and this block twice stated it larger than the
evidence — corrected 2026-08-04 by reading the live copy rather than recalling
it. What is measured: the live deploy-restore.sh DOES carry .helm-floor-teeth and
.helm-pins in its slot list; what it lacks is .helm-instructions.sha256, the
per-pin granularity check, and the floor-loss pre-flight, so a baseline that
predates the floor restores over a floored box without refusing.

The second claim was worse, because it was load-bearing: this block asserted
the drift was "inert today only because the floor is not installed", inside
the file that gates every commit. The floor IS installed — ask the box, not
this comment: `sh bin/status-generate.sh --observed`. The live-vs-repo lag is
machine state and is deliberately not written here (harbor#91); that is the
whole reason this rule reports instead of asserting a number.
Drift has to fail the build, not wait to be noticed at the worst moment.

Advisory, not fatal, and skipped when the live dir has no copy: a developer
machine may legitimately be mid-deploy, and this rule must not block a commit
on the state of someone's home directory. It exists to make the drift VISIBLE.
── X4 · the INSTALLED skill surface vs the governed one (advisory) ─────────
Found 2026-07-31 while measuring the ambient budget: 28 skills are vendored in
kebab-case, 26 are installed in CamelCase, three vendored ones were never
installed, and NOTHING detected any of it. V1 checks vendor↔PROVENANCE, X2 covers
bin/, and skills/README.md's drift note was scoped to the Harbor-authored home.
So the surface that costs money in every session and drives which skill fires was
the one surface under no rule at all.

ADVISORY, deliberately, exactly like X2: the live box's state is not the commit's
fault, and a hard failure here would block every commit on a machine that has not
reinstalled. It reports; the operator decides when to reconcile.

TIER AGREEMENT IS THE PART THAT MATTERS. A skill demoted to invoked-only in the
tree and still ambient live keeps costing bytes and keeps being selectable, so the
repo would claim a saving that the machine never made.
```

## bin/lint-conventions.sh, lines 4273-4284 (before this edit)

```text
A DIRECTORY WITH NO TOP-LEVEL SKILL.md WAS SKIPPED WITHOUT A WORD, which
made "installed and governed surfaces agree" a claim about the directories
this loop happened to recognise. Measured 2026-09-17: `synced/` held 45
markdown files and 26 SKILL.md below its buckets, and X4 had never mentioned
it. REF-9 read the same tree as Harbor's that day (harbor#528).

Two outcomes, never a silent third. `synced/` is the harness's account-sync
tree, rewritten on every sync, so it has no governed counterpart by
construction. Its skills are COUNTED in the summary line and never compared,
the same exact-path ownership line REF-9 draws. Any other such directory is
an advisory, because X4 cannot say what it is. harbor#527 is the spike on
reading owners from an inventory instead of naming a path.
```

## bin/lint-conventions.sh, lines 4331-4337 (before this edit)

```text
A SKILL MARKED DORMANT IS NOT A GAP, IT IS A DECISION. `knowledge` carries
a `harbor: DORMANT` marker in its header — it drives Bun memory tools that
workstream D has not built, so installing it would ship a skill pointing at
machinery that does not exist. Advising on it every run made one of the
three X4 lines PERMANENT NOISE: nothing an operator could do would clear
it, and an advisory that can never be actioned is how a reader learns to
skim past the two that can (No.2.11).
```

## bin/lint-conventions.sh, lines 4351-4384 (before this edit)

```text
── shared: how old is each side? (used by X2, X8 and CM3) ─────────────────
A SECOND COPY OF alert-probe.sh's mtime(), deliberately: this file is a standalone
linter and sourcing another bin script into it would make every rule depend on
that script existing. The gotcha it encodes is not cosmetic and is why the copy
is verbatim rather than rewritten — `stat -f` means "file system" to GNU stat
and "format" to BSD, so on Linux the first call PRINTS filesystem fields and
then fails, and an `||` chain appends the second call's answer to that garbage.
Digits or nothing. See bin/alert-probe.sh:93 for the incident.
_x8_mtime is defined in the shared section at the top (harbor#537) — another rule reads it.
THE REPO SIDE'S AGE COMES FROM GIT, AND THE FILESYSTEM IS THE FALLBACK — never
the other way round. `git worktree add` stamps every checked-out file with the
moment of checkout, so inside a session worktree the tracked copy is ALWAYS the
newer one and the direction verdict inverts.

THIS IS harbor#139's OWN INCIDENT, REPRODUCED BY THE FIX FOR IT. Measured
2026-08-24 on skills/dev-tracking/SKILL.md, whose live copy carried 43 lines the
operator had written that afternoon:

  ~/harbor   copy      2026-08-21 20:21   (the real authorship)
  live       copy      2026-08-24 14:13   (43 newer lines, the thing to keep)
  worktree   checkout  2026-08-24 16:10   (a checkout stamp, no authorship)

Run from ~/harbor the rule said "LIVE IS NEWER — do NOT reinstall". Run from
the worktree it said "repo is newer — reinstalling is the right direction", one
`cp -R` from deleting the newer work. `just worktree` is the house workflow
(CI-4, harbor#150), so the inverted answer is the one most sessions see.

A DIRTY OR UNTRACKED FILE KEEPS ITS MTIME, because then the working tree really
does hold the newest authorship and git has nothing later to offer. Both probes
are needed: `diff --quiet HEAD` says nothing about a file git has never seen.

NO GIT, NO CHANGE. Outside a checkout this is _x8_mtime exactly, which is what
keeps the rule working against a fixture directory that was never a repo.
_x8_repo_time is defined in the shared section at the top (harbor#537) — another rule reads it.
```

## bin/lint-conventions.sh, lines 4386-4401 (before this edit)

```text
── THE INSTALLER PAYLOADS, ENUMERATED ONCE ────────────────────────────────
TWO RULES ASKED "does an installer ship this?" AND BOTH ANSWERED FROM THEIR OWN
LIST OF INSTALLERS. Both lists said deploy-runtime-install.sh and admission-install.sh, and
this box has a THIRD — bin/context-injection-install.sh, whose `PAYLOAD=` ships
inject-hook.sh and govern-token.sh into the live bin. So X2 reported the live
engine as UNOWNED ("no installer ships it there, so no install can refresh it")
about a file an installer ships and refreshes on every run, and X7 could not see
either script as a legitimate call target. Measured 2026-09-02, and it is the
copy-drifts-silently shape docs/explanation/doc-truth.md is about: neither list was
wrong when written, and nothing failed when a third installer arrived.

DERIVED FROM bin/*-install.sh RATHER THAN NAMED, so a fourth installer is
covered by existing. The three payload spellings differ because the installers
do — a shell list, a quoted list, and by-name `cp` calls — and each is read
where it lives rather than normalised into a fourth copy somewhere.
_installer_payload is defined in the shared section at the top (harbor#537) — another rule reads it.
```

## bin/lint-conventions.sh, lines 4406-4418 (before this edit)

```text
THE CONFIG DIR IS WHEREVER CLAUDE_CONFIG_DIR SAYS, and this rule did not ask.
bin/skill-install.sh:43 writes to `${CLAUDE_CONFIG_DIR:-$HOME/.claude}`; these
advisories read `${HARBOR_DEPLOY_LIVE_DIR:-$HOME/.claude}`. With CLAUDE_CONFIG_DIR set —
which is exactly how every hermetic suite on this box isolates itself — the
installer writes one place and the drift check reads another, so it compares the
repo against a directory nothing installed into. The worse half is silent: if
that directory has no commands/, CM3's "not installed is a choice" arm skips
every file and the advisory reports nothing at all. Latent rather than firing
here (the variable is unset in an ordinary session), which is precisely why it
would have survived. HARBOR_DEPLOY_LIVE_DIR stays FIRST so the existing override still
wins for a caller that sets it deliberately.
LIVEBIN is defined in the shared section at the top (harbor#537) — another rule reads it.
<checkout file> <live file> <path under ~/.claude>: the direction verdict bin/ and SUITE share (harbor#753).
```

## bin/lint-conventions.sh, lines 4434-4458 (before this edit)

```text
THE TWO STALENESSES ARE DIFFERENT DEFECTS WITH DIFFERENT FIXES, and calling
both "lags the repo" gave one of them a remedy that can never work. bin/idea
sat in the live bin from 2026-07-29, reported by this line on every run, while
NO INSTALLER SHIPS IT THERE — so "run the installer" would have refreshed
nothing, forever. An advisory whose fix does not exist is one the reader learns
to skip, and it sits in the same list as the ones that matter (No.2 clause 11).

UNOWNED, NOT ORPHANED, AND THE FIRST WORDING SAID "REMOVE IT". THAT WAS WRONG,
measured 2026-08-31: this rule reads the two installer payloads and NOTHING
ELSE, so what it can prove is that no install will refresh the file — never
that nothing uses it. bin/idea is the target of a live alias in the
operator shell rc, and acting on the advice as first written would have
deleted a working command. A check states what it measured; the remedy belongs
to the reader, who can see the shell config, the crontab and the aliases this
rule cannot. harbor#384 carries the underlying gap.

AND THE DIRECTION IS NOT ASSERTABLE FROM `cmp`. Until 2026-08-31 this arm
said "lags the repo — run the installer" on ANY difference, which is the
exact destructive remedy CM3 was given three arms to avoid. Measured that
morning: run from a checkout 13 commits behind main, it reported four files
as stale when all four live copies were byte-identical to origin/main and it
was the WORKING TREE that was old. Following the advice would have installed
four older guards over four newer ones — harbor#115's incident, re-run by
the rule meant to warn about it. X2b's own header already refused to assert
direction for this reason; X2 is the copy that never got the fix. harbor#384.
```

## bin/lint-conventions.sh, lines 4480-4498 (before this edit)

```text
── X2b · the OTHER install prefix, which nothing watched ───────────────────
X2 checks ~/.claude/bin only, and `idea` and `memory.sh` install
to **~/.local/bin** under their own one-word names (contracts/cli.md's internal
table says so, and says why). So the tools an operator types most often had no
drift check at all.

NOT HYPOTHETICAL. Measured 2026-08-06: ~/.local/bin/cu had been ahead of
bin/cu.sh by the entire `dm` command, `need_arg`, and the EXIT-trap
exit-status fix — three separate pieces of work that were done in the live
copy and never landed here, while bin/cu.sh's own header went on calling
itself the source of truth. Nothing in 44 rules said a word.

The direction is deliberately NOT asserted. X2 says "lags"; this says
"differs", because the failure here ran the other way — the install was the
newer file — and a check that only looks for a stale install would have
stayed green through the whole episode.

Advisory, for X2's reason: the subject is outside the repo, so a hard failure
would fire on a box where the tool is simply installed from somewhere else.
```

## bin/lint-conventions.sh, lines 4501-4504 (before this edit)

```text
HARBOR_SCOPE_LOCAL_BIN, the same name deploy-runtime-install.sh takes, so the rule and the
installer can be pointed at one fixture together. Without it this rule could
only ever be tested against the operator's real ~/.local/bin — which is to say
not tested, which is how its never-deployed arm stayed missing (harbor#384).
```

## bin/lint-conventions.sh, lines 4507-4529 (before this edit)

```text
THE LIST IS READ OUT OF THE INSTALLER, NOT TYPED HERE. Whichever commands
deploy-runtime-install.sh ships are the ones this rule must watch, and a second copy
of that list would drift silently while reading correctly (docs/explanation/doc-truth).

BOTH PAYLOAD LISTS, and reading only one of them was this rule's blind spot.
LINK_CMDS ships symlinks precisely because "a link cannot go stale"
(contracts/cli.md) — so the list this rule derived from was, by construction,
the list of commands that CANNOT drift, while the one command that must be a
COPY was invisible. `harbor` copies so that `harbor restore` survives the
checkout disappearing, which means it can never join LINK_CMDS; the list it
was missing from was the one list it could never be in.

MEASURED 2026-09-07: ~/.local/bin/harbor was byte-identical to commit
86411f3 of 2026-07-30 and missing FOUR verbs — `skills`, `inject`,
`constitution` and `browser`. Three had been unreachable for over a month.
Every `harbor <verb>` typed outside the checkout answered `unknown verb` and
exit 2. Nothing in the repo could see it: CLI1 compares bin/harbor against
contracts/cli.md and both were correct — the defect was one directory over.

Still DERIVED from the installer, never typed here, so adding a payload
extends the watch automatically (docs/explanation/doc-truth.md).
harbor#708: the one-word links' single owner is contracts/shims.tsv (runtime-install's LINK_CMDS is
gone), so the pairs are read from there: every bin/ row, as <file>:<name>.
```

## bin/lint-conventions.sh, lines 4542-4545 (before this edit)

```text
A DANGLING LINK IS THE WORST OF THE THREE STATES AND USED TO BE INVISIBLE.
`-f` follows the symlink, so a link into a REMOVED WORKTREE failed the old
test exactly like an absent file and this rule said nothing — while the
command it names answers "No such file or directory" every time it is typed.
```

## bin/lint-conventions.sh, lines 4551-4558 (before this edit)

```text
NEVER DEPLOYED IS NOT THE SAME AS DELIBERATELY NOT DEPLOYED, and folding
them together is how a missing `idea` stayed invisible for a month while a
merely-stale `cu` would have been reported (harbor#384). The discriminator
is the stamp: if the installer that OWNS this command has run on this box,
the command should be here, and its absence is a defect rather than a
preference. No stamp, or a command no installer ships, and this stays quiet
— a rule that fires on a box which never asked for the tool is one that
gets switched off (CONSTITUTION No.2 clause 11).
```

## bin/lint-conventions.sh, lines 4577-4584 (before this edit)

```text
── X11 · the work-log's §3 pre-push gate, installed by hand, against its source ─
worklog/pre-push is tracked here and installed by a person copying it into the work-log repo's
.git/hooks (its own fourth line). It is standalone on purpose, so it can never be a link, and
nothing compared the two. MEASURED 2026-10-03 (harbor#511): installed 440 B from 2026-07-23,
tracked 1524 B, missing 9cadc2f's fix for gitleaks 8.18.4, the version CI pins. On that version
the old hook blocks every push and reports a secret. DIFFERS, not lags, for X2b's reason: either
side can be the newer. Advisory for X2's reason, and it never copies: installing a hook in another
repository is the operator's act.
```

## bin/lint-conventions.sh, lines 4609-4636 (before this edit)

```text
── X8 · an installed Harbor-authored skill matches its tracked source ──────
skills/README.md documents the install as `cp -R skills/<name>
~/.claude/skills/<name>` and admits the two copies "can drift, and nothing
currently detects that", owing a sync check "when this directory has more than
one inhabitant". It has several now, and the drift is not hypothetical: that
documented command is WRONG for an already-installed skill — `cp -R src dest`
with dest existing nests src INSIDE it, so the update silently does not land
and a stale `<name>/<name>/` copy appears beside it. Measured 2026-08-04: the
installed command kept its old routing table while the source carried the new
one, and only a recursive compare showed why.

Recursive, not SKILL.md-only, for that exact reason — the bulk of a skill lives
in references/*.md, and the nested-copy failure presents as an extra PATH
rather than a changed byte, which a single-file `cmp` cannot see.

vendor/skills/ USED TO BE out of scope, and the stated reason conflated two
different comparisons (found by the 2026-08-13 audit). "Those carry docs/reference/provenance.md
and a documented re-sync diff procedure, so divergence there is a workflow rather
than drift" is true of repo↔UPSTREAM divergence and says nothing about
repo↔INSTALLED divergence, which is drift in exactly the sense this rule means.
The cost of that conflation, measured: the de-persona intake fix landed in the
repo on 2026-07-26 and `docs/explanation/absent-by-decision.md` recorded it "closed the
same day", while the INSTALLED copies still rendered `{{PRINCIPAL_NAME}}`
literally in three Fabric READMEs and still said "the principal" in four more —
for seventeen days, loadable in every session, and unfalsifiable from inside the
repo because X8 walked only `skills/` and X4 compares tiers rather than bytes.
Not-installed remains out of scope — that is X4's call, and duplicating it here
would turn one advisory into two for the same fact.
```

## bin/lint-conventions.sh, lines 4639-4664 (before this edit)

```text
THE INSTALL RENAMES `name:`, AND THAT IS NOT DRIFT. The installer writes the
frontmatter `name:` in the installed spelling (kebab in the repo, often
PascalCase on the box) — the same documented rename this loop already resolves
for DIRECTORY names via _x8_c. A raw byte compare therefore reports every
PascalCase-installed vendored skill as drifted: measured 2026-08-13, 28 of 28
vendored skills differed and exactly one of them had a real difference. An
advisory that is 96% noise is one nobody reads, and CONSTITUTION §2.11 calls a
false positive a defect rather than safety — so the `name:` line is ignored for
the vendored tier.

`description:` is ignored for the same reason and it is the same transformation
one level in: the installer rewrites SKILL CROSS-REFERENCES inside the
description to their installed spelling (`use red-team` -> `use RedTeam`), so
every vendored skill that names a sibling differed too. Calibration, measured on
27 installed vendored skills: strict compare flagged 28, ignoring `name:` flagged
20, ignoring both flagged 3 — and those 3 (`fabric`, `isa`, `telos`) are exactly
the three carrying the de-persona residue this extension was written to catch.
Frontmatter is TRANSFORMED BY THE INSTALLER BY DESIGN, so it is not evidence
either way; the body is, and the body is where the intake rules apply.

A FUNCTION and not a `$OPTS` variable: under `sh` an empty
variable would still expand to an argument on some shells and this file has
already been bitten by expansion assumptions. Authored skills keep the strict
compare — their two copies are peers and a renamed skill IS worth a line.
GENERATED CACHES ARE NOT PAYLOAD (harbor#1109): skills-install's _diff_r skips these three, and X8
must too, or a box-only __pycache__ reads as drift the installer itself would not see.
```

## bin/lint-conventions.sh, lines 4682-4719 (before this edit)

```text
THE DIRECTION IS A PROPERTY OF THE FILES THAT DIFFER, NOT OF SKILL.md (review
of harbor#333). _x8_differs compares with `diff -r`, so a skill drifts when ANY
file under it differs — but the verdict below read the two SKILL.md timestamps
and nothing else. A skill whose references/ carried the newest repo-side edit
while its SKILL.md was older than the live copy was told LIVE IS NEWER, and the
documented `cp -R` then overwrites that newer tracked file: the same inversion
this rule exists to prevent, one file to the left. The cleanliness probes had
the same blind spot, since they also only ever looked at SKILL.md.

THE FILES THAT DIFFER, NOT THE WHOLE DIRECTORY, and the distinction is load
bearing rather than an optimisation. Take the newest file on each side over ALL
files and a skill with an identical-but-recent references/a.md on both sides
reports the repo as newer while the only real difference is a live SKILL.md
written later — inverting the verdict in a second way while appearing to fix
the first. A file that is byte-identical on both sides is evidence about
nothing: whichever way it is copied, it lands unchanged.

THE PER-FILE RULES ARE UNCHANGED. The repo side still prefers the commit date
and falls back to the mtime when the file is dirty or untracked (_x8_repo_time),
which is what stops a worktree checkout stamp from reading as authorship and an
uncommitted edit from being aged by a stale commit. Only the SET of files those
rules run over has changed.

`-I` IS HONOURED PER FILE for the vendored tier, for the reason _x8_differs
honours it: the installer rewrites `name:`/`description:`, so treating that as a
difference would let a rename the rule deliberately ignores pick the direction.
BRANCH SKEW IS NOT INSTALL DRIFT (measured 2026-09-05). Everything below
compares the live copy to the WORKING TREE, so a branch switch makes every
skill that differs between branches look like drift — and it did. Run from
~/harbor on fix/obs-digest-isolation-by-conservation, X8 called the installed
`tracking-standards` "INSTALLED BUT TRACKED NOWHERE" while it was committed
AND pushed on topology-arm-measurement-pack, and called `topology` "LIVE IS
NEWER" while the live bytes matched that branch's blob EXACTLY. Two of three
findings wrong, in the advisory a reader would most want to promote to a gate.

This does not change any verdict — it adds the line that makes the verdict
actionable, because "which ref does the live copy come from" is the question
the reader actually has and the working tree cannot answer.
```

## bin/lint-conventions.sh, lines 4802-4806 (before this edit)

```text
WHICH TIER, because the safe repair differs. For an authored skill the repo
and the box are peers and mtime decides. For a VENDORED skill the repo copy
is the de-persona'd, intake-corrected artefact — so "live is newer" must not
be read as "capture it", which would import upstream persona text straight
back into the tree the intake rules exist to keep clean.
```

## bin/lint-conventions.sh, lines 4808-4816 (before this edit)

```text
Resolve the INSTALLED name the same way X4 does. The tracked home is
kebab-case (naming.md) but a skill can be installed CamelCase — `mail-cal`
shipped CamelCase until 2026-08-05, when the install was renamed kebab to
match its source. Matching only the exact name exempted precisely the one
skill whose names disagreed, which is where a hand-install is likeliest and
so where drift is likeliest. Caught while falsifying this rule. No skill
currently needs the fallback; it stays because the next hand-install is
where the divergence returns, and an exemption that silent is worth keeping
a dead branch to prevent.
```

## bin/lint-conventions.sh, lines 4823-4832 (before this edit)

```text
── TRACKED BUT NOT INSTALLED (harbor#252), A SILENT `continue` UNTIL NOW ──
X8 compares PAIRS, so both unpaired directions were invisible: a tracked
skill on no box, and — the expensive one, below — an installed skill with
no tracked source anywhere. Measured 2026-08-21: one of each.

Reported, never `bad`, and the wording does not assume a repair. A tracked
skill deliberately absent from THIS box is legitimate — the repo is not a
manifest of one machine — so this says what is true and leaves the decision
alone. §2.11: an advisory that demands an install nobody wants is one the
reader learns to skip.
```

## bin/lint-conventions.sh, lines 4840-4854 (before this edit)

```text
── A GENERATED SKILL HAS NO AUTHORITATIVE COPY — ONLY A GENERATOR ──────
Both branches below advise moving BYTES between two directories, and for
a generated skill both are wrong in the destructive direction. skill-catalog
is produced by bin/skill-catalog.sh from whatever is in ~/.claude/skills, so
"capture the live copy into the repo" writes an output into a source
position, where the next generator run silently reverts it and any
hand-written line in between is gone; and "reinstall, the box lags"
deploys a book generated against a different skill set. The drift itself
is also not drift in the sense the rest of this rule means: the installed
book differs because the SKILLS changed, and the repair is to regenerate,
after which the difference is gone without either copy being touched.

Detected from the marker the generator itself writes into its output, so
this cannot go stale against a renamed script — the advice names whatever
command the file says produced it.
```

## bin/lint-conventions.sh, lines 4857-4861 (before this edit)

```text
THE INSTALLED COPY OF A GENERATED SKILL IS COMPOSED FROM THE CONFIG DIR IT SITS IN (harbor#1149): the skill catalog
lists every skill installed there, the box's and the packs' beside the repo's, so it differs from the tracked copy
by design on any box with a skill the repo does not ship, and a byte diff would call every such box drifted for
ever, with a repair that cannot clear it. The question is whether it is what the generator writes for THIS dir, and
the generator answers that (`install --check`). A generator that cannot be asked falls back to the byte diff.
```

## bin/lint-conventions.sh, lines 4882-4887 (before this edit)

```text
DIRECTION, NOT JUST DIFFERENCE (harbor#139). "Installed copy differs from
tracked source" is true and points at the wrong repair: the natural
reading of a drift advisory is "reinstall to fix it", the documented
install is a `cp -R`, and on 2026-08-06 that was one keystroke away from
deleting 38 lines of newer work in `measurement-debug`. The rule already
holds both files; it can hold their mtimes too.
```

## bin/lint-conventions.sh, lines 4899-4903 (before this edit)

```text
THE MARKER GOES ON THE ADVISORY LINE, not a continuation. Measured
2026-09-05: it was a continuation, and lint-test's own reader
(`grep 'ADVISORY \[X8\]'`) filtered it out — the assertion below could
never see the string it asserts. A qualifier that reverses the action
belongs where the action is read, and every reader here greps.
```

## bin/lint-conventions.sh, lines 4920-4923 (before this edit)

```text
SAME MTIME, OR UNREADABLE. Two same-day edits and a `cp` that preserved
nothing both land here, and neither side can be called authoritative
from outside. Saying so is the honest answer; guessing is how the wrong
copy gets destroyed.
```

## bin/lint-conventions.sh, lines 4930-4948 (before this edit)

```text
── THE OTHER UNPAIRED DIRECTION, AND THE COSTLY ONE (harbor#252) ────────
An installed skill with NO tracked source is invisible to a pair-wise rule:
the loop above walks the REPO, so a live-only skill is never even visited.
It has no review path, no history, and — the part that bites — NO SECOND
COPY, because ~/.claude is never pushed anywhere (§3). A disk failure or a
careless reinstall is the whole backup story.

Measured 2026-08-21: `dev-tracking`, 819 B of ambient description, the
largest single ambient skill on the box, tracked in no repository at all —
not harbor, not any governed project. It had been invisible for as long as
it existed, and it stayed invisible through an audit that was specifically
counting ambient skills, because the instrument could not see an orphan.

NAME MATCHING IS NORMALISED, not exact: the installer renames kebab to
PascalCase by design (`root-cause-analysis` -> `RootCauseAnalysis`), so an
exact compare would report twelve orphans that are nothing of the kind. Case
folded and separators dropped — `tr -d '[_-]'` is deliberately spelled with
the hyphen LAST, because BSD tr reads a leading `-` as a flag and this
estate's userland is BSD.
```

## bin/lint-conventions.sh, lines 4975-5046 (before this edit)

```text
── X7 · every script an INSTALLED script calls is itself installed ─────────
X2's `[ -f "$LIVEBIN/$b" ] || continue  # not deployed is a choice, not drift`
is the blind spot this closes, and it hid two live defects at once. Not
deployed is a choice — until an installed script INVOKES the thing, at which
point absence is not a choice, it is a call into nothing.

Both were found on 2026-08-02, in one session, on this box:
  · context-resolve.sh:203 guards its SessionStart peer report on
    `[ -f "$DIR/context-peers.sh" ]` and prints nothing when absent — correct,
    since the reader must never print a count it could not measure. No
    installer shipped context-peers.sh, so that guard was permanently false
    and the report had NEVER FIRED, on a box that routinely runs four
    concurrent sessions across two worktrees of one repo.
  · admission-integrity.sh had no update path at all outside floor-install
    --with-b6, which the install order holds back (eval-pass-score.sh reports on
    the floor; it does not gate the installer — admission-install.sh never calls it).
Neither was invisible for want of a test. Both were invisible because nothing
asked the one question that spans the two lists: does the payload contain
everything the payload calls?

ADVISORY, in the X2/X4/X5 family — same class, fourth surface: the artifact
under governance is not the artifact doing the work. Hard-failing would turn
the build red on a condition whose repair is a judgement call about blast
radius (admission-deny.sh is a settings MUTATOR; putting it in a config dir is a
decision about what a session can reach, and CONSTITUTION § "Encoding a fix is
a human-gated act" makes that the operator's, not this linter's).

$DIR and $CFG are the tell, and the reason this is cheap to get right: every
installer resolves the CONFIG dir into one of those two, and the repo checkout
into $SRC or $ROOT. Comments are stripped — a comment naming a script is prose.

$SRC IS NOT ALWAYS THE REPO, AND THAT EXEMPTION HID harbor#313 FOR AS LONG AS IT
STOOD. This comment used to end "a reference through $SRC is a repo-local call and
correctly invisible here". That is true only of a script which is never installed.
`test-sandbox-make.sh` sets SRC to `dirname "$0"` — its OWN directory — and is itself in
runtime-install's FILES, so on a real box its $SRC is $CFG/bin. Its
`sh "$SRC/admission-install.sh"` therefore resolved to nothing, `--with-floor` worked
from a checkout and failed from the install, and this rule — the one rule whose
entire job is "does the payload contain everything the payload calls" — read the
call and exempted it. A blind spot in the check for blind spots.

SO $SRC IS FOLLOWED, BUT ONLY WHERE IT MEANS THE CONFIG DIR: the script defines
SRC as its own directory AND is in the payload. Both halves are load-bearing. Drop
the first and every repo-only tool that resolves SRC to $ROOT gets reported for
calls that are genuinely repo-local. Drop the second and a script nobody installs
is judged by where an installed copy would look, which is the exemption's original
and correct point.

MEASURED BEFORE AND AFTER on this tree: two payload scripts resolve SRC to their
own directory (alert-notify.sh, test-sandbox-make.sh), and the widened scan reports
EXACTLY ONE finding — the harbor#313 call. So this does not trade a blind spot for
noise, which would get the advisory skimmed and cost more than it bought.
_x7_src_is_own_dir is defined in the shared section at the top (harbor#537) — another rule reads it.
A READ IS NOT A CALL INTO NOTHING, and that is the only exemption this rule can
safely carry. "Is the call guarded?" is NOT the axis — the first attempt at this
used it and lint-test's own arm 2 went red within a minute, correctly: X7's
FOUNDING case is context-resolve.sh guarding `[ -f "$DIR/context-peers.sh" ]`,
where the existence test is precisely what HID the loss for months. Exempting
guarded calls would have retired the rule's reason for existing while leaving it
in the file, which is worse than deleting it.

So the axis is EXECUTED vs READ. admission-install.sh reads runtime-install's FILES
line with `sed -n … "$SRC/deploy-runtime-install.sh"`, and the comment above it records
that an empty read fails SAFE, toward copying — an absent file there degrades a
derivation, it does not call into nothing. Every other reference in this tree is
`sh "$SRC/x"`, the same shape as the founding case.

IT FAILS TOWARD REPORTING. A reference is exempt only when EVERY non-comment
occurrence is a read tool; an assignment (`_mc="$SRC/gate-merged-check.sh"`, executed
later through the variable) matches no read pattern and is therefore reported,
which is the direction a rule about missing files has to lean.
_x7_read_only is defined in the shared section at the top (harbor#537) — another rule reads it.
```

## bin/lint-conventions.sh, lines 5054-5058 (before this edit)

```text
`grep -c .` PRINTS 0 and EXITS 1 on empty input, so `$(… || echo 0)` yields the
TWO-LINE string "0\n0" — and `[ "0\n0" -lt 10 ]` is a test ERROR, not false, so
the guard fell through to its else branch and checked nothing. The guard
against vacuity was itself vacuous (CONSTITUTION №2.10). Caught by running the
linter from a bin/-only copy, where the payload genuinely cannot be read.
```

## bin/lint-conventions.sh, lines 5075-5083 (before this edit)

```text
NOTE the single-quoted ERE. Written in double quotes, `\$` reaches grep as a
bare `$` — an end-of-line anchor — and the pattern silently matches nothing.
That false negative is how this rule first reported a clean repo it had not
looked at (CONSTITUTION №2.10, caught by testing the probe against a target
known to be absent).
The variable set scanned depends on the script: $SRC joins it only where
$SRC provably means the config dir (see _x7_src_is_own_dir above). The
message names the variable actually found, so a reader can go straight to
the line rather than guessing which of three spellings was matched.
```

## bin/lint-conventions.sh, lines 5116-5124 (before this edit)

```text
── the folders macOS guards are never walked (harbor#658) ─────────────────
macOS privacy (TCC) guards these home folders, and a process with no grant does
not reliably get EPERM there. Measured 2026-09-24: eleven finds sat 4h26m at 0%
CPU with their working directory in ~/Music, behind a consent prompt that a
newly registered runner's first job had raised — and every later reader of the
folder queued behind it: this linter, the pre-push hook, two CI jobs. b784e11
(2026-08-25) pruned ~/Library alone; this is the set. Coverage: a walk from
$HOME no longer finds a checkout INSIDE one of these folders; a fleet root that
is itself inside one is still walked, because only these exact paths are pruned.
```

## bin/lint-conventions.sh, lines 5133-5148 (before this edit)

```text
── X5 · no deployed prod_guard.py diverges from the plugin it came from ───
THE GAP THIS CLOSES. fleet#199 existed because a scaffolded
prod_guard.py sat a week behind the plugin it was copied from, with the
symlink refusal (PI-903) missing, and NOTHING compared the two. X2 covers live
bin/ vs repo and X4 covers installed skills vs vendored; neither looks at a
copied hook. Same class, third surface: the artifact under governance is not
the artifact doing the work.

Advisory, for X2's reason: it reads paths OUTSIDE this repo, so a hard failure
would depend on the machine the build runs on. On a hosted runner there is no
plugin tree and every branch below simply says nothing — which is the correct
behaviour for a check whose subject is absent, and the reason this lives here
and not in prod-guard-test.sh, where it made a hermetic suite depend on the
operator's home directory. Since harbor#696 that suite blocks on the ambient
install vs the mirror where both exist (loud SKIP elsewhere); this stays the
advisory second signal, and the only one that walks scaffolded copies.
```

## bin/lint-conventions.sh, lines 5151-5160 (before this edit)

```text
THE BASELINE IS THE POINT OF THIS RULE, and the first version got it wrong.
It compared deployed copies against the marketplace mirror under
~/.claude/plugins — which is itself STALE: HEAD c2b81b1 (2026-07-13) against an
upstream fix in ac85947 (2026-07-26, yard#904, the PI-903 symlink
refusal). All three installed plugin copies are 266 lines with zero
`is_symlink`. So the rule would have called the VULNERABLE copy "matching" and
fleet's CORRECT one "diverged" — precisely inverted.

Fourth instance of one class in this ticket: the artifact under governance is
not the artifact doing the work. Here the artifact was the BASELINE.
```

## bin/lint-conventions.sh, lines 5174-5202 (before this edit)

```text
Depth-bounded: this runs in every lint, and an unbounded $HOME walk is how a
gate becomes too slow to keep. Measured at 0.1s locally.

DEPTH IS NOT THE ONLY WAY THIS WALK GOES UNBOUNDED, and the line above was
measured true and still let CI hang for hours. `-maxdepth 4` bounds how far
find DESCENDS; it does nothing about a directory that never answers, and
~/Library/Group Containers sits at depth 2. macOS TCC protects it, so a
process without Full Disk Access — which is every launchd-started CI runner —
BLOCKS there rather than getting EPERM and moving on.

MEASURED 2026-08-25: the conventions-linter job for PR #356 ran 80 minutes
having consumed 0.16 SECONDS of CPU. Not slow — blocked. Every one of the 20
Group Containers probed individually blocked the same way, which is what
identifies it as the privacy layer rather than one broken app. It stalled the
whole merge queue on the single self-hosted runner, and it would have stalled
every future lint on this box, because nothing about it is transient.

Pruning ~/Library costs NO coverage: the subject of this rule is a scaffolded
repo's .agents/hooks/prod_guard.py, and a project checkout never lives inside
~/Library. The falsifier is a deployed prod_guard.py under ~/Library that this
rule stops reporting — if one is ever found there, the bug is the scaffold's
location, not this prune.
The port root is walked as well as $HOME (harbor#619). After the 2026-09-23
move every checkout sits at ~/port/<repo>, which puts its prod_guard.py at
depth 5 from $HOME, and find does not follow the compatibility symlinks left
at ~/<repo>. Measured that day: the $HOME walk found 0 deployed copies,
silently — an advisory that reports on nothing reads exactly like one that
found everything current. From the port root the copies are back at depth
4: 8 found, the same 8 a depth-5 walk of $HOME finds.
```

## bin/lint-conventions.sh, lines 5225-5257 (before this edit)

```text
── X9 · every registered check has a plist in a commit, and it matches ─────
FIFTH SURFACE OF ONE CLASS, and X2/X4/X5's own headers name the first four:
the artifact under governance is not the artifact doing the work. Here the
artifact is the SCHEDULE. docs/reference/checks.md is the registry, `launchd/` is the tracked
definition, and ~/Library/LaunchAgents is what launchd actually loaded —
nothing related the three, so both failure directions ran unnoticed:

  MEASURED 2026-09-06. A client monitor's job had been firing hourly since
  2026-09-04 with a registry row, a tracked monitor script in a workload repo, and NO
  PLIST IN ANY COMMIT — the same defect harbor#436 closed for memory-log-token-save.sh,
  one layer up. And `com.harbor.pulse.plist` installed was 14 comment-lines
  BEHIND the repo copy, so the tree documented a delivery observation the box
  had never been given.

WHY THAT MATTERS RATHER THAN BEING TIDINESS. docs/reference/checks.md's own 2026-09-04
incident is the argument: launchd keeps the job it LOADED, so a plist that is
missing, truncated or stale looks perfectly healthy in `launchctl list` and the
loss first shows at reboot, as a check that silently stopped existing. Recovery
there was a single `cp` only because the repo carried the canonical plists. A
check whose plist is in no commit has no such recovery.

ADVISORY, and for X2's reason exactly: the second half reads the operator's
home directory, so a hard failure would gate every commit on the state of one
machine. The FIRST half — a registry row with no tracked plist — is a fact
about this repo alone and would be fatal-able; it is kept advisory so the rule
has one severity and reads as one thing.

THE REGISTRY IS THE LIST, never a glob of launchd/. Globbing would make an
untracked check invisible to the very rule that exists to find it, which is
the shape of a detector that cannot see its own subject.
THE REGISTER AND THE PLISTS ARE EACH TWO SOURCES (harbor#1149): core docs/reference/checks.md and launchd/, plus, where a private layer
exists, its checks.md rows and its jobs/ plists. _registry prints the composed register (rc 2: the private rows refuse);
_plist_of <id> prints the tracked plist for a check id, from launchd/ first. No layer: core alone, as CI sees it.
```

## bin/lint-conventions.sh, lines 5270-5304 (before this edit)

```text
THE SCHEDULE COLUMN IS PART OF THE REGISTER, AND THIS RULE USED TO IGNORE IT.
X9 demanded `launchd/com.harbor.<id>.plist` for EVERY row, while the register's
own third column says of eight of the fifteen that they are not launchd jobs at
all: `drift.reference-check` runs inline at SessionStart, four run on every `just
lint` in the measurement repo, and three say "not scheduled" in as many words. So the rule
emitted eight permanent advisories that were wrong by the register's own text —
a majority — and on 2026-09-15 they buried the one that was right, which was
a client monitor's installed copy having been left on its old path by a rename.
That is CONSTITUTION 2.11 arriving from the other side: a rule wrong more often
than right is one the reader learns to skip, and then it protects nothing.

THE DISCRIMINATOR IS A NEGATIVE LIST, DELIBERATELY. The tempting shape is a
positive one — match `hourly`, `every <n>s`, `HH:MM daily` — and it fails in
the SILENT direction: a real launchd job whose schedule is phrased in a way the
pattern does not know would simply stop being checked, which is the one outcome
this rule exists to prevent. A negative list fails the other way: an
unrecognised phrasing still demands a plist, so a new kind of non-launchd check
produces a WRONG ADVISORY rather than a silent gap. Noise is recoverable by
reading; silence is not.

BUT THE LOUD LINE MUST SAY WHAT IT KNOWS (harbor#592). An unrecognised phrasing used to be
reported as "registered but in NO COMMIT", a claim about a plist the row may never have owed.
Both lists now run: a row that is neither a known non-launchd kind nor a launchd time (`hourly`,
`every <n>s`, `HH:MM`, `daily`, `weekly`, `launchd`), and has no tracked plist, is UNREADABLE.
Still loud, never silent, and no longer wrong about why.

TWO MORE KINDS, AND ONE IS NOT A SKIP (finding #890, 2026-10-02). Eleven rows were reported as
owing a plist they never could: five SQL singular tests and one CI gate run under someone else's
scheduler (skipped, like a SessionStart check), and five run INSIDE another job's run, e.g.
"inside `status.fleet-snapshot`'s run". A rider is not let off: its HOST must have a tracked plist, or the
rider has no schedule either, so the negative list still errs loud, never silent.

A MALFORMED ROW IS NOT A SKIP EITHER. If the table shape moves, the schedule
cell cannot be trusted, so the row keeps the old strict behaviour and the shape
is reported — never quietly dropped from the count.
```

## bin/lint-conventions.sh, lines 5410-5433 (before this edit)

```text
── X3 · the always-on context surface stays under its ceiling ─────────────
bin/context-budget.sh existed and NOTHING RAN IT — which is exactly the shape
policy/constitution.md calls a wish. Advisory rather than fatal, like X2: the ceiling
is a round arguable number, and a hard failure on an arguable threshold is how
a check gets commented out. Advisory means it is SEEN every build.
── T9 · the skill catalog matches the skills on disk ──────────────────────────
An index of this many skills maintained by hand drifts the moment one is added,
renamed or hidden — and an index that lies is WORSE than no index, because
the whole reason it exists is to be trusted by a session that cannot see the
skills it lists. Same reasoning as T1's "docs/generated/status.md is generated, not
── T10 · every authored skill is answered for in skills/README.md ──────────
skills/README.md carries an Inhabitants table whose column is "Why it exists",
and it is the only place a reader learns whether a skill earns its always-on
cost. Nothing checked it, and 4 of 10 skills had no row — `access-ledger`,
a ticketing skill, `skill-catalog`, `topology` — three of them ambient, so the box was
paying for them every session with no recorded reason.

HARD, not advisory: unlike T9 the subject is entirely inside the repo, the
resolution is unambiguous (write the row), and the row is the cheapest artefact
in the whole tree. An advisory here would be a wish about documentation.

It matches on the skill NAME in backticks, not on the link, because the table
is markdown and a reader may reasonably reshape it. What must not be possible
is a skill nobody wrote a sentence about.
```

## bin/lint-conventions.sh, lines 5446-5473 (before this edit)

```text
hand-edited"; this is that rule applied to the one other derived document.

Advisory, and deliberately so: the subject is ~/.claude/skills, outside the
repo, so a hard failure would fire on a box where the skills are installed
differently or not at all. A false positive gets a check deleted rather than
fixed (policy/constitution.md §2.11).
── T11 · a skill the router cannot match is a skill nobody reaches ─────────
`context-rules/user/repo-skills.sh` makes a hidden skill reachable by emitting its
TRIGGER PHRASES, not its prose: it extracts `USE WHEN...` from the description
and falls back to the prose half only when a skill has none. Its own header
records what happens when that half is missing — until 2026-08-28 the emitter
STRIPPED `USE WHEN` and shipped only abstract description, and the measurement
was 0 occurrences of the phrase across 11,412 B of injection with 25 of 27
vendored skills never opened by any tool call in 600 sessions. `red-team`
arrived as "adversarial analysis deploying parallel expert agents" with
"critique, stress test, devil's advocate, break this, poke holes" cut off.

So the triggers are load-bearing for routing, and nothing asserted they exist.
All 50 installed skills carried them on 2026-09-16, which is the argument FOR
adding this now rather than against it: the rule starts green, costs nothing
today, and catches the next skill written without them — the one that would
otherwise be installed, invisible and unreachable, with no symptom to notice.

HARD, not advisory, for T10's reason: the subject is entirely inside the repo,
and the remedy is unambiguous — write the trigger phrases into the
description. It reads the FRONTMATTER only. Scanning the body would let a
skill satisfy the rule by discussing `USE WHEN` in prose, which is the
self-satisfying-comment defect this estate has already measured once.
```

## bin/lint-conventions.sh, lines 5498-5503 (before this edit)

```text
Distinguish "stale" (exit 1, the diff branch) from "the generator broke"
(anything else). Collapsing both into STALE printed a remedy — `run:
skill-catalog.sh` — that runs the generator in WRITE mode, so a crashing
generator got its own broken output committed on the strength of this
advice. The reason went to /dev/null with stderr. The generator logs its FAIL line to stdout and its diff to
stderr, so both are kept: a router row it cannot read exits 3 (harbor#1149) and the line naming it is the reason.
```

## bin/lint-conventions.sh, lines 5516-5550 (before this edit)

```text
── T12 · a magnitude quoted from a tool carries the date it was measured ───
§2.12 AS A MECHANISM. "Your own team's documents are claims too" names the
direction of the drift: nobody edits a note to say the thing got worse, so a
stale doc reads flattering. A number copied out of a tool's output is the purest
case — it reads as a claim about NOW and was a claim about THEN, and nothing in
the sentence says which.

Measured 2026-09-16 over contracts/ + docs/explanation/ (26 files, 4,294 lines): 101
magnitude claims in prose, 68 already dated, SIX undated and sitting beside one
of this repo's own tools. Four of those six are checkable by running the tool
they name, and THREE WERE WRONG: `lint-conventions` "73 rules" against 76,
`doctor` "18 of 18" against an output shape that no longer exists, and "1 of 9
installed skill(s) have drifted" against 1 of 49. The worst was the newest —
two of them were written that same day and were already wrong on arrival. A copy
is not stale because it is old; it is stale because it is a copy.

WHY NOT THE OBVIOUS RULE. "Every magnitude in these directories carries a date"
fires on 33 of 101, and about a quarter of those are not measurements at all:
spec constants (inject.md's "first 4 KB" truncation limit), thresholds
(modularity.md's "300 lines is the advisory line"), hypotheticals
(prove-targets.md's "scores 100 %"), literal labels (reports.md's diagram
captioned "1 of 3") and worked examples (cu.md's "page 5 of 8"). A quarter false
positives is the shape that gets muted (§2.11), and X9 is the receipt for what a
permanent advisory buys. So the general rule is the goal, not the mechanism: this
ships as the slice where a number is unambiguously a snapshot of tool output.
Six hits, zero false positives, all six fixed in the commit that added the rule —
a ratchet at ZERO, which is enforceable, not one at "some, with exemptions".

THE TOOL VOCABULARY IS DERIVED FROM bin/, NEVER LISTED, and that is what makes it
a ratchet instead of a hand-kept set that drifts smaller than the truth. It also
killed this rule's only false positive independently of the regex fix that also
killed it: the first draft matched `check-seams.sh` in
docs/explanation/wiring-new-capability.md, and that script DOES NOT EXIST here, so a
derived vocabulary cannot name it. (The dangling citation is a real defect and
belongs to K1 / reference-check, not to this rule.)
```

## bin/lint-conventions.sh, lines 5567-5574 (before this edit)

```text
A LIST ITEM IS SCOPED TO ITSELF, NOT TO THE PARAGRAPH. One date in a
table header covering every row is right -- a table of measurements was
taken in one sitting -- but a bullet list is independent claims added at
different times, and there a dated bullet SHELTERS an undated one. Probed
2026-09-16: two bullets in one block, the first dated, the second an
undated `doctor` -- 4 of 4, went unreported. Tightening costs nothing
today (measured: zero new hits across contracts/ + docs/explanation/), which is
why it ships now rather than as a known hole.
```

## bin/lint-conventions.sh, lines 5592-5595 (before this edit)

```text
Inside a list item, only the lines of THAT item count as its date.
(No apostrophes in here: this awk program lives inside a single-quoted
shell string, so one contraction closes it and the parse error surfaces
1,100 lines later as a bogus unexpected-EOF. It did, while writing this.)
```

## bin/lint-conventions.sh, lines 5630-5639 (before this edit)

```text
── THE BASELINE VERDICT COMES FIRST (harbor#183) ───────────────────────────
The percentage below is measured against `HARBOR_CONTEXT_CEILING`, and #183
established that the number has no referent: capacity, cost and dilution were
each measured and each came back dead. What the instrument was built for is
REGROWTH, so the primary verdict is now a recorded prior measurement — T1's
mechanism applied to a surface. The deliberate surface (constitution + ambient
skill descriptions + repo-scoped) is the half a baseline can bind; the memory
index changes whenever a memory is written and is memory-store-check.sh's to bound.
The subject is the verdict's KIND, which the tool prints (harbor#585): an instrument change and
regrowth are different findings, and a flip between grew and shrank re-opens an accepted one.
```

## bin/lint-conventions.sh, lines 5653-5657 (before this edit)

```text
THE OLD REMEDY WAS CIRCULAR: it named the tool that had just printed
this line, so the operator ran it and got the same total again. What
is actionable is WHICH surface to trim, and on this box that is the
cwd-keyed memory index — 22,467 B of a 44,311 B total on 2026-08-20,
larger than CLAUDE.md and bounded by nothing until CX1.
```

## bin/lint-conventions.sh, lines 5664-5700 (before this edit)

```text
── X10 · the authored-plugin tier stays retired ────────────────────────────
WHY THIS RULE EXISTS, and it is not a style preference. Harbor authored one
plugin (`atlas`, 2026-09-02) on a premise its own README stated: "a plugin is
loaded when its repo is entered; ~/.claude/skills is loaded always." Measured
2026-09-06, both halves are false. `claude plugin list` reported atlas at
**Scope: user** — active in every session on the machine — and `claude plugin
details atlas` put it at ~398 tokens ALWAYS-ON, in sessions not building an
atlas. Meanwhile a `~/.claude/skills` skill carrying `disable-model-invocation:
true` costs ZERO: verified with three arms and a control, the plugin skill in
the session listing as YES / NO / NO.

The cost premise was backwards, and the governance cost was real: SEVEN of
eight gates greped `plugins/` zero times, so atlas was invisible to
context-budget.sh (which therefore reported a headroom number that could not
see the thing being justified by it), absent from the generated skill-catalog
(0 hits), and its build/check.mjs was registered in no suite while its own
manifest advertised "Ships its own browser acceptance suite" and
contracts/suite-paths.txt recorded "atlas ships no suite and has no prove
target". Two documents, one tree, opposite claims.

AND THE TIER BOUGHT NOTHING. Verified 2026-09-06: a `.claude-plugin/plugin.json`
placed inside `~/.claude/skills/<name>/` loads as a full plugin — `plugin list`
reported `expdir@skills-dir · Status: loaded`, with the same component inventory
(skills, agents, hooks, MCP, LSP) and the same cost accounting. Every plugin
power is reachable from the tier Harbor already governs and already installs
into. The marketplace buys exactly one thing `skills/` cannot: installing on a
box that does not have this repo. Nothing here is doing that.

SO THE RULE IS NARROW, AND SO IS ITS EXIT. This fails on a Harbor-AUTHORED
plugin tier only. The security floor watching the BOX's third-party plugin
surface (library-admission.sh, deploy-harden.sh, admission-integrity.sh, and the
`plugins/marketplaces/...` paths elsewhere in this file) is a defence against
somebody else's plugin and is untouched — weakening it to satisfy this rule
would be the exact move the constitution forbids while degraded.

IF DISTRIBUTION EVER BECOMES REAL, this rule is what you delete, deliberately,
with the reasoning in docs/explanation/no-authored-plugins.md updated to say why.
```

## bin/lint-conventions.sh, lines 5718-5749 (before this edit)

```text
── X6 · a governed repo the fleet scan cannot reach ────────────────────────
THE GAP THIS CLOSES. The layout convention — "this Mac keeps repos flat under
$HOME" — lived in exactly two pieces of prose: a comment inside the GITIGNORED
fleet.yaml, and one line of docs/reports/platform-build-tickets.md. Nothing checked it. So a
governed repo cloned into ~/Documents sat outside the fleet while every command
reported success, because fleet scans `roots:` one level deep
and drops `exclude:` trees — and a project it never enumerates cannot be
reported as missing. Found 2026-07-31 with a workload repo and a since-retired project both under
~/Documents/projects, the fleet reporting 2 projects and nothing reporting a
problem. This is the fleet's blind spot, not its error.

Advisory, for X2/X5's reason: the subject is the operator's home directory, so
a hard failure would depend on the machine the build runs on. With no fleet
file the rule says nothing — correct for a check whose subject is absent, and
the reason it is not in a *-test.sh, where it would make a hermetic suite
depend on $HOME (X5's header makes the same argument at length).

THE REJECTED SHAPE, because it looked obviously right and was wrong. The first
cut keyed on DEPTH alone — the scan walks one level, so treat any `.agents`
deeper than that as unreachable. Measured against this box it reported six
repos, of which ONE was drift: the others were a CI runner's `_work` checkout,
uv's installed package data, a plugin marketplace mirror, and two codex temp
bundles. Five false positives out of six, on a rule whose whole purpose is to
be believed — and per the constitution a guard that fires on ordinary work gets
switched off, after which it protects nothing. Depth cannot tell a project from
a copy of one. The operator's own `exclude:` list can: it is a declaration that
these trees hold no projects, so a governed repo inside one is drift BY THE
OPERATOR'S OWN DEFINITION. That predicate reports exactly the one real hit.

BOUNDED WALK: excluded trees are searched to depth 4 and hidden ancestors are
pruned, so the clean message names the bound rather than claiming the tree is
empty. A silent cap reads as "covered everything" when it did not.
```

## bin/lint-conventions.sh, lines 5752-5767 (before this edit)

```text
ASK THE QUESTION THE FLEET ASKS. The previous predicate built a roots x exclude
CROSS PRODUCT and walked each branch to depth 4, which is not how discovery
works: registry.py's _scan_root lists entries ONE LEVEL under each root and
drops them by directory NAME (fnmatch against exclude:). Nothing walks deeper,
and no path is ever assembled from a root and an exclude entry.

The two disagreed in both directions, and the rule's own remedy line was one of
the broken fixes: adding ~/Documents/projects to roots: makes the fleet reach
that repo — one level down, name not excluded — while the old predicate kept firing,
because ~/Documents is still a root x exclude branch containing a .agents. An
operator following the advice would have fixed the problem and been told they
had not (measured 2026-08-01).

It also never parsed `projects:`, so a repo registered there explicitly — the
supported way to include something outside every root — was reported as
unreachable while the fleet was reading it fine.
```

## bin/lint-conventions.sh, lines 5785-5788 (before this edit)

```text
Reachable iff the fleet's own rule says so: the repo sits exactly one level
under a root and its NAME survives the exclude patterns, or it is listed in
projects:. Exclude entries are fnmatch patterns upstream, so they are matched
with `case`, not string equality.
```

## bin/lint-conventions.sh, lines 5807-5812 (before this edit)

```text
Search every root SUBTREE for governed repos — including the parts discovery
cannot see, which is the whole point: a repo the fleet misses is exactly what
this rule is looking for. Bounded to depth 4 with hidden ancestors pruned, and
the clean message names the bound rather than claiming the tree is empty.
Same reason: a ROOT may contain a space, so this reads line by line and
accumulates rather than word-splitting the list.
```

## bin/lint-conventions.sh, lines 5817-5824 (before this edit)

```text
~/Library IS PRUNED FOR THE SAME REASON AS X5, and it is not covered by the
hidden-ancestor prune above because Library is not hidden. macOS TCC blocks
a process without Full Disk Access inside ~/Library/Group Containers instead
of returning EPERM, so this find hangs there indefinitely when a ROOT is
$HOME. Fixing X5 alone would only have moved the hang one rule down — both
walks were blocked simultaneously on 2026-08-25. No coverage is lost: a
governed repo is a git checkout and never lives under ~/Library.
Every guarded folder, not only ~/Library, since harbor#658: guarded_find.
```

## bin/lint-conventions.sh, lines 5851-5862 (before this edit)

```text
── K1 · the constitution may not cite a path that does not exist ──────────
policy/constitution.md's own opening promise is "every mechanism named below exists in
this repo and is cited by path". That promise is the whole reason the file is
trustworthy: a constitution that references machinery it does not have is a
constitution that LIES, and a reader who catches one dead citation has no way
to tell which other rules are also fiction.

It is also the specific failure the C1 curation existed to avoid — the upstream
source it was curated from named 20+ files, hooks and daemons that do not exist
here, and the upstream MIRROR is readable at ~/.harbor-upstream, so a relative
pointer would not even fail loudly: it would resolve, into the engine the
no-fork decision excluded.
```

## bin/lint-conventions.sh, lines 5867-5934 (before this edit)

```text
Markdown links of the form (./path) or (./path#anchor) — the only citation
form the file uses, deliberately, so this rule can be exhaustive rather than
heuristic.

GREEDY-SED, THE SAME DEFECT T3 CARRIED (2026-08-02). T3 is named "generalises
K1" and the two were born with one extractor; fixing it in T3 and leaving it
here would be the "finding not generalised" failure this repo has already
recorded once. `sed 's/.*](…)/\1/'` anchors on `.*`, which is greedy, so on a
line carrying two links only the LAST was ever checked. policy/constitution.md has
no two-link line today — measured, both extractors return the same 16 paths —
so this changes no verdict now and closes the hole before it opens.

`./` ONLY, deliberately, and NOT widened to `../` the way T3 was: K1 resolves
against $ROOT rather than the citing file's directory, so accepting `../`
here would resolve a path that escapes the repo and report it as fine.

A `for` over a captured list, NOT `… | while read`. A while-read pipeline
runs its body in a SUBSHELL, so `bad` increments a counter that dies with
it: the first cut of this rule printed the violation and still reported
"0 violations" — a rule that reports but cannot fail, which is the exact
class policy/constitution.md §2 forbids and which this repo has now hit three
times in three different shapes.
TWO CITATION FORMS, ONE RULE (2026-08-03). policy/constitution.md is the only repo
document that is also DEPLOYED — it is copied to ~/.claude/CLAUDE.md, where
`./docs/explanation/…` resolves against a directory tree that is not there. Twelve
markdown links were dead on the surface that is actually read, while this
rule stayed green against the checkout: the file's own instruction to report
an unresolvable citation was unfollowable in the place it was being read.

So the file now cites a repo-only document as a BACKTICKED `./path` — plain
text, which cannot dangle anywhere — and keeps markdown links exclusively for
paths that resolve on BOTH sides (the deployed bin/ scripts). Both forms are
extracted here, so the dialect change costs no coverage: the count this rule
checks went 16 → 16.

`./` STAYS MANDATORY IN BOTH FORMS, which is what keeps this exhaustive
rather than heuristic. A bare `docs/explanation/admission-baseline.md` in backticks would be indistinguish-
able from prose, and widening to "any backticked token containing a dot"
would have to decide whether `permissions.deny`, `absent  CLAUDE.md` and
`harbor#44` are paths. They are not, and a rule that guesses is a rule that
gets muted (№2.11).

awk, NOT grep, for the same reason drift-reference-check.sh uses it: `grep` here is
a ugrep wrapper carrying -I --ignore-files, and a citation it silently skips
produces FEWER violations — a false green in the rule that guards the
constitution's own honesty.
THE EXTRACTOR MOVED OUT OF THIS RULE (harbor#462) and that is the whole fix,
not a tidy-up. This rule and drift-reference-check.sh REF-5 ask the same question of
the same document against two different roots, and each carried its own copy
of the parsing. When commit 8b50867 migrated this file's citation dialect to
backticks, the copy HERE was taught the new form and the copy THERE was not —
so REF-5 went from 12 findings to 0 and read like a repair, while ten dead
pointers sat on the surface that every session actually loads, undetected
until 2026-09-06. Two copies of a parser is what made a dialect change able to
blind one reader and not the other, so now there is one: bin/doc-cited-paths.awk.

THE ROOTS STAY DIFFERENT ON PURPOSE, and that is not the duplication being
reintroduced. K1 asks "does this resolve IN THE REPO" and must resolve against
$ROOT — the rule's original comment argues this, and it is why `../` is
refused here: a path that escapes the checkout would be reported as fine.
REF-5 asks "does this resolve WHERE IT IS READ" and honours the document's
declared `**Path root:**`. Same citations, two questions, two answers, one
parser. In CI the checkout is not at ~/port/harbor, which is the second reason this
rule must not follow the declaration.

A MISSING EXTRACTOR IS NOT A CLEAN SWEEP. Without this guard the awk below
emits nothing, the `for` body never runs, and the rule guarding the
constitution's honesty reports zero violations because it could not read.
```

## bin/lint-conventions.sh, lines 5936-5942 (before this edit)

```text
FROM THE LINTER'S OWN DIRECTORY, NOT $ROOT. The extractor is part of this
tool, not of the tree under inspection, and $ROOT is overridable with
HARBOR_SCOPE_ROOT — lint-test.sh points it at a fixture that has no bin/ until 50
lines after the K1 cases run, so resolving there made the rule report "the
extractor is missing" instead of checking citations. It is also the same
trust rule drift-reference-check.sh and audit-triage.sh both carry: a tool taken
from the inspected tree lets that tree choose what the checker can see.
```

## bin/lint-conventions.sh, lines 5949-5952 (before this edit)

```text
./ ONLY, and the prefix stripped for resolution against $ROOT. The shared
extractor emits markdown targets verbatim (URLs and anchors included) and
backticked paths only when ./-prefixed; this filter is what makes the set
K1's, and it lives at the caller so the extractor holds no policy.
```

## bin/lint-conventions.sh, lines 5963-5982 (before this edit)

```text
── MAG1 · a magnitude in the constitution carries the command that derives it ─
policy/constitution.md says it itself — "a magnitude that decides something carries the
command that derives it" — and was caught breaking it three times (harbor#583):
"two thirds" (really 39 of 50), "52 files / NOT ONE earns a split" (one did, two
weeks later), "10 of 10 repos blind" (fixed the day it was measured, still read
live). K1 checks that a cited PATH exists; nothing checked that a cited NUMBER
could be re-derived, which is the half No.2.5 calls insufficient, inverted.

SCOPE, AND WHAT IT CANNOT SEE. A magnitude here is a DIGIT token in prose. Dates,
`#N` refs, №N, No.x.y, "Rule N", list markers, "(1)" enumerators, `2×2` and
anything in backticks or a code fence are not magnitudes (an incident's date is a
record, not a claim about now). Spelled-out numbers ("ten of them") are NOT
examined: a rule that guessed which words are quantities would fire on "one
adapter" and get muted (No.2.11). A fence next to the number is taken as the
derive command — this rule proves one is DECLARED, not that it is correct.

PASS = the paragraph holding the number, or the next one, contains a fenced block.
A list item and a blockquote line each start their own paragraph, so a number in
one bullet cannot borrow the fence under another. The denominator is printed:
"0 violations" over 0 examined would read as clean and mean nothing.
```

## bin/lint-conventions.sh, lines 6014-6020 (before this edit)

```text
── X1 · the dev sandbox must not drift from the repo ──────────────────────
QA-PLAN R8: the sandbox was built once and never rebuilt, so "try it in the
sandbox" validated a nine-passes-old floor — it was missing admission-normalize.awk
entirely, which means the whole quoting model was absent from the thing being
tested. Staleness has to be a VIOLATION, not a surprise.
Skipped entirely when no sandbox exists (CI, a fresh clone) — this checks a
local artefact, and its absence is not a defect.
```

## bin/lint-conventions.sh, lines 6023-6045 (before this edit)

```text
TWO DEFECTS, BOTH FOUND BY C9 LISTING THIS RULE AS NEVER WATCHED FAIL (harbor#517).

ONE · IT VERIFIED NOTHING, SILENTLY. The whole rule used to be one `if [ -d
"$SBX/bin" ] && ls ...` with NO else branch, so on a box with no dev sandbox it
examined zero items and reported green without saying so. Measured 2026-09-16:
there is no sandbox on this box, so that is exactly what it had been doing. The
advisory below is F12's idiom, and docs/reference/checks.md already states the principle about a
sibling repo's seam — "it also fails when it examines ZERO files, because a seam
whose glob stopped matching must not report green". It is ADVISORY and not `bad`
because a box without a sandbox is a legitimate state, and failing on it would be
the false positive §2.11 forbids.

TWO · THE PRESENCE LIST WAS A HAND-KEPT COPY, and the comment above it claimed
"every guard the repo ships" while naming FOUR of the NINE in bin/ — so
guard-cloud, guard-deliverables, guard-destroy, guard-integrity and guard-stop
could all be absent from the sandbox and X1 would pass. A comment that is false
about the code under it is the same defect this sweep keeps finding, and it is now
true instead: the list is derived from bin/ and both loops read it.

REQUIRING ALL THIRTEEN IS ZERO-FALSE-POSITIVE, MEASURED, NOT ASSUMED. The rebuild
this rule names does `cp -R "$LIVE/bin"` — the whole directory — and on
2026-09-16 the live config dir carried all 9 guards and all 4 non-guard floor
files. So a correctly built sandbox cannot fail the wider check (§2.11).
```

## bin/lint-conventions.sh, lines 6054-6061 (before this edit)

```text
KEYED ON THE DIRECTORY ALONE, NOT ON "does it contain any guard". The first cut
of this fix wrote `[ -d "$SBX/bin" ] && ls "$SBX"/bin/<the guards>`, which conflates
two different states: a box with NO sandbox (legitimate) and a sandbox that exists
but carries NO guards (broken — it tests no floor at all, which is R8's failure
exactly). Under that condition the second state printed "no dev sandbox at <path>"
about a path that existed, and printed it as an ADVISORY. Caught by probing the
edge case rather than by review. Now: absent is advisory, present-but-empty walks
the list below and reports every missing file as the violation it is.
```

## bin/lint-conventions.sh, lines 6090-6107 (before this edit)

```text
── IJ1 · every rule pack is well-formed ───────────────────────────────────
THE FAILURE THIS CATCHES IS SILENT BY CONSTRUCTION. hooks/injection-rule/injection-rule.sh refuses
to fire a pack it cannot parse — an unknown predicate never matches, a pack with
no `when:` never fires — and both refusals are correct: the most likely typo
must not produce the loudest possible rule. But the consequence is that a
broken pack and a pack that decided not to fire are indistinguishable from
outside, which is the quietest possible way for governance to stop existing.
The engine's job is to fail safe; this rule's job is to say so.

TRACKED PACKS ONLY. The installed copies under the config dir are checked by
their own drift rules; what belongs here is the source, at commit time.

AND THE PRIVATE LAYER'S (harbor#1149). The packs that name a repo or a client, and the project
registry, live in <private>/context-rules (or the old <private>/inject.d, harbor#1010), in the shape of this tree's. They are not tracked
here, but they are installed and seeded from there, so a malformed one is the same silent
never-fired defect and IJ1..IJ5 read that tree too. `_inj_load` asks the one resolver beside this
script (a HARBOR_SCOPE_ROOT fixture holds no scope-roots.sh): _INJ_DIR is the private rules root, empty when
there is none, _INJ_BOX its box tier (user/), and _INJ_REG the registry inside it, empty when there is none.
```

## bin/lint-conventions.sh, lines 6144-6153 (before this edit)

```text
A PACK ON AN EVENT THAT CANNOT REACH THE MODEL IS A RULE THAT NEVER RAN.
`hookSpecificOutput.additionalContext` is accepted on some events and rejected
on others, and rejection discards the whole object — so the pack emits, the
engine exits 0, and the only trace is a validation error in the operator's
terminal. `20-precompact-carry.md` shipped this way and every compaction on
this box threw its note away. A rule whose audience is the operator says so
with `mode: notify`; anything else on such an event is a defect.
These events are RECOGNISED above rather than rejected, because the engine
really does serve them — it drops to a `systemMessage` the operator reads.
What it cannot do is reach the model, so the audience must be declared.
```

## bin/lint-conventions.sh, lines 6197-6203 (before this edit)

```text
`scope:` IS A FROZEN ENUM, AND `box` ONLY MEANS SOMETHING ON A TOOL CALL
(harbor#599). The engine reaches a tree because a tool call touched it; an
event with no tool call touches nothing, so a `scope: box` pack there is a
consent that can never be acted on — the same silent never-ran defect as a
context-less event above. And a near-miss value (`Box`, `global`, `ambient`)
reads as consent to a human while the engine, comparing exactly, keeps the
pack home: caught here, not discovered by the session it failed to reach.
```

## bin/lint-conventions.sh, lines 6215-6225 (before this edit)

```text
A PACK OUTSIDE THE DECLARED LOCATION IS A PACK NOTHING READS (harbor#588).
The glob above is `context-rules/*/*.md` (harbor#1010; it was `inject.d/*/*.md` and `.claude/inject.d/*.md`), which is
exactly where contracts/injection-rule.md says packs live — and so a pack one level
off, at `inject.d/x.md` or `inject.d/box/sub/x.md`, was not validated and not
reported either. The installer copies `inject.d/<name>/` and the engine reads
one directory deep, so such a pack is committed, reviewed and never fires.
The set is every `.md` under both trees, derived with find; the contract's two
shapes are the only accepted depths. A README is documentation, not a pack.
READ LINE BY LINE, NEVER WORD-SPLIT (Codex on #693): `for f in $(find …)`
broke `inject.d/demo/a rule.md` into two paths and flagged the fragment. The
list goes through a file so `bad` still counts in this shell, not a pipe's.
```

## bin/lint-conventions.sh, lines 6250-6256 (before this edit)

```text
── IJ2 · the project registry and the pack directories agree ──────────────
BOTH DIRECTIONS, or the registry rots the way every second copy of a list does.
A pack directory with no registry row is never seeded by `harbor inject
--projects` and never reaches the repo it was written for. A registry row with
no directory is a project the pointer advertises to every session on the box —
which is the more expensive half, because it is paid in every session and the
thing it points at may not be there.
```

## bin/lint-conventions.sh, lines 6275-6297 (before this edit)

```text
THE SECOND DIRECTION, DERIVED RATHER THAN DECLARED (harbor#177). A naive
`[ -d inject.d/$_n ]` was tried and reverted because it flags a CORRECT row:
`harbor` is the repo rather than a project seeded into, so its packs live in
this tree's own `.claude/inject.d/` and there is no `inject.d/harbor/` for
there to be. §2.11 makes that false positive a defect, not safety.

The filed remedy was a format change — a fourth column, a sentinel path, a
self-row convention — on a tracked contract that three things read. It is not
needed: docs/explanation/doc-truth.md's rule is to DERIVE a fact rather than write a
copy of it, and "does anything govern this project" is derivable from the two
places a pack can live. A declared column would be a third copy that drifts
while reading perfectly, and it would make every existing row wrong until
edited.

So a row is covered when EITHER home holds packs for it, and the finding is
the case where neither does: the pointer advertises the project in every
session on the box and no rule of its own can ever fire.

A REPO THAT IS NOT ON THIS BOX IS UNDECIDABLE, NEVER GREEN. The registry is
tracked and the linter runs on hosts that carry some of these repos and not
others, so an absent path proves nothing either way. CM3 already answers this
shape — "EQUAL mtimes say UNDECIDABLE, never a guess" — and saying so out
loud is what keeps the silence from reading as a pass.
```

## bin/lint-conventions.sh, lines 6316-6327 (before this edit)

```text
── T1c · the plan's completion state is generated, not stated ─────────────
T1 does this for counts and T1b for the architecture page. The gap it leaves
was measured on 2026-08-21: asked which plan tickets were built, parsing the
prose for "DONE" said B1-B6, L3, M5, M8 and M9 were open, and probing for the
artifacts said every one of them exists. Three methods, three answers, and the
prose lost — harbor#117's "stale checkboxes", on the one document that says
what Harbor still owes.

docs/generated/plan.md is derived from each ticket's own `- Evidence:` line and this rule
fails when it is stale, exactly as T1 does for docs/generated/status.md. The advisory beside
it counts UNDECLARED tickets — the ones naming no falsifier at all — because
that number, not the open count, is how much of the plan is still prose.
```

## bin/lint-conventions.sh, lines 6344-6365 (before this edit)

```text
── IJ3 · the registry against the ESTATE, not against itself ──────────────
IJ2 checks the registry against the pack directories — two lists that live in
this repo. Neither is the box. So a governed repository that nobody registered
is invisible to both, and `project-pointer.sh` announces a count of the REGISTRY
in every session while presenting it as a count of the estate.

Measured 2026-08-21: ELEVEN governed repositories on the box, FOUR registered.
Six of the seven missing ones carry `.claude/skills` — capability a session
outside the tree cannot see and, being unregistered, is never even named. That
is the exact failure the pointer exists to prevent, produced by the pointer.

ADVISORY, AND THE WORDING ASSERTS NO REPAIR. Whether a workload repo or `zarija`
should be governed at the repo tier changes what every session on this box is
told, so it is the operator's call and not a lint rule's. This says what is
there and what is named; it does not say one should follow the other. §2.11:
an advisory that demands an edit nobody wants is one the reader learns to skip.

GOVERNED MEANS A GIT REPO CARRYING `.agents/` OR `.claude/` — the same two
markers X5 and X6 already treat as the signal, rather than a third definition
that would drift against them. Depth 1 under PORT_ROOT, the workspace root
(scope-roots.sh --port-root): the repos left $HOME for it, and a $HOME default
read "all 0 governed" over an empty walk (harbor#1278).
```

## bin/lint-conventions.sh, lines 6395-6410 (before this edit)

```text
── IJ4 · a tracked project pack must actually be seeded to its project ────
IJ2 asserts inject.d/<project>/ and projects.tsv agree; IJ3 asserts every
governed repo has a row. NEITHER asks the question that decides whether a rule
is delivered: is the pack in the project's own tree, where the engine reads it?

THE INCIDENT, 2026-08-29. inject.d/<repo>/ was committed 2026-08-25. Seeding
is opt-in (`context-injection-install.sh --projects`) and the last seeding run was
2026-08-23, so ~/<repo>/.claude/inject.d never existed and the note warning
that `<tool> --full-refresh` destroys 2.5 years of history had never been
delivered once. context-injection-install.sh's own status line said `absent or drifted`
the whole time — the detector was right and nothing consulted it. That is the
gap this rule closes: not a missing check, a check nobody ran.

ADVISORY, for IJ3's reason. It reads $HOME for sibling repos, and a CI runner
has none — a hard rule would fail every build on a machine that is behaving
correctly, which is CONSTITUTION §2.11's false positive exactly.
```

## bin/lint-conventions.sh, lines 6441-6450 (before this edit)

```text
THE BOX TIER IS THE SAME QUESTION ONE LEVEL UP, and leaving it out would make
this half a rule — box packs load in EVERY session on the machine, where a
project pack loads in one repo. It was in sync when this landed (2026-08-29),
which is exactly why it needs a check: a latent gap with nothing watching it
is how the workload pack sat undelivered for four days.

THE TIER IS CORE'S context-rules/user PLUS THE PRIVATE LAYER'S box files (harbor#1149, #1010): the
installer puts both in one directory, so the comparison is against both, and a private pack
that was never installed is a gap in this tier like any other. Only what the installer takes
crosses — a .md pack and projects.tsv — so a stray file in the private box dir is not drift.
```

## bin/lint-conventions.sh, lines 6478-6512 (before this edit)

```text
── CM1 · a slash command's script must resolve from the session's cwd ─────
X7's principle on a fifth surface, and X7 cannot see it. X7 says: "Not deployed
is a choice — until an installed script INVOKES the thing, at which point
absence is not a choice, it is a call into nothing." A slash command IS an
installed artefact that invokes; the only difference is that it is markdown, so
X7's scan for `$DIR/x.sh` inside installed SCRIPTS never looks at it.

ALL THREE OF harbor's COMMANDS WERE BROKEN, measured 2026-08-13. Every one
invoked `sh bin/<script>.sh` — a repo-relative path — while `skill-install.sh`
installs them to `$CFG/commands/`, where they are GLOBAL and run in whatever cwd
the session has. There is no in-repo `.claude/commands/`, so global is the only
── IJ5 · the registry against the DISK, in the direction nothing else walks ─
IJ2 compares two lists that both live in this repo. IJ3 walks the box for a
governed repo with no row. IJ4 asks whether a pack reached the tree. All three
travel REPO -> ROW. None of them asks the reverse, and that is the direction the
defect actually took.

Measured 2026-09-15. ~/oldname was renamed ~/<newname>. The registry row kept the old
path, and project-pointer.sh drops a row whose directory is gone --
`[ -d "$path" ] || continue` -- so nothing broke and nothing said anything. Every
session outside the repo was told "4 REGISTERED project(s)" while the measurement repo, the
tree most of this estate's work happens in, went unmentioned. A silent drop is
worse than a broken row: a broken row gets fixed the first time someone reads it.

THE DISCRIMINATOR IS "DOES ANY ROW RESOLVE", and it is the whole rule. A bare CI
checkout has no sibling repos, so EVERY row is missing there and a rule that
reported them all would fire hardest on the machine behaving most correctly --
CONSTITUTION No.2.11, and the reason IJ3 and IJ4 are advisory too. So this stays
silent unless the box is one where the registry is demonstrably live: at least
one row resolves. On such a box a row that does not resolve is not an absent
checkout, it is a stale registry.

ADVISORY, for IJ3's reason: whether a path should be repaired or the row retired
is the operator's call, and this rule states what it found rather than demanding
an edit nobody wants.
```

## bin/lint-conventions.sh, lines 6545-6588 (before this edit)

```text
tier they have. Reproduced from the operator's usual cwd:

  $ cd ~ && sh bin/context-budget.sh
  sh: bin/context-budget.sh: No such file or directory

and none of the four scripts they call is in an installer payload either, so
there was no cwd on the box from which `/harbor-context` worked except the repo
root itself.

WHY THIS RULE DOES NOT SCAN context-rules/, which has the same shape and is CORRECT.
`context-rules/platform/merge-note.sh` runs `exec sh "bin/govern-hook.sh" --note`,
also relative — and it works, because hooks/injection-rule/injection-rule.sh wraps every `run:`
call in `(cd "$REPO" 2>/dev/null && sh "$_dir/$_run")`. CITED BY SHAPE, NOT BY
LINE: this comment said `:587` until 2026-09-16, by which time the wrapper had
moved to 623 and the number pointed at unrelated code — a line number in prose
is a copy of a fact that lives in the file, and copies drift while reading
perfectly. Verified both ways from $HOME: rc=0 through the wrapper,
rc=127 without it. Nothing cds for a slash command, which is the whole
difference. A rule that flagged context-rules would be a false positive on working
behaviour, and §2.11 makes that a defect rather than safety.
── IJ6 · a governed repo whose sessions load NO memory (advisory) ──────────
The auto-memory store is keyed by the session's working directory, so a repo
whose key has no store behind it starts every session with none of the notes.
Measured 2026-09-16, before bin/memory-route.sh existed: 10 of 10 governed
repos were in that state, including the measurement repo, where most of this estate's
client work happens. The notes most worth having in a repo are the ones
written while working in it, and every one of them was filed from a $HOME
session and was therefore invisible exactly where it applied.

THIS IS THE C8 CALLER, deliberately and not incidentally. memory-route.sh
asserts something real and nothing else runs it; a tool in that state is
harbor#466's defect, and declaring it idle would hide a check whose whole
value is catching the NEXT repo somebody registers. Lint runs on every commit
and push, which is when a new row in projects.tsv first appears.

SILENT UNLESS THE BOX IS DEMONSTRABLY LIVE, for IJ5's reason: a bare CI
checkout has no config dir and no sibling repos, so an unconditional rule
would fire hardest on the machine behaving most correctly. Exit 3 from the
tool (D-29 unchecked) means it STOOD DOWN — no registry, no store, nothing
parsed — and that is treated here as "not a live box", never as a finding.
Exit 2 meant the same before D-49 and is read the same for the window.

ADVISORY, for IJ3's reason: the remedy writes symlinks into the operator's
config dir, which is theirs to run, not lint's to demand.
```

## bin/lint-conventions.sh, lines 6613-6625 (before this edit)

```text
SHAPE ONLY — NEVER EXISTENCE ON THE AMBIENT FILESYSTEM. The first cut resolved
`~/` against $HOME and then ran `[ -f ]`, which made this rule answer about a
tree it was not pointed at. Three consequences, all reproduced 2026-08-14 with
$ROOT held constant and only $HOME changed:
  · GREEN on this box, RED on a github-hosted runner — and governance.yml:170
    makes that a one-word flip, so the conventions job passes today by accident.
  · a linted tree containing nothing but commands/ passed, because the check
    stat'ed the OPERATOR's ~/harbor instead. A PR that renames a script is then
    graded against a working copy that is not the PR.
  · not testable: no HARBOR_SCOPE_ROOT fixture can control the answer.
A path's shape is decidable from the text; its existence on someone else's
machine is not this linter's business. Existence is still checked when the path
lands inside $ROOT, because there the tree under test IS the subject.
```

## bin/lint-conventions.sh, lines 6637-6640 (before this edit)

```text
A LEADING QUOTE IS NOT PART OF THE PATH. `sh "$HOME/x.sh"` and
`sh '~/harbor/bin/x.sh'` both arrived with the quote attached, missed every
arm below, and were reported as repo-relative — a violation whose text was
factually false about a line that runs fine from `/`.
```

## bin/lint-conventions.sh, lines 6649-6653 (before this edit)

```text
A `cd` EARLIER IN THE SAME COMMAND MAKES A RELATIVE PATH CORRECT, and
this rule's own header blesses exactly that construct for context-rules
(`(cd "$REPO" && sh bin/x.sh)`, verified rc=0 from $HOME). Flagging it
inside commands/ while exempting it next door is the rule contradicting
its own reasoning.
```

## bin/lint-conventions.sh, lines 6671-6695 (before this edit)

```text
── CM2 · a command's allowed-tools must PERMIT the command it runs ─────────
THE FIRST VERSION'S PREMISE WAS WRONG, and it is worth writing down because the
wrong premise produced a rule that fired on correct work. It tested
`case "$allowed_tools" in *"sh $path"*)` — a literal substring — and reported
"every use prompts" whenever the declared grant was not that exact string. But
`allowed-tools` matches by PREFIX, with `:*` as an argument wildcard, so a grant
STRICTLY WIDER than the invocation permits it and can never prompt. Measured on
this box rather than assumed: the operator's own settings distinguish
`Bash(cu note:*)` from `Bash(cu notes)`, which is meaningless unless `:*` is an
argument wildcard, and harbor's own commands depend on it —
commands/gate-merge.md declares `Bash(gh pr view:*)` and runs `gh pr view $1`,
commands/context-budget.md declares `Bash(wc:*)` and `Bash(ls:*)`. Under the old
predicate all three of those were violations.

So the question is not "does the frontmatter contain this string" but "does any
grant PERMIT this invocation". A bare `Bash` permits everything and is silent
here, which is correct: it is over-broad, not broken, and over-broad grants are a
different rule's subject if they are anyone's.

AND THE WHOLE FRONTMATTER BLOCK IS READ, not one physical line. The first cut was
`sed -n 's/^allowed-tools:...//p' | head -1`, which saw only the first line: a
wrapped scalar was a false positive, and a YAML block sequence (`allowed-tools:`
followed by `  - Bash(...)`) made the value empty, which the next line turned
into `continue` — silently disabling the rule for that whole file. Every
`Bash(...)` in the frontmatter is collected instead, whatever the spelling.
```

## bin/lint-conventions.sh, lines 6731-6749 (before this edit)

```text
── CM3 · the installed slash commands must not drift from the repo ────────
THE SAME BLIND SPOT, A THIRD TIME. X2 covers $CFG/bin, X8 covers installed
skills (authored, and vendored since harbor#214) — and `commands/` was in
neither, on a box where `skill-install.sh` installs it as a third payload kind
and already computes `current`/`DRIFTED`/`absent` in its dry run. The capability
existed; nothing in the lint sweep asked for it, so the answer only appeared if
somebody happened to run that command. X2's own scope note describes exactly
this shape: "the tools an operator types most often had no drift check at all."

The cost of this class is measured, not hypothetical: de-persona was recorded
"closed the same day" on 2026-07-26 while the installed copies carried
{{PRINCIPAL_NAME}} for seventeen more days, because the only rule that could
have seen it did not walk that directory (harbor#214).

ADVISORY, in the X2/X4/X5/X8 family, and for their reason: the repair is a
judgement about direction, and a re-install changes what every future session
loads. Direction by mtime, and UNDECIDABLE said out loud rather than guessed —
on 2026-08-06 a reinstall was one keystroke from destroying 38 lines that
existed only on the box.
```

## bin/lint-conventions.sh, lines 6763-6769 (before this edit)

```text
_x8_repo_time / _x8_mtime, not a third copy: they already encode the BSD/GNU
`stat -f` trap (lint-conventions.sh:1409) and return digits or nothing.

THE SAME WORKTREE INVERSION, and CM3 prints the same destructive remedy — so
the repo side is dated from git here too. See _x8_repo_time's header for the
measurement; this rule had it for exactly the same reason and would have been
the second place to say "reinstall" over newer live work.
```

## bin/lint-conventions.sh, lines 6786-6797 (before this edit)

```text
THE PATTERN IS NOT DEFINED HERE. It is read out of hooks/commit-msg, which is
the one place it exists, because the two checks are the same rule at two
moments and a second grep for the same shape is a copy that drifts silently
while reading correctly. The hook is the owner rather than this file for a
reason: the hook is the only one that can PREVENT the trailer, and C2 can only
count it afterwards — on `main` not even that, since the repair there is a
force-push and the rule downgrades itself to an advisory.

The hook missing is itself the violation. A repo that dropped the mechanism
and kept the linter has a rule again instead of a gate, and that must be
loud rather than quietly falling back to an inline literal that then becomes
the copy this comment exists to prevent.
```

## bin/lint-conventions.sh, lines 6806-6837 (before this edit)

```text
── THREE REASONS THIS RULE INSPECTED NOTHING (harbor#307) ───────────────────

CONSTITUTION says "No AI-attribution trailers in commits or PRs. Enforced by
lint rule C2." Measured 2026-08-25, C2 enforced it almost nowhere:

 1. `[ -d "$ROOT/.git" ]` — IN A WORKTREE .git IS A FILE, not a directory, so
    the entire block below was skipped. Harbor standardised on session
    worktrees (CI-4, bin/worktree.sh, and `git worktree list` shows nineteen),
    so the rule was disabled in exactly the mode the repo works in. Verified on
    this checkout: `[ -d <worktree>/.git ]` is false, `[ -d ~/harbor/.git ]` is
    true. `rev-parse --git-dir` asks git instead of guessing at a layout.

 2. `main..HEAD` IS EMPTY WHEN HEAD IS MAIN, so on main the blocking arm read
    zero commits — not "too late", nothing at all. The range is now anchored on
    the PUSHED tip, preferring the remote-tracking ref: on a feature branch it
    is the branch's own commits, and on main it is whatever is not yet pushed,
    which is precisely the set still rewritable without a force-push. That is
    the "point the blocking arm at the pushed range" the ticket asks for.
    `origin/main` is also the ref that exists in CI, where actions/checkout
    creates remote-tracking refs and no local `main`.

 3. THE ADVISORY'S `-40` WINDOW HID EVERY REAL HIT. Measured on this history:
    8 of 337 commits on main carry a trailer under C2's own pattern, and the
    last 40 carry NONE — so the advisory printed nothing while the condition it
    reports was true eight times. Reading the full history costs one git log.

THE TICKET'S COUNT IS CORRECTED HERE TOO. It reports "26 of 308", from an
UNANCHORED grep for the trailer text. C2's pattern is anchored at line start,
and the difference is not pedantry: this repo writes ABOUT the trailer
constantly, so an unanchored count scores every prose mention as a violation.
The real number is 8. A rule that over-counts its own subject teaches the
reader to discount it, which is the same failure as under-counting.
```

## bin/lint-conventions.sh, lines 6856-6872 (before this edit)

```text
── THE COUNTER IS NOT THE MECHANISM ────────────────────────────────────────
C2 can only count a trailer after it exists; hooks/commit-msg is the only
thing that can PREVENT one, so whether it is installed is read below on
every run, never stated here (harbor#490). When this block was written,
core.hooksPath was unset and commit-msg was inert while the hook itself
discriminated correctly; "a rule with no mechanism is a wish" was the
constitution's own example. A comment that says what the box holds today
is the copy that drifted: hooksPath has since been set, as `hooks` or its
absolute path, which is what the case below accepts (harbor#490).

ADVISORY, AND INSTALLING IT IS NOT THIS LINTER'S ACT. Encoding a fix is
human-gated; a linter that configured the repo it is judging would be the
self-approval loop. So it names the state and the one command. Suppressed
under GITHUB_ACTIONS: a disposable CI checkout never has local hooks and
never should, so printing it there would be noise on every run.
HARBOR_LINT_DISPOSABLE is set by lint-findings-run.sh for its own throwaway clone, which has hooksPath=/dev/null on
purpose; reading that as "the operator's hooks are missing" filed harbor#879 on every reconcile.
```

## bin/lint-conventions.sh, lines 6875-6881 (before this edit)

```text
RESOLVED AGAINST $ROOT, because --git-common-dir ANSWERS RELATIVE. Asked
from a repo root it returns the bare `.git`, so joining a path onto it
resolved against the CALLER's cwd — and this rule is reached with
HARBOR_SCOPE_ROOT pointing somewhere else all through lint-test. MEASURED on a
fixture with commit-msg symlinked in: silent from $ROOT, and
"NOT installed" from /tmp. An advisory that misreports is the defect
harbor#307 is about, one rule over.
```

## bin/lint-conventions.sh, lines 6894-6908 (before this edit)

```text
here was "commit-msg and pre-push are both inert" (the comment above),
and then the check looked at ONE of them, so a box with commit-msg
symlinked by hand and the other two missing stayed silent. That gap
became load-bearing on 2026-09-05, when the conventions linter moved
out of pre-commit and into pre-push: pre-push is the ONLY local run of
its leak rules, so an uninstalled pre-push means none runs before a
push, silently. Derived from hooks/ by listing it, so a fourth hook is
covered by existing rather than by someone remembering this line.

THE PROSE NAMES NO HOOK, deliberately. It read "commit-msg is what
prevents one, and pre-push is the only local run of this linter"
until its own suite caught that: an arm asserting the advisory
NAMES an uninstalled pre-push was satisfied by that sentence, so it
passed whatever the list contained. Every hook name in this message
now comes from the filesystem, which is what makes it assertable.
```

## bin/lint-conventions.sh, lines 6926-6952 (before this edit)

```text
WHY THIS EXISTS. harbor#602: one operator's home was compiled into the floor
and its own tests, so Harbor could not be installed elsewhere unedited. A test
that names its author's home does not fail on a second machine — it passes
vacuously, or errors in a way that reads as environmental. Measured 2026-09-22
on the guard corpus: eight config-dir rows blocked ONLY when the path was the
runner's own home, and on a synthetic second home floor-equiv's coverage fell
from 62 to 61 of 75 — bash:redirect-into-cfg exercised by nothing, silently.

THE PATTERN IS DERIVED FROM $HOME, NEVER WRITTEN HERE. The ticket asked for
"no literal /Users/", and that was measured first: it flags every deliberate
test home in the floor's red-team cases (`/Users/probe/.aws/credentials`,
`/Users/me/proj`), whose verdicts do not depend on whose machine runs them.
Refusing those is a false positive on the floor's own corpus (§2.11). Re-derive:
  git grep -n -E '/Users/[A-Za-z0-9_]' -- bin fixtures
The defect is an author's OWN home leaking in, and the one place that string
is known is the author's $HOME when they lint before pushing. Write `$HOME` or
`~`; in a corpus fixture write `@HOME@`, which bin/admission-equivalence.sh renders.

EXCLUDED, EACH FOR A STATED REASON:
  evals/                 captured run data: it records what actually happened,
  skills/*/EVALS/RUN-*/  and a rewritten path would record a run nobody ran.
  docs/explanation/admission-baseline.md               measured bypass payloads: the guard's verdict depends
                         on the literal spelling, so a rewrite would record a
                         payload nobody measured.
launchd/ WAS EXCLUDED UNTIL harbor#630: launchd does not expand $HOME, so a plist
had to spell it. The plists are templates now (@HOME@, rendered at install by
bin/deploy-launchd-render.sh from contracts/roots.tsv), so they are scanned like any file.
```

## bin/lint-conventions.sh, lines 6958-6961 (before this edit)

```text
To a file, not a pipe: `bad` inside `| while` runs in a subshell, and
its FAIL increment would vanish with it.
And git grep's exit is read, not swallowed: 1 is "no match", but 128 (a
malformed pathspec) inspected nothing and must not read as clean.
```

## bin/lint-conventions.sh, lines 6982-6995 (before this edit)

```text
WHY THIS EXISTS. Measured 2026-09-23: 91 non-comment, non-markdown lines here
name a governed repo and 13 go through an override variable. Those 13 were
written one at a time and had already diverged — PROJECT_INIT_SRC and
HARBOR_SCOPE_SCAFFOLDER are two names for one repo with one default, and nothing
compared them, so both read correctly at every site.

THE TABLE IS NOT THE RULE. A table with no check is one more copy, and a copy
is what this removes. bin/scope-roots.sh --check is the check; this rule is how it
runs on every commit. Its own suite (tests/scope/roots/roots.test.sh) holds four negative
cases, because a --check that cannot go red would make this rule decorative.

NOT A SECOND IMPLEMENTATION. The comparison lives in scope-roots.sh alone; this
calls it and reports. A lint rule that re-derived the answer would be the
third spelling of a rule that exists to stop there being two.
```

## bin/lint-conventions.sh, lines 7014-7030 (before this edit)

```text
ADVISORY, and that is the honest level. Nineteen symlinks in ~/.local/bin point
into this repo and NOTHING created them — the set on any box is whatever its
operator typed, so a fresh clone legitimately has none of them and a hard
failure would be red on every machine that has not opted in. A rule that is red
everywhere protects nothing (CONSTITUTION No.2.11).

IT IS STILL WORTH RUNNING, for the reason IJ6 runs memory-route.sh: the value
is catching the NEXT one — a shim added to the table and never installed, or,
after harbor#619, nineteen shims pointing at a directory that no longer exists.
`gcx`, `gcloud`, `secret`, `memory`, `harbor` and `wait-for` are in that set,
so the failure mode is every credentialed command on the box saying "not found"
at once.

A COUNT, NOT A LIST. Printing nineteen advisory lines on a fresh clone trains
the reader to skip the block, which is how the one real row gets missed.
The install standard (harbor#765): shim-install needs a target, and its dry run of the live dir
reads, never writes. A shim to link or repoint is a note there, a collision a FAIL.
```

## bin/lint-conventions.sh, lines 7054-7058 (before this edit)

```text
The library itself, and this linter: its VIOLATION lines and summary are parsed by the lint suites
and guard-stop, a protocol like the test harness's summary rather than a run log. library-fs.sh prints a
value and logs nothing: a library, like log-lib. So do library-hub.sh and library-board.sh (harbor#1278).
library-alert.sh is a library too: its one stderr line IS the notification, said when no desktop channel takes it.
library-clipboard.sh prints only the clipboard it is asked for, and logs nothing: a library, like library-fs.sh (harbor#1597).
```

## bin/lint-conventions.sh, lines 7262-7268 (before this edit)

```text
── FL1 · a finding's lane is declared by a person, in one table, and joins (harbor#590) ──
contracts/finding.md § Lanes holds the ONLY lane declaration. A lane is a property of the key,
written by a person: the system never infers one at run time, because a model deciding at run
time that a finding is safe to auto-fix is the promotion CONSTITUTION forbids. So this rule checks
the table and nothing else can add a lane: one block, a known lane, a well-formed key that joins
to where its rule is registered (never restated), and a HEAL row whose repair names a script that
exists. Adding a HEAL row is the human-gated act; this rule is what makes it the only one.
```

## bin/lint-conventions.sh, lines 7322-7325 (before this edit)

```text
── FL2 · every ADVISORY line carries its finding subject (harbor#590) ────────
A line printed without `_adv` is a finding the ledger never sees: it prints in the census and the
report says nothing about it, which is the unread block #514 measured, one layer down. Same line,
same ID, so a reader can check the pairing without running anything.
```

## bin/lint-conventions.sh, lines 7411-7415 (before this edit)

```text
── skill.agent-architecture · a skill that spawns agents names a written architecture (harbor#1278) ─
contracts/agent-architectures.tsv is the second table of the role register (contracts/agents.tsv): per case, which roles, how many,
at which tier, who verifies whom. A skill whose body spawns agents says `architecture: <id>...` in its front matter (`all` for the
routing skill, which serves every row). Red: no name, an unknown name, a register row that is malformed, uses a role agents.tsv
does not hold, lets an agent verify its own claims, or names a method skill that does not name it back.
```

## bin/lint-conventions.sh, lines 7614-7617 (before this edit)

```text
── lint.name-ratchet · the naming findings only shrink (harbor#967) ─
bin/lint-name-ratchet.sh runs bin/lint-name.sh and compares its findings to contracts/lint-name-baseline.txt: a finding
the baseline lacks is red, and so is a baselined one that no longer occurs (delete its line). standard.names-conform
above still prints every finding as advisory; this rule is what makes a NEW bad name block.
```

## bin/lint-conventions.sh, lines 7637-7642 (before this edit)

```text
── lint.locale-ranges · no sh case pattern holds a range that follows the locale (harbor#1149) ─
A bracket range in a shell `case` pattern follows the locale's collation: on the operator's Mac (en_NZ.UTF-8,
/bin/sh is bash) `[!a-z0-9-]` lets capitals through, `[A-Z]` matches most lowercase letters and `[!!-~]` rejects
ordinary ASCII, while dash on the CI runner (C locale) reads them as ASCII. Proven three times on 2026-10-12.
bin/lint-locale-ranges.awk finds them; a bracket holding a letter range and its other-case twin (`[!A-Za-z0-9_-]`)
is clean. awk, grep, sed, tr and jq regexes are other engines and are not judged here.
```

## bin/lint-conventions.sh, lines 7667-7671 (before this edit)

```text
── lint.comment-commands · no destructive command in backticks in a shell comment ─
sh reads a script as it runs. A script rewritten in place under a running shell resumes mid-line, and from
anywhere before a backtick span the span is a command substitution: on 2026-10-15 two quoted examples in
admission-bash.sh comments ran that way (a recursive chmod 000 from the root). Quote examples with ' instead —
a resume must then land exactly on the verb. Installs rename (il_install_exec); this covers the dev tree.
```

## bin/lint-conventions.sh, lines 7692-7705 (before this edit)

```text
── standard.decision-dangling / standard.decision-orphan · the decision citations (harbor#1029) ─
A decision is cited as D-<n>; its record is docs/decisions/NNNN-*.md, whose `alias:` line is D-<n>.
A citation with no record is an authority nobody can read; a record nothing cites is a decision the
tree does not act on. Citations are judged over tracked text, vendor/ excluded (third-party, not ours).
A record's own text does not cite, so its `alias:` and `revised_by:` lines count only for dangling, and
docs/index.html, whose decision table quotes every record, is excluded: built, untracked here since harbor#1197,
but tracked in the exported core (bin/deploy-push.sh:82), where it would make every record cited.
contracts/decision-orphans.tsv is the deliberate-orphan allow-list: one id per row, and a row that is
cited or names no record is itself red. Output: `path TAB line TAB D-n`, one row per citation.
A citation is `D-<n>` inside the repo and `<system>/D-<n>` outside it (harbor#1429, D-20): the system is harbor, yard
or fleet, this repo's own system, or a workload's repo name. Output: `path TAB line TAB id TAB form`, where id is `D-<n>`
for this repo's own records (bare or qualified with its own system) and `<system>/D-<n>` for another's; form is `bare`
or `qualified` as written. Vendored text, at the root or under a template (yard ships harbor's naming package in
templates/base/vendor/), is another repo's and is not judged. A prefix that names no system is no qualifier: `x/D-3` stays a bare D-3, as it always was.
```

## bin/lint-conventions.sh, lines 7839-7847 (before this edit)

```text
── standard.decision-fields / standard.decision-supersession · one record shape, supersession both ways (harbor#1429) ─
Every governed repo keeps its records in docs/decisions/NNNN-<slug>.md under one front matter: kind, status, alias, date,
supersedes, superseded_by, plus revised_by where a record is revised in part. A field with nothing to say reads `-`, so a
missing field is never mistaken for an empty one. A reference is `D-<n>` inside the repo and `<system>/D-<n>` outside it;
a list is comma-separated. The pair is the contract: a record that names a successor is `superseded` and its successor
names it back, and the other way round. The far side of a cross-repo edge is read from that system's checkout when the box
has one, and the edge is unchecked, never red, when it does not (a CI run sees one repo). Run on another repo with
HARBOR_SCOPE_ROOT=<repo>.
The mode is the control's own row (D-62), read by bad() like every rule's: promoting it is a one-cell edit in controls.tsv.
```

## bin/lint-conventions.sh, lines 7924-7927 (before this edit)

```text
── event.kind-registered · the event bus has one register of kinds, and nothing waits on silence ──
The presets event.pulse and event.fleet-snapshot listened for ci.job.done while nothing emitted it, and pr.merged had
no producer either: the kinds were a prose table, and no rule could say a listener waits on a kind nobody emits
(harbor#1367). contracts/event-kinds.tsv is the register; this holds it to the code in both directions.
```

## bin/lint-conventions.sh, lines 7979-7984 (before this edit)

```text
── skill.description-shape · an authored skill's description has one shape (harbor#1010, block) ──
The catalog (bin/skill-catalog.sh) renders `USE WHEN` as the trigger index and `NOT FOR` as the sibling disambiguator, and
for a hidden skill that clause is the only place a reader sees it. So a skill under skills/ carries both, `USE WHEN` first,
and declares its visibility with ONE key: `disable-model-invocation` and `user-invocable` together say two things about one
fact, and a repeated key is read by whichever parser comes last. Vendored skills keep their upstream shape (vendor/skills/).
Block since the operator's decision of 2026-10-29 (harbor#1010).
```

## bin/lint-conventions.sh, lines 8005-8010 (before this edit)

```text
── skill.moment-declared · every skill names the moment it applies, or says it has none (harbor#1591, block) ──
context-rules/user/skill-on-first-use names a skill on the calls it owns, and owns only what the frontmatter declares:
measured 2026-11-20, 4 of 45 installed skills declared anything, and a hidden skill with no moment was read in 4 of 10
sessions that needed it. So each skill under skills/ and vendor/skills/ carries an owns- key (commands, tools, content)
or `reach: reasoning` for one no tool call marks. Frontmatter only, for skill.use-when's reason: prose about a key is
not the key. Every tracked skill is in the repo and the remedy is one line, so it blocks.
```

## bin/lint-conventions.sh, lines 8082-8085 (before this edit)

```text
── skill.cited-path-exists · a repo path a description cites resolves (harbor#1010, block) ──
A description is what a session reads when it cannot open the skill, so a `bin/x.sh` that no longer exists sends it to a
dead end with confidence. Only a backticked token that is a plain repo-relative path is judged: `~/...`, absolute paths,
globs, URLs and `<placeholders>` name the box or a pattern, which a CI checkout cannot resolve. Skills under skills/ only.
```

## bin/lint-conventions.sh, lines 8104-8107 (before this edit)

```text
── drift.skill-manifest · every installed skill has a manifest row (harbor#1010, warn) ──
bin/skill-catalog.sh install --manifest answers it for one config dir: an installed skill no manifest records (hand-installed,
or an installer that did not write its row), or a row whose skill is gone. Advisory, and silent where it cannot judge: a CI
checkout has no installed skills dir or no manifest, and "could not look" is the generator's exit 3, never an advisory.
```

## bin/lint-conventions.sh, lines 8125-8129 (before this edit)

```text
── ci.action-sha-pinned · every workflow `uses:` is a full commit SHA with its version comment (harbor#1426) ──
A mutable tag (@v5, @main) can be repointed at other code by anyone who can push the tag; the SHA cannot, and the `# v6.0.3`
comment is what a person and the update bot read the pin by. Local actions (./) and docker refs are not tags. Judged where the
workflows are, ROOT/.github/workflows, so the same rule runs on any repo with HARBOR_SCOPE_ROOT=<repo>. Warn until 28 clean days
(a person's edit of controls.tsv promotes it), read from the control's own row like the decision rules.
```

## bin/lint-conventions.sh, lines 8157-8164 (before this edit)

```text
── lint.mode-matches-engine · what an engine does and what its row says agree (harbor#1422) ──────────────────────────────
A mode cell is a copy the moment an engine ignores it. This reads each rule's calls and holds them to the row: a rule whose
only failures are _hard (no row lowers them) while the row says warn or shadow is a gate the register does not control, and a
rule that only ever notes (_advn) under a block row can never fail. event.kind-registered was the first: five `bad` calls that
blocked while its row said warn. A rule with a moded call (bad, _adv) takes its mode from the row, so it cannot disagree. A
rule title never carries a tier word, since a title is a second copy of the mode. The same is held for injection packs: a pack
whose run: script can emit HARBOR-DECISION deny is a block row, and a block row names a pack that can deny.
HARBOR_LINT_SOURCE and HARBOR_LINT_CONTROLS point a suite at a fixture engine and register.
```

## bin/lint-conventions.sh, lines 8207-8210 (before this edit)

```text
── lint.route-covers-surfaces · every surface has a route row (harbor#1397) ─────────────────────────────────────────────
default-way-route.tsv says, per kind of thing a session could build the default way, where harbor builds it. A surface in
surfaces.tsv with no row naming it is a kind of name nobody decided a route for; a row naming a surface that is not there
is a stale key. A row with tools - is the answer "no default path", so a surface is covered by being decided, not by firing.
```

## bin/lint-conventions.sh, lines 8258-8262 (before this edit)

```text
── drift.check-register · docs/reference/checks.md and the check rows of controls.tsv are one register (harbor#1422) ──────
The 60-odd checks were kept by hand in two places, and a row edited in one was a lie in the other. This holds the cells both carry to
each other: the id (a row's `emitted` when it has one, else its id), the falsifier suite the schedule cell names against the row's
red_proof, and whether the check is scheduled against the row's moment. The disable command stays prose in the schedule cell, because a
command is not a cell either file can hold twice. HARBOR_LINT_CONTROLS points a suite at a fixture register.
```

## bin/lint-conventions.sh, lines 8287-8290 (before this edit)

```text
── skill.catalog-covers-tools · every agent-facing verb and tool is in the catalog (harbor#1010, warn) ──
Agents hand-rolled a CI poll because no listing named `harbor event ci` or bin/ci-wait.sh. The catalog (bin/skill-catalog.sh)
lists every `harbor` verb and every script contracts/cli.md marks Agent-facing, from contracts/agent-tools.tsv; `--coverage`
is red for a verb or mark with no row, and for a row with no verb or script behind it. Silent where it cannot judge (exit 3).
```

## bin/lint-conventions.sh, lines 8312-8315 (before this edit)

```text
── context.repo-sources-agree · the four places a repo is known name the same repos (harbor#1430) ──
repos.tsv, projects.tsv, yard markers and fleet discovery were four lists that disagreed (one had a row and no marker, another a
marker and no row). scope-repo-sources.sh holds them against each other; with no registry or no governed row it stands down (exit 3)
and this rule says nothing, which is never a pass for the repo it did not read. Warn: a person promotes it.
```

## bin/lint-conventions.sh, lines 8397-8404 (before this edit)

```text
── the dispatcher ───────────────────────────────────────────────────────────
THE ORDER IS DERIVED, NOT DECLARED (harbor#537, docs/explanation/doc-truth.md). A
hand-written registry of 78 ids is a copy, and a copy that drops one entry
silently stops running that rule while the summary still says "78 rules". The
source is the only thing that cannot disagree with itself, so the list comes
out of $0 — which is the same trick --list has used since harbor#117.
`--only` takes the id or its deprecated letter (harbor#957), and resolves to ONE function: an
argument two rules answer to is refused, never run twice — lint.id-one-meaning names the pair.
```
