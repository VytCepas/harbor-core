#!/usr/bin/env sh
# ci-governor.sh's emergency ladder, its event-driven listener and the local suite entries that take a
# slot: the second half of ci-governor-test.sh, split out for tests/'s 500-line budget (harbor#817).
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../ci-governor-fixture.sh"

# ── emergency: a spike seen in seconds, a ladder undone on recovery ─────────────────────────────
samp() { AT=$((AT + ${1:-3})); HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" sample >/dev/null 2>&1; }
ek() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print }' "$SD/emergency"; }
pstat() { ps -o stat= -p "$1" 2>/dev/null | cut -c1; }
child_of() { ps -A -o pid=,ppid=,comm= | awk -v p="$1" '$2 == p && $3 ~ /sleep$/ { print $1; exit }'; }   # the sleep, not a passing notifyutil
# slot_up — a real local run (sleep 60) holding a slot; sets SLOT (the run) and KID (the sleep under it).
slot_up() {
  HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$GOV" run -- sleep 60 >/dev/null 2>&1 & SLOT=$!
  KID=""; _i=0
  while [ -z "$KID" ] && [ "$_i" -lt 50 ]; do sleep 0.1; [ -f "$SD/slots/$SLOT" ] && KID="$(child_of "$SLOT")"; _i=$((_i + 1)); done
}
slot_down() { kill -CONT "$KID" 2>/dev/null; kill "$KID" "$SLOT" 2>/dev/null; wait "$SLOT" 2>/dev/null; }
stopped() { [ "$(pstat "$1")" = T ] && echo yes || echo no; }
clear_out() { echo 1 > "$FX/mem"; echo 10 > "$FX/cpu"; rm -f "$FX/therm"; samp 3; samp 60; }   # clear_secs 60 later: over

t_section "emergency: a CPU spike is two hot samples in a row, while the user is active"
reset; printf 'min_budget=1\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; gov tick >/dev/null
echo 9.00 > "$FX/load"; tick 30; echo 2.00 > "$FX/load"
t_eq "(setup) a load cut has just taken the budget to 2" 2 "$(st budget)"
echo 99 > "$FX/cpu"; samp 3
t_eq "one sample at 99% busy is not yet an emergency" 0 "$(ek on)"
samp 3
t_eq "the second in a row is" 1 "$(ek on)"
t_eq "rung (a): the budget is at min_budget at once, 6s after a cut (cut_interval skipped)" 1 "$(st budget)"
t_has "one stamped line says why" "$(tail -1 "$CACHE/checks.log")" "EMERGENCY: cpu 99% busy"
reset; echo 99 > "$FX/cpu"; echo 700 > "$FX/idle"; samp; samp; samp
t_eq "control: the user idle, CI is meant to fill the box: no emergency" 0 "$(ek on)"
reset; echo 94 > "$FX/cpu"; samp; samp; samp
t_eq "control: 94% is under cpu_emergency 95" 0 "$(ek on)"
reset; echo 99 > "$FX/cpu"; samp; echo 10 > "$FX/cpu"; samp; echo 99 > "$FX/cpu"; samp
t_eq "control: hot, clear, hot is not two in a row" 0 "$(ek on)"

t_section "emergency: memory pressure and thermal need one sample"
reset; gov tick >/dev/null; echo 4 > "$FX/mem"; samp
t_eq "critical memory pressure (4) is an emergency on one sample" 1 "$(ek on)"
t_has "...named" "$(ek why)" "memory pressure level 4"
reset; echo 2 > "$FX/mem"; samp
t_eq "control: warn (2) is under mem_emergency 4" 0 "$(ek on)"
reset; printf 'CPU Power notify\n\tCPU_Scheduler_Limit \t= 100\n\tCPU_Available_CPUs \t= 10\n\tCPU_Speed_Limit \t= 70\n' > "$FX/therm"; samp
t_eq "a CPU speed limit of 70% is an emergency" 1 "$(ek on)"
t_has "...named" "$(ek why)" "CPU speed limited to 70%"
reset; printf 'CPU Power notify\n\tCPU_Speed_Limit \t= 100\n' > "$FX/therm"; samp
t_eq "control: a limit of 100% is none" 0 "$(ek on)"
reset; printf 'Thermal warning level set to 2.\n' > "$FX/therm"; samp
t_eq "a recorded thermal warning level is an emergency" 1 "$(ek on)"
reset; samp
t_eq "control: 'No thermal warning level has been recorded' is none" 0 "$(ek on)"
# Apple silicon: pmset records nothing while the chip throttles; the OS pressure key is what sees it (2026-12-07, M5 Air).
reset; echo 2 > "$FX/pressure"; samp
t_eq "OS thermal pressure 2 (heavy), pmset silent, is an emergency" 1 "$(ek on)"
t_has "...named" "$(ek why)" "thermal pressure level 2"
reset; echo 1 > "$FX/pressure"; samp
t_eq "control: pressure 1 (moderate) is under thermal_pressure_min 2" 0 "$(ek on)"
reset; echo 3 > "$FX/pressure"; printf 'thermal_pressure_min=0\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; samp
t_eq "thermal_pressure_min=0 turns the pressure read off" 0 "$(ek on)"
reset; echo 1 > "$FX/pressure"; printf 'thermal_pressure_min=1\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; samp
t_eq "thermal_pressure_min=1 makes moderate an emergency" 1 "$(ek on)"
reset; echo x > "$FX/pressure"; samp
t_eq "control: an unreadable pressure is none, never an emergency" 0 "$(ek on)"
rm -f "$FX/pressure"

t_section "rung (b): local slots are stopped, and continued after"
reset; gov tick >/dev/null; slot_up
t_eq "(setup) a real local run is holding a slot" yes "$([ -n "$KID" ] && echo yes || echo no)"
echo 4 > "$FX/mem"; samp
t_eq "the emergency SIGSTOPs the process under the slot" yes "$(stopped "$KID")"
t_has "...in the one line" "$(tail -1 "$CACHE/checks.log")" "1 local slot process(es) stopped"
clear_out
t_eq "60s clear later it is continued" no "$(stopped "$KID")"
t_has "...and says so" "$(tail -1 "$CACHE/checks.log")" "1 local slot process(es) continued (emergency over)"
slot_down

t_section "rung (b): a stopped process whose run died is still continued"
reset; gov tick >/dev/null; slot_up; echo 4 > "$FX/mem"; samp
kill -KILL "$SLOT"; wait "$SLOT" 2>/dev/null
t_eq "(setup) the run is gone and its sleep is orphaned, still stopped" yes "$(stopped "$KID")"
clear_out
t_eq "recovery continues it from the record, not from a slot that no longer exists" no "$(stopped "$KID")"
kill "$KID" 2>/dev/null

t_section "rung (b) is bounded: stop_max, resume, and the watcher's exit"
reset; printf 'stop_max=10\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; gov tick >/dev/null; slot_up
echo 4 > "$FX/mem"; samp
t_eq "(setup) stopped" yes "$(stopped "$KID")"
tick 11
t_eq "stop_max 10s on, the slot is continued though the emergency is not over" no "$(stopped "$KID")"
t_eq "...the emergency itself holds" 1 "$(st emerg_applied)"
slot_down
reset; gov tick >/dev/null; slot_up; echo 4 > "$FX/mem"; samp
O="$(gov resume)"
t_eq "resume continues a stopped slot by hand" no "$(stopped "$KID")"
t_has "...and says what it did" "$O" "continued (resumed by hand)"
slot_down
reset; gov tick >/dev/null; slot_up; echo 4 > "$FX/mem"
printf 'sample_interval=0.2\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"
HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" sampler >/dev/null 2>&1 & W=$!
_i=0; while [ "$(stopped "$KID")" = no ] && [ "$_i" -lt 50 ]; do sleep 0.2; _i=$((_i + 1)); done
t_eq "the sampler stops the slot within its own loop" yes "$(stopped "$KID")"
kill -TERM "$W"; wait "$W" 2>/dev/null
t_eq "a sampler told to stop continues the slot first" no "$(stopped "$KID")"
slot_down

t_section "rung (c): harbor-linux to a fractional floor, then back"
reset; : > "$FX/lbusy"; gov tick >/dev/null
echo 4 > "$FX/mem"; samp
t_eq "harbor-linux is at linux_emergency_cpus 0.5" 500000000 "$(cat "$FX/nano")"
clear_out
t_eq "after recovery it is back on the budget (2)" 2 "$(cpus)"

t_section "rung (c) is bounded: past emergency_cut_max the runners are back on min_budget's shares"
reset; : > "$FX/lbusy"; printf 'emergency_cut_max=10\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; gov tick >/dev/null
echo 2 > "$FX/pressure"; samp
t_eq "(setup) heat cuts harbor-linux to 0.5" 500000000 "$(cat "$FX/nano")"
tick 9
t_eq "at 9s the cut holds" 500000000 "$(cat "$FX/nano")"
tick 1
t_eq "at 10s it is over: harbor-linux has min_budget (2)" 2 "$(cpus)"
t_eq "...though the emergency itself holds" 1 "$(st emerg_applied)"
t_eq "...and the budget stays at its floor" 2 "$(st budget)"
t_has "...in one line that says why" "$(tail -1 "$CACHE/checks.log")" "the cut ends"
rm -f "$FX/pressure"; clear_out; echo 2 > "$FX/pressure"; samp
t_eq "a new emergency cuts again" 500000000 "$(cat "$FX/nano")"
rm -f "$FX/pressure"; clear_out
reset; : > "$FX/lbusy"; printf 'emergency_cut_max=0\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; gov tick >/dev/null
echo 2 > "$FX/pressure"; for _n in 1 2 3 4 5 6 7 8 9 10 11 12 13; do samp 50; done; tick 1   # 650s, each sample fresh
t_eq "(setup) past 600s the emergency still holds" 1 "$(st emerg_applied)"
t_eq "emergency_cut_max=0 keeps the cut for the whole emergency" 500000000 "$(cat "$FX/nano")"
rm -f "$FX/pressure"; clear_out

t_section "rung (c) under memory thrash: the kernel's CPU is not CI's, so the caps stay and the holder is named"
reset; : > "$FX/lbusy"; gov tick >/dev/null
echo 99 > "$FX/cpu"; echo 70 > "$FX/sys"; echo 2 > "$FX/mem"; samp; samp
t_eq "a spike that is 70% kernel, memory pressure 2, is an emergency" 1 "$(ek on)"
t_eq "...of kind thrash" thrash "$(ek kind)"
t_has "...its why names the largest memory holder" "$(ek why)" "largest memory: fseventsd 35G"
t_eq "harbor-linux keeps its budget cap (2), not 0.5" 2 "$(cpus)"
clear_out; rm -f "$FX/sys"
reset; : > "$FX/lbusy"; printf 'linux_thrash_cpus=1\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; gov tick >/dev/null
echo 99 > "$FX/cpu"; echo 70 > "$FX/sys"; echo 2 > "$FX/mem"; samp; samp
t_eq "linux_thrash_cpus=1 sets the thrash cap" 1 "$(cpus)"
clear_out; rm -f "$FX/sys"
reset; : > "$FX/lbusy"; gov tick >/dev/null
echo 99 > "$FX/cpu"; echo 30 > "$FX/sys"; samp; samp
t_eq "control: a spike that is 30% kernel is a cpu emergency" cpu "$(ek kind)"
t_eq "...and harbor-linux goes to 0.5" 500000000 "$(cat "$FX/nano")"
clear_out; rm -f "$FX/sys"
reset; : > "$FX/lbusy"; gov tick >/dev/null
echo 99 > "$FX/cpu"; echo 70 > "$FX/sys"; samp; samp
t_eq "control: 70% kernel with no memory pressure (the VM's own CPU) is a cpu emergency" cpu "$(ek kind)"
t_eq "...and harbor-linux goes to 0.5" 500000000 "$(cat "$FX/nano")"
clear_out; rm -f "$FX/sys"

t_section "rung (d): a busy Mac job to darwin background, never other-mac's, back after"
reset; printf '%s\n%s\n%s\n%s\n' "$MACL" "$GTML" "$MACW" "$GTMW" > "$FX/procs"; gov tick >/dev/null
echo 4 > "$FX/mem"; samp
t_has "harbor-mac's Runner.Worker is moved with taskpolicy -b" "$(cat "$FX/taskpolicy.log")" "-b -p 80001"
t_hasnt "other-mac's is never touched" "$(cat "$FX/taskpolicy.log")" "80002"
t_eq "nothing was stopped or started" 0 "$(nsvc s)"
clear_out
t_has "after recovery it is moved back with taskpolicy -B" "$(cat "$FX/taskpolicy.log")" "-B -p 80001"
reset; printf '%s\n%s\n' "$MACL" "$MACW" > "$FX/procs"; gov tick >/dev/null; samp
t_eq "control: no emergency, no taskpolicy" no "$([ -f "$FX/taskpolicy.log" ] && echo yes || echo no)"

t_section "recovery has hysteresis: clear_secs with no hot sample, then the slow raise"
reset; gov tick >/dev/null; echo 4 > "$FX/mem"; samp; echo 1 > "$FX/mem"
samp 3; samp 50
t_eq "50s clear: still on" 1 "$(ek on)"
echo 99 > "$FX/cpu"; samp 3; echo 10 > "$FX/cpu"
t_eq "a single hot CPU sample (short of spike_samples) keeps it on" 1 "$(ek on)"
samp 3; samp 57
t_eq "...and restarted the clock: 57s after it, still on" 1 "$(ek on)"
samp 3
t_eq "60s clear: over" 0 "$(ek on)"
t_eq "the budget stays at the floor on the way out" 2 "$(st budget)"
tick 60
t_eq "60s after: the raise still waits (raise_interval 120)" 2 "$(st budget)"
tick 60
t_eq "120s after: the slow raise resumes" 4 "$(st budget)"

t_section "emergency: one line in, one line out, nothing per sample"
reset; gov tick >/dev/null; N0="$(nlog)"; echo 4 > "$FX/mem"; samp
t_eq "entering is one line" $((N0 + 1)) "$(nlog)"
samp; samp; tick 30; tick 30
t_eq "samples and ticks during it add none" $((N0 + 1)) "$(nlog)"
clear_out
t_eq "leaving is one more" $((N0 + 2)) "$(nlog)"
t_has "...that says so" "$(tail -1 "$CACHE/checks.log")" "emergency over"

t_section "a dead sampler cannot hold an emergency"
reset; : > "$FX/lbusy"; gov tick >/dev/null; slot_up; echo 4 > "$FX/mem"; samp
tick 120
t_eq "a sample 120s old counts as clear: the slot is continued" no "$(stopped "$KID")"
t_eq "...and harbor-linux is off its emergency floor" 2 "$(cpus)"
slot_down

t_section "emergency --dry-run decides and does nothing"
reset; gov tick >/dev/null; slot_up; echo 4 > "$FX/mem"
O="$(HARBOR_TEST_NOW="$((AT + 3))" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" sample --dry-run 2>&1)"
t_has "it says it is an emergency" "$O" "emergency 1 (memory pressure level 4)"
t_has "...and what it would stop" "$O" "would: SIGSTOP local slot processes"
t_eq "...and stops nothing" no "$(stopped "$KID")"
t_eq "...nor writes the sampler's state" no "$([ -f "$SD/emergency" ] && echo yes || echo no)"
slot_down

t_section "the statusline cache says emergency"
reset; gov tick >/dev/null; echo 4 > "$FX/mem"; samp
t_eq "emergency is true in the cache" true "$(jq -r .emergency "$CACHE/ci-governor.json")"


# ── events: nothing runs on a timer ────────────────────────────────────────────────────────────
LST=""
listen_up() {
  printf 'sample_interval=0.2\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"
  rm -f "$FX/notify.waiting"
  HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" listen >/dev/null 2>&1 & LST=$!
  _i=0; while [ ! -f "$SD/state" ] && [ "$_i" -lt 50 ]; do sleep 0.1; _i=$((_i + 1)); done
  _i=0; while [ ! -f "$FX/notify.waiting" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done   # it is LISTENING
}
listen_down() { kill -TERM "$LST" 2>/dev/null; wait "$LST" 2>/dev/null; }   # the listener alone, as its own exit must clean up
sampler_down() { _sp="$(awk '{print $1}' "$SD/sampler" 2>/dev/null)"; [ -z "$_sp" ] || kill "$_sp" 2>/dev/null; }
until_eq() { # <want> <cmd…> — up to 5s for <cmd> to print <want>; prints what it last printed
  _w="$1"; shift; _i=0
  while [ "$("$@")" != "$_w" ] && [ "$_i" -lt 25 ]; do sleep 0.2; _i=$((_i + 1)); done; "$@"
}
sampler_alive() { _sp="$(awk '{print $1}' "$SD/sampler" 2>/dev/null)"; [ -n "$_sp" ] && kill -0 "$_sp" 2>/dev/null && echo yes || echo no; }
niostat() { if [ -f "$FX/iostat.calls" ]; then wc -l < "$FX/iostat.calls" | tr -d ' '; else echo 0; fi; }

t_section "events: the listener decides once at start, then waits"
reset; listen_up
t_eq "it made its first decision" 4 "$(st budget)"
N0="$(niostat)"; sleep 2
t_eq "an idle box: no sample in 2s (nothing is polled)" "$N0" "$(niostat)"
t_eq "...and no sampler" no "$(sampler_alive)"
listen_down; sampler_down

t_section "events: a container job hook's trigger line reaches a decision"
reset; listen_up
t_eq "(setup) harbor-linux idle at its floor of 1 before the event" 1 "$(cpus)"
printf '%s\n%s\n%s\n' "$MACL" "$GTML" "$GTMW" > "$FX/procs"; : > "$FX/lbusy"
echo "1790000000 job-started" >> "$FX/trigger"
t_eq "the trigger line woke it: harbor-linux busy, a other-mac job holds 2, so 2 of 4" 2 "$(until_eq 2 cpus)"
t_eq "cores are held, so the sampler runs" yes "$(until_eq yes sampler_alive)"
printf '%s\n%s\n' "$MACL" "$GTML" > "$FX/procs"; rm -f "$FX/lbusy"; echo "1790000001 job-completed" >> "$FX/trigger"
t_eq "the completed line: nothing held, the sampler exits" no "$(until_eq no sampler_alive)"
t_eq "...and harbor-linux is back at its floor" 1 "$(until_eq 1 cpus)"
listen_down; sampler_down

t_section "events: a container job line is published on the bus as ci.job.start / ci.job.done (harbor#1367)"
export HARBOR_EVENT_DIR="$FX/bus"; reset; listen_up; sleep 1   # tail -n0 -f reads only what lands after it opens
busn() { cat "$FX/bus"/*.jsonl 2>/dev/null | grep -c "\"kind\":\"ci.job.$1\",\"subject\":\"acme/widgets:41:test\""; }
printf '%s\n' "1790000002 41 test start acme/widgets" "1790000003 41 test done acme/widgets" "1790000004 job-completed" \
  "1790000005 41 test done not-a-repo" "1790000006 41 te;st done acme/widgets" >> "$FX/trigger"
t_eq "a start line becomes ci.job.start, subject <owner/repo>:<run>:<job>" 1 "$(until_eq 1 busn start)"
t_eq "...a done line ci.job.done" 1 "$(until_eq 1 busn done)"
sleep 1
t_eq "an old three-field line, a repo with no owner and an odd job name publish nothing" 2 "$(cat "$FX/bus"/*.jsonl | grep -c '"kind":"ci\.job')"
listen_down; sampler_down; unset HARBOR_EVENT_DIR

t_section "events: a host job hook's notification reaches a decision"
reset; : > "$FX/lbusy"; listen_up
printf '%s\n%s\n%s\n' "$MACL" "$GTML" "$MACW" > "$FX/procs"
notifyutil -p com.harbor.ci-governor.event
t_eq "a harbor-mac job (2 cores) is counted: harbor-linux cut to 2" 2 "$(until_eq 2 cpus)"
listen_down; sampler_down

t_section "events: an OS pressure notification reaches a decision"
reset; listen_up
echo 4 > "$FX/mem"; notifyutil -p com.apple.system.memorystatus
t_eq "the memorystatus post makes it read the pressure level: emergency" 1 "$(until_eq 1 ek on)"
t_eq "...with the budget at its floor" 2 "$(until_eq 2 st budget)"
t_eq "an emergency keeps the sampler running, for the recovery" yes "$(until_eq yes sampler_alive)"
listen_down; sampler_down
reset; listen_up
echo 4 > "$FX/mem"; notifyutil -p com.apple.system.thermalpressurelevel
t_eq "the thermal key wakes it too" 1 "$(until_eq 1 ek on)"
listen_down; sampler_down

t_section "events: a local run is a held core, released when it ends"
reset; listen_up; slot_up
t_eq "the run's post started the sampler" yes "$(until_eq yes sampler_alive)"
slot_down
t_eq "its exit posted again: the sampler is gone" no "$(until_eq no sampler_alive)"
listen_down; sampler_down

t_section "events: the listener told to stop undoes the ladder first"
reset; listen_up; slot_up
echo 4 > "$FX/mem"; notifyutil -p com.apple.system.memorystatus
t_eq "(setup) the emergency stopped the slot" yes "$(until_eq yes stopped "$KID")"
listen_down
t_eq "launchctl bootout's SIGTERM: the slot is continued" no "$(until_eq no stopped "$KID")"
t_eq "...and it stopped the sampler too" no "$(until_eq no sampler_alive)"
sampler_down; slot_down

t_section "the job hook: a line through the mount, a post on the host, and never a failed job"
reset; mkdir -p "$FX/events"
HARBOR_CI_GOVERNOR_EVENTS="$FX/events" GITHUB_JOB=build sh "$T_ROOT/bin/ci-governor-hook.sh"; RC=$?
t_has "inside the container it appends to the mounted trigger" "$(cat "$FX/events/trigger")" " build"
t_has "on the host it posts the governor's event" "$(cat "$FX/posts")" "com.harbor.ci-governor.event"
t_eq "it exits 0" 0 "$RC"
hk() { HARBOR_CI_GOVERNOR_EVENTS="$FX/events" GITHUB_RUN_ID=41 GITHUB_JOB=test GITHUB_REPOSITORY=acme/widgets RUNNER_NAME="$1" sh "$T_ROOT/bin/ci-governor-hook.sh"; tail -n1 "$FX/events/trigger" | cut -d' ' -f2-; }
t_eq "a job's first call is its start, with run, job and repo (harbor#1367)" "41 test start acme/widgets" "$(hk r1)"
t_eq "...a matrix leg on another runner starts on its own" "41 test start acme/widgets" "$(hk r2)"
t_eq "...the same runner's second call is its done" "41 test done acme/widgets" "$(hk r1)"
t_eq "...and the marker is gone, so its next job starts again" "41 test start acme/widgets" "$(hk r1)"
mkdir -p "$FX/hostbus" "$FX/hoststate"
HARBOR_CI_GOVERNOR_EVENTS="$FX/nomount" HARBOR_EVENT_DIR="$FX/hostbus" XDG_STATE_HOME="$FX/hoststate" GITHUB_RUN_ID=42 GITHUB_JOB=build GITHUB_REPOSITORY=acme/widgets RUNNER_NAME=mac sh "$T_ROOT/bin/ci-governor-hook.sh"
t_has "on a host runner (no mount) it emits ci.job.start to the bus itself" "$(cat "$FX/hostbus"/*.jsonl)" '"kind":"ci.job.start","subject":"acme/widgets:42:build"'
chmod 0500 "$FX/events"; HARBOR_CI_GOVERNOR_EVENTS="$FX/events" PATH="/bin" /bin/sh "$T_ROOT/bin/ci-governor-hook.sh"; RC=$?
chmod 0700 "$FX/events"
t_eq "an unwritable mount and no notifyutil still exit 0: the job is never failed for it" 0 "$RC"

# The container outlives its jobs: a fixed /tmp path one job left failed the next (uv venv /tmp/smoke-venv).
# Every call here aims the clear at a fixture: in harbor's own CI container an unaimed one emptied the pool's /tmp.
: > "$FX/dockerenv"
tmpfix() { rm -rf "$TR"; TR="$FX/tmproot"; mkdir -p "$TR/smoke-venv/bin"; : > "$TR/gitleaks.tmp"; ln -s /nonexistent "$TR/link"; mkfifo "$TR/clr-debug-pipe"; }
tmpfix; env -u HARBOR_CI_GOVERNOR_EVENTS HARBOR_CI_GOVERNOR_DOCKERENV="$FX/dockerenv" HARBOR_CI_GOVERNOR_TEMPORARY_ROOT="$TR" sh "$T_ROOT/bin/ci-governor-hook.sh"; RC=$?
t_eq "as the runner wires it in a container, it empties /tmp of the last job's files, dirs and links" "clr-debug-pipe" "$(ls "$TR")"
t_eq "...keeps the runner's live pipe, and still exits 0" 0 "$RC"
tmpfix; HARBOR_CI_GOVERNOR_EVENTS="$FX/events" HARBOR_CI_GOVERNOR_DOCKERENV="$FX/dockerenv" HARBOR_CI_GOVERNOR_TEMPORARY_ROOT="$TR" sh "$T_ROOT/bin/ci-governor-hook.sh"
t_eq "a suite calling it in a container (HARBOR_CI_GOVERNOR_EVENTS set) clears nothing (harbor#1072)" 4 "$(ls "$TR" | wc -l | tr -d ' ')"
tmpfix; env -u HARBOR_CI_GOVERNOR_EVENTS HARBOR_CI_GOVERNOR_DOCKERENV="$FX/no-dockerenv" HARBOR_CI_GOVERNOR_TEMPORARY_ROOT="$TR" sh "$T_ROOT/bin/ci-governor-hook.sh"
t_eq "on the host (no /.dockerenv) it clears nothing" 4 "$(ls "$TR" | wc -l | tr -d ' ')"

# ── wiring: the two local suite entries wait for a slot, visibly ────────────────────────────────
# A fixture repo with the real hook, run.sh and governor; one live holder of the only slot.
full_box() {
  reset; gov tick >/dev/null; printf 'slots=1\nat=%s\n' "$(date +%s)" >> "$SD/state"
  sleep 30 & HOLDER=$!
  printf '%s\n%s\nholder\n' "$HOLDER" "$(LC_ALL=C ps -o lstart= -p "$HOLDER" | tr -s ' ')" > "$SD/slots/$HOLDER"
  printf 'run_deadline=1\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"
}
FR="$T_TMP/fr"
mkdir -p "$FR/bin" "$FR/hooks" "$FR/tests/lib" "$FR/tests/x" "$FR/contracts"
cp "$T_ROOT/hooks/pre-push" "$T_ROOT/hooks/lib.sh" "$FR/hooks/"
cp "$T_ROOT/bin/ci-governor.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/test-suite-run.sh" "$FR/bin/"
cp "$T_ROOT/tests/lib/run.sh" "$T_ROOT/tests/lib/core.sh" "$FR/tests/lib/"
: > "$FR/bin/test-suite-select.sh"
printf '#!/bin/sh\nexit 0\n' > "$FR/bin/lint-conventions.sh"
printf '#!/bin/sh\necho "x-test: 1 passed, 0 failed"\n' > "$FR/tests/x/x-test.sh"
printf 'tests/x/x-test.sh\n' > "$FR/contracts/suites.txt"
git init -q -b main "$FR" >/dev/null 2>&1
( cd "$FR" && git add -A && git -c user.email=t@t.invalid -c user.name=t commit -q -m base ) >/dev/null 2>&1

t_section "the sampler: CPU and memory every sample, the slow reads every slow_every (harbor#1633)"
ncalls() { if [ -f "$FX/$1.calls" ]; then wc -l < "$FX/$1.calls" | tr -d ' '; else echo 0; fi; }
reset; gov tick >/dev/null; slot_up; gov tick >/dev/null
printf 'sample_interval=0.2\nslow_every=3\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"
I0="$(niostat)"; P0="$(ncalls pmset)"; R0="$(ncalls ioreg)"
HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" sampler >/dev/null 2>&1 & W=$!
_i=0; while [ $(( $(niostat) - I0 )) -lt 7 ] && [ "$_i" -lt 50 ]; do sleep 0.2; _i=$((_i + 1)); done
printf 'Thermal warning level set to 2.\n' > "$FX/therm"
t_eq "a thermal warning that starts mid-run is still seen" 1 "$(until_eq 1 ek on)"
kill -TERM "$W"; wait "$W" 2>/dev/null
NI=$(( $(niostat) - I0 )); NP=$(( $(ncalls pmset) - P0 )); NR=$(( $(ncalls ioreg) - R0 ))
t_eq "(setup) the sampler ran at least 7 samples" yes "$([ "$NI" -ge 7 ] && echo yes || echo "no: $NI")"
t_eq "pmset is read on about one sample in 3, and more than once" yes "$([ "$NP" -ge 2 ] && [ $(( NP * 2 )) -le "$NI" ] && echo yes || echo "no: $NP of $NI")"
t_eq "...and ioreg too" yes "$([ "$NR" -ge 2 ] && [ $(( NR * 2 )) -le "$NI" ] && echo yes || echo "no: $NR of $NI")"
rm -f "$FX/therm"; slot_down

t_section "wiring: hooks/pre-push takes a slot per check in FULL mode"
full_box
O="$(cd "$FR" && printf '' | HARBOR_GATE_PREPUSH_FULL=1 HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_GOVERNOR_POLL=0.2 sh hooks/pre-push 2>&1)"; RC=$?
t_has "the linter waited for the only slot, and said so" "$O" "waiting for a CPU slot: 1 of 1 in use"
t_has "...on its own line, not inside the hook's run line" "$O" "run   lint-conventions.sh
ci-governor: waiting"
t_eq "...and the push was not refused for it" 0 "$RC"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null

t_section "wiring: bin/test-suite-run.sh takes a slot per suite"
full_box
O="$(HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_GOVERNOR_POLL=0.2 sh "$FR/bin/test-suite-run.sh" -j 1 tests/x/x-test.sh 2>&1)"; RC=$?
t_has "the suite waited for the only slot, and said so" "$O" "waiting for a CPU slot: 1 of 1 in use"
t_eq "...then passed" 0 "$RC"
t_hasnt "...and the wait is not in the suite's verdict" "$O" "FAIL"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null

t_section "wiring: just test (tests/lib/run.sh) takes a slot per suite"
full_box
O="$(HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_GOVERNOR_POLL=0.2 sh "$FR/tests/lib/run.sh" 2>&1)"; RC=$?
t_has "the suite waited for the only slot, and said so" "$O" "waiting for a CPU slot: 1 of 1 in use"
t_has "...then ran, its summary read from the log --out wrote" "$O" "harbor: 1 passed, 0 failed"
t_eq "...and run.sh exits 0" 0 "$RC"
kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null

t_done
