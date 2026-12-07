#!/usr/bin/env sh
# ci-health.sh's table against recorded-shape API JSON served by a fake gh (harbor#1706 items 14, 15, 4). No network.
# Every number is worked by hand below. Mirror run i lasts 1000*i s (i = 1..10); close runs last 20, 30, 4000 s.
. "$(dirname "$0")/../../lib/core.sh"; t_init
FX="$T_TMP/fx"; GH="$T_TMP/gh"; CALLS="$T_TMP/calls"
mkdir -p "$FX"
cat > "$GH" <<'EOS'
#!/bin/sh
for a; do ep="$a"; done
printf '%s\n' "$ep" >> "$CALLS"
key="$(printf '%s' "${ep%%\?*}" | tr '/.' '__')"
if [ -n "${EMPTY:-}" ] && case "$ep" in */runs\?*) true ;; *) false ;; esac; then printf '{"workflow_runs":[]}\n'
elif [ -f "$FX/$key" ]; then cat "$FX/$key"
else exit 1; fi
EOS
chmod +x "$GH"
ep_file() { printf '%s/%s' "$FX" "$(printf '%s' "$1" | tr '/.' '__')"; }
ts() { jq -rn --arg t "$1" '$t | fromdate'; }
# <id> <start epoch> <secs> <conclusion> -> one run object
run() { jq -nc --argjson id "$1" --argjson s "$2" --argjson d "$3" --arg c "$4" \
  '{id: $id, conclusion: $c, run_started_at: ($s | todate), updated_at: ($s + $d | todate)}'; }
# <repo> <id> <start epoch> <job specs json>: spec {n, c, q: queue secs, d: job secs, st: [[step, secs]]}
jobs() { jq -c --argjson id "$2" --argjson b "$3" '{jobs: map(. as $j | {name: $j.n, conclusion: $j.c, created_at: ($b | todate),
    started_at: ($b + $j.q | todate), completed_at: ($b + $j.q + $j.d | todate),
    steps: ([$j.st[]?] | to_entries | map(. as $e | {name: $e.value[0], conclusion: "success",
      started_at: ($b + $j.q + ([$j.st[:$e.key][] | .[1]] | add // 0) | todate),
      completed_at: ($b + $j.q + ([$j.st[:$e.key + 1][] | .[1]] | add) | todate)}))})}' <<EOJ > "$(ep_file "repos/$1/actions/runs/$2/jobs")"
$4
EOJ
}
B="$(ts 2026-12-01T10:00:00Z)"; PUB=VytCepas/harbor; CORE=VytCepas/harbor-core

# public-ci: ten mirror runs (mirror step 100i s, wait 50i s, runner queue 10i s), three close runs, a failure and a cancel.
R=''; i=1
while [ "$i" -le 10 ]; do
  R="$R$(run $((100 + i)) $((B + i * 10000)) $((i * 1000)) success)
"
  jobs "$PUB" $((100 + i)) $((B + i * 10000)) '[{"n":"public mirror","c":"success","q":'$((i * 10))',"d":'$((i * 500))',
    "st":[["Set up job",1],["Mirror the core files to harbor-core (gates first)",'$((i * 100))'],["Wait for the hosted run, then set public-ci",'$((i * 50))']]},
    {"n":"public mirror close","c":"skipped","q":0,"d":0}]'
  i=$((i + 1))
done
for spec in 201:20:5 202:30:5 203:4000:3900; do   # id:run secs:runner queue secs
  id="${spec%%:*}"; rest="${spec#*:}"; secs="${rest%%:*}"; q="${rest#*:}"
  R="$R$(run "$id" $((B + 500000 + id)) "$secs" success)
"
  jobs "$PUB" "$id" $((B + 500000 + id)) '[{"n":"public mirror close","c":"success","q":'"$q"',"d":10,"st":[["Close the mirror PR and delete its branch",8]]},
    {"n":"public mirror","c":"skipped","q":0,"d":0}]'
done
R="$R$(run 301 "$B" 99999 failure)
$(run 302 "$B" 99999 cancelled)"
# The 10th mirror run starts 2026-12-01T10:00:00Z + 100000 s = 2026-12-02T13:46:40Z, Vilnius 15:46.
printf '%s\n' "$R" | jq -sc '{workflow_runs: .}' > "$(ep_file "repos/$PUB/actions/workflows/public-ci.yml/runs")"

# governance: four successful runs (1000, 1100, 1200, 2500 s), one failure. Leg 1 lasts 700..1000 s, leg 2 600 s.
C=''; i=0
for d in 1000 1100 1200 2500; do
  i=$((i + 1)); l1=$((600 + i * 100)); st=$((B + 1000000 + i * 10000))
  [ "$d" -lt 2400 ] || st="$(ts 2026-12-01T20:30:00Z)"   # Vilnius 22:30, the same day in UTC and in Vilnius
  C="$C$(run $((400 + i)) "$st" "$d" success)
"
  q=0; [ "$d" -lt 2400 ] || q=1300
  jobs "$CORE" $((400 + i)) "$st" '[{"n":"suites 1/4","c":"success","q":'"$q"',"d":'"$l1"',"st":[["Run the pool",'"$((l1 - 100))"']]},
    {"n":"suites 2/4","c":"success","q":0,"d":600,"st":[["Run the pool",500]]},
    {"n":"suites","c":"success","q":0,"d":4}]'
done
C="$C$(run 499 "$B" 5 failure)"
printf '%s\n' "$C" | jq -sc '{workflow_runs: .}' > "$(ep_file "repos/$CORE/actions/workflows/governance.yml/runs")"

ci() { env EMPTY="${EMPTY:-}" FX="$FX" CALLS="$CALLS" HARBOR_TEST_GH="$GH" HARBOR_TEST_NOW="${NOW:-1796000000}" sh "$T_ROOT/bin/ci-health.sh" "$@"; }
ci --week 2026-11-30 > "$T_TMP/out" 2> "$T_TMP/err"; rc=$?
OUT="$(cat "$T_TMP/out")"
row() { printf '%s\n' "$OUT" | grep -F "$1" | tr -s ' '; }

t_section "public-ci: the split reads job and step names, not durations"
t_eq "exit 0" 0 "$rc"
t_has "the header names the week and the zone" "$OUT" "week 2026-11-30 to 2026-12-06 (Vilnius time"
t_eq "all successful: 13 runs, the failure and the cancel are out" "all successful runs 13 1h06m 2h30m" "$(row 'all successful runs' | sed -n 1p | sed 's/^ //')"
# Mirror runs 1000..10000: median 5500 s, p90 the 9th value, 9000 s.
t_eq "real mirror runs: median 5500 s, p90 9000 s" "real mirror runs 10 1h31m 2h30m" "$(row 'real mirror runs' | sed 's/^ //')"
# The close run of 4000 s waited for a runner: it is a close run whatever its length. Median of 20, 30, 4000.
t_eq "close runs: a 4000 s close run is still a close run" "PR-close runs (no mirror) 3 30s 1h06m" "$(row 'PR-close runs' | sed 's/^ //')"
t_eq "mirror step: median 550 s, p90 900 s" "mirror: Mirror the core files 10 9m10s 15m00s" "$(row 'mirror: Mirror the core files' | sed 's/^ //')"
t_eq "wait step: median 275 s, p90 450 s" "mirror: Wait for the hosted run 10 4m35s 7m30s" "$(row 'mirror: Wait for the hosted run' | sed 's/^ //')"
t_eq "runner queue of a mirror job: median 55 s, p90 90 s" "mirror: job queued for a runner 10 55s 1m30s" "$(row 'job queued for a runner' | sed 's/^ //')"

t_section "governance: legs, pooled legs and the slowest leg"
t_eq "runs: median of 1000, 1100, 1200, 2500 is 1150 s" "all successful runs 4 19m10s 41m40s" "$(row 'all successful runs' | sed -n 2p | sed 's/^ //')"
t_eq "leg 1 runs 700..1000 s: median 850 s" "leg suites 1/4 4 14m10s 16m40s" "$(row 'leg suites 1/4' | sed 's/^ //')"
t_eq "leg 2 is 600 s every run" "leg suites 2/4 4 10m00s 10m00s" "$(row 'leg suites 2/4' | sed 's/^ //')"
t_eq "pooled legs: median 650 s, p90 1000 s; the aggregator job is no leg" "suite-shard legs, pooled 8 10m50s 16m40s" "$(row 'suite-shard legs, pooled' | sed 's/^ //')"
t_eq "the slowest leg is the one with the highest median" "slowest leg: suites 1/4 - 14m10s -" "$(row 'slowest leg' | sed 's/^ //')"

t_section "runs over 40 min: the step that took the time, in Vilnius time"
t_has "the title" "$OUT" "runs over 40 min"
t_eq "eight mirror runs, one close run and one core run are over 40 min" 10 "$(printf '%s\n' "$OUT" | sed -n '/^runs over 40 min/,$p' | grep -c ' / ')"
t_has "mirror run 10 is listed in Vilnius time (UTC+2)" "$OUT" "2026-12-02 15:46"
t_has "its slowest step is Mirror the core files, 1000 s" "$OUT" "public mirror / Mirror the core files to harbor-core (gates first) 16m40s"
t_has "the close run of 4000 s was waiting for a runner, 3900 s" "$OUT" "public mirror close / waiting for a runner 1h05m"
t_has "the core run: leg 1 waited 1300 s" "$OUT" "suites 1/4 / waiting for a runner 21m40s"
t_has "the core run starts at 22:30 Vilnius, not 20:30 UTC" "$OUT" "2026-12-01 22:30"
t_hasnt "no UTC time is shown for it" "$OUT" "20:30"

t_section "the window is the Vilnius week, across a DST change"
: > "$CALLS"
EMPTY=1; ci --week 2026-03-23 > "$T_TMP/dst" 2>&1; drc=$?; EMPTY=
t_eq "an empty week exits 0" 0 "$drc"
t_has "winter start: Monday 00:00 EET is Sunday 22:00Z" "$(cat "$CALLS")" "created=2026-03-22T22:00:00Z..2026-03-29T20:59:59Z"
t_has "the DST week ends at Monday 00:00 EEST, 21:00Z" "$(cat "$CALLS")" "..2026-03-29T20:59:59Z"
t_has "an empty week prints dashes, not zeros" "$(cat "$T_TMP/dst")" "all successful runs"
t_has "no runs over 40 min says so" "$(cat "$T_TMP/dst")" "none"
: > "$CALLS"; ci --week 2026-11-30 >/dev/null 2>&1
t_has "winter week: Monday 00:00 EET is Sunday 22:00Z" "$(cat "$CALLS")" "created=2026-11-29T22:00:00Z..2026-12-06T21:59:59Z"

t_section "the default week is the last full week, by the Vilnius calendar"
# Monday 2026-12-07 00:30 Vilnius is still Sunday in UTC.
NOW="$(ts 2026-12-06T22:30:00Z)"; ci > "$T_TMP/d1" 2>&1; t_has "Monday 00:30 Vilnius: the week just ended" "$(head -1 "$T_TMP/d1")" "week 2026-11-30 to 2026-12-06"
NOW="$(ts 2026-12-06T21:30:00Z)"; ci > "$T_TMP/d2" 2>&1; t_has "Sunday 23:30 Vilnius: the week before" "$(head -1 "$T_TMP/d2")" "week 2026-11-23 to 2026-11-29"

t_section "bad input and a failed read are refused, never a short table"
t_exit "a Tuesday is not a week start" 2 ci --week 2026-12-01
t_exit "a malformed date is refused" 2 ci --week 2026-W49
t_exit "an unknown flag is refused" 2 ci --bogus
rm -f "$(ep_file "repos/$PUB/actions/runs/105/jobs")"
t_exit "a jobs read that fails exits 2 instead of dropping the run" 2 ci --week 2026-11-30
t_has "and says which repo" "$(ci --week 2026-11-30 2>&1 || :)" "jobs read failed for $PUB"
t_done
