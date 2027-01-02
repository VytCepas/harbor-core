#!/usr/bin/env sh
# sample.test.sh (harbor#1851) — bin/eval-guard-sample.sh: the seeded queue of refused calls and the per-rule wrong-share report, over synthetic transcripts.
# Every number is worked out by hand; no real command text is here.
. "$(dirname "$0")/../../lib/core.sh"; t_init
S="$T_ROOT/bin/eval-guard-sample.sh"
W="$T_TMP/w"; P="$W/projects/p"; mkdir -p "$P"; L="$W/labels.tsv"; C="$W/changes.tsv"
NOW="$(date +%s)"
ts() { date -u -r "$((NOW - $1 * 86400))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$((NOW - $1 * 86400))" +%Y-%m-%dT%H:%M:%SZ; }
# blk <rule> <id> <days-ago>: the call, then the refusal that names the rule (an error result starting PreToolUse)
blk() {
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"%s","name":"Bash","input":{"command":"echo synthetic-%s"}}]}}\n' "$2" "$2"
  printf '{"type":"user","uuid":"u-%s","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"%s","is_error":true,"content":"PreToolUse:Bash hook error: [HARBOR GOVERNANCE x] [context:%s] refused"}]}}\n' "$2" "$(ts "$3")" "$2" "$1"
}
# rule-a: 10 blocks since its change (6 wrong, 4 right), 5 from before it; rule-b: 4 blocks, none judged; rule-c: 3 blocks, all 3 wrong
{ n=0; while [ $n -lt 10 ]; do blk rule-a "a-new-$n" 3; n=$((n + 1)); done
  n=0; while [ $n -lt 5 ]; do blk rule-a "a-old-$n" 20; n=$((n + 1)); done
  n=0; while [ $n -lt 4 ]; do blk rule-b "b-$n" 2; n=$((n + 1)); done
  n=0; while [ $n -lt 3 ]; do blk rule-c "c-$n" 2; n=$((n + 1)); done
  # a refusal-shaped text that is not an error result, and a result for a call that was allowed: neither is a block
  printf '{"type":"user","uuid":"u-x","timestamp":"%s","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x1","content":"[context:rule-a] quoted in a file"}]}}\n' "$(ts 1)"
} > "$P/s.jsonl"
printf 'rule-a\t%s\n' "$(ts 10 | cut -c1-10)" > "$C"
lab() { printf 'block\t%s\t%s\t%s\t-\t%s\t\n' "$1" "$2" "$3" "$4"; }
{ n=0; while [ $n -lt 6 ]; do lab "a-new-$n" false-positive rule-a "$(ts 3 | cut -c1-10)"; n=$((n + 1)); done
  n=6; while [ $n -lt 10 ]; do lab "a-new-$n" correct-block rule-a "$(ts 3 | cut -c1-10)"; n=$((n + 1)); done
  # before the change: 5 judged, all wrong. They must not move rule-a's share
  n=0; while [ $n -lt 5 ]; do lab "a-old-$n" false-positive rule-a "$(ts 20 | cut -c1-10)"; n=$((n + 1)); done
  n=0; while [ $n -lt 3 ]; do lab "c-$n" false-positive rule-c "$(ts 2 | cut -c1-10)"; n=$((n + 1)); done
  printf '# a comment\nrule\tbash:x\tfalse-positive\n'
} > "$L"
run() { CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" "$@" --projects "$W/projects" --labels "$L" --changes "$C" 2>"$W/err"; }
row() { run --report | awk -F'\t' -v r="$1" '$1 == r'; }

t_section "the report: share, interval, unreviewed, per rule"
t_eq "rule-a: 6 wrong of 10 judged since the change, share 60%, Wilson 31-83%, 5 old blocks apart, none unreviewed" \
  "rule-a	15	$(ts 10 | cut -c1-10)	6	10	60%	31-83%	0	0	5	5" "$(row rule-a)"
t_eq "a rule nobody judged reads n/a and counts every block unreviewed" "rule-b	4	-	0	0	n/a	n/a	0	4	0	0" "$(row rule-b)"
t_eq "the falsifier: a rule that is wrong every time is reported, 3 of 3, interval 44-100%" "rule-c	3	-	3	3	100%	44-100%	0	0	0	0" "$(row rule-c)"
t_eq "the quoted text and the unmatched call are not blocks (22 refusals only)" 22 "$(run --report | awk -F'\t' 'NR>1{s+=$2}END{print s}')"

t_section "blocks from before the change are counted apart"
t_eq "rule-a's five old wrong verdicts sit in old_wrong, not wrong" "6	10	5	5" "$(row rule-a | cut -f4,5,10,11)"
t_eq "with no change date for the rule they all count together: 11 wrong of 15" "11	15" "$(CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --report --projects "$W/projects" --labels "$L" --changes /dev/null 2>/dev/null | awk -F'\t' '$1=="rule-a"{print $4 "\t" $5}')"

t_section "the queue: seeded, repeatable, only unjudged blocks since the change"
q() { run --queue "$@" | cut -f1,2; }
t_eq "the same seed gives the same queue" "$(q --seed 5 --per-rule 3)" "$(q --seed 5 --per-rule 3)"
t_eq "another seed gives another queue" 1 "$([ "$(q --seed 5 --per-rule 3 --rule rule-b | cut -f2 | tr '\n' ' ')" != "$(q --seed 6 --per-rule 3 --rule rule-b | cut -f2 | tr '\n' ' ')" ] && echo 1 || echo 0)"
t_eq "per-rule caps the sample" 3 "$(q --seed 5 --per-rule 3 --rule rule-b | wc -l | tr -d ' ')"
t_eq "a judged block is never queued: rule-a and rule-c have nothing left to queue" 0 "$(q --seed 5 --per-rule 9 --rule rule-a --rule rule-c | wc -l | tr -d ' ')"
t_eq "--include-old brings back the old blocks, but they are judged too, so still none" 0 "$(q --seed 5 --per-rule 9 --include-old --rule rule-a | wc -l | tr -d ' ')"
t_has "the queue carries the command text for the reader" "$(run --queue --seed 5 --per-rule 1 --rule rule-b)" "echo synthetic-b-"
: > "$W/l2"; t_eq "an unlabelled old block is left out by default" 0 "$(CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --queue --seed 1 --per-rule 99 --rule rule-a --projects "$W/projects" --labels "$W/l2" --changes "$C" 2>/dev/null | grep -c 'a-old')"
t_eq "and is queued with --include-old" 5 "$(CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --queue --seed 1 --per-rule 99 --include-old --rule rule-a --projects "$W/projects" --labels "$W/l2" --changes "$C" 2>/dev/null | grep -c 'a-old')"

t_section "--apply queues ids, never text"
cp "$L" "$W/l3"
CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --queue --seed 5 --per-rule 2 --apply --rule rule-b --projects "$W/projects" --labels "$W/l3" --changes "$C" >/dev/null 2>&1
t_eq "two queued rows were appended" 2 "$(grep -c '	queued	rule-b' "$W/l3")"
t_eq "no command text reached the labels file" 0 "$(grep -c 'synthetic' "$W/l3")"
t_eq "a queued row is unreviewed, not judged" "rule-b	4	-	0	0	n/a	n/a	0	4	0	0" "$(CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --report --projects "$W/projects" --labels "$W/l3" --changes "$C" 2>/dev/null | awk -F'\t' '$1=="rule-b"')"
t_exit "a missing transcript directory is a usage error" 2 sh "$S" --report --projects "$W/none" --labels "$L"

# ── a second tree for the window, the git dates, the unread counts and the verdict kinds ──
P2="$W/projects2/p"; mkdir -p "$P2"
{ n=0; while [ $n -lt 7 ]; do blk rule-g "g-$n" 3; n=$((n + 1)); done
  blk rule-g g-old 40            # outside the default 30-day window
} > "$P2/s.jsonl"
GR="$W/repo"; mkdir -p "$GR/bin"; printf 'rule-g refuses x\n' > "$GR/bin/r.sh"
git -C "$GR" init -q -b main
git -C "$GR" add bin/r.sh
GIT_AUTHOR_DATE="@$((NOW - 10 * 86400)) +0000" GIT_COMMITTER_DATE="@$((NOW - 10 * 86400)) +0000" git -C "$GR" -c user.name=t -c user.email=t@t.invalid commit -qm r
D10="$(ts 10 | cut -c1-10)"; D3="$(ts 3 | cut -c1-10)"
L4="$W/l4"
{ lab g-0 false-positive rule-g "$D3"; lab g-1 false-positive rule-g "$D3"; lab g-2 correct-block rule-g "$D3"
  lab g-3 unclear rule-g "$D3"; lab g-4 unclear rule-g "$D3"
  printf 'block\tg-5\tmaybe\trule-g\t-\t%s\t\n' "$D3"; } > "$L4"
run2() { CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" "$@" --projects "$W/projects2" --labels "$L4" 2>"$W/err2"; }

t_section "the window: --days and blocks outside it"
t_eq "the default window leaves out a block 40 days old (7 of 8)" 7 "$(run2 --report --repo "$GR" | awk -F'\t' '$1=="rule-g"{print $2}')"
t_eq "--days 60 takes it in (8 of 8)" 8 "$(run2 --report --days 60 --repo "$GR" | awk -F'\t' '$1=="rule-g"{print $2}')"
touch -t 202001010000 "$P2/s.jsonl"
t_exit "a transcript older than the window is not read: with nothing else left, exit 2" 2 run2 --report --repo "$GR"
touch "$P2/s.jsonl"

t_section "the change date comes from git, and a failed lookup is unknown, not never"
t_eq "the last commit naming the rule gives its date" "$D10" "$(run2 --report --repo "$GR" | awk -F'\t' '$1=="rule-g"{print $3}')"
t_eq "a repo git cannot read says unknown" "unknown" "$(run2 --report --repo "$W/nope" | awk -F'\t' '$1=="rule-g"{print $3}')"
run2 --report --repo "$W/nope" >/dev/null; t_has "and warns on stderr, with the check id" "$(cat "$W/err2")" "[check:eval.guard-sample] WARN: git could not give the last change date of rule-g"
mkdir -p "$W/repo2/bin"; git -C "$W/repo2" init -q -b main; printf 'nothing\n' > "$W/repo2/bin/r.sh"; git -C "$W/repo2" add bin/r.sh
git -C "$W/repo2" -c user.name=t -c user.email=t@t.invalid commit -qm r
t_eq "a repo that never named the rule says -, which is a real answer" "-" "$(run2 --report --repo "$W/repo2" | awk -F'\t' '$1=="rule-g"{print $3}')"

t_section "verdict kinds: unclear apart, an unknown verdict ignored"
t_eq "2 wrong of 3 judged, 2 unclear counted apart, the 'maybe' row is ignored, so g-5 stays unreviewed" \
  "rule-g	7	$D10	2	3	67%	21-94%	2	2	0	0" "$(run2 --report --repo "$GR" | awk -F'\t' '$1=="rule-g"')"

t_section "what could not be read is said"
mkdir -p "$W/projects3/ok" "$W/projects3/locked"; cp "$P2/s.jsonl" "$W/projects3/ok/s.jsonl"; : > "$W/projects3/locked/x.jsonl"; chmod 000 "$W/projects3/locked"
run3() { CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" sh "$S" --report --repo "$GR" --projects "$W/projects3" --labels "$L4" 2>"$W/err3"; }
run3 >/dev/null; t_has "an unreadable directory is counted on stderr" "$(cat "$W/err3")" "[check:eval.guard-sample] WARN: not read: 1 directories"
chmod 755 "$W/projects3/locked"
mkdir -p "$W/fakebin"; printf '#!/bin/sh\nexit 2\n' > "$W/fakebin/grep"; chmod +x "$W/fakebin/grep"
PATH="$W/fakebin:$PATH" run3 >/dev/null; t_has "a failing grep is counted, not dropped" "$(cat "$W/err3")" "grep batches"
mkdir -p "$W/empty"
t_exit "an existing but empty transcript directory is exit 2, not a zero report" 2 sh "$S" --report --projects "$W/empty" --labels "$L"

t_section "the check plants its own failure and sees it"
# a copy of the worker with the before-the-change split removed must give a different row: the suite's rule-a assertion would go red on it
MUT="$W/mut/bin"; mkdir -p "$MUT"; cp "$T_ROOT/bin/eval-guard-sample.py" "$MUT/"
sed 's/old = lambda d: bool(ch) and bool(d) and d < ch/old = lambda d: False/' "$MUT/eval-guard-sample.py" > "$MUT/m.py"
good="$(row rule-a)"
bad="$(CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_TEST_NOW="$NOW" python3 -I "$MUT/m.py" --report --projects "$W/projects" --labels "$L" --changes "$C" 2>/dev/null | awk -F'\t' '$1=="rule-a"')"
t_eq "the planted defect changes rule-a's row, so the assertion that holds the split would fail" 1 "$([ "$good" != "$bad" ] && [ -n "$bad" ] && echo 1 || echo 0)"
t_red check.eval.guard-sample
t_done
