#!/usr/bin/env sh
# eval-hook-latency.sh hooks (harbor#1706): every hook the installers wire, timed on this runner and held to its row in
# contracts/hook-latency.tsv [check:eval.hook-latency]. A hook past its timeout is skipped, or blocks the call, so its
# latency is a failure path of the guard. The verdict's arithmetic is pinned on fixed samples first; the timed run last.
set -u
. "$(dirname "$0")/../../lib/core.sh"
t_init

L="$T_ROOT/bin/eval-hook-latency.sh"
REG="$T_ROOT/contracts/hook-latency.tsv"

# headroom <registry>: each row whose budget leaves less than half its timeout, or is malformed. Empty is green.
headroom() {
  grep -vE '^[[:space:]]*(#|$)' "$1" | sed 1d | awk -F'\t' '
    NF != 8 || $7 !~ /^[0-9]+$/ || $8 !~ /^[0-9]+$/ || $4 !~ /^[0-9]+$/ { print "malformed: " $0; next }
    $7 < 2 { print $1 " " $2 " (" $3 "): budget " $7 "x is under the 2x floor"; next }
    $8 * 2 > $4 * 1000 { print $1 " " $2 " (" $3 "): budget " $8 " ms leaves under half of its " $4 " s timeout" }'
}

t_section "the registry: every budget leaves at least half of its hook's timeout"
t_eq "no row is malformed or too close to its timeout" "" "$(headroom "$REG")"
t_eq "the registry has rows" y "$([ "$(grep -vcE '^[[:space:]]*(#|$)' "$REG")" -gt 10 ] && echo y || echo n)"
# Red: a row whose budget is 6 s under a 10 s timeout, and a row with a column missing.
printf 'event\thook\ttool\ttimeout_s\tp50_ms\tp95_ms\tbudget_x\tbudget_ms\nStop\tslow.sh\t-\t10\t900\t1000\t240\t6000\nStop\tcut.sh\t-\t10\t1\t1\t2\n' > "$T_TMP/reg-bad"
_o="$(headroom "$T_TMP/reg-bad")"
t_has "red: a budget over half the timeout is named" "$_o" "slow.sh (-): budget 6000 ms leaves under half of its 10 s timeout"
t_has "red: a short row is named" "$_o" "malformed: Stop	cut.sh"

t_section "hook-stats: the verdict on fixed samples, in calibration units"
# cal p50 = 10 ms. ok.sh p50 30 ms = 3x under 4x; slow.sh 30 ms = 3x over 2x; new.sh has no row; gone.sh has a row and
# no sample; hang.sh hit the cut; moved.sh's wiring timeout (5) differs from its row's (10).
_s() { printf '%s\t%s\t-\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" "${6:-Linux-t}"; }  # the set: one run on one machine
{ for _m in 9 10 10 11; do _s Stop cal.sh 10 cal "$_m"; done
  for _m in 20 30 40; do _s Stop ok.sh 10 hook "$_m"; done
  for _m in 40 40 40; do _s Stop edge.sh 10 hook "$_m"; done
} > "$T_TMP/green"
{ cat "$T_TMP/green"
  for _m in 25 30 35; do _s Stop slow.sh 10 hook "$_m"; done
  _s Stop new.sh 10 hook 12
  _s Stop hang.sh 10 hook timeout; _s Stop hang.sh 10 hook timeout
  _s Stop moved.sh 5 hook 12
} > "$T_TMP/red"
printf '# test\nevent\thook\ttool\ttimeout_s\tp50_ms\tp95_ms\tbudget_x\tbudget_ms\n' > "$T_TMP/reg"
for _r in 'ok.sh	10	4' 'edge.sh	10	4' 'slow.sh	10	2' 'gone.sh	10	9' 'hang.sh	10	9' 'moved.sh	10	9'; do
  printf '%s\n' "$_r" | awk -F'\t' '{ printf "Stop\t%s\t-\t%s\t1\t1\t%s\t%d\n", $1, $2, $3, $3 * 10 }' >> "$T_TMP/reg"
done
_o="$(grep -v -e gone.sh -e hang.sh -e moved.sh -e slow.sh "$T_TMP/reg" > "$T_TMP/reg-green"; sh "$L" hook-stats --registry "$T_TMP/reg-green" < "$T_TMP/green" 2>&1)"; _rc=$?
t_eq "every hook within its budget: exit 0" 0 "$_rc"
t_has "the unit is the calibration median" "$_o" "p50 10.0 ms over 4 samples"
t_has "ok.sh is 3.0x of its 4x" "$_o" "Stop ok.sh (-): p50 30 ms, p95 40 ms, 3.0x of budget 4x (timeout 10 s)"
t_has "a hook at exactly its budget is within it" "$_o" "Stop edge.sh (-): p50 40 ms, p95 40 ms, 4.0x of budget 4x"
_o="$(sh "$L" hook-stats --registry "$T_TMP/reg" < "$T_TMP/red" 2>&1)"; _rc=$?
t_eq "red: exit 1" 1 "$_rc"
t_has "red: over its budget" "$_o" "Stop slow.sh (-): p50 30 ms is 3.0x the calibration, over its budget 2x"
t_has "red: a wired hook with no row" "$_o" "Stop new.sh (-) is wired and has no budget"
t_has "red: a row nothing wires" "$_o" "Stop gone.sh (-) has a budget and nothing wires it"
t_has "red: a run that hit the cut" "$_o" "Stop hang.sh (-): 2 run(s) hit the cut"
t_eq "and it is named once, however many runs hit it" 1 "$(printf '%s\n' "$_o" | grep -c 'Stop hang.sh (-):')"
t_has "red: a timeout the row does not know" "$_o" "the registry says timeout 10 s, the wiring 5 s"
t_eq "every finding carries the check id" 0 "$(printf '%s\n' "$_o" | grep 'FAIL:' | grep -vc 'check:eval.hook-latency')"
t_has "ok.sh is still within" "$_o" "ok: [check:eval.hook-latency] Stop ok.sh"
t_red check.hook-latency   # the verdict went red on every finding kind above (harbor#1422)
_o="$(grep -v hang.sh "$T_TMP/red" | sh "$L" hook-stats --derive 2>&1)"
t_has "derive: budget = ceil(3 x p95 / cal), budget_ms = budget x cal" "$_o" "Stop	ok.sh	-	10	30	40	12	120"
t_has "derive: a fraction rounds up (3 x 35 / 10 = 10.5 -> 11)" "$_o" "Stop	slow.sh	-	10	30	35	11	110"
t_has "derive: never under 2x" "$( { _s Stop cal.sh 10 cal 100; _s Stop tiny.sh 10 hook 1; } | sh "$L" hook-stats --derive 2>&1)" "Stop	tiny.sh	-	10	1	1	2	200"
t_has "derive: capped at half the timeout (3 x 4000 / 100 = 120x, cap 5000 ms = 50x)" \
  "$( { _s Stop cal.sh 10 cal 100; _s Stop big.sh 10 hook 4000; } | sh "$L" hook-stats --derive 2>&1)" "Stop	big.sh	-	10	4000	4000	50	5000"
_o="$(sh "$L" hook-stats --derive < "$T_TMP/red" 2>&1)"; _rc=$?
t_eq "red: derive refuses a run that hit its cut: exit 2" 2 "$_rc"
t_has "and names the hook" "$_o" "Stop hang.sh (-) hit the cut"
_s Stop ok.sh 10 hook 30 | sh "$L" hook-stats --registry "$T_TMP/reg-green" > /dev/null 2>&1
t_eq "no calibration sample is no verdict: exit 2" 2 "$?"
# Two sets, each divided by its own calibration: a Mac at cal 10 (three samples) and a runner at cal 20, the hook 3x on both.
_o="$( { _s Stop cal.sh 10 cal 10 Darwin-a; for _m in 30 30 30; do _s Stop ok.sh 10 hook "$_m" Darwin-a; done
         _s Stop cal.sh 10 cal 20 Linux-b; _s Stop ok.sh 10 hook 60 Linux-b; } \
  | sh "$L" hook-stats --registry "$T_TMP/reg-green" 2>&1)"
t_has "each set is divided by its own calibration (3x on both, not 4.5x)" "$_o" "Stop ok.sh (-): p50 60 ms, p95 60 ms, 3.0x of budget 4x"
t_has "derive: a hook never sampled on Linux gets the Linux factor (ceil 3 x 4 x 1.9 = 23)" \
  "$( { _s Stop cal.sh 10 cal 10 Darwin-a; _s Stop mac.sh 10 hook 40 Darwin-a; } | sh "$L" hook-stats --derive 2>&1)" "Stop	mac.sh	-	10	40	40	23	230"
# A set whose calibration never ran cannot be scaled by another set's; an empty sample is a run that failed, not 0 ms.
_o="$( { _s Stop cal.sh 10 cal 10 Darwin-a; _s Stop ok.sh 10 hook 30 Darwin-a; _s Stop cal.sh 10 cal timeout Linux-b; _s Stop ok.sh 10 hook 30 Linux-b
         _s Stop edge.sh 10 hook "" Darwin-a; } | sh "$L" hook-stats --registry "$T_TMP/reg-green" 2>&1)"; _rc=$?
t_eq "red: exit 1" 1 "$_rc"
t_has "red: a set with no calibration is named, not scaled by another" "$_o" "Stop ok.sh (-) has samples from set Linux-b, which has no numeric calibration"
t_has "red: an empty sample is a run that failed" "$_o" "Stop edge.sh (-) did not run (unmeasured:)"

t_section "hooks --dir: the wiring parsed, a hook cut at its timeout, a hook that never ran"
# A fixture wiring, so the parser, the timer's cut and the never-ran mark are pinned without the installers.
F="$T_TMP/fx"; mkdir -p "$F/cfg" "$F/bin"
printf 'exit 0\n' > "$F/bin/fast.sh"; printf 'sleep 5\n' > "$F/bin/slow.sh"; printf 'exit 2\n' > "$F/bin/deny.sh"
# env.sh records what a hook sees of the caller's environment.
printf 'printf "%%s|%%s|%%s|%%s\\n" "$HOME" "${XDG_STATE_HOME-unset}" "${CLAUDE_PROJECT_DIR-unset}" "${HARBOR_MEMORY_LOG_DIR-unset}" >> "%s/env.log"\n' "$F" > "$F/bin/env.sh"
jq -n --arg b "$F/bin" '{hooks: {
  PreToolUse: [{matcher: "Write|Bash", hooks: [{type: "command", command: ("/bin/sh " + $b + "/fast.sh --flag"), timeout: 5}]},
               {matcher: "Write|Bash", hooks: [{type: "command", command: ("/bin/sh " + $b + "/fast.sh --flag"), timeout: 5}]},
               {matcher: "mcp__x__.*", hooks: [{type: "command", command: ("/bin/sh \"" + $b + "/fast.sh\"")}]},
               {matcher: "Bash", hooks: [{type: "command", command: ("/bin/sh " + $b + "/deny.sh")}]}],
  Stop: [{hooks: [{type: "command", command: ("/bin/sh " + $b + "/slow.sh"), timeout: 1},
                  {type: "command", command: ("/bin/sh " + $b + "/gone.sh")},
                  {type: "command", command: "nosuch-latency-cmd"},
                  {type: "command", command: ("/bin/sh " + $b + "/env.sh")},
                  {type: "command", command: ("/bin/sh " + $b + "/fast.sh"), async: true}]}]}}' > "$F/cfg/settings.json"
printf 'event\thook\ttool\ttimeout_s\tp50_ms\tp95_ms\tbudget_x\tbudget_ms\nPreToolUse\tfast.sh --flag\tBash\t5\t1\t1\t1000\t1000\n' > "$F/reg"
_o="$(HOME="$F/realhome" XDG_STATE_HOME="$F/xdg" CLAUDE_PROJECT_DIR="$F/proj" HARBOR_MEMORY_LOG_DIR="$F/memlog" \
  sh "$L" hooks --dir "$F/cfg" --registry "$F/reg" --runs 1 --samples "$F/samples" 2>&1)"; _rc=$?
t_eq "red: exit 1" 1 "$_rc"
t_has "the Bash-first tool and the args kept, paths cut to basenames" "$_o" "ok: [check:eval.hook-latency] PreToolUse fast.sh --flag (Bash)"
t_eq "the same binding twice is timed once a run" 1 "$(grep -c '^PreToolUse	fast\.sh --flag	Bash	5	hook	' "$F/samples")"
t_has "an mcp__ matcher sends the probe tool, quotes stripped" "$_o" "PreToolUse fast.sh (mcp__harbor__probe) is wired and has no budget"
t_has "a hook's own exit 2 (a block) is a sample" "$_o" "PreToolUse deny.sh (Bash) is wired and has no budget"
t_has "red: a hook past its timeout is cut and named" "$_o" "Stop slow.sh (-): 1 run(s) hit the cut (timeout 1 s"
t_has "red: a hook whose script is missing did not run, whatever the shell exits" "$_o" "Stop gone.sh (-) did not run (norun:missing)"
t_has "red: a command the shell cannot find did not run" "$_o" "Stop nosuch-latency-cmd (-) did not run (norun:127)"
t_eq "an async hook is not timed" 0 "$(grep -c '^Stop	fast\.sh	' "$F/samples")"
t_eq "the cut sample is the mark, not a duration" timeout "$(awk -F'\t' '$2 == "slow.sh" && $5 == "hook" { print $6 }' "$F/samples")"
t_eq "the hook ran under the temp HOME, with no XDG dir, project dir or store override" 0 \
  "$(grep -c -e "^$F/realhome|" -e "|$F/xdg|" -e "|$F/proj|" -e "|$F/memlog\$" "$F/env.log")"
t_eq "and it did run (2 runs: warm-up and one)" 2 "$(grep -c '|unset|unset|unset$' "$F/env.log")"
t_eq "every sample names its set" 0 "$(awk -F'\t' 'NF != 7 || $7 == ""' "$F/samples" | grep -c .)"
# The live config dir is refused: its hooks would write fake payloads into the box's own logs and event bus.
_o="$(CLAUDE_CONFIG_DIR="$F/cfg" sh "$L" hooks --dir "$F/cfg" --registry "$F/reg" --runs 1 2>&1)"; _rc=$?
t_eq "red: --dir at the live config dir: exit 2" 2 "$_rc"
t_has "and says why" "$_o" "is the live config dir"
ln -s "$F/cfg" "$F/cfg-link"
_o="$(CLAUDE_CONFIG_DIR="$F/cfg-link" sh "$L" hooks --dir "$F/cfg" --registry "$F/reg" --runs 1 2>&1)"; _rc=$?
t_eq "red: the live dir reached through a symlink is the live dir: exit 2" 2 "$_rc"
# A copy of the live config still wires the live scripts by absolute path.
mkdir -p "$F/live/bin" "$F/copy"; printf 'exit 0\n' > "$F/live/bin/hook.sh"
jq -n --arg b "$F/live/bin" '{hooks: {Stop: [{hooks: [{type: "command", command: ("/bin/sh " + $b + "/hook.sh")}]}]}}' > "$F/copy/settings.json"
_o="$(CLAUDE_CONFIG_DIR="$F/live" sh "$L" hooks --dir "$F/copy" --registry "$F/reg" --runs 1 2>&1)"; _rc=$?
t_eq "red: a --dir that wires a script inside the live config dir: exit 2" 2 "$_rc"
t_has "and names it" "$_o" "inside the live config dir"

t_section "every hook the installers wire, timed on this runner, within its budget"
_o="$(sh "$L" hooks --runs 3 2>&1)"; _rc=$?
printf '%s\n' "$_o" | sed 's/^/  | /'
t_eq "eval-hook-latency hooks: exit 0 (the FAIL lines above name each hook)" 0 "$_rc"
t_eq "it judged one line per registry row, not nothing" \
  "$(grep -vE '^[[:space:]]*(#|$)' "$REG" | sed 1d | grep -c .)" \
  "$(printf '%s\n' "$_o" | grep -c 'ok: \[check:eval.hook-latency\]')"

t_done
