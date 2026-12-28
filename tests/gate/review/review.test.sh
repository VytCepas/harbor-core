#!/usr/bin/env sh
# review.test.sh (harbor#1833, D-104) — bin/gate-review.sh: a record carries evidence, not only the session's word. An evidence
# file must hold a command and its exit code or a suite verdict; --plan holds it to every Validation row of the task plan; with no
# evidence the record is a WARN (check gate.review-evidence, born warn) or, in block mode, refused; --lens counts are logged per
# lens and `lenses` reports CONFIRMED vs REFUTED. Red proofs 2026-12-20, each flipped by hand and watched red: the evidence shape
# test forced true (2 red), the plan-row cover test dropped (2), the block arm forced to warn (1), the lens log append dropped (2).
. "$(dirname "$0")/../../lib/core.sh"; t_init
G="$T_TMP/gr"; git init -q -b topic "$G" >/dev/null 2>&1; mkdir -p "$G/bin"
cp "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/library-gate.sh" "$T_ROOT/bin/status-tasks.sh" "$T_ROOT/bin/library-fs.sh" "$G/bin/"
git -C "$G" -c user.email=t@t -c user.name=t add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -qm init >/dev/null 2>&1
D="$T_TMP/deliv"   # the task-plan root status-tasks reads; SID is the session gate-review looks a plan up for
gr() { ( cd "$G" && env HARBOR_GATE_REVIEW_EVIDENCE="${MODE:-warn}" HARBOR_GATE_REVIEW_PLAN="${PMODE:-warn}" HARBOR_STATUS_TASKS_ROOT="$D" CLAUDE_CODE_SESSION_ID="${SID:-}" sh bin/gate-review.sh "$@" 2>&1 ); }
grx() { ( cd "$G" && env HARBOR_GATE_REVIEW_EVIDENCE="${MODE:-warn}" HARBOR_GATE_REVIEW_PLAN="${PMODE:-warn}" HARBOR_STATUS_TASKS_ROOT="$D" CLAUDE_CODE_SESSION_ID="${SID:-}" sh bin/gate-review.sh "$@" >/dev/null 2>&1 ); echo $?; }
E="$T_TMP/ev"; mkdir -p "$E"
printf '$ sh tests/x.test.sh\nx.test: 3 passed, 1 failed\n$ sh tests/x.test.sh\nx.test: 4 passed, 0 failed\n' > "$E/redgreen.txt"
printf '$ sh bin/check.sh --all\nexit 0\n' > "$E/cmd-exit.txt"
printf 'I ran the tests and they pass.\n' > "$E/prose.txt"
P="$T_TMP/PLAN.md"
printf -- '---\nkind: task-plan\ntitle: T\nstatus: active\ncreated: 2026-12-22\n---\n\n## Validation\n- `sh tests/x.test.sh` → 0 failed\n- `sh bin/check.sh --all` → exit 0\n\n## Checklist\n- [ ] a\n' > "$P"

t_section "evidence: a command and its exit, or a suite verdict"
t_eq "red and green suite output is evidence" 0 "$(grx record 0 'lenses ran' --evidence "$E/redgreen.txt")"
t_has "...and check names it" "$(gr check)" "evidence "
t_has "...counting the red and the green verdicts" "$(cat "$G/.git/gate-review/$(git -C "$G" rev-parse HEAD)")" "red=1 green=1"
t_eq "a command and its exit code is evidence" 0 "$(grx record 0 'lenses ran' --evidence "$E/cmd-exit.txt")"
t_eq "prose is not evidence: refused" 1 "$(grx record 0 'lenses ran' --evidence "$E/prose.txt")"
t_has "...saying why" "$(gr record 0 'lenses ran' --evidence "$E/prose.txt")" "no command with its exit code and no suite verdict"
awk 'BEGIN { print "$ sh tests/x.test.sh"; for (i = 0; i < 30000; i++) print "line " i " of a long suite log"; print "x.test: 4 passed, 0 failed" }' > "$E/big.txt"
grx record 0 'big' --evidence "$E/big.txt" >/dev/null
_h="$(git -C "$G" rev-parse HEAD)"
t_eq "an evidence file over the copy cap: the recorded digest is the stored copy's" "$(shasum -a 256 < "$G/.git/gate-review/$_h.evidence" | cut -d' ' -f1)" "$(cut -f5 "$G/.git/gate-review/$_h" | cut -d' ' -f1)"
t_eq "a missing evidence file is refused" 1 "$(grx record 0 'x' --evidence "$E/nope.txt")"

t_section "--plan: every Validation row's command is in the evidence"
t_eq "evidence carrying both rows: recorded" 0 "$(printf '$ sh tests/x.test.sh\nx.test: 4 passed, 0 failed\n$ sh bin/check.sh --all\nexit 0\n' > "$E/both.txt"; grx record 0 'x' --evidence "$E/both.txt" --plan "$P")"
t_eq "evidence missing a row: refused" 1 "$(grx record 0 'x' --evidence "$E/redgreen.txt" --plan "$P")"
t_has "...naming the row" "$(gr record 0 'x' --evidence "$E/redgreen.txt" --plan "$P")" "sh bin/check.sh --all"
t_eq "--plan with no evidence file is a usage error" 2 "$(grx record 0 'x' --plan "$P")"

t_section "no evidence: warn by default, refused in block mode (check gate.review-evidence)"
t_has "warn: recorded with a WARN carrying the check id" "$(gr record 0 'old style')" "[check:gate.review-evidence]"
t_eq "...and the record still covers the head" 0 "$(grx check)"
t_has "...check says it is the session's word" "$(gr check)" "no evidence"
t_eq "block: refused" 1 "$(MODE=block grx record 0 'old style')"
t_eq "off: recorded, no warning" "" "$(MODE=off gr record 0 'old style' | grep 'review-evidence')"
t_red check.gate-review-evidence

t_section "a change that touches code names its plan, or says it had none (check gate.review-plan)"
_w="$(gr record 0 'x' --evidence "$E/cmd-exit.txt")"
t_has "warn: a record naming no plan carries the check id" "$_w" "[check:gate.review-plan]"
t_has "...and says exactly what to write" "$_w" "--no-plan '<why this work had no plan>'"
t_eq "...and is still recorded" 0 "$(grx record 0 'x' --evidence "$E/cmd-exit.txt")"
t_has "...and check reports the plan unstated" "$(gr check)" "no plan stated"
t_eq "block: a record naming no plan is refused" 1 "$(PMODE=block grx record 0 'x' --evidence "$E/cmd-exit.txt")"
t_eq "off: no plan warning" "" "$(PMODE=off gr record 0 'x' --evidence "$E/cmd-exit.txt" | grep 'review-plan')"
t_eq "off: recorded" 0 "$(PMODE=off grx record 0 'x' --evidence "$E/cmd-exit.txt")"
t_eq "block: --no-plan with a reason is recorded" 0 "$(PMODE=block grx record 0 'x' --evidence "$E/cmd-exit.txt" --no-plan 'a one-line typo fix')"
t_has "...the record keeps the reason" "$(cat "$G/.git/gate-review/$(git -C "$G" rev-parse HEAD)")" "no-plan:a one-line typo fix"
t_has "...and check reports it" "$(gr check)" "no plan: a one-line typo fix"
t_eq "block: --plan whose rows the evidence runs is recorded" 0 "$(PMODE=block grx record 0 'x' --evidence "$E/both.txt" --plan "$P")"
t_has "...and check names the plan's rows" "$(gr check)" "plan: 2 of 2 Validation row(s) run"
t_eq "--plan and --no-plan together is a usage error" 2 "$(grx record 0 'x' --evidence "$E/both.txt" --plan "$P" --no-plan 'why')"
t_eq "--no-plan with an empty reason is a usage error" 2 "$(grx record 0 'x' --evidence "$E/cmd-exit.txt" --no-plan '')"
printf '$ sh bin/check.sh --all\nexit 0\nI also ran sh tests/x.test.sh and it was fine.\n' > "$E/prose-row.txt"
t_has "a row named only in prose is not a row run: warned" "$(gr record 0 'x' --evidence "$E/prose-row.txt" --plan "$P")" "not shown run: sh tests/x.test.sh"
t_eq "...and refused in block mode" 1 "$(PMODE=block grx record 0 'x' --evidence "$E/prose-row.txt" --plan "$P")"
grx record 0 'x' --evidence "$E/prose-row.txt" --plan "$P" >/dev/null
t_has "warn: the record keeps only the rows run" "$(cat "$G/.git/gate-review/$(git -C "$G" rev-parse HEAD)")" "plan:1/2"
t_has "...so check does not overstate" "$(gr check)" "plan: 1 of 2 Validation row(s) run"
printf '$ echo skipped: sh tests/x.test.sh\nexit 0\n$ sh bin/check.sh --all\nexit 0\n' > "$E/echo-row.txt"
t_eq "a \$ line that only mentions the row's command is not the row run (block)" 1 "$(PMODE=block grx record 0 'x' --evidence "$E/echo-row.txt" --plan "$P")"
printf '$ sh tests/x.test.sh\n$ sh bin/check.sh --all\nexit 0\n' > "$E/no-exit.txt"
t_eq "the row's command with no exit code or verdict after it is not shown run (block)" 1 "$(PMODE=block grx record 0 'x' --evidence "$E/no-exit.txt" --plan "$P")"
printf '$ cd repo && sh tests/x.test.sh\nx.test: 4 passed, 0 failed\n$ sh bin/check.sh --all\nexit 0\n' > "$E/cd-row.txt"
t_eq "a segment of a && line that is the row's command is the row run (block)" 0 "$(PMODE=block grx record 0 'x' --evidence "$E/cd-row.txt" --plan "$P")"
t_eq "the row's own command followed by its verdict is the row run (block)" 0 "$(PMODE=block grx record 0 'x' --evidence "$E/both.txt" --plan "$P")"
mkdir -p "$D/2026-12-22-mine"
awk 'NR == 2 { print "session: s-me" } { print }' "$P" > "$D/2026-12-22-mine/PLAN.md"
_w="$(SID=s-me gr record 0 'x' --evidence "$E/cmd-exit.txt")"
t_has "this session has a plan: the message names it" "$_w" "--plan $D/2026-12-22-mine/PLAN.md"
t_has "...and the row to show run" "$_w" "\$ sh tests/x.test.sh"
t_has "--no-plan while this session has a plan: warned" "$(SID=s-me gr record 0 'x' --evidence "$E/cmd-exit.txt" --no-plan 'none')" "this session has a plan"
t_eq "...and refused in block mode" 1 "$(SID=s-me PMODE=block grx record 0 'x' --evidence "$E/cmd-exit.txt" --no-plan 'none')"
_B="$(git -C "$G" rev-parse HEAD)"
mkdir -p "$G/.agents" "$G/docs"; printf 'glob\ttier\tlenses\trisk\treason\ndocs/**\tdocs\t0\tlow\tprose\n' > "$G/.agents/review-tiers.tsv"
git -C "$G" add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -qm tiers >/dev/null 2>&1
git -C "$G" update-ref refs/remotes/origin/main HEAD
printf 'words\n' > "$G/docs/a.md"; git -C "$G" add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -qm doc >/dev/null 2>&1
t_eq "a docs-only change needs no plan, even in block mode" "" "$(PMODE=block gr record 0 'x' --evidence "$E/cmd-exit.txt" | grep 'review-plan')"
printf 'echo hi\n' > "$G/bin/new.sh"; git -C "$G" add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -qm code >/dev/null 2>&1
t_eq "...a code change beside it still does, in block mode" 1 "$(PMODE=block grx record 0 'x' --evidence "$E/cmd-exit.txt")"
git -C "$G" update-ref -d refs/remotes/origin/main; git -C "$G" reset -q --hard "$_B" >/dev/null 2>&1
_bare() { ( cd "$G" && env -u HARBOR_GATE_REVIEW_PLAN -u HARBOR_GATE_REVIEW_EVIDENCE HARBOR_STATUS_TASKS_ROOT="$D" CLAUDE_CODE_SESSION_ID= sh bin/gate-review.sh "$@" >/dev/null 2>&1 ); echo $?; }
t_eq "unset, gate.review-plan blocks (the operator's default since 2026-12-22)" 1 "$(_bare record 0 'x' --evidence "$E/cmd-exit.txt")"
t_eq "unset, gate.review-evidence blocks" 1 "$(_bare record 0 'x' --no-plan 'typo')"
t_eq "...and with both given, the record is made" 0 "$(_bare record 0 'x' --evidence "$E/cmd-exit.txt" --no-plan 'typo')"
t_red check.gate-review-plan

t_section "every route names the full record form (gate.review-evidence and gate.review-plan block by default)"
seq 1 300 > "$G/big.txt"; git -C "$G" add -A >/dev/null 2>&1; git -C "$G" -c user.email=t@t -c user.name=t commit -q -m uncovered >/dev/null 2>&1
t_has "an uncovered head: the fix names --evidence" "$(gr check)" "--evidence <file"
t_has "...and the plan, or no plan" "$(gr check)" "--no-plan '<why>'"
t_has "an unfixed finding: the fix names the full form" "$(gr record 1 'one left' --evidence "$E/cmd-exit.txt" --no-plan x)" "--evidence <file"
t_eq "gate-review route prints the form" 0 "$( ( cd "$G" && sh bin/gate-review.sh route | grep -q -- "--no-plan '<why>'" ); echo $?)"

t_section "--lens: CONFIRMED vs REFUTED per lens, logged and reported"
grx record 0 'r1' --evidence "$E/cmd-exit.txt" --lens correctness=2/1 --lens security=0/3 >/dev/null
grx record 0 'r2' --evidence "$E/cmd-exit.txt" --lens correctness=1/0 >/dev/null
L="$(gr lenses)"
t_has "correctness: 2 runs, 3 confirmed, 1 refuted" "$L" "correctness	2	3	1"
t_has "security: 1 run, 0 confirmed, 3 refuted" "$L" "security	1	0	3"
t_eq "a malformed lens count is a usage error" 2 "$(grx record 0 'r3' --evidence "$E/cmd-exit.txt" --lens 'bad name=1/1')"
t_eq "a record stays readable by the previous reader (v1, four cells first)" "v1" "$(cut -f1 "$G/.git/gate-review/$(git -C "$G" rev-parse HEAD)")"
printf 'v1\t%s\t0\tlegacy\n' "$(date +%s)" > "$G/.git/gate-review/$(git -C "$G" rev-parse HEAD)"
t_eq "a v1 record written before this change still covers" 0 "$(grx check)"
t_done
