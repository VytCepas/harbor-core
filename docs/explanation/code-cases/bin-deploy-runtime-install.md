---
kind: explanation
owner: @VytCepas
status: unreviewed
---

# Notes moved out of bin/deploy-runtime-install.sh

On-demand. Comment blocks that told the story of a rule, moved here verbatim when the file's comments were cut (harbor#1860). The code keeps 1-3 lines of why; the history is here and in git.


## bin/deploy-runtime-install.sh, lines 7-30 (before this edit)

```text
WHY A SECOND INSTALLER EXISTS. admission-install.sh installs the floor: it copies
every guard AND wires them as PreToolUse hooks. bin/eval-pass-score.sh exits 2 —
the latest adversarial pass still reports criticals — so that install is
correctly WITHHELD BY THE OPERATOR. (Withheld, not blocked: nothing enforces
it. admission-install.sh never consults eval-pass-score.sh — verified, zero matches —
so the exit 2 is a verdict a human acts on, not a gate.) But three things the operator needs were sitting behind that
block for no reason:

  1. library-admission.sh is a LIBRARY. worklog-push.sh (and the retired pull hook, #311) sourced it,
     it ships with the floor, and so both hooks have been exiting 1 with zero
     output at every SessionStart and Stop — the git-backed work-log has not
     synced at all. Copying a library wires nothing and vetoes nothing.
  2. the statusline and the SessionStart verdicts hook are L0-5 surfaces, not
     floor surfaces. Neither can block a tool call.
  3. statusLine.refreshInterval is one settings key.

INSTALLS NO GUARD AND WIRES NO PreToolUse HOOK. That is the whole point: it is
the part of the runtime whose blast radius is a wrong string on a status row.
If you want the floor, that is admission-install.sh; eval-pass-score.sh reports on it
but does not gate it.

Append-only on hooks, backup-first, and it RE-PINS at the end — because writing
settings.json is exactly what breaks the teeth pin, and an installer that
leaves the box in drift has handed the operator a false alarm to investigate.
```

## bin/deploy-runtime-install.sh, lines 65-234 (before this edit)

```text
library-admission.sh first and by name: it is the dependency that was missing, and the
reason the work-log died. The rest are the L0-5 surfaces themselves.

context-resolve.sh is the SECOND HALF OF THE SAME COUPLING DEFECT, found
2026-07-30 after this installer had already run: it ships in admission-install.sh's
GUARDS list, so it was trapped behind the same blocked install, and both engine
hooks read the per-session verdict IT WRITES. Copying library-admission.sh restored the
dependency and not the function — `floor_engine_stand_down` then treated an absent
`.helm-context/<session_id>` as "stand down" (it no longer reads it, harbor#954), so worklog-push
kept exiting 0 having written nothing, which is indistinguishable from success.
Measured on the live box: newest session record 2026-07-29, zero for 07-30.
It belongs here and not behind the floor gate for the reason admission-install.sh
already states at its own wiring line — it is a RECORDER, never a veto: it
wires no PreToolUse hook, cannot block a tool call, and every path in it
exits 0.
THE RECOVERY SET SHIPS HERE TOO, because it was already living in ~/.claude/bin
with NO installer that puts it there. Everything reaching the live dir by hand
drifts, and X2 proved it: baseline-pin.sh and recover-test.sh were both behind
the repo on 2026-08-01 while the four files an installer owns were current.

They belong to this installer rather than admission-install.sh by this file's own
criterion — they install no guard and wire no PreToolUse hook. And they must be
in the LIVE dir at all, not only in the repo, because that is the whole premise
of RECOVER: deploy-restore.sh reads deploy's snapshots from the config dir's backups/
(harbor#765), and a recovery path that needs a git checkout to exist is not one
you can lean on when the checkout is what you lost. recover-test.sh comes along for the same reason — it is how you
verify that path on a box that has nothing else. It lives in tests/deploy/restore/ on
tests/lib/core.sh since harbor#727, so $SUITE ships both, below.

context-peers.sh IS THE SAME DEFECT AS B6 BELOW, found the same day and on the
surface that made it visible. context-resolve.sh:203 guards its peer report on
`[ -f "$DIR/context-peers.sh" ]` and stays silent when the file is absent —
correct, since the reader needs jq and a `ps` per session and must never print
a count it did not measure. But NO INSTALLER PUT THE FILE THERE: it is in no
GUARDS list and was in no FILES list, so the guard was permanently false and
the SessionStart peer report had never once fired on the live box. Measured
2026-08-02 with four concurrent sessions running, two of them writing
different worktrees of THIS repo — the exact contention the report exists to
name — and every one of those sessions opened believing it was alone.

A feature that is built, wired, tested and unreachable is worse than one that
was never written: the repo reads as though the operator is being warned.

admission-deny.sh JOINS FOR THE OPPOSITE REASON — not to make a call resolve, but
to make a PASTED COMMAND UNPLANTABLE. B6 and session-verdicts.sh both hand the
operator a re-pin command to run in their OWN terminal, unguarded, with their
full privileges. Named at the checkout (`~/port/harbor/bin/admission-deny.sh`) that
instruction is a delivery mechanism: a session can append a line to the file
and then wait for the gate to tell the operator to run it. Measured 2026-08-03,
five write shapes each: at the checkout `>>`, `cp`, `sed -i`, `>` and the Edit
tool are ALL ALLOWED; at $CFG/bin all five are BLOCKED by guard-bash and
guard-selfedit. Same script, same operator, opposite integrity.

It adds NO capability a session does not already have — `sh ~/port/harbor/bin/
admission-deny.sh --live --repin` runs at rc=0 today, so the amnesty is reachable
either way. What shipping it buys is that the copy the OPERATOR is told to run
is one the session cannot have edited.

audit-triage-run.sh, audit-triage.sh AND admission-verify.sh JOIN AS A SET, and the
reason is the same unplantability argument one paragraph up. launchd/
com.harbor.audit.triage.plist runs the judge daily as the operator; a job aimed at
~/port/harbor/bin would let ANY session schedule arbitrary code on this machine,
because a session can write there and cannot write under $CFG/bin. So the
scheduled path must be the installed one.

All three, not one: audit-triage-run.sh resolves the judge from its OWN directory
(never from the tree under inspection — audit-triage.sh's header records why
a hostile copy in an inspected tree could make a run report nothing and exit
0), and audit-triage.sh in turn reads admission-verify.sh's probe payloads to
EXCLUDE the verifier's own traffic from its recurrence counts. Installed
without admission-verify.sh the judge still runs and says loudly that it could not
separate probe traffic — a degraded verdict, not a silent one.

THIS REVERSES A RECORDED DECISION. contracts/cli.md states audit-triage.sh
is "deliberately not in an installer payload either, unlike admission-observe-report.sh".
That decision was made when nothing scheduled it, and it is exactly what left a
crit finding unread for eleven days. The contract row is updated in the same
change; if this is reverted, revert the plist with it or the job is aimed at a
file that is not there.
admission-install.sh IS IN THE PAYLOAD BECAUSE test-sandbox-make.sh CALLS IT (harbor#313).
`test-sandbox-make.sh <dir> --with-floor` runs `sh "$SRC/admission-install.sh"`, and
test-sandbox-make.sh is installed while admission-install.sh was not — so the flag worked
from a repo checkout and failed on a missing file from $CFG/bin, which is the copy
a session reaches. It was not a cosmetic break: --with-floor exists BECAUSE the
sandbox went stale once and "try it in the sandbox" then validated a build nobody
was shipping (QA-PLAN R8), so guard testing fell back to a config dir with no
floor at exactly the surface where that matters.

admission-verify.sh — the other script sandbox-make invokes through $SRC — was
already here, which is why only half the flag was broken and why the failure read
as a missing file rather than a missing decision.

deploy-install-stamp.sh COMES WITH IT, AND THE FLAG IS STILL BROKEN WITHOUT IT.
admission-install.sh reaches three more scripts through its own $SRC. Two degrade by
design and say so — eval-pass-score.sh is existence-tested and advisory,
deploy-runtime-install.sh is read with `|| true` and its comment records that an empty
read fails safe toward copying. deploy-install-stamp.sh is the third and is NOT guarded on
the --apply path: absent, `sh` exits 127, floor-install reads that as a FAILED
regression check and refuses.

MEASURED with admission-install.sh in the payload and deploy-install-stamp.sh not:
  sandbox-make <dir> --fresh --with-floor  ->  rc=1, "REFUSING — this source is
  missing work that is already installed", and NO floor installed.
So shipping admission-install.sh alone would have closed the ticket on a flag that
still did not work, one layer down.

WORSE, AND THE REASON THIS IS NOT COSMETIC: the sandbox was left looking ARMED.
`--fresh` seeds it from the live config dir, so it came out with 7 guards, 5
PreToolUse hooks and 96 deny entries — all byte-identical to
~/.claude/bin, none of them this checkout's. That is QA-PLAN R8 exactly: "try it in
the sandbox" validating a build nobody is shipping, which is the failure
--with-floor was added to prevent.

ITS OWN $SRC RESOLVES CORRECTLY ONCE INSTALLED. admission-install.sh copies $GUARDS
out of its own directory, and on a floored box those guards are in $CFG/bin
because admission-install.sh put them there — so an installed copy creating a sandbox
copies the LIVE floor into it, which is what R8 asks for. lint X7 now checks this
class instead of exempting it.
gate-merged-check.sh COMES WITH deploy-install-stamp.sh, and leaving it out would re-open the
§2.11 defect install-stamp's own comment was written to close. install-stamp asks
"would this deploy remove work" by COUNT, then asks merged-check whether the
unreachable commits are patch-present anyway (every PR here lands as a squash, so a
fully merged branch is never an ancestor). Without it the content question cannot be
asked, the count refuses on its own, and the remedy printed is the loss flag (then --allow-regression, --accept-loss since harbor#765) —
"a flag whose name asserts a rollback that is not happening ... the flag a reader
learns to pass reflexively, after which the check protects nothing".

It is a leaf and it is cheap: 191 lines, no $SRC/$DIR/$CFG dependency of its own, a
predicate that answers on stdout. So the chain X7 walks terminates here rather than
pulling half of bin/ into $CFG.
OPERATOR DECISION 2026-12-05: the jobs below that status-fleet-snapshot-refresh.sh used to run every tick are MANUAL now (contracts/manual-jobs.tsv).
They stay installed because `harbor run <id>` (bin/check-manual-run.sh, installed with them) runs the installed copy of each; the refresh calls none of
them. The comments below that say "every tick" describe the state before that decision.
housekeeping-clean.sh COMES WITH status-fleet-snapshot-refresh.sh, which runs it as
`--record --if-due` for the statusline's 🧹 count. Installed, it is only ever called
that way; --apply from $CFG/bin would still need an explicit --live, and the operator
runs deletes from the repo copy through skills/housekeeping.
ci-queue.sh COMES WITH IT TOO (harbor#657): the same job runs it every tick for the
statusline's ⏳ tile. Read-only against GitHub; it writes only its own cache.
ci-main-tip-verdict.sh (harbor#586) likewise: the same job runs it for the statusline's MAIN RED.
ci-runner-switch.sh (harbor#865) likewise: the same job runs it, and it sets the repo variable HARBOR_CI_RUNNER.
ci-runners.sh (harbor#1060) likewise: its `tick` sets each fleet repo's CI_RUNS_ON and re-runs billing-refused runs.
ci-runners-{fleet,provision,github,watch}-lib.sh COME WITH IT (harbor#1060 split): it sources all four from its own dir,
so a copy without one dies on the first verb. ci-lost-job.sh COMES WITH IT TOO: ci-runners reads the billing phrase from it (harbor#1091), so a copy without it re-runs nothing.
ci-github-plan.sh (harbor#1060) likewise: it reads the account plan and main's protection and logs when either moves.
ci-governor.sh is run by launchd/com.harbor.ci.governor.plist from here, never from a checkout a session can edit;
ci-governor-hook.sh is the host runners' job hook (ACTIONS_RUNNER_HOOK_JOB_STARTED and _COMPLETED point at it).
status-obligations.sh (harbor#1050) likewise: fleet-snapshot-refresh runs its `reconcile` every tick from here. It reads its
register from ../contracts/obligation-kinds.tsv in a checkout and from bin/obligation-kinds.tsv beside itself once installed, so DATA
below ships that file into bin/ (a new top-level entry would be one deploy's snapshot set does not cover); without either, the
call (`>/dev/null || true`) fails silently and the box shows no ⧗, no receipt and no ledger (harbor#1115 review).
library-log.sh and deploy-install-lib.sh (harbor#771, #765): the installed floor-install, floor-verify, restore,
install-stamp and floor-deny source them from their own dir, so a copy without them cannot run.
library-fs.sh (harbor#618): pulse, harbor-clean and reference-check read mtimes through it, from their own dir.
library-alert.sh (harbor#618): pulse-notify and session-react-lib say a banner through its fallback chain, from their own dir.
audit-stream-lib.sh (harbor#1181): fleet-snapshot-refresh appends its history through harbor_emit, from its own dir.
audit-collector-check.sh (harbor#1181 lane 5): fleet-snapshot-refresh runs it each tick, from its own dir.
gate-merge-stack.sh (harbor#1060, ship contract 5b.9) is merge-stack; it runs gate-merge-check.sh and gate-merge-stack-resolve.py
from its own dir (5a.6), gate-merge-check.sh runs policy-check.sh beside it (its absence read as an amendment, #1802), and reads merge-stack-union.txt beside itself once installed (DATA below).
status-suggest.sh (harbor#1485) is the suggestions stop tool: the rule pack's spoke script and the SessionStart tick run it from here
(<cfg>/context-rules/user/../../bin), and it reads the pack's table beside it; a deploy without it leaves every hook-side write silent.
event-dispatch.sh (harbor#1044) is what launchd/com.harbor.event.dispatch.plist runs from here; shipped inert: no
installer loads that plist or writes a rule. event-bus.sh ships with it (floor-install copies it too): the loop
guard needs the bus that passes HARBOR_EVENT_CAUSE on, and a dispatcher beside an older bus refuses to follow.
context-compaction-digest.sh (harbor#569) is what context-rules/user/post-compaction-carry.sh runs from <cfg>/bin after a compaction;
no installer shipped it, so the digest of sprung traps never appeared (1,577 silent fires, 2026-11-26). It sources library-admission.sh.
memory-secret-scan.sh (124ey1kjcu0 P3) is what launchd/com.harbor.memory.secret-scan.plist runs from <cfg>/bin, nightly; deploy loads no plist for it.
The browser and desktop MCP servers (harbor#1895) run outside the confinement, so they are registered from here, never a checkout: the
two servers, the shell tools they call (access.sh and secret for intake) and, on the DATA line, the lists those read, under bin/contracts.
status-tasks.sh (harbor#1648): the statusline runs its `token` from its own dir for the PLACE row's `task <slug> d/t`; a copy without it shows no task.
```

## bin/deploy-runtime-install.sh, lines 248-254 (before this edit)

```text
Data files an installed script reads from its own directory, as <checkout path>:<config-dir path>. They go inside bin/, an entry the
installers already write and deploy's snapshot set already covers, so the script finds them with no checkout above it (harbor#1115).
required-checks.tsv: harbor's rows, which merge-stack unions with a repo's own declaration (r5 #3).
docs/reference/checks.md and event-rules.tsv: event-dispatch.sh judges a rule against the register and the presets it was installed with, by their
manifest blob, never a working tree whose branch would decide which presets are valid (harbor#1044 review r3 #5).
repo-slug.txt: harbor's own owner/name, which log-lib's repo_slug reads beside an installed tool (main-tip-verdict, runner-switch,
gh-plan, ci-governor and findings-run), where no checkout's origin can name it; nothing a session can write may (harbor#1149).
```

## bin/deploy-runtime-install.sh, lines 265-301 (before this edit)

```text
── REFRESH-ONLY: files this installer UPDATES but will never INSTALL ────────
admission-integrity.sh (B6) is the one file in the floor with no reachable update
path. admission-install.sh copies it, but only under --with-b6, and the documented
install order holds that back until the floor is verified — so in practice the
live B6 is frozen at whatever version was installed.

NOT because "pass-score gates floor-install": THAT GATE DOES NOT EXIST.
`grep -n pass-score bin/admission-install.sh` returns nothing, no CI job wraps the
installer, and bin/harbor:35 only DESCRIBES the install as "gated by
eval-pass-score.sh" in its help table. eval-pass-score.sh exits 2, and the operator
treats that as a stop; nothing makes them. This file said otherwise in three
places and so did several others — Harbor's own "a rule with no mechanism is a
wish", sitting in the comments of the thing it judges. Stated correctly here so
the next reader does not plan against a gate that is not there.

The freeze is real either way, and that is what REFRESH_ONLY answers:
harbor#103 fixed the
gate's recovery message (it named admission-deny.sh --live --apply for a guard
CONTENT drift, which floor-deny cannot clear — the gate blocked the session and
named a command that could not unblock it). The fix is on main, tested, and
CANNOT REACH THE BOX. A guard whose own bug-fix is undeliverable is worse than
one that was never installed, because the operator reads the repo and believes
the live copy matches it.

WHY A SEPARATE LIST RATHER THAN A LINE IN $FILES. $FILES is an unconditional
copy. Adding B6 there would INSTALL it on any config dir that runs this
installer, and docs/explanation/admission-baseline.md's 2026-07-28 correction records what that does: B6
hard-requires the four scanners present, pinned AND wired, so on a box without
them all 14 checks fail and every SessionStart emits {"continue":false}. The
operator's only escape is HARBOR_ADMISSION_DISABLE=1 — a bricked session or no floor
at all. admission-install.sh's --with-b6 gate and its "B6 installs LAST" order are
load-bearing, and this installer does not get to route around them.

So: copied if and only if it is ALREADY THERE. Present means the operator ran
--with-b6 deliberately, on a box that passed the scanner install first. Absent
means B6 was never opted into, and this installer leaves it that way. It still
installs no guard and wires no hook — the header's invariant holds.
```

## bin/deploy-runtime-install.sh, lines 347-357 (before this edit)

```text
THE BUCKET SHAPE IS THE CONTRACT (harbor#95). This used to append
`{hooks: [...]}` with no `matcher` key, while admission-install.sh's merge_hook
writes `{matcher: "", hooks: [...]}` and dedupes by scanning the bucket whose
matcher EQUALS the one it was given. Two shapes, two dedupes, neither able to
see the other's entry — so running both installers, which the documented
install order requires, wired context-resolve.sh at SessionStart TWICE, every
time. It was invisible while the resolver was a cheap recorder; once it grew
an additionalContext report the notice was injected into the session twice.

Emitting the same shape fixes it in BOTH orders: merge_hook then finds the
matcher-"" bucket and sees the command, and this scan sees floor-install's.
```

## bin/deploy-runtime-install.sh, lines 366-381 (before this edit)

```text
BOTH GLYPH SURFACES ARE WIRED HERE, IN ONE PASS, AND THAT IS DELIBERATE.
status-subagent-glyph.sh would otherwise be a file this installer copies and nothing
ever calls — the harness only invokes it when settings.json declares
subagentStatusLine, so shipping the script without the key is a no-op that
reads like a feature. The operator would have to hand-edit a floor surface to
finish an install, which is the one thing this installer exists to avoid.

NO refreshInterval ON THE SUBAGENT KEY. The documented shape is type+command
only; the panel drives its own refresh tick, and inventing a field the schema
does not define is how a settings file starts being ignored.

IT DOES NOT MOVE THE FLOOR PIN. .helm-floor-teeth hashes permissions.deny plus
the two lock flags and nothing else, so adding a display key cannot make the
statusline report PIN DRIFT at itself. The B8 instruction pin DOES cover
settings.json, so a re-pin is still owed after any install — which is already
the documented next step, not a new one.
```

## bin/deploy-runtime-install.sh, lines 594-619 (before this edit)

```text
── the suite payload manifest · DATA, derived here, read by failure-capture ──
FC-5 subtracts the test suite's own traffic from the recurrence count, because
floor-test.sh fires the REAL guards and every expect_block case lands a genuine
block record in the live ledger — measured 2026-09-06, 222 of 555 (40%), and
four of the daily judge's five warns were the suite's CREDSTORE cases.

THE SUITE ITSELF MUST NOT SHIP, and that was measured rather than assumed:
putting floor-test.sh in FILES took lint X7 from 1 advisory to 9, all eight of
them TRUE — an installed suite invokes eight scripts no installer ships, so what
would arrive is a 474K harness that cannot run. Its PAYLOADS are the only part
the judge needs, and they are 28K.

NOT +x, and it is not a script: it is one payload per line, kind-prefixed `C`
for a command and `P` for a path, which is exactly the shape failure-capture's
own scan of the suite produces. One parse, two origins, no second spelling.

BESIDE THE SCRIPTS, NEVER IN THE CONFIG ROOT. The salt lives in the root safely
because a wrong salt makes every exclusion MISS; this file fails the other way —
an appended line deletes a real block from the judge — so it belongs in the
directory guard-selfedit and the floor-surface rules already defend, in the same
trust domain as the script that reads it.

REGENERATED ON EVERY INSTALL, so it cannot drift the way a hand-kept copy would,
and it lags the repo only as far as the install does — which is renew-check's
existing question, not a new one.
harbor#727: the floor suite is tests/admission/baseline/baseline.test.sh, its parts and their fixture.
```

## bin/deploy-runtime-install.sh, lines 649-664 (before this edit)

```text
THE PINS THIS INSTALLER JUST INVALIDATED. Two files in FILES — library-admission.sh
and context-resolve.sh — are CONTENT-PINNED in .helm-pins/ and checked by B6 at
every SessionStart. Replacing them without saying so left the box in exactly
the state this installer's header claims to avoid: "an installer that leaves
the box in drift has handed the operator a false alarm to investigate". It was
worse than a false alarm — B6 returns continue:false, so the NEXT SESSION WAS
BLOCKED, by a tool the operator had just been told to run.

It reports rather than re-pins, and that is the point. Refreshing the pin on
the guard library is re-baselining the thing that judges the agent, which
CONSTITUTION § "Encoding a fix is a human-gated act" reserves for a person. An
installer that did it silently would make B6 blind to an installer-shaped
change — the one shape it is most worth catching.

ONLY THE FILES B6 ACTUALLY CHECKS, asked rather than restated: B6 checks every pin it finds except
its own (admission-integrity.sh, 2026-08-14), so a pin that exists and disagrees is one it will block on.
```
