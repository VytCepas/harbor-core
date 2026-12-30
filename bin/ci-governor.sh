#!/usr/bin/env sh
# ci-governor.sh (harbor#1032) — a CPU-core budget that every CI job and local suite run on this Mac goes through.
#
#   sh ci-governor.sh listen                 what launchd keeps alive: blocks on events, never on a timer
#   sh ci-governor.sh event [what]           one decision (a tick), and the sampler started if cores are held
#   sh ci-governor.sh sampler                the emergency sampler: runs only while CI or a local slot holds cores
#   sh ci-governor.sh tick [--dry-run]       one idempotent control step; --dry-run prints what it would do, writes nothing
#   sh ci-governor.sh sample [--dry-run]     one fast emergency sample; a tick follows when the emergency state flips
#   sh ci-governor.sh resume                 undo every emergency rung now (SIGCONT, priority back); listen does it on exit
#   sh ci-governor.sh status                 the signals, the budget, the runners and the local slots
#   sh ci-governor.sh run [--out F] -- <cmd> run <cmd> once a local CPU slot is free, waiting with a message and
#                                            a deadline; --out sends <cmd>'s output to F, the waits stay on stderr
#                                            (--cost <CPU-seconds>: a small one waits 20 s at most; --first: a push)
#   sh ci-governor.sh admit <name> -- <cmd>  a background job: run <cmd> now, or skip it while the box is loaded
#   sh ci-governor.sh vm [resize]            the Colima VM against its held size; resize restarts it, only while idle
#   sh ci-governor.sh prune [--dry-run]      docker build cache over 7 days, dangling images, the uv cache
#   sh ci-governor.sh idle                   the runners' idle clock: one sleeper, started by a tick that sees them idle
#
# platform: macOS-only — it budgets a Mac's cores through launchd, `pmset -g therm` and `notifyutil` events; the *-linux runner containers it throttles are reached through docker, not run on Linux (harbor#618).
#
# JOBS RUN AT NORMAL PRIORITY AND FULL CLOCK; THIS DECIDES HOW MANY CORES CI MAY HOLD. Measured 2026-10-04:
# runners at launchd ProcessType=Background (E-cores only, throttled) made every CI job 2-3x slower. A quota
# on parallelism keeps the box responsive without that cost.
#
# THE POLICY. Defaults below; each is a key=value line in $CLAUDE_CONFIG_DIR/.harbor-ci-governor.
#   budget = active_budget (4) while the user is active, idle_budget (8) after idle_after (600) seconds with
#   no keyboard or mouse. A 1-min load above load_ceiling (8) halves it at once, never below min_budget (2),
#   and again at most every cut_interval (60) seconds, because the load average lags the cut it already
#   caused. A fall in the target (the user is back) applies at once. A RISE waits raise_interval (120)
#   seconds since the last change and a load under raise_below (6), and climbs raise_step (2) at a time.
#
# APPLIED BY. `docker update --cpus` on each Linux runner container (live: a running job slows, never dies),
# capped at the Colima VM's CPUs. The containers are linux_runners if listed, else DISCOVERED each tick by one
# `docker ps`: every running one named *-linux or *-linux-<N> whose image is the actions runner's (harbor#1060; harbor-linux-2 is the second
# governance runner). A gate runner (harbor-gate, harbor#1286) is not *-linux: never discovered, never moved; it keeps the cpus it was made with.
# PRIORITY CLASSES (harbor#1060). low_priority (harbor-linux and the fleet's and yard's <repo>-linux, their ids from the
# registry: harbor, Fleet, Yard; a listed name's numbered twin, harbor-linux-2, is low too, so a second runner is never unmanaged) yields to every other container. Per tick: each busy normal container gets an even share
# of the budget less linux_min (1) for each busy low one; busy low ones split what is left, never under
# linux_min; an idle one sits at linux_min. NORMAL_MIN (normal_min, 2): a busy normal container never gets fewer
# than normal_min cpus however many are busy (measured: with several busy at budget 4 the even share was ~1 and
# a perf-budget test failed only for that); still capped at the Colima VM's cpus. When busy-normal x normal_min
# exceeds the budget, normal_min WINS over the even share: the box is oversubscribed on purpose (--cpus is a
# cap, not a reservation, and the kernel shares what is really there), and low ones still keep linux_min, never
# less; a lifted low job leaves each busy normal one its normal_min first. normal_min=1 is the plain even share. A normal job starting cuts a busy low one on that tick, cuts before
# raises, and its end restores it.
# A managed host runner (mac_runners, none by default) is stopped only when the budget leaves no room for one
# more job AND it is idle both here (no Runner.Worker) and on GitHub AND no macOS job is queued there
# (liveness beats the budget; an unreadable answer parks and is logged); it is started again only if this
# governor stopped it, so a runner the operator stopped stays stopped. Any other runner's busy Worker on this
# host (other-mac, or harbor-mac when unmanaged) is counted at job_cores (2) and never managed.
#
# LOCAL SLOTS = budget minus the cores CI holds, at least 1. `run` takes one per command; a slot whose pid
# died (or was reused) is reclaimed. With no state dir (a CI container, a box that never ran `tick`), under
# GitHub Actions, or nested inside another slot, `run` just runs the command. At the deadline it runs anyway
# and says so: this is a throttle, not a gate.
# THE QUEUE (harbor#1877). `run --cost` under small_cost (30; 0 = off) CPU-seconds waits small_wait (20) s at most, then runs uncounted. A waiting `run --first`
# (a push: its login expires) keeps a marker first.<pid> fresh, and any other command leaves it a free slot for first_yield (60) s of
# its own wait at most; a marker of a dead pid, or 30 s old, holds nobody. The wait is said in full once, then every say_every (300) s.
#
# EVENT-DRIVEN: AN IDLE BOX IS NEVER SAMPLED. `listen` blocks on two streams and wakes only when one speaks (the one timer
# is the idle sleeper, IDLE RUNNERS below: while every runner sits idle it reads one file every 300 s, and it exits when they work or go off):
#   - `notifyutil -w` on com.harbor.ci-governor.event (posted by a host runner's job hook, bin/ci-governor-hook.sh,
#     and by `run` on every slot taken and given back) and on the OS keys com.apple.system.thermalpressurelevel,
#     com.apple.system.memorystatus and kern.memorystatus_level. A user cannot post those three (measured: the
#     post returns 0 and nothing arrives), and which of them fires on a real pressure change is UNMEASURED here
#     (simulating pressure needs root); each wake reads the sysctl and pmset, which are measured, not the key.
#   - `tail -f` on trigger_file (~/runners/harbor-linux/events/trigger, the host's own wake line and any container
#     made before harbor#1895) and on events.d/<container>/trigger beside it, one folder a container, which mounts
#     events dir at /gov-events, and its job hook appends a line through the bind mount. tail -f waits on
#     kqueue; a container write reached it in under 100 ms (2026-10-04). Content is ignored: a line only means
#     "decide again".
# Each wake is one tick (budget, caps, parking), then the sampler if anything holds cores. There is no event for
# the user going idle, so HIDIdleTime is read when something else wakes the governor.
#
# THE LIMIT, PLAINLY: a CPU spike from an unrelated process has no kernel event. It is seen only while the
# sampler runs, and the sampler runs only while CI or a local slot holds cores (or an emergency is on) — which
# is the only time the governor has anything to throttle. On a box holding nothing, a spike is not seen at all,
# and costs nothing.
#
# EMERGENCY (a spike the load average would show 30-90s late). The sampler samples every sample_interval (2) s
# plus iostat's 1s, and the slow reads (the user's idle time, the thermal state) every slow_every (5) samples (harbor#1633):
# CPU busy over that second at or above cpu_emergency (95) % on spike_samples (2) samples
# in a row while the user is active (idle, CI is meant to fill the box), memory pressure at or above
# mem_emergency (4, critical; kern.memorystatus_vm_pressure_level), or a recorded thermal or performance warning
# level or a CPU speed limit under thermal_speed_min (90) % (`pmset -g therm`), or the OS thermal pressure level
# (`notifyutil -g com.apple.system.thermalpressurelevel`: 0 nominal, 1 moderate, 2 heavy, 3 trapping, 4 sleeping) at or over
# thermal_pressure_min (2; 0 = off), the last three on one sample. On Apple silicon pmset records nothing while the chip throttles
# (2026-12-07, M5 Air: pmset none, pressure 2, P-cores capped at 3072 of 4464 MHz), so the pressure key is the one that sees it. The
# ladder, each rung undone on recovery and the whole change one log line: (a) budget to min_budget at once;
# (b) SIGSTOP every process under a local `run` slot, SIGCONT after, and at most stop_max (300) s;
# (c) every Linux runner to linux_emergency_cpus (0.5), for at most emergency_cut_max (600) s (0 = no limit): one that outlasts
# the cut is not CI's doing, so the runners go back to min_budget's shares (harbor#1032, a 241 min cut 2026-12-09) — but a CPU spike whose kernel (iostat sy) share of busy is at or
# over thrash_sys_share (60) % with memory pressure at mem_warn (2) or over is MEMORY THRASH (2026-12-04: 68% sys, swap 37/38 GB, fseventsd at 35 GB): its why names
# the largest memory holder, and rung (c) keeps the caps unless linux_thrash_cpus (0 = keep) sets one; (d) a busy managed Mac job's Runner.Worker tree to
# darwin background (`taskpolicy -b -p`), `taskpolicy -B` after. No job is killed; `docker pause` is not used
# (a paused runner sends GitHub no heartbeat, and how long GitHub waits is unmeasured). Recovery needs
# clear_secs (60) with no hot sample, then the slow raise above. A sample over 60s old counts as clear.
#
# THE BOX BEYOND CORES (harbor#1630). This is the one budget owner on the box; what else it holds:
#   BACKGROUND JOBS. An interval poller re-execs itself through `admit <name> -- <cmd>`: it is skipped while the 1-min
#   load is over load_ceiling, memory pressure is at mem_warn (2) or over, available memory (kern.memorystatus_level)
#   is at or under mem_avail_min (15) %, or an emergency is on; a job skipped admit_max_defer (1800) s runs anyway, so a
#   loaded box still refreshes. One log line when a streak starts and one when it ends. Wired: status.fleet-snapshot
#   (measured 2026-11-26: 187 spawns in 25 s, its run outlasting its 300 s interval). Not wired on purpose: status.network
#   and alert.probe protect (a metered link, an alarm), the root audit collector is not this user's, and the calendar
#   jobs run once a day, where a skip loses the day.
#   MEMORY. The same two memory signals make `run` give out one local slot at a time.
#   THE VM. colima_cpus and colima_memory (GiB) hold the Colima VM's size; `vm resize` restarts it to that size only
#   when every runner is idle, no slot is taken and no emergency is on. colima_auto=1 lets an idle tick do it, at most
#   once a vm_retry (3600) s. Off by default: a restart cuts a job that starts in the seconds between check and stop.
#   THE DISK. prune_every (seconds, 0 = off) lets an idle tick run `prune`. On, it is a recurring job: the operator's yes.
#   IDLE RUNNERS (operator decision 2026-12-05: the VM held 6.9 GB idle). A tick that sees every Linux runner idle, no
#   core held, no emergency and no `harbor runners down` stamp starts a clock (state file runners_idle_since) and one
#   sleeper (`idle`); any tick that sees work clears the clock. The sleeper wakes at most every 300 s (one `cat`), and
#   once the clock passes the runners' own `idle-down` minutes (.harbor-ci-runners, default 30, 0 = off) it probes again
#   and runs `ci-runners.sh down --apply`, which itself refuses a busy runner. Stop only: starting is `ci-runners.sh up --apply`,
#   which its standby tick runs once when a job waits over 120 s (operator decision 2026-12-07; `auto-up 0` in .harbor-ci-runners
#   turns that off). runners_auto_down=0 here turns this off.
#
# OUTPUT. One `[check:ci.governor]` line in cache/checks.log per change of budget or runner state, never per
# tick; cache/ci-governor.json for the statusline. POSIX sh; docker, gh, ioreg, sysctl, pgrep, iostat, pmset,
# notifyutil, taskpolicy from PATH.
set -eu
GOV_DIR="${HARBOR_CI_GOVERNOR_DIR:-${HARBOR_SCOPE_CACHE_DIR:-$HOME/.claude/cache}/ci-governor}"
# The slots alone live outside ~/.claude, so a confined `run` can take one (harbor#1032: in the sandbox every run went
# slotless). The pid files the unconfined listener signals stay in GOV_DIR, which the confinement cannot write.
# A scoped cache or an explicit dir keeps the slots beside the state, as a test needs.
if [ -n "${HARBOR_CI_GOVERNOR_DIR:-}${HARBOR_SCOPE_CACHE_DIR:-}" ]; then SLOT_BASE="$GOV_DIR"; else SLOT_BASE="$HOME/.local/state/harbor/ci-governor"; fi
# `run` with nothing to govern is a plain exec, before any config is read: every CI suite passes through here.
if [ "${1:-}" = run ] && { [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${HARBOR_CI_GOVERNOR_SLOT:-}" ] \
     || [ ! -d "$GOV_DIR" ]; }; then
  shift; _o=""
  while [ $# -gt 0 ]; do case "$1" in
    --out) _o="${2:-}"; shift; [ $# -eq 0 ] || shift ;;
    --cost) shift; [ $# -eq 0 ] || shift ;;
    --first) shift ;;
    --) shift; break ;;
    *) break ;;
  esac; done
  if [ $# -gt 0 ]; then if [ -n "$_o" ]; then exec "$@" > "$_o" 2>&1; else exec "$@"; fi; fi
  set -- run
fi
# `admit` sits on the interval pollers' path, so it is decided here from three sysctls and ONE config read, before the
# policy block below (about 40 forks). See BACKGROUND JOBS above. Exit: <cmd>'s own, 0 when skipped, 2 usage.
if [ "${1:-}" = admit ]; then
  shift; _an="${1:-}"; [ $# -eq 0 ] || shift; [ "${1:-}" != -- ] || shift
  case "$_an" in ''|-*|*[!A-Za-z0-9._-]*) echo "ci-governor: usage: admit <name> -- <cmd…>" >&2; exit 2 ;; esac
  [ $# -gt 0 ] || { echo "ci-governor: admit $_an needs a command after --" >&2; exit 2; }
  _ad="$GOV_DIR"
  HARBOR_CI_GOVERNOR_ADMITTED=1; export HARBOR_CI_GOVERNOR_ADMITTED
  { [ -z "${GITHUB_ACTIONS:-}" ] && [ -d "$_ad" ]; } || exec "$@"   # nothing governs here: just run
  _an_c="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.harbor-ci-governor"
  _an_k="$(awk -F= '{ gsub(/[ \t]/, "") } $2 ~ /^[0-9]+(\.[0-9]+)?$/ { v[$1] = $2 }
    END { printf "%s %s %s %s", ("load_ceiling" in v) ? v["load_ceiling"] : 8, ("mem_warn" in v) ? v["mem_warn"] : 2,
        ("mem_avail_min" in v) ? v["mem_avail_min"] : 15, ("admit_max_defer" in v) ? v["admit_max_defer"] : 1800 }' "$_an_c" 2>/dev/null || echo "8 2 15 1800")"
  case "${HARBOR_TEST_NOW:-}" in ''|*[!0-9]*) _an_now="$(date +%s)" ;; *) _an_now="$HARBOR_TEST_NOW" ;; esac
  _an_why="$(awk -v k="$_an_k" \
      -v la="$(sysctl -n vm.loadavg 2>/dev/null | awk '{ gsub(/[{}]/, ""); print $1 }')" \
      -v mem="$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null)" \
      -v avail="$(sysctl -n kern.memorystatus_level 2>/dev/null)" 'BEGIN {
    split(k, c, " "); w = ""
    if (la ~ /^[0-9.]+$/ && la + 0 > c[1] + 0) w = "load " la " over " c[1]
    if (mem ~ /^[0-9]+$/ && mem + 0 >= c[2] + 0) w = w (w == "" ? "" : ", ") "memory pressure level " mem
    if (avail ~ /^[0-9]+$/ && avail + 0 <= c[3] + 0) w = w (w == "" ? "" : ", ") "memory available " avail "%"
    print w }')"
  # An emergency the sampler holds (a sample under 60s old) is a reason too.
  _an_em="$(awk -F= -v now="$_an_now" '$1 == "on" { on = $2 } $1 == "sampled_at" { at = $2 } $1 == "why" { w = $2 }
    END { if (on == 1 && now - at <= 60) print "emergency" (w == "" ? "" : ": " w) }' "$_ad/emergency" 2>/dev/null || :)"
  [ -z "$_an_em" ] || _an_why="${_an_why:+$_an_why, }$_an_em"
  _an_f="$_ad/admit/$_an"; mkdir -p "$_ad/admit" 2>/dev/null || :
  _an_since="$(awk -F= '$1 == "since" { print $2 }' "$_an_f" 2>/dev/null || :)"; case "$_an_since" in ''|*[!0-9]*) _an_since="" ;; esac
  _an_n="$(awk -F= '$1 == "skips" { print $2 }' "$_an_f" 2>/dev/null || :)"; case "$_an_n" in ''|*[!0-9]*) _an_n=0 ;; esac
  _an_max="${_an_k##* }"; _an_max="${_an_max%%.*}"
  _an_log() { printf '[check:ci.governor] %s %s\n' "$(date -u -r "$_an_now" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" \
    >> "${HARBOR_SCOPE_CACHE_DIR:-$HOME/.claude/cache}/checks.log" 2>/dev/null || :; }
  if [ -n "$_an_why" ] && { [ -z "$_an_since" ] || [ $(( _an_now - _an_since )) -lt "$_an_max" ]; }; then
    [ -n "$_an_since" ] || { _an_since="$_an_now"; _an_log "admit $_an: skipped ($_an_why)"; }
    printf 'since=%s\nskips=%s\nwhy=%s\n' "$_an_since" "$(( _an_n + 1 ))" "$(printf '%s' "$_an_why" | tr '\n=' '  ')" > "$_an_f.tmp.$$" 2>/dev/null \
      && mv -f "$_an_f.tmp.$$" "$_an_f" 2>/dev/null || :
    exit 0
  fi
  if [ -n "$_an_since" ]; then
    if [ -n "$_an_why" ]; then _an_log "admit $_an: runs after $_an_n skip(s), deferred the maximum ${_an_max}s ($_an_why)"
    else _an_log "admit $_an: runs after $_an_n skip(s)"; fi
    rm -f "$_an_f"
  fi
  exec "$@"
fi
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
. "$HERE/library-log.sh"
# shellcheck disable=SC2034  # read by library-log.sh: stdout is status output, the log goes to stderr
LOG_FD=2
log_init ci-governor

usage() { awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"; }

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CONF="$CFG/.harbor-ci-governor"
CACHE_DIR="${HARBOR_SCOPE_CACHE_DIR:-$HOME/.claude/cache}"
STATE_DIR="$GOV_DIR"
STATE="$STATE_DIR/state"
OUT="$CACHE_DIR/ci-governor.json"
LOG="$CACHE_DIR/checks.log"
RUNNERS_DIR="${HARBOR_CI_RUNNERS_DIR:-$HOME/runners}"
EMERG="$STATE_DIR/emergency"      # the sampler's state (key=value)
STOPPED="$STATE_DIR/stopped"      # "pid lstart" of every process SIGSTOPped, for the SIGCONT
LISTENER="$STATE_DIR/listener"    # "pid lstart" of the live `listen`
SAMPLER="$STATE_DIR/sampler"      # "pid lstart" of the live `sampler`
EVENT_KEY=com.harbor.ci-governor.event
OS_KEYS="com.apple.system.thermalpressurelevel com.apple.system.memorystatus kern.memorystatus_level"
BGED="$STATE_DIR/backgrounded"    # "pid lstart" of every process moved to darwin background
IDLE_F="$STATE_DIR/runners_idle_since"   # epoch the runners were first seen idle; absent = not idle, or not watched
IDLE_TIMER="$STATE_DIR/idle_timer"       # "pid lstart" of the live `idle` sleeper

now() { case "${HARBOR_TEST_NOW:-}" in ''|*[!0-9]*) date +%s ;; *) printf '%s' "${HARBOR_TEST_NOW:-}" ;; esac; }
NOW="$(now)"

# cfg <key> <default> — a number from the config file; anything else is the default.
cfg() {
  _cv=""
  [ -f "$CONF" ] && _cv="$(awk -F= -v k="$1" '{ gsub(/[ \t]/, "") } $1 == k { v = $2 } END { print v }' "$CONF" 2>/dev/null || true)"
  case "$_cv" in ''|.*|*.*.*|*[!0-9.]*) printf '%s' "$2" ;; *) printf '%s' "$_cv" ;; esac
}
# cfgs <key> <default> — a list of names (runner, container, repo): letters, digits, . _ / - and commas.
cfgs() {
  _cv=""
  [ -f "$CONF" ] && _cv="$(awk -F= -v k="$1" '{ gsub(/[ \t]/, "") } $1 == k { v = $2 } END { print v }' "$CONF" 2>/dev/null || true)"
  case "$_cv" in ''|*[!A-Za-z0-9._/,-]*) printf '%s' "$2" ;; *) printf '%s' "$_cv" ;; esac
}
int() { awk -v x="$1" 'BEGIN { printf "%d", x }'; }

ACTIVE_BUDGET="$(int "$(cfg active_budget 4)")"
IDLE_BUDGET="$(int "$(cfg idle_budget 8)")"
IDLE_AFTER="$(int "$(cfg idle_after 600)")"
LOAD_CEILING="$(cfg load_ceiling 8)"
RAISE_BELOW="$(cfg raise_below 6)"
RAISE_INTERVAL="$(int "$(cfg raise_interval 120)")"
RAISE_STEP="$(int "$(cfg raise_step 2)")"
CUT_INTERVAL="$(int "$(cfg cut_interval 60)")"
MIN_BUDGET="$(int "$(cfg min_budget 2)")"
JOB_CORES="$(int "$(cfg job_cores 2)")"
LINUX_MIN="$(int "$(cfg linux_min 1)")"
NORMAL_MIN="$(int "$(cfg normal_min 2)")"
LIFT_AFTER="$(int "$(cfg lift_after 900)")"   # a low job older than this keeps lift_cpus; 900 is half of harbor's 30-minute job timeout, 0 = off
LIFT_CPUS="$(int "$(cfg lift_cpus 2)")"
RUN_DEADLINE="$(int "$(cfg run_deadline 1800)")"
SMALL_COST="$(int "$(cfg small_cost 30)")"     # run --cost under this waits small_wait at most (harbor#1877); 0 = off
SMALL_WAIT="$(int "$(cfg small_wait 20)")"
FIRST_YIELD="$(int "$(cfg first_yield 60)")"   # how long a free slot is left to a waiting push, in one command's wait
SAY_EVERY="$(int "$(cfg say_every 300)")"
STALE_AFTER="$(int "$(cfg stale_after 180)")"
MAC_RUNNERS="$(cfgs mac_runners '' | tr ',' ' ')"
LINUX_LIST="$(cfgs linux_runners '' | tr ',' ' ')"
# The platform's own runners by default, <repo>-linux each: the fleet controller's and the scaffolder's ids come from
# the registry by kind (scope-roots.sh --id), so a renamed repo's runner keeps its class (harbor#966).
_LP_DEF=harbor-linux
for _lv in HARBOR_SCOPE_FLEET_CONTROLLER HARBOR_SCOPE_SCAFFOLDER; do
  _li="$(sh "$HERE/scope-roots.sh" --id "$_lv" 2>/dev/null || :)"; [ -z "$_li" ] || _LP_DEF="$_LP_DEF,$_li-linux"
done
LOW_PRIORITY="$(cfgs low_priority "$_LP_DEF" | tr ',' ' ')"
REPO="$(cfgs repo '')"; [ -n "$REPO" ] || REPO="$(repo_slug "$HERE")"   # the config's `repo`, else harbor's own (harbor#1149)
MAC_LABELS="$(cfgs mac_labels self-hosted,macOS,ARM64)"
SAMPLE_INTERVAL="$(cfg sample_interval 2)"
SLOW_EVERY="$(int "$(cfg slow_every 5)")"; [ "$SLOW_EVERY" -ge 1 ] || SLOW_EVERY=1
TICK_INTERVAL="$(int "$(cfg tick_interval 30)")"
CPU_EMERGENCY="$(cfg cpu_emergency 95)"
SPIKE_SAMPLES="$(int "$(cfg spike_samples 2)")"
MEM_EMERGENCY="$(int "$(cfg mem_emergency 4)")"
MEM_WARN="$(int "$(cfg mem_warn 2)")"
MEM_AVAIL_MIN="$(int "$(cfg mem_avail_min 15)")"
COLIMA_CPUS="$(int "$(cfg colima_cpus 0)")"       # 0 = not held (harbor#1630)
COLIMA_MEMORY="$(int "$(cfg colima_memory 0)")"   # GiB; 0 = not held
COLIMA_AUTO="$(int "$(cfg colima_auto 0)")"       # 1 = an idle tick may restart the VM to that size
VM_RETRY="$(int "$(cfg vm_retry 3600)")"
PRUNE_EVERY="$(int "$(cfg prune_every 0)")"       # seconds; 0 = never (turning it on is a recurring job: the operator's yes)
COLIMA="${HARBOR_CI_COLIMA:-colima}"
AUTO_DOWN="$(int "$(cfg runners_auto_down 1)")"   # 1 = idle runners are switched off after idle-down minutes; 0 = they are left up
# The seconds: HARBOR_CI_IDLE_SEC, else the `idle-down` minutes line of ci-runners.sh's config (.harbor-ci-runners).
IDLE_DOWN="$(awk '$1 == "idle-down" { v = $2; exit } END { print v }' "$CFG/.harbor-ci-runners" 2>/dev/null || :)"
case "$IDLE_DOWN" in ''|*[!0-9]*) IDLE_DOWN=30 ;; esac; IDLE_DOWN=$(( IDLE_DOWN * 60 ))
case "${HARBOR_CI_IDLE_SEC:-}" in ''|*[!0-9]*) ;; *) IDLE_DOWN="$HARBOR_CI_IDLE_SEC" ;; esac
RUNNERS_BIN="${HARBOR_CI_RUNNERS_BIN:-$HERE/ci-runners.sh}"
# left by `ci-runners.sh down`: the runners are off on purpose. Its path is ci-runners.sh's (the config dir's cache), not this file's CACHE_DIR.
OFF_STAMP="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}/ci-runners-off.stamp"
THERMAL_SPEED_MIN="$(cfg thermal_speed_min 90)"
THERMAL_PRESSURE_MIN="$(cfg thermal_pressure_min 2)"
CLEAR_SECS="$(int "$(cfg clear_secs 60)")"
LINUX_EMERG_CPUS="$(awk -v x="$(cfg linux_emergency_cpus 0.5)" 'BEGIN { printf "%g", x }')"
THRASH_SYS_SHARE="$(int "$(cfg thrash_sys_share 60)")"
LINUX_THRASH_CPUS="$(awk -v x="$(cfg linux_thrash_cpus 0)" 'BEGIN { printf "%g", x }')"   # 0 = a thrash keeps the caps
STOP_MAX="$(int "$(cfg stop_max 300)")"
EMERG_CUT_MAX="$(int "$(cfg emergency_cut_max 600)")"   # 0 = rung (c) holds for the whole emergency
TRIGGER="${HARBOR_CI_GOVERNOR_TRIGGER:-$HOME/runners/harbor-linux/events/trigger}"
[ "$MIN_BUDGET" -ge 1 ] || MIN_BUDGET=1
[ "$LINUX_MIN" -ge 1 ] || LINUX_MIN=1
[ "$NORMAL_MIN" -ge "$LINUX_MIN" ] || NORMAL_MIN=$LINUX_MIN

# st <key> — one value from the state file (key=value lines; read, never sourced).
kv() { [ -f "$1" ] && awk -F= -v k="$2" '$1 == k { sub(/^[^=]*=/, ""); v = $0 } END { print v }' "$1" 2>/dev/null || true; }
st() { kv "$STATE" "$1"; }
# held_now → HELD_NOW: the state's held, read without a process; the sampler loop reads it every sample (harbor#1633).
held_now() {
  HELD_NOW=""; [ -f "$STATE" ] || return 0
  while IFS= read -r _hl || [ -n "$_hl" ]; do case "$_hl" in held=*) HELD_NOW="${_hl#held=}" ;; esac; done < "$STATE"
}
# flat <text> → FLAT: one line with no `=`, for a key=value file; a process only when there is something to replace.
flat() { case "$1" in *"
"*|*=*) FLAT="$(printf '%s' "$1" | tr '\n=' '  ')" ;; *) FLAT="$1" ;; esac; }
ek() { kv "$EMERG" "$1"; }
kv_pid() { [ -f "$1" ] && awk 'NR == 1 { print $1 }' "$1" 2>/dev/null || true; }
# alive <pidfile> — its pid runs and still has the start time recorded beside it (a recycled pid is not it).
alive() {
  [ -f "$1" ] || return 1
  _ap="$(awk 'NR == 1 { print $1 }' "$1")"; _al="$(awk 'NR == 1 { $1 = ""; sub(/^ /, ""); print }' "$1")"
  [ -n "$_ap" ] && kill -0 "$_ap" 2>/dev/null && [ "$(lstart "$_ap" | awk '{ $1 = $1; print }')" = "$(printf '%s' "$_al" | awk '{ $1 = $1; print }')" ]
}
pidfile() { printf '%s %s\n' "$$" "$(lstart $$)" > "$1"; }
# pid_state <pidfile> → running | NOT running | unreadable here: a sandbox may not signal another process, and kill -0
# then says "not permitted", which is not "no such process" (status read a live listener as dead in-sandbox, harbor#1685).
pid_state() {
  if alive "$1"; then printf 'running (pid %s)' "$(kv_pid "$1")"; return 0; fi
  _sp="$(kv_pid "$1")"
  case "$(kill -0 "${_sp:-0}" 2>&1)" in
    *[Nn]ot\ permitted*) printf 'unreadable here (pid %s may not be signalled from this sandbox)' "$_sp" ;;
    *) printf 'NOT running' ;;
  esac
}
num_or() { case "$1" in ''|*[!0-9]*) printf '%s' "$2" ;; *) printf '%s' "$1" ;; esac; }
gt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 > b + 0) }'; }   # float a > b
lt() { awk -v a="$1" -v b="$2" 'BEGIN { exit !(a + 0 < b + 0) }'; }
in_list() { case " $2 " in *" $1 "*) return 0 ;; esac; return 1; }   # <word> <space list>

# ── signals ─────────────────────────────────────────────────────────────────────────────────────
signals() {
  IDLE_S="$(ioreg -c IOHIDSystem 2>/dev/null | awk '/HIDIdleTime/ { print int($NF / 1000000000); exit }' || true)"
  case "$IDLE_S" in ''|*[!0-9]*) IDLE_S="" ;; esac
  LOAD1="$(sysctl -n vm.loadavg 2>/dev/null | awk '{ gsub(/[{}]/, ""); print $1 }' || true)"
  case "$LOAD1" in ''|*[!0-9.]*) LOAD1="" ;; esac
  NCPU="$(sysctl -n hw.ncpu 2>/dev/null || true)"
  # Unknown idle reads as ACTIVE (the smaller budget); unknown load neither cuts nor raises.
  if [ -n "$IDLE_S" ] && [ "$IDLE_S" -ge "$IDLE_AFTER" ]; then MODE=idle; TARGET="$IDLE_BUDGET"
  else MODE=active; TARGET="$ACTIVE_BUDGET"; fi
}

# Fast signals, each measured cheap (2026-10-04, this box): iostat's 1s sample costs ~0 CPU and 1s wall;
# sysctl and pmset well under 10ms. Every sample: CPU busy and memory pressure, one process each; iostat's last line
# is the 1s sample, parsed in the shell (harbor#1633: the sampler ran ~19 processes a sample).
fast_signals() {
  _io="$(iostat -n0 -c 2 -w 1 2>/dev/null || true)"; CPU_BUSY=""; CPU_SYS=""
  set -f; set -- ${_io##*"
"}; set +f
  case "${1:-x}${3:-x}" in *[!0-9]*) ;; *) CPU_BUSY=$(( 100 - $3 )) ;; esac
  case "${2:-x}" in *[!0-9]*) ;; *) CPU_SYS=$2 ;; esac
  MEM_LEVEL="$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || true)"
  case "$MEM_LEVEL" in ''|*[!0-9]*) MEM_LEVEL="" ;; esac
}
# The thermal state: pmset and an awk, then (when pmset names nothing) the OS pressure key; the sampler reads both every slow_every samples.
slow_signals() {
  THERM="$(pmset -g therm 2>/dev/null | awk -v lim="$THERMAL_SPEED_MIN" '
      /[Ww]arning level/ && !/No / { for (i = 1; i <= NF; i++) { v = $i; sub(/\.$/, "", v)
          if (v ~ /^[0-9]+$/ && v + 0 > 0) { w = ($0 ~ /[Pp]erformance/) ? "performance" : "thermal"; print w " warning level " v; exit } } }
      /CPU_Speed_Limit/ { v = $NF; if (v ~ /^[0-9]+$/ && v + 0 < lim + 0) { print "CPU speed limited to " v "%"; exit } }' || true)"
  [ -z "$THERM" ] || return 0
  _tp="$(notifyutil -g com.apple.system.thermalpressurelevel 2>/dev/null | awk '{ print $NF; exit }' || true)"
  case "$_tp:$THERMAL_PRESSURE_MIN" in *[!0-9:]*|:*|*:) return 0 ;; esac
  [ "$THERMAL_PRESSURE_MIN" -gt 0 ] || return 0   # 0 = off
  [ "$_tp" -lt "$THERMAL_PRESSURE_MIN" ] || THERM="thermal pressure level $_tp"
}

# mem_signals → MEM_LEVEL_W, MEM_AVAIL, MEM_WHY: pressure at mem_warn (2) or above, or available memory at or under
# mem_avail_min (15) %. Measured 2026-11-26: the level read 1 (normal) with swap at 3.9 of 5 GB, so the level alone sees little.
mem_signals() {
  MEM_LEVEL_W="$(sysctl -n kern.memorystatus_vm_pressure_level 2>/dev/null || true)"; case "$MEM_LEVEL_W" in ''|*[!0-9]*) MEM_LEVEL_W="" ;; esac
  MEM_AVAIL="$(sysctl -n kern.memorystatus_level 2>/dev/null || true)"; case "$MEM_AVAIL" in ''|*[!0-9]*) MEM_AVAIL="" ;; esac
  MEM_WHY=""
  if [ -n "$MEM_LEVEL_W" ] && [ "$MEM_LEVEL_W" -ge "$MEM_WARN" ]; then MEM_WHY="memory pressure level $MEM_LEVEL_W"; fi
  if [ -n "$MEM_AVAIL" ] && [ "$MEM_AVAIL" -le "$MEM_AVAIL_MIN" ]; then MEM_WHY="${MEM_WHY:+$MEM_WHY, }memory available $MEM_AVAIL%"; fi
  return 0
}

# The emergency state: in this process when `watch`/`sample` already holds it, else from the sampler's file,
# which a stale sampler (over 60s) cannot hold on.
emergency_state() {
  [ -z "${EM_LOADED:-}" ] || return 0
  EM_ON=0; EM_SINCE=0; EM_WHY=""; EM_KIND=""
  _sa="$(num_or "$(ek sampled_at)" 0)"
  if [ $(( NOW - _sa )) -le 60 ]; then
    EM_ON="$(num_or "$(ek on)" 0)"; EM_SINCE="$(num_or "$(ek since)" 0)"; EM_WHY="$(ek why)"; EM_KIND="$(ek kind)"
  fi
}

cmd_sample() {
  DRY=0
  case "${1:-}" in --dry-run) DRY=1 ;; '') ;; *) log_fail "unknown option $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;; esac
  [ "$DRY" = 1 ] || [ -n "${IN_SAMPLER:-}" ] || mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"
  NOW="$(now)"
  if [ -z "${EM_LOADED:-}" ]; then
    EM_ON="$(num_or "$(ek on)" 0)"; EM_HOT="$(num_or "$(ek hot)" 0)"; EM_SINCE="$(num_or "$(ek since)" 0)"
    EM_CLEAR="$(num_or "$(ek clear_since)" "")"; EM_WHY="$(ek why)"; EM_KIND="$(ek kind)"; EM_LOADED=1
  fi
  # One `sample`, and the sampler's first: every signal. Then the slow ones every slow_every samples, between which
  # MODE is the last read's (or the last tick's).
  if [ "${SAMPLE_N:-0}" = 0 ]; then signals; slow_signals; fi
  fast_signals
  _cpu=""; _hard=""
  if [ "$MODE" = active ] && [ -n "$CPU_BUSY" ]; then
    case "$CPU_EMERGENCY" in
      *[!0-9]*) lt "$CPU_BUSY" "$CPU_EMERGENCY" || _cpu="cpu ${CPU_BUSY}% busy" ;;
      *) [ "$CPU_BUSY" -lt "$CPU_EMERGENCY" ] || _cpu="cpu ${CPU_BUSY}% busy" ;;
    esac
  fi
  if [ -n "$MEM_LEVEL" ] && [ "$MEM_LEVEL" -ge "$MEM_EMERGENCY" ]; then _hard="memory pressure level $MEM_LEVEL"; fi
  [ -z "$THERM" ] || _hard="${_hard:+$_hard, }$THERM"
  if [ -n "$_cpu" ]; then EM_HOT=$(( EM_HOT + 1 )); else EM_HOT=0; fi
  _was="$EM_ON"
  if [ -n "$_hard" ] || [ "$EM_HOT" -ge "$SPIKE_SAMPLES" ]; then
    EM_CLEAR=""
    if [ "$EM_ON" = 0 ]; then EM_ON=1; EM_SINCE="$NOW"; EM_WHY="${_hard}${_hard:+${_cpu:+, }}${_cpu}"; EM_KIND=cpu
      [ -z "$_hard" ] || EM_KIND=hard
      # Memory thrash: the busy CPU is mostly the kernel's (compression, swap). Throttling CI frees no memory, so name the holder.
      # The VM's own CPU reads partly as kernel time (2026-12-04: VM 285%, sys 46%), so memory pressure must agree.
      if [ "$EM_KIND" = cpu ] && [ -n "$CPU_SYS" ] && [ $(( CPU_SYS * 100 )) -ge $(( THRASH_SYS_SHARE * CPU_BUSY )) ] \
         && [ -n "$MEM_LEVEL" ] && [ "$MEM_LEVEL" -ge "$MEM_WARN" ]; then
        EM_KIND=thrash; _big="$(top -l 1 -o mem -n 1 -stats command,mem 2>/dev/null | tail -1 | tr -s ' ' | sed 's/ *$//')"
        EM_WHY="memory thrash: ${_cpu}, ${CPU_SYS}% kernel${_big:+; largest memory: $_big}"
      fi
    fi
  elif [ "$EM_ON" = 1 ]; then
    # Any hot sample, even one short of spike_samples, restarts the clear clock.
    if [ -n "$_cpu" ]; then EM_CLEAR=""; else
      [ -n "$EM_CLEAR" ] || EM_CLEAR="$NOW"
      [ $(( NOW - EM_CLEAR )) -lt "$CLEAR_SECS" ] || { EM_ON=0; EM_CLEAR=""; }
    fi
  fi
  if [ "$DRY" = 1 ]; then
    printf '%s sample: cpu %s%% busy (%s), memory pressure %s, thermal %s; emergency %s%s\n' "$(date +%H:%M:%S)" \
      "${CPU_BUSY:-?}" "$MODE" "${MEM_LEVEL:-?}" "${THERM:-none}" "$EM_ON" "${EM_WHY:+ ($EM_WHY)}"
  else
    flat "$EM_WHY"; _fw="$FLAT"; flat "$THERM"
    printf 'sampled_at=%s\non=%s\nhot=%s\nsince=%s\nclear_since=%s\nwhy=%s\ncpu=%s\nmem=%s\ntherm=%s\nkind=%s\nsys=%s\n' \
      "$NOW" "$EM_ON" "$EM_HOT" "$EM_SINCE" "$EM_CLEAR" "$_fw" "$CPU_BUSY" "$MEM_LEVEL" \
      "$FLAT" "$EM_KIND" "$CPU_SYS" > "$EMERG.tmp.$$" && mv -f "$EMERG.tmp.$$" "$EMERG"
  fi
  TICKED=0
  if [ "$EM_ON" != "$_was" ]; then
    TICKED=1
    if [ "$DRY" = 1 ]; then cmd_tick --dry-run; else cmd_tick; fi
    LAST_TICK="$NOW"
  fi
  return 0
}

# ── the budget, with hysteresis ─────────────────────────────────────────────────────────────────
decide() {
  P_BUDGET="$(num_or "$(st budget)" "")"
  CHANGED_AT="$(num_or "$(st changed_at)" 0)"
  CUT_AT="$(num_or "$(st cut_at)" 0)"
  BUDGET="$P_BUDGET"; REASON=""
  # Rung (a): an emergency takes the budget to its floor at once, whatever cut_interval says.
  if [ "${EM_ON:-0}" = 1 ]; then
    BUDGET="$MIN_BUDGET"
    if [ "$P_BUDGET" != "$MIN_BUDGET" ]; then REASON="emergency: $EM_WHY"; CHANGED_AT="$NOW"; CUT_AT="$NOW"; fi
    return 0
  fi
  # Out of one: the slow raise starts its clock now.
  [ "$(st emerg_applied)" != 1 ] || CHANGED_AT="$NOW"
  if [ -z "$P_BUDGET" ]; then
    BUDGET="$TARGET"; REASON="first tick, $MODE"; CHANGED_AT="$NOW"
  elif [ -n "$LOAD1" ] && gt "$LOAD1" "$LOAD_CEILING"; then
    _c=$(( P_BUDGET / 2 )); [ "$_c" -le "$TARGET" ] || _c="$TARGET"; [ "$_c" -ge "$MIN_BUDGET" ] || _c="$MIN_BUDGET"
    if [ "$P_BUDGET" -gt "$TARGET" ]; then
      BUDGET="$TARGET"; REASON="user active"; CHANGED_AT="$NOW"
    fi
    if [ "$_c" -lt "$BUDGET" ] && [ $(( NOW - CUT_AT )) -ge "$CUT_INTERVAL" ]; then
      BUDGET="$_c"; REASON="load $LOAD1 over $LOAD_CEILING"; CHANGED_AT="$NOW"; CUT_AT="$NOW"
    fi
  elif [ "$TARGET" -lt "$P_BUDGET" ]; then
    BUDGET="$TARGET"; REASON="user active"; CHANGED_AT="$NOW"
  elif [ "$TARGET" -gt "$P_BUDGET" ] && [ -n "$LOAD1" ] && lt "$LOAD1" "$RAISE_BELOW" \
       && [ $(( NOW - CHANGED_AT )) -ge "$RAISE_INTERVAL" ]; then
    BUDGET=$(( P_BUDGET + RAISE_STEP )); [ "$BUDGET" -le "$TARGET" ] || BUDGET="$TARGET"
    REASON="raise toward $TARGET ($MODE, load $LOAD1)"; CHANGED_AT="$NOW"
  fi
  # min_budget is a floor, not only a limit on cuts: a raised one lifts a budget left under it, load or not.
  if [ -n "$P_BUDGET" ] && [ "$BUDGET" -lt "$MIN_BUDGET" ]; then BUDGET="$MIN_BUDGET"; REASON="raised to min_budget $MIN_BUDGET"; CHANGED_AT="$NOW"; fi
}

# ── the runners ─────────────────────────────────────────────────────────────────────────────────
# The runner a host process belongs to: the path component before its bin*/ directory.
proc_names() { # <Runner.Worker|Runner.Listener>
  pgrep -lf "Runner\\.$1" 2>/dev/null | awk -v p="Runner.$1" '{
    for (i = 2; i <= NF; i++) { n = split($i, c, "/"); if (n >= 3 && c[n] == p && c[n-1] ~ /^bin/) { print c[n-2]; break } } }' || true
}
# Every pid of a managed runner's Runner.Worker.
managed_worker_pids() {
  pgrep -lf 'Runner\.Worker' 2>/dev/null | awk -v m=" $MAC_RUNNERS " '{
    for (i = 2; i <= NF; i++) { n = split($i, c, "/")
      if (n >= 3 && c[n] == "Runner.Worker" && c[n-1] ~ /^bin/) { if (index(m, " " c[n-2] " ")) print $1; break } } }' || true
}
# descendants <pid…> — every descendant pid of the given ones, roots excluded.
descendants() {
  ps -A -o pid=,ppid= 2>/dev/null | awk -v roots="$*" '{ kids[$2] = kids[$2] " " $1 }
    END { t = split(roots, q, " "); h = 1
      while (h <= t) { p = q[h++]; m = split(kids[p], k, " ")
        for (j = 1; j <= m; j++) if (!(k[j] in seen)) { seen[k[j]] = 1; q[++t] = k[j]; print k[j] } } }' || true
}
probe() {
  WORKERS="$(proc_names Worker | tr '\n' ' ')"
  LISTENERS="$(proc_names Listener | tr '\n' ' ')"
  FOREIGN=0; MAC_BUSY=0
  for _w in $WORKERS; do
    if in_list "$_w" "$MAC_RUNNERS"; then MAC_BUSY=$(( MAC_BUSY + JOB_CORES )); else FOREIGN=$(( FOREIGN + JOB_CORES )); fi
  done
  VM_CPUS="$(docker info --format '{{.NCPU}}' 2>/dev/null || true)"
  case "$VM_CPUS" in ''|*[!0-9]*) VM_CPUS="" ;; esac
  linux_runners
  LINUX=""; N_LINUX=0
  for _c in $LINUX_RUNNERS; do
    _cls=normal; in_list "$_c" "$LOW_PRIORITY" && _cls=low
    in_list "${_c%-[0-9]}" "$LOW_PRIORITY" && _cls=low   # harbor-linux-2 follows harbor-linux (a twin has one digit: ci-runners caps it at 9)
    _i="$(docker inspect --format '{{.State.Running}} {{.HostConfig.NanoCpus}}' "$_c" 2>/dev/null || true)"
    _run="${_i%% *}"; _nano="${_i#* }"
    case "$_run" in true) ;; false) LINUX="$LINUX$_c stopped - $_cls -
" ; continue ;; *) LINUX="$LINUX$_c unread - $_cls -
" ; continue ;; esac
    _cur="$(awk -v n="$_nano" 'BEGIN { if (n + 0 > 0) printf "%g", n / 1e9; else print "all" }')"
    # one exec: busy when a Runner.Worker runs, and then how long it has (the job's age; ps absent or silent reads "-").
    # `Runner[.]Worker` keeps the shell's own command line from matching itself.
    # pgrep's own status is kept: 1 is "no worker" (idle); 2, 3 or 127 (pgrep missing) is an error, which reads unknown and is never aged.
    if _age="$(docker exec "$_c" sh -c 'p=$(pgrep -o -f "Runner[.]Worker"); r=$?; [ "$r" = 0 ] || exit "$r"; ps -o etimes= -p "$p" 2>/dev/null; exit 0' 2>/dev/null)"; then
      _b=busy; _age="$(printf '%s' "$_age" | tr -d ' \n')"; case "$_age" in ''|*[!0-9]*) _age=- ;; esac
    else case $? in 1) _b=idle ;; *) _b=unknown ;; esac; _age=-; fi
    LINUX="$LINUX$_c $_b $_cur $_cls $_age
"
    N_LINUX=$(( N_LINUX + 1 ))
  done
}
# linux_runners → LINUX_RUNNERS: the configured list, else every running container named *-linux (or *-linux-<digit>) whose image
# is the actions runner's (its org.opencontainers.image.source label), from one `docker ps` (harbor#1060).
linux_runners() {
  if [ -n "$LINUX_LIST" ]; then LINUX_RUNNERS="$LINUX_LIST"; return 0; fi
  LINUX_RUNNERS=""
  LINUX_UNREAD=""
  # switched off on purpose (`harbor runners down` left its stamp): docker not answering is the intended state, not a failure
  _ps="$(docker ps --format '{{.Names}} {{.Label "org.opencontainers.image.source"}}' 2>/dev/null)" || { LINUX_UNREAD=1; [ -e "$OFF_STAMP" ] || fail "docker ps failed: no Linux runner governed"; return 0; }
  LINUX_RUNNERS="$(printf '%s\n' "$_ps" | awk '$1 ~ /-linux(-[0-9])?$/ && $2 ~ /^https:\/\/github\.com\/actions\/runner/ { print $1 }' | sort | tr '\n' ' ')"
}
gh_busy() { # <runner> → true | false | unknown, from GitHub's own view
  [ -n "$REPO" ] || { printf unknown; return 0; }   # no repository named: unknown, as a read that failed
  _g="$(gh api "repos/$REPO/actions/runners" --jq ".runners[] | select(.name == \"$1\") | .busy" 2>/dev/null || true)"
  case "$_g" in true|false) printf '%s' "$_g" ;; *) printf unknown ;; esac
}

# gh_mac_queued → MAC_Q = yes | no | unknown: a QUEUED job a managed Mac runner could take (every label of the job is one
# of mac_labels), read from the active runs only. Asked at most once a tick, and only when the decision would
# park or keep parked (harbor#1032): liveness beats the budget, a job being bounded by its timeout.
MAC_Q=""
gh_mac_queued() {
  [ -z "$MAC_Q" ] || return 0
  [ -n "$REPO" ] || { MAC_Q=unknown; fail "macOS queue unreadable (no repository named: set repo in $CONF)"; return 0; }
  _lbl="$(printf '%s' "$MAC_LABELS" | tr 'A-Z,' 'a-z\n' | awk 'NF { printf "%s\"%s\"", n++ ? "," : "", $0 }')"
  _jq=".jobs[] | select(.status == \"queued\" and (.labels | length) > 0 and all(.labels[] | ascii_downcase; IN($_lbl))) | .id"
  MAC_Q=no
  for _s in queued in_progress; do
    _ids="$(gh api "repos/$REPO/actions/runs?status=$_s&per_page=100" --jq '.workflow_runs[].id' 2>/dev/null)" || { MAC_Q=unknown; break; }
    for _id in $_ids; do
      _j="$(gh api "repos/$REPO/actions/runs/$_id/jobs?per_page=100" --jq "$_jq" 2>/dev/null)" || { MAC_Q=unknown; continue; }
      [ -z "$_j" ] || { MAC_Q=yes; break 2; }
    done
  done
  [ "$MAC_Q" != unknown ] || fail "macOS queue unreadable (GitHub API failed)"
  return 0
}

# ── act (or say what would be done) ─────────────────────────────────────────────────────────────
CHANGES=""; FAILS=""
change() { CHANGES="${CHANGES:+$CHANGES; }$1"; }
fail() { FAILS="${FAILS:+$FAILS; }$1"; }
act() { # <description> <cmd…>
  _d="$1"; shift
  if [ "$DRY" = 1 ]; then printf 'would: %s\n' "$_d"; return 0; fi
  if "$@" >/dev/null 2>&1; then change "$_d"; return 0; fi
  fail "$_d failed"; return 1
}
svc() { ( cd "$RUNNERS_DIR/$1" && ./svc.sh "$2" ); }

# is_aged <state> <age seconds or -> — a busy job older than lift_after (an unread age is never aged)
is_aged() { [ "$1" = busy ] && [ "$LIFT_AFTER" -gt 0 ] && case "$2" in ''|-|*[!0-9]*) return 1 ;; esac && [ "$2" -ge "$LIFT_AFTER" ]; }

allocate() {
  P_PARKED="$(st parked | tr ',' ' ')"; PARKED=""; MAC_Q=""
  AVAIL=$(( BUDGET - FOREIGN - MAC_BUSY ))
  # Room for one more host job while every running Linux container keeps its floor.
  ROOM=no; [ $(( AVAIL - JOB_CORES )) -ge $(( LINUX_MIN * N_LINUX )) ] && ROOM=yes
  MAC=""
  for _m in $MAC_RUNNERS; do
    _busy=no; in_list "$_m" "$WORKERS" && _busy=yes
    _up=no; in_list "$_m" "$LISTENERS" && _up=yes
    _was=no; in_list "$_m" "$P_PARKED" && _was=yes
    _state="$([ "$_up" = yes ] && echo running || echo stopped)"
    _ask=yes; [ "$DRY" = 1 ] && [ "${NO_GH:-0}" = 1 ] && _ask=no   # `status` asks GitHub nothing
    if [ "$_up" = yes ] && [ "$_busy" = no ] && [ "$ROOM" = no ]; then
      _gb="not asked"; _q=no
      if [ "$_ask" = yes ]; then _gb="$(gh_busy "$_m")"; [ "$_gb" != false ] || { gh_mac_queued; _q="$MAC_Q"; }; fi
      if [ "$_q" = yes ]; then
        _state="running (kept: a macOS job is queued)"   # liveness beats the budget (harbor#1032)
      elif [ "$_gb" = false ] || [ "$_gb" = "not asked" ]; then
        _qn=""; [ "$_q" != unknown ] || _qn=" (queued jobs unreadable: GitHub API failed)"
        if act "$_m stopped (budget $BUDGET leaves no room for a job)$_qn" svc "$_m" stop; then _state="parked$_qn"; PARKED="$PARKED $_m"; fi
      else
        _state="running (kept: GitHub says busy=$_gb)"
      fi
    elif [ "$_up" = no ] && [ "$_was" = yes ]; then
      _q=no; [ "$ROOM" = yes ] || [ "$_ask" = no ] || { gh_mac_queued; _q="$MAC_Q"; }
      if [ "$ROOM" = yes ]; then
        if act "$_m started (budget $BUDGET has room)" svc "$_m" start; then _state=running
        else _state=parked; PARKED="$PARKED $_m"; fi
      elif [ "$_q" = yes ]; then
        if act "$_m started: a macOS job is queued (budget $BUDGET leaves no room)" svc "$_m" start; then _state="running (started: a macOS job is queued)"
        else _state=parked; PARKED="$PARKED $_m"; fi
      else
        _state=parked; [ "$_q" != unknown ] || _state="parked (queued jobs unreadable: GitHub API failed)"
        PARKED="$PARKED $_m"
      fi
    fi
    [ "$_busy" = yes ] && _state="$_state, busy"
    MAC="$MAC$_m $_state
"
  done
  PARKED="$(printf '%s' "$PARKED" | awk '{ $1 = $1; print }')"

  # Priority classes (harbor#1060). A busy normal container gets an even share of the budget less a floor for
  # each busy low one; busy low ones split what remains; neither ever under linux_min. Idle: linux_min.
  # LIFT (harbor#1060, 2026-10-06: harbor's `suites` job hit its 30-minute timeout twice at load 20+ with its container
  # at the floor): a busy low job older than lift_after keeps lift_cpus (never more than leaves every other busy
  # container its floor), so a job the floor would time out finishes; a day-to-day job still gets the rest, and a
  # young low job is cut exactly as before. lift_after=0 turns it off.
  CI_CORES=$(( FOREIGN + MAC_BUSY )); LINUX_OUT=""; WANT_VM=0; _bn=0; _bl=0; _na=0
  while read -r _c _b _cur _cls _ag; do
    case "$_b" in busy|unknown) if [ "$_cls" = low ]; then _bl=$(( _bl + 1 )); ! is_aged "$_b" "$_ag" || _na=$(( _na + 1 )); else _bn=$(( _bn + 1 )); fi ;; esac
  done <<EOF
$LINUX
EOF
  _lift=$LINUX_MIN
  if [ "$_na" -gt 0 ]; then
    _lift=$(( (AVAIL - NORMAL_MIN * _bn - LINUX_MIN * (_bl - _na)) / _na ))
    [ "$_lift" -le "$LIFT_CPUS" ] || _lift=$LIFT_CPUS; [ "$_lift" -ge "$LINUX_MIN" ] || _lift=$LINUX_MIN
  fi
  _ns=$LINUX_MIN; [ "$_bn" = 0 ] || _ns=$(( (AVAIL - LINUX_MIN * (_bl - _na) - _lift * _na) / _bn )); [ "$_ns" -ge "$NORMAL_MIN" ] || _ns=$NORMAL_MIN   # normal_min, after the share, so low ones below keep linux_min
  _ls=$LINUX_MIN; [ "$_bl" = 0 ] || _ls=$(( (AVAIL - _ns * _bn) / _bl )); [ "$_ls" -ge "$LINUX_MIN" ] || _ls=$LINUX_MIN
  _as=$_lift                                                           # an aged low job's cap: the lift, never what division left over
  [ "$_bn" != 0 ] || [ "$_ls" -le "$_as" ] || _as=$_ls                 # ...unless no day-to-day job is running: then its share of the budget
  if [ "$_bl" -gt "$_na" ]; then                                       # the young low ones split what the aged ones leave
    _ls=$(( (AVAIL - _ns * _bn - _as * _na) / (_bl - _na) )); [ "$_ls" -ge "$LINUX_MIN" ] || _ls=$LINUX_MIN
  fi
  _plan=""; _cutover=""
  while read -r _c _b _cur _cls _ag; do
    [ -n "$_c" ] || continue
    _lf=-
    case "$_b" in busy|unknown) _cap=$_ns
        if [ "$_cls" != normal ]; then _cap=$_ls; if is_aged "$_b" "$_ag"; then _cap=$_as; _lf=aged; fi; fi ;;
      idle) _cap=$LINUX_MIN ;;
      *) LINUX_OUT="$LINUX_OUT$_c $_cls $_b
"; continue ;; esac
    [ "$_cap" -le "$WANT_VM" ] || WANT_VM=$_cap
    if [ "${EM_ON:-0}" = 1 ]; then                              # rung (c); a memory thrash keeps the caps by default
      if [ "${EM_KIND:-}" != thrash ]; then
        # Bounded like rung (b): still hot after emergency_cut_max, the heat is not CI's and the cut only slows it.
        if [ "$EMERG_CUT_MAX" -eq 0 ] || [ $(( NOW - EM_SINCE )) -lt "$EMERG_CUT_MAX" ]; then _cap="$LINUX_EMERG_CPUS"
        else _cutover=" (emergency over ${EMERG_CUT_MAX}s: not CI's, the cut ends)"; fi
      elif gt "$LINUX_THRASH_CPUS" 0; then _cap="$LINUX_THRASH_CPUS"; fi
    fi
    if [ -n "$VM_CPUS" ] && gt "$_cap" "$VM_CPUS"; then _cap=$VM_CPUS; fi
    _plan="$_plan$_c $_b $_cur $_cap $_cls $_lf
"
  done <<EOF
$LINUX
EOF
  # Every cut before any raise, so a low job gives its cores up before a normal one takes them.
  _kept=""
  for _pass in cut raise; do
    while read -r _c _b _cur _cap _cls _lf; do
      [ -n "$_c" ] && [ "$_cur" != "$_cap" ] || continue
      _down=raise; { [ "$_cur" = all ] || gt "$_cur" "$_cap"; } && _down=cut
      [ "$_down" = "$_pass" ] || continue
      act "$_c --cpus $_cur -> $_cap$([ "$_lf" != aged ] || echo " (job over ${LIFT_AFTER}s keeps its lift)")$([ "$_cur" != "$LINUX_EMERG_CPUS" ] || echo "$_cutover")" docker update --cpus "$_cap" "$_c" || _kept="$_kept $_c"
    done <<EOF
$_plan
EOF
  done
  while read -r _c _b _cur _cap _cls _lf; do
    [ -n "$_c" ] || continue
    ! in_list "$_c" "$_kept" || _cap=$_cur
    case "$_b" in idle) ;; *) case "$_cap" in all) _cap="${VM_CPUS:-$AVAIL}" ;; esac; CI_CORES=$(( CI_CORES + $(int "$_cap") )) ;; esac
    LINUX_OUT="$LINUX_OUT$_c $_cls $_b cpus=$_cap$([ "$_lf" != aged ] || echo " aged")
"
  done <<EOF
$_plan
EOF
  SLOTS=$(( BUDGET - CI_CORES )); [ "$SLOTS" -ge 1 ] || SLOTS=1
}

# ── the emergency rungs (b) and (d) ─────────────────────────────────────────────────────────────
# A pid is acted on and undone only with the start time it had when recorded, so a recycled pid is left alone.
record() { # <file> <pids> — each pid once
  for _p in $2; do
    [ -f "$1" ] && awk -v p="$_p" '$1 == p { f = 1 } END { exit !f }' "$1" && continue
    printf '%s %s\n' "$_p" "$(lstart "$_p")" >> "$1"
  done
}
replay() { # <file> <cmd…> — run <cmd…> <pid> for every recorded pid whose start time still matches
  _rf="$1"; shift
  [ -f "$_rf" ] || return 0
  while read -r _p _ls; do
    [ -n "$_p" ] || continue
    [ "$(lstart "$_p" | awk '{ $1 = $1; print }')" = "$(printf '%s' "$_ls" | awk '{ $1 = $1; print }')" ] || continue
    "$@" "$_p" >/dev/null 2>&1 || :
  done < "$_rf"
  rm -f "$_rf"
}
slot_pids() { # live slot holders (start time checked), then everything under them
  _roots=""; slots_real || return 0
  for _f in "$SLOT_BASE"/slots/*; do
    slot_file "$_f" || continue
    _p="${_f##*/}"
    kill -0 "$_p" 2>/dev/null && [ "$(sed -n 2p "$_f")" = "$(lstart "$_p")" ] && _roots="$_roots $_p"
  done
  # shellcheck disable=SC2086  # a pid list, split on purpose
  [ -z "$_roots" ] || descendants $_roots
}
resume_all() { # <why> — rungs (b) and (d) undone
  _n=0; [ -f "$STOPPED" ] && _n="$(wc -l < "$STOPPED" | tr -d ' ')"
  _b=0; [ -f "$BGED" ] && _b="$(wc -l < "$BGED" | tr -d ' ')"
  replay "$STOPPED" kill -CONT
  # A slot that started during the emergency was never recorded; SIGCONT to a running process is a no-op.
  for _p in $(slot_pids); do kill -CONT "$_p" 2>/dev/null || :; done
  replay "$BGED" taskpolicy -B -p
  [ "$_n" = 0 ] || change "$_n local slot process(es) continued ($1)"
  [ "$_b" = 0 ] || change "$_b Mac job process(es) back to normal priority ($1)"
}
ladder() {
  P_APPLIED="$(num_or "$(st emerg_applied)" 0)"
  if [ "${EM_ON:-0}" = 1 ]; then
    [ "$P_APPLIED" = 1 ] || change "EMERGENCY: $EM_WHY"
    # Rung (b): local slots stop, for stop_max at most.
    if [ $(( NOW - EM_SINCE )) -lt "$STOP_MAX" ]; then
      _sp="$(slot_pids | tr '\n' ' ')"
      if [ -n "$(printf '%s' "$_sp" | tr -d ' ')" ]; then
        if [ "$DRY" = 1 ]; then printf 'would: SIGSTOP local slot processes %s\n' "$_sp"
        else
          _first=0; [ -s "$STOPPED" ] || _first=1
          for _p in $_sp; do kill -STOP "$_p" 2>/dev/null || :; done
          record "$STOPPED" "$_sp"
          [ "$_first" = 0 ] || change "$(printf '%s' "$_sp" | wc -w | tr -d ' ') local slot process(es) stopped"
        fi
      fi
    elif [ -s "$STOPPED" ] && [ "$DRY" = 0 ]; then
      _sv="$CHANGES"; CHANGES=""; replay "$STOPPED" kill -CONT
      CHANGES="$_sv"; change "local slots continued: stop_max ${STOP_MAX}s reached, the emergency is not over"
    fi
    # Rung (d): a busy managed Mac job to darwin background; never killed, never stopped.
    _wp="$(managed_worker_pids | tr '\n' ' ')"
    if [ -n "$(printf '%s' "$_wp" | tr -d ' ')" ]; then
      # shellcheck disable=SC2086  # a pid list, split on purpose
      _tree="$_wp $(descendants $_wp | tr '\n' ' ')"
      if [ "$DRY" = 1 ]; then printf 'would: taskpolicy -b -p on the Mac job %s\n' "$_tree"
      else
        _first=0; [ -s "$BGED" ] || _first=1
        for _p in $_tree; do taskpolicy -b -p "$_p" >/dev/null 2>&1 || :; done
        record "$BGED" "$_tree"
        [ "$_first" = 0 ] || change "Mac job to darwin background ($(printf '%s' "$_tree" | wc -w | tr -d ' ') process(es))"
      fi
    fi
    EMERG_APPLIED=1
  else
    if [ "$P_APPLIED" = 1 ]; then
      change "emergency over (clear ${CLEAR_SECS}s)"
      if [ "$DRY" = 1 ]; then printf 'would: SIGCONT the stopped slots and taskpolicy -B the Mac job\n'; else resume_all "emergency over"; fi
    elif [ "$DRY" = 0 ] && { [ -s "$STOPPED" ] || [ -s "$BGED" ]; }; then
      resume_all "no emergency"
    fi
    EMERG_APPLIED=0
  fi
}

logline() { printf '[check:ci.governor] %s %s\n' "$(date -u -r "$NOW" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u +%Y-%m-%dT%H:%M:%SZ)" "$1" >> "$LOG" 2>/dev/null || :; }

write_out() {
  _tmp="$STATE.tmp.$$"
  printf 'at=%s\nbudget=%s\ntarget=%s\nmode=%s\nchanged_at=%s\ncut_at=%s\nparked=%s\nslots=%s\nci_cores=%s\nheld=%s\nemerg_applied=%s\nfails=%s\n' \
    "$NOW" "$BUDGET" "$TARGET" "$MODE" "$CHANGED_AT" "$CUT_AT" "$(printf '%s' "$PARKED" | tr ' ' ',')" "$SLOTS" "$CI_CORES" "$HELD" "$EMERG_APPLIED" \
    "$(printf '%s' "$FAILS" | tr '\n=' '  ')" > "$_tmp" && mv -f "$_tmp" "$STATE"
  command -v jq >/dev/null 2>&1 || return 0
  jq -cn --argjson at "$NOW" --argjson budget "$BUDGET" --argjson target "$TARGET" --arg mode "$MODE" \
    --arg load "${LOAD1:-}" --arg idle "${IDLE_S:-}" --argjson slots "$SLOTS" --argjson ci "$CI_CORES" \
    --arg parked "$PARKED" --arg reason "$REASON" --arg linux "$LINUX_OUT" --arg mac "$MAC" --arg vm "${VM_CPUS:-}" \
    --argjson em "${EMERG_APPLIED:-0}" --arg emwhy "${EM_WHY:-}" --arg lpid "$(kv_pid "$LISTENER")" \
    '{at: $at, budget: $budget, target: $target, mode: $mode, held: ($budget < $target),
      emergency: ($em == 1), emergency_why: (if $em == 1 then $emwhy else null end),
      listener_pid: (if $lpid == "" then null else ($lpid | tonumber) end),
      load1: (if $load == "" then null else ($load | tonumber) end), idle_s: (if $idle == "" then null else ($idle | tonumber) end),
      slots: $slots, ci_cores: $ci, vm_cpus: (if $vm == "" then null else ($vm | tonumber) end), reason: $reason,
      parked: ($parked | split(" ") | map(select(. != ""))),
      linux: ($linux | split("\n") | map(select(. != ""))), mac: ($mac | split("\n") | map(select(. != ""))),
      runners: ($linux | split("\n") | map(select(. != "") | split(" ")
        | {name: .[0], class: .[1], state: .[2], cpus: ((.[3] // "") | ltrimstr("cpus=") | tonumber? // null)}))}' \
    > "$OUT.tmp.$$" 2>/dev/null || { rm -f "$OUT.tmp.$$"; return 0; }
  mv -f "$OUT.tmp.$$" "$OUT"
}

# One tick at a time: an event, the sampler and `run` may all ask at once. A tick that cannot get the lock
# in 5s is skipped; the one holding it sees the same state.
# A lock is a file holding its pid, made with O_EXCL (set -C), never mkdir: uutils mkdir exits 0 on a lost race
# (harbor#1378). lock_holder reads only a regular file, capped, and an older version's lock directory, so an upgrade
# never strands one.
lock_holder() { { [ -f "$1" ] && [ ! -L "$1" ] && head -c 32 "$1"; } 2>/dev/null || cat "$1/pid" 2>/dev/null || true; }
tick_lock() {
  _tw=0
  while ! ( set -C; echo $$ > "$STATE_DIR/tick.lock" ) 2>/dev/null; do
    _tl="$(lock_holder "$STATE_DIR/tick.lock")"
    # Re-read before taking over: a lock released and re-taken since the first read is a live one (as event-bus.sh).
    if [ -n "$_tl" ] && ! kill -0 "$_tl" 2>/dev/null && [ "$(lock_holder "$STATE_DIR/tick.lock")" = "$_tl" ]; then
      rm -rf "$STATE_DIR/tick.lock"; continue
    fi
    _tw=$(( _tw + 1 )); [ "$_tw" -lt 25 ] || return 1
    sleep 0.2
  done
}
tick_unlock() { rm -rf "$STATE_DIR/tick.lock"; }

cmd_tick() {
  DRY=0
  case "${1:-}" in --dry-run) DRY=1 ;; '') ;; *) log_fail "unknown option $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;; esac
  if [ "$DRY" = 0 ]; then mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"; tick_lock || return 0; fi
  CHANGES=""; FAILS=""; NOW="$(now)"
  # Here too, not only in `run`: a sandboxed waiter cannot tell a reused pid from the slot's holder; this process can.
  [ "$DRY" = 1 ] || reclaim
  signals; emergency_state; decide; probe; allocate; ladder
  # Cores are held while any CI job runs here or a local slot is taken: the only time the sampler runs.
  HELD=0; [ "$CI_CORES" -eq 0 ] || HELD=1
  [ -z "$(find "$SLOT_BASE/slots" -type f 2>/dev/null | head -1)" ] || HELD=1
  if [ "$DRY" = 1 ]; then
    printf 'budget %s -> %s (target %s, %s; %s)\n' "${P_BUDGET:-none}" "$BUDGET" "$TARGET" "$MODE" "${REASON:-hold}"
    printf 'local slots %s (CI holds %s cores)\n' "$SLOTS" "$CI_CORES"
    [ -z "$CHANGES" ] || printf 'change: %s\n' "$CHANGES"
    printf 'cores held: %s\n' "$([ "$CI_CORES" -gt 0 ] && echo yes || echo no)"
    return 0
  fi
  _msg=""
  [ "$BUDGET" = "$P_BUDGET" ] || _msg="budget ${P_BUDGET:-none} -> $BUDGET ($REASON)"
  [ -z "$CHANGES" ] || _msg="${_msg:+$_msg; }$CHANGES"
  # A failure is said once, on the way in, never on every tick of a standing outage.
  _pf="$(st fails)"
  if [ -n "$FAILS" ] && [ "$(printf '%s' "$FAILS" | tr '\n=' '  ')" != "$_pf" ]; then
    _msg="${_msg:+$_msg; }WARN $FAILS"
    log_warn "$FAILS"; log_fix "sh $0 status"; log_end || :
  fi
  [ -z "$_msg" ] || logline "$_msg"
  write_out
  tick_unlock
  box_jobs
  idle_watch
}

cmd_status() {
  DRY=1; NO_GH=1
  signals
  _at="$(st at)"
  printf 'signals   idle %ss (%s; idle after %ss), load1 %s (ceiling %s, raise below %s), %s cores\n' \
    "${IDLE_S:-?}" "$MODE" "$IDLE_AFTER" "${LOAD1:-?}" "$LOAD_CEILING" "$RAISE_BELOW" "${NCPU:-?}"
  if [ -n "$_at" ]; then
    printf 'budget    %s of target %s (last tick %ss ago; last change %ss ago)\n' "$(st budget)" "$(st target)" \
      "$(( NOW - $(num_or "$_at" "$NOW") ))" "$(( NOW - $(num_or "$(st changed_at)" "$NOW") ))"
  else
    printf 'budget    none: no tick has run (%s)\n' "$STATE"
  fi
  printf 'events    listener %s, sampler %s, trigger %s\n' "$(pid_state "$LISTENER")" \
    "$(alive "$SAMPLER" && echo running || echo idle)" "$TRIGGER"
  emergency_state
  if [ -f "$EMERG" ]; then
    printf 'emergency %s%s (last sample: cpu %s%%, memory pressure %s, thermal %s)\n' "$([ "$EM_ON" = 1 ] && echo ON || echo off)" \
      "${EM_WHY:+: $EM_WHY}" "$(ek cpu)" "$(ek mem)" "$(ek therm | sed 's/^$/none/')"
  else printf 'emergency off (no sample yet: the sampler runs only while cores are held)\n'; fi
  decide; probe
  printf 'next tick budget %s -> %s (%s)\n' "${P_BUDGET:-none}" "$BUDGET" "${REASON:-hold}"
  allocate
  printf 'runners   busy on this host: %s\n' "$(printf '%s' "${WORKERS:-none}" | awk '{ $1 = $1; print }')"
  printf '%s' "$MAC" | sed 's/^/          /'
  if [ -n "${LINUX_UNREAD:-}" ]; then
    printf 'linux     unreadable here: docker ps failed (no docker socket: inside a sandbox, or the VM is down); not 0 containers\n'
  else
  printf 'linux     %s container(s), %s; low priority: %s\n' "$(printf '%s' "$LINUX_RUNNERS" | wc -w | tr -d ' ')" \
    "$([ -n "$LINUX_LIST" ] && echo "listed in linux_runners" || echo "discovered (*-linux, actions-runner image)")" "$LOW_PRIORITY"
  printf '%s' "$LINUX_OUT" | sed 's/^/          /'
  fi
  printf '          colima VM cpus: %s\n' "${VM_CPUS:-unread}"
  if [ -n "$VM_CPUS" ] && [ "$WANT_VM" -gt "$VM_CPUS" ]; then
    printf '          the budget would give a Linux runner %s cpus; the VM has %s (resize while it is idle: colima start --cpu %s)\n' \
      "$WANT_VM" "$VM_CPUS" "$IDLE_BUDGET"
  fi
  mem_signals
  printf 'memory    pressure level %s (warn at %s), available %s%% (min %s)%s\n' "${MEM_LEVEL_W:-?}" "$MEM_WARN" "${MEM_AVAIL:-?}" \
    "$MEM_AVAIL_MIN" "${MEM_WHY:+: local slots one at a time}"
  if [ "$COLIMA_CPUS" != 0 ] || [ "$COLIMA_MEMORY" != 0 ]; then
    vm_have
    printf 'vm        colima %s cpus / %s GiB, held at %s / %s GiB; resize %s\n' "${HAVE_CPUS:-?}" "${HAVE_MEM:-?}" "$COLIMA_CPUS" "$COLIMA_MEMORY" \
      "$([ "$COLIMA_AUTO" = 1 ] && echo "by an idle tick (colima_auto=1)" || echo "by hand: sh $0 vm resize")"
  else printf 'vm        size not held (colima_cpus, colima_memory unset)\n'; fi
  if [ "$PRUNE_EVERY" -gt 0 ]; then printf 'prune     every %ss while idle; last at %s\n' "$PRUNE_EVERY" "$(cat "$STATE_DIR/prune_at" 2>/dev/null || echo never)"
  else printf 'prune     off (prune_every=0)\n'; fi
  if [ "$AUTO_DOWN" != 1 ] || [ "$IDLE_DOWN" = 0 ]; then printf 'idle-down off (runners_auto_down=%s, idle-down %s min)\n' "$AUTO_DOWN" "$(( IDLE_DOWN / 60 ))"
  elif [ -e "$OFF_STAMP" ]; then printf 'idle-down the runners are off (harbor runners up --apply starts them)\n'
  elif [ -f "$IDLE_F" ]; then printf 'idle-down runners idle %ss of %ss; sleeper %s\n' "$(( NOW - $(num_or "$(cat "$IDLE_F")" "$NOW") ))" "$IDLE_DOWN" \
    "$(alive "$IDLE_TIMER" && echo running || echo "NOT running (the next idle tick starts it)")"
  else printf 'idle-down after %s min idle; the clock is not running (work, or no tick since)\n' "$(( IDLE_DOWN / 60 ))"; fi
  for _af in "$STATE_DIR"/admit/*; do
    [ -f "$_af" ] || continue
    printf 'admit     %s skipped %s time(s) over %ss (%s)\n' "${_af##*/}" "$(kv "$_af" skips)" "$(( NOW - $(num_or "$(kv "$_af" since)" "$NOW") ))" "$(kv "$_af" why)"
  done
  _used="$(slots_used)"
  _sl="$(st slots)"; _sc="$(st ci_cores)"
  printf 'slots     %s in use of %s (CI holds %s cores at the last tick)\n' "$_used" "${_sl:-none yet}" "${_sc:-?}"
  [ -d "$SLOT_BASE/slots" ] && find "$SLOT_BASE/slots" -type f -exec sh -c 'for f; do printf "          pid %s  %s\n" "${f##*/}" "$(sed -n 3p "$f")"; done' _ {} +
  return 0
}

# ── the box beyond cores: the Colima VM's size and the disk (harbor#1630) ───────────────────────
# A running vz VM cannot be resized and does not give memory back (lima#2789, #4220): the only lever is a restart, and a
# restart kills every running job in it, so it happens only on a VM holding nothing.
bg() { if [ -n "${HARBOR_CI_GOVERNOR_SYNC:-}" ]; then "$@" >/dev/null 2>&1 || :; else nohup "$@" >/dev/null 2>&1 & fi; }
# vm_have → HAVE_CPUS, HAVE_MEM (GiB, rounded): the default profile's size from `colima list --json`; empty when unread.
vm_have() {
  HAVE_CPUS=""; HAVE_MEM=""; HAVE_STATUS=""
  _vj="$("$COLIMA" list --json 2>/dev/null | jq -rs 'map(select(.name == "default"))[0] // empty | "\(.cpus) \((.memory / 1073741824) | round) \(.status // "")"' 2>/dev/null || true)"
  case "$_vj" in [0-9]*' '[0-9]*) HAVE_CPUS="${_vj%% *}"; _vr="${_vj#* }"; HAVE_MEM="${_vr%% *}"; HAVE_STATUS="${_vr#* }"; [ "$HAVE_STATUS" != "$_vr" ] || HAVE_STATUS="" ;; esac
  return 0
}
# vm_busy → VM_BUSY: why the VM may not restart now (empty: it may). A runner not read as idle, docker unread, or a local
# slot taken (a suite may be using docker) each keeps it up.
vm_busy() {
  VM_BUSY=""; DRY=1; NO_GH=1; FAILS=""
  signals; probe
  [ -z "$FAILS" ] || VM_BUSY="$FAILS"
  _bz="$(printf '%s' "$LINUX" | awk 'NF && $2 != "idle" && $2 != "stopped" { printf "%s%s %s", n++ ? ", " : "", $1, $2 }')"
  [ -z "$_bz" ] || VM_BUSY="${VM_BUSY:+$VM_BUSY; }runner(s) not idle: $_bz"
  _sn="$(find "$SLOT_BASE/slots" -type f 2>/dev/null | wc -l | tr -d ' ')"
  [ "${_sn:-0}" = 0 ] || VM_BUSY="${VM_BUSY:+$VM_BUSY; }$_sn local slot(s) taken"
  emergency_state; [ "$EM_ON" != 1 ] || VM_BUSY="${VM_BUSY:+$VM_BUSY; }an emergency is on"
  return 0
}
cmd_vm() {
  RESIZE=0
  case "${1:-}" in resize) RESIZE=1 ;; '') ;; *) log_fail "unknown argument $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;; esac
  mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"; NOW="$(now)"
  if [ "$COLIMA_CPUS" = 0 ] && [ "$COLIMA_MEMORY" = 0 ]; then
    printf 'vm: no size held (set colima_cpus and colima_memory, in GiB, in %s)\n' "$CONF"; return 0
  fi
  vm_have
  [ -n "$HAVE_CPUS" ] || { printf 'vm: %s list read nothing: is the VM up?\n' "$COLIMA"; return 1; }
  # a resize is stop + start: on a VM that is not running (switched off by hand, `harbor runners down`) it would START it
  case "$HAVE_STATUS" in Stopped) printf 'vm: stopped, left as it is (a resize would start it; harbor runners up --apply does)\n'; return 0 ;; esac
  _wc="$COLIMA_CPUS"; [ "$_wc" != 0 ] || _wc="$HAVE_CPUS"
  _wm="$COLIMA_MEMORY"; [ "$_wm" != 0 ] || _wm="$HAVE_MEM"
  printf 'vm: %s cpus / %s GiB, held at %s / %s\n' "$HAVE_CPUS" "$HAVE_MEM" "$_wc" "$_wm"
  if [ "$HAVE_CPUS" = "$_wc" ] && [ "$HAVE_MEM" = "$_wm" ]; then printf 'vm: at its size\n'; return 0; fi
  vm_busy
  if [ -n "$VM_BUSY" ]; then printf 'vm: not restarted now: %s\n' "$VM_BUSY"; [ "$RESIZE" = 0 ] || return 1; return 0; fi
  if [ "$RESIZE" = 0 ]; then
    printf 'vm: would restart it to %s / %s GiB (sh %s vm resize): every runner in it restarts, none is busy now\n' "$_wc" "$_wm" "$0"; return 0
  fi
  logline "vm: restarting Colima $HAVE_CPUS cpus/${HAVE_MEM}GiB -> $_wc/${_wm}GiB (every runner idle)"
  if "$COLIMA" stop >/dev/null 2>&1 && "$COLIMA" start --cpu "$_wc" --memory "$_wm" >/dev/null 2>&1; then
    vm_have
    if [ "$HAVE_CPUS" = "$_wc" ] && [ "$HAVE_MEM" = "$_wm" ]; then logline "vm: Colima up at $_wc cpus/${_wm}GiB"; printf 'vm: up at %s / %s GiB\n' "$_wc" "$_wm"
    else logline "WARN vm: Colima up at ${HAVE_CPUS:-?} cpus/${HAVE_MEM:-?}GiB, not $_wc/${_wm}GiB"; printf 'vm: up, but at %s / %s GiB\n' "${HAVE_CPUS:-?}" "${HAVE_MEM:-?}"; post; return 1; fi
  else
    # The stop may have worked and the start not: bring it back at whatever size it had, so the runners are not left down.
    "$COLIMA" start >/dev/null 2>&1 || :
    logline "WARN vm: the Colima restart to $_wc/${_wm}GiB failed; started again as it was"
    printf 'vm: restart failed (%s start --cpu %s --memory %s); started again as it was\n' "$COLIMA" "$_wc" "$_wm"; post; return 1
  fi
  post
}
cmd_prune() {
  DRY=0
  case "${1:-}" in --dry-run) DRY=1 ;; '') ;; *) log_fail "unknown option $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;; esac
  NOW="$(now)"; CHANGES=""; FAILS=""
  _uv="$(command -v uv 2>/dev/null || :)"
  [ -n "$_uv" ] || for _d in "$HOME/.local/bin" /opt/homebrew/bin; do [ ! -x "$_d/uv" ] || { _uv="$_d/uv"; break; }; done
  _before="$(df -k "$HOME" 2>/dev/null | awk 'NR == 2 { print $4 }')"
  act "docker build cache older than 7 days pruned" docker builder prune -f --filter until=168h || :
  act "dangling docker images pruned" docker image prune -f || :
  if [ -n "$_uv" ]; then act "uv cache pruned" "$_uv" cache prune || :; else fail "uv not found: its cache not pruned"; fi
  [ "$DRY" = 0 ] || return 0
  _after="$(df -k "$HOME" 2>/dev/null | awk 'NR == 2 { print $4 }')"
  _fr=""; case "$_before$_after" in *[!0-9]*|'') ;; *) _fr="; disk free $(( (_after - _before) / 1024 )) MB more" ;; esac
  _m="prune: ${CHANGES:-nothing pruned}${FAILS:+; WARN $FAILS}$_fr"
  logline "$_m"; printf '%s\n' "$_m"
}
# After a tick, its lock given back: the VM resize (colima_auto=1) and the prune (prune_every > 0), each only while the box
# holds nothing, each detached so no decision waits on it, each at most once per its own interval.
box_jobs() {
  [ "$HELD" = 0 ] && [ "${EMERG_APPLIED:-0}" = 0 ] || return 0
  if [ "$COLIMA_AUTO" = 1 ] && { [ "$COLIMA_CPUS" != 0 ] || [ "$COLIMA_MEMORY" != 0 ]; }; then
    _vt="$(num_or "$(cat "$STATE_DIR/vm_tried_at" 2>/dev/null || :)" 0)"
    if [ $(( NOW - _vt )) -ge "$VM_RETRY" ]; then printf '%s\n' "$NOW" > "$STATE_DIR/vm_tried_at"; bg sh "$0" vm resize; fi
  fi
  if [ "$PRUNE_EVERY" -gt 0 ] && [ "$MODE" = idle ]; then
    _pa="$(num_or "$(cat "$STATE_DIR/prune_at" 2>/dev/null || :)" 0)"
    if [ $(( NOW - _pa )) -ge "$PRUNE_EVERY" ]; then printf '%s\n' "$NOW" > "$STATE_DIR/prune_at"; bg sh "$0" prune; fi
  fi
  return 0
}

# idle_watch — after a tick: every Linux runner read idle (stopped ones aside, at least one idle), no core held, no emergency
# and no off stamp starts the clock and the sleeper; anything else clears the clock, so the sleeper finds nothing to do.
idle_watch() {
  _iw=1
  { [ "$AUTO_DOWN" = 1 ] && [ "$IDLE_DOWN" -gt 0 ]; } || _iw=0
  { [ "$HELD" = 0 ] && [ "${EMERG_APPLIED:-0}" = 0 ] && [ ! -e "$OFF_STAMP" ]; } || _iw=0
  # an unread or busy runner is not an idle one; docker unread leaves LINUX empty, which is no idle runner
  [ "$_iw" = 0 ] || printf '%s' "$LINUX" | awk 'NF && $2 == "idle" { i++ } NF && $2 != "idle" && $2 != "stopped" { b++ } END { exit !(i > 0 && b == 0) }' || _iw=0
  if [ "$_iw" = 0 ]; then rm -f "$IDLE_F"; return 0; fi
  [ -f "$IDLE_F" ] || printf '%s\n' "$NOW" > "$IDLE_F"
  alive "$IDLE_TIMER" || bg sh "$0" idle
  return 0
}

# The sleeper. It holds no lock and decides nothing until the clock has run out; then a fresh probe (vm_busy: a runner
# not idle, docker unread, a slot taken or an emergency each refuses) and `down --apply`, which refuses a busy runner too.
cmd_idle() {
  [ -d "$STATE_DIR" ] || return 0   # only a tick starts it, and a tick made the dir: one removed since means nothing is governed
  # single flight: the pidfile made with O_EXCL (set -C), as the tick lock is, so two ticks racing start one sleeper; a dead one's is taken over once
  if ! ( set -C; pidfile "$IDLE_TIMER" ) 2>/dev/null; then
    alive "$IDLE_TIMER" && return 0
    rm -f "$IDLE_TIMER"; ( set -C; pidfile "$IDLE_TIMER" ) 2>/dev/null || return 0
  fi
  trap 'rm -f "$IDLE_TIMER"' EXIT
  trap 'exit 0' TERM INT HUP
  while :; do
    NOW="$(now)"
    _is="$(num_or "$(cat "$IDLE_F" 2>/dev/null || :)" "")"
    # an unreadable clock (a torn write) is dropped, or idle_watch, which writes only an absent one, would keep it forever
    [ -n "$_is" ] || { rm -f "$IDLE_F"; return 0; }
    [ "$AUTO_DOWN" = 1 ] && [ "$IDLE_DOWN" -gt 0 ] || return 0   # turned off while the clock ran
    _left=$(( _is + IDLE_DOWN - NOW ))
    if [ "$_left" -gt 0 ]; then
      # at most 300s a sleep: a Mac asleep stops the timer, so the wall clock is read again on every wake
      [ "$_left" -le 300 ] || _left=300
      # a frozen test clock never runs out: say the sleep instead, and the suite calls again at a later time
      if [ -n "${HARBOR_TEST_NOW:-}" ]; then printf 'idle: would sleep %ss\n' "$_left"; return 0; fi
      sleep "$_left"; continue
    fi
    vm_busy; NOW="$(now)"
    if [ -n "$VM_BUSY" ] || [ -e "$OFF_STAMP" ]; then rm -f "$IDLE_F"; return 0; fi   # the next idle tick starts a new clock
    _m=$(( (NOW - _is) / 60 ))
    if sh "$RUNNERS_BIN" down --apply >/dev/null 2>&1; then
      # success is the stamp `down` leaves, not its exit: a stamp it could not write is only its warning
      if [ -e "$OFF_STAMP" ]; then
        logline "runners idle ${_m} min with nothing held: switched off (ci-runners.sh down --apply; harbor runners up --apply brings them back; runners_auto_down=0 stops this)"
      else logline "WARN runners idle ${_m} min: ci-runners.sh down --apply exited 0 but left no off stamp ($OFF_STAMP); the next idle tick tries again"; fi
    else
      logline "WARN runners idle ${_m} min: ci-runners.sh down --apply failed (sh $RUNNERS_BIN down shows why)"
    fi
    rm -f "$IDLE_F"; post; return 0
  done
}

# ── run: one local slot per command ─────────────────────────────────────────────────────────────
# Under LC_ALL=C: lstart follows the locale, and launchd (C) and a session (en_NZ: `Fri 20 Nov`, not `Fri Nov 20`) must
# write and read one spelling, or every pid check across them fails (harbor#1630: status said the listener was not running).
lstart() { LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ' || true; }
# Across the confinement kill -0 says "not permitted" of a live pid (measured 2026-12-09, harbor#1032): only
# "no such process" is gone, or a sandboxed run frees every slot an unconfined one holds.
gone() { if _ke="$(kill -0 "$1" 2>&1)"; then return 1; fi; case "$_ke" in *ermit*) return 1 ;; esac; return 0; }
# The slots dir is writable from the confinement (harbor#1032), so an unconfined run trusts nothing in it: a symlinked
# dir is refused, and a slot is a regular file named by a pid whose first line is that pid. Without it a planted
# `slots -> <dir>` let an unconfined run delete the regular files of <dir> (reproduced 2026-12-09).
slots_real() { [ -d "$SLOT_BASE/slots" ] && [ ! -L "$SLOT_BASE/slots" ] && [ ! -L "$SLOT_BASE" ]; }
slot_file() {
  [ -f "$1" ] && [ ! -L "$1" ] || return 1
  case "${1##*/}" in ''|*[!0-9]*) return 1 ;; esac
  [ "$(sed -n 1p "$1" 2>/dev/null)" = "${1##*/}" ]
}
# slots_used — the slots that count: a small command running over budget is on record only (its fourth line)
slots_used() {
  _un=0
  for _uf in "$SLOT_BASE"/slots/*; do
    [ -f "$_uf" ] || continue
    [ "$(sed -n 4p "$_uf" 2>/dev/null)" = over ] || _un=$(( _un + 1 ))
  done
  printf '%s' "$_un"
}
reclaim() {
  slots_real || return 0
  for _f in "$SLOT_BASE"/slots/*; do
    slot_file "$_f" || continue
    _p="${_f##*/}"
    gone "$_p" && { rm -f "$_f"; continue; }
    # ps reads no start time inside the confinement (measured 2026-12-09): only two known, different ones free a slot.
    _fl="$(sed -n 2p "$_f" 2>/dev/null)" || continue   # its owner gave it back since the listing
    _pl="$(lstart "$_p")"
    if [ -n "$_fl" ] && [ -n "$_pl" ] && [ "$_fl" != "$_pl" ]; then rm -f "$_f"; fi
    # A slot taken in the confinement has no start time: a pid that started after the slot was written is not its holder.
    if [ -z "$_fl" ] && [ -n "$_pl" ] && younger "$_p" "$_f"; then rm -f "$_f"; fi
  done
}
file_age() { _fm="$(date -r "$1" +%s 2>/dev/null)" || return 1; printf '%s' "$(( $(date +%s) - _fm ))"; }   # <file> → seconds since it was written
# younger <pid> <file> — the process started over 60s after the file was written (60: rounding and a small clock step)
younger() {
  _ya="$(LC_ALL=C ps -o etime= -p "$1" 2>/dev/null | awk '{ d = 0; if (split($1, a, "-") == 2) { d = a[1]; $1 = a[2] }
    n = split($1, t, ":"); s = 0; for (i = 1; i <= n; i++) s = s * 60 + t[i]; print d * 86400 + s }')"
  _yf="$(file_age "$2")" || return 1
  [ -n "$_ya" ] && [ $(( _ya + 60 )) -lt "$_yf" ]
}
# firsts → FIRSTS: the pushes waiting now. As with a slot, nothing in the dir is trusted: a regular file naming its own pid.
firsts() {
  FIRSTS=0
  for _f in "$SLOT_BASE"/first.*; do
    [ -f "$_f" ] && [ ! -L "$_f" ] || continue
    _p="${_f##*/first.}"; case "$_p" in ''|*[!0-9]*) continue ;; esac
    [ "$(sed -n 1p "$_f" 2>/dev/null)" = "$_p" ] || continue
    _ag="$(file_age "$_f")" || continue
    if gone "$_p" || [ "$_ag" -gt 30 ]; then rm -f "$_f"; else FIRSTS=$(( FIRSTS + 1 )); fi
  done
}
# holders — who has the slots and for how long, three at most, one line. The text is a file the confinement can write, and
# an agent reads it: printable ASCII only, cut short.
holders() {
  _hn=0
  for _f in "$SLOT_BASE"/slots/*; do
    slot_file "$_f" || continue
    _hn=$(( _hn + 1 )); [ "$_hn" -le 3 ] || continue
    _ag="$(file_age "$_f")" || _ag=0
    if [ "$_ag" -ge 60 ]; then _ag="$(( _ag / 60 ))m"; else _ag="${_ag}s"; fi
    printf '%spid %s for %s: %s' "$([ "$_hn" = 1 ] || echo '; ')" "${_f##*/}" "$_ag" "$(sed -n 3p "$_f" 2>/dev/null | LC_ALL=C tr -cd ' -~' | cut -c1-80)"
  done
  [ "$_hn" -le 3 ] || printf '; and %s more' "$(( _hn - 3 ))"
}
lock() {
  if ( set -C; echo $$ > "$SLOT_BASE/slots.lock" ) 2>/dev/null; then return 0; fi
  _lp="$(lock_holder "$SLOT_BASE/slots.lock")"
  if [ -n "$_lp" ] && gone "$_lp" && [ "$(lock_holder "$SLOT_BASE/slots.lock")" = "$_lp" ]; then
    rm -rf "$SLOT_BASE/slots.lock"
  fi
  return 1
}
unlock() { rm -rf "$SLOT_BASE/slots.lock"; }
post() { notifyutil -p "$EVENT_KEY" >/dev/null 2>&1 || :; }
limit() {
  _a="$(num_or "$(st at)" 0)"
  # An event-driven governor may not have ticked for hours: a stale state is decided now, not trusted.
  if [ $(( NOW - _a )) -gt "$STALE_AFTER" ]; then ( cmd_tick ) >/dev/null 2>&1 || :; NOW="$(now)"; _a="$(num_or "$(st at)" 0)"; fi
  _s="$(num_or "$(st slots)" "")"
  if [ -n "$_s" ] && [ $(( NOW - _a )) -le "$STALE_AFTER" ]; then LIMIT="$_s"; LIMIT_WHY="budget $(st budget), CI holds $(st ci_cores) cores"
  else LIMIT=$(( ACTIVE_BUDGET / 2 )); [ "$LIMIT" -ge 1 ] || LIMIT=1; LIMIT_WHY="no fresh tick, so a fallback of $LIMIT"; fi
  # Memory (harbor#1630): a slot is cores, but on this box memory ran out first; under pressure, one suite at a time.
  mem_signals
  if [ -n "$MEM_WHY" ] && [ "$LIMIT" -gt 1 ]; then LIMIT=1; LIMIT_WHY="$MEM_WHY, so one at a time"; fi
}

cmd_run() {
  _out=""; _cost=""; _first=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --cost) [ $# -ge 2 ] || { log_fail "--cost needs CPU-seconds"; log_fix "sh $0 --help"; log_end || :; exit 2; }; _cost="$2"; shift 2 ;;
      --first) _first=1; shift ;;
      --out) [ $# -ge 2 ] || { log_fail "--out needs a file"; log_fix "sh $0 --help"; log_end || :; exit 2; }; _out="$2"; shift 2 ;;
      --) shift; break ;;
      *) break ;;
    esac
  done
  [ $# -gt 0 ] || { log_fail "run needs a command"; log_fix "sh $0 run -- <cmd…>"; log_end || :; exit 2; }
  if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${HARBOR_CI_GOVERNOR_SLOT:-}" ] || [ ! -d "$STATE_DIR" ]; then
    if [ -n "$_out" ]; then exec "$@" > "$_out" 2>&1; else exec "$@"; fi
  fi
  mkdir -p "$SLOT_BASE/slots" 2>/dev/null || :
  # A slot dir it cannot write (a confinement without the harbor#1032 row, harbor#555) never yields the lock, and the deadline
  # is read only under it: the command waited forever. A throttle, not a gate: run it now, and say so.
  if ! { printf "" > "$SLOT_BASE/.w.$$"; } 2>/dev/null; then
    printf '[check:ci.governor] ci-governor: %s is not writable here, so this runs without a slot\n' "$SLOT_BASE" >&2
    if [ -n "$_out" ]; then exec "$@" > "$_out" 2>&1; else exec "$@"; fi
  fi
  rm -f "$SLOT_BASE/.w.$$"
  if ! slots_real; then
    printf '[check:ci.governor] ci-governor: %s/slots is not a plain directory, so this runs without a slot\n' "$SLOT_BASE" >&2
    logline "WARN run: $SLOT_BASE/slots is not a plain directory (planted?), so runs take no slot until it is removed"
    if [ -n "$_out" ]; then exec "$@" > "$_out" 2>&1; else exec "$@"; fi
  fi
  _t0="$(date +%s)"; _said=""; _y0=""; _small=""; _dl="$RUN_DEADLINE"
  _cost="$(num_or "${_cost%%.*}" "")"
  if [ -n "$_cost" ] && [ "$_cost" -lt "$SMALL_COST" ] && [ "$SMALL_WAIT" -lt "$_dl" ]; then _dl="$SMALL_WAIT"; _small=1; fi
  _mk="$SLOT_BASE/first.$$"
  if [ -n "$_first" ]; then trap 'rm -f "$_mk"' EXIT; trap 'rm -f "$_mk"; exit 130' INT TERM HUP; fi
  _over=""
  take() { printf '%s\n%s\n%s\n%s\n' "$$" "$(lstart $$)" "$(printf '%s' "$*" | tr '\n' ' ')" "$_over" > "$SLOT_BASE/slots/$$" 2>/dev/null || :; }
  # A small command over budget is on record, so the emergency stop and the sampler find it, and not counted: a few of them
  # kept a push waiting longer than no queue at all did.
  take_over() { [ -z "$_small" ] || _over=over; take "$@"; }
  while :; do
    # Refreshed in place, so no look finds it missing; the confinement can plant a link or a directory at this name, so
    # touch follows no link (-h) and creates nothing (-c), and anything but a plain file is removed and made anew.
    if [ -z "$_first" ]; then :
    elif [ -f "$_mk" ] && [ ! -L "$_mk" ]; then touch -c -h "$_mk" 2>/dev/null || :
    else rm -f "$_mk" 2>/dev/null || :; ( set -C; echo $$ > "$_mk" ) 2>/dev/null || :; fi
    if lock; then
      reclaim; limit; firsts
      _used="$(slots_used)"
      _now="$(date +%s)"; _el=$(( _now - _t0 ))
      if [ "$_used" -lt "$LIMIT" ]; then
        if [ -n "$_first" ] || [ $(( LIMIT - _used )) -gt "$FIRSTS" ]; then take "$@"; unlock; break; fi
        [ -n "$_y0" ] || _y0="$_now"
        if [ $(( _now - _y0 )) -ge "$FIRST_YIELD" ]; then take "$@"; unlock; break; fi
        LIMIT_WHY="a push goes first"
      fi
      # Any wait is said, even one the deadline ends at once: in full once, then a short line every say_every.
      if [ -z "$_said" ]; then
        # An --out caller prints its own status line without a newline (pre-push's `run X … ok`): break it first.
        [ -z "$_out" ] || printf '\n' >&2
        _who="$(holders)"
        printf 'ci-governor: waiting for a CPU slot: %s of %s in use (%s)\n' "$_used" "$LIMIT" "$LIMIT_WHY" >&2
        [ -z "$_who" ] || printf '  held by %s\n' "$_who" >&2
        printf '  this command starts by itself when a slot is free, in %ss at the latest: go on with other work, do not poll or start it again\n' \
          "$(( _dl > _el ? _dl - _el : 0 ))" >&2
        _said=$_el
      elif [ $(( _el - _said )) -ge "$SAY_EVERY" ]; then
        printf 'ci-governor: still waiting: %s of %s in use, runs in %ss at the latest\n' "$_used" "$LIMIT" "$(( _dl > _el ? _dl - _el : 0 ))" >&2
        _said=$_el
      fi
      if [ "$_el" -ge "$_dl" ]; then
        printf 'ci-governor: waited %ss, the deadline; running over budget (%s of %s slots in use)\n' "$_el" "$_used" "$LIMIT" >&2
        take_over "$@"; unlock; break
      fi
      unlock
    elif [ $(( $(date +%s) - _t0 )) -ge "$_dl" ]; then
      # The lock is another process's: the deadline holds without it, and the lock is left alone.
      printf 'ci-governor: waited %ss, the deadline; the slots lock is held, so running over budget\n' "$(( $(date +%s) - _t0 ))" >&2
      take_over "$@"; break
    fi
    sleep "${HARBOR_CI_GOVERNOR_POLL:-3}"
  done
  [ -z "$_first" ] || rm -f "$_mk"
  post   # a slot is held: the governor decides, and samples while it is
  trap 'rm -f "$SLOT_BASE/slots/$$"; post' EXIT
  trap 'rm -f "$SLOT_BASE/slots/$$"; post; exit 130' INT TERM HUP
  HARBOR_CI_GOVERNOR_SLOT=$$; export HARBOR_CI_GOVERNOR_SLOT
  if [ -n "$_out" ]; then
    if "$@" > "$_out" 2>&1; then _rc=0; else _rc=$?; fi
  else
    if "$@"; then _rc=0; else _rc=$?; fi
  fi
  exit "$_rc"
}

cmd_resume() {
  DRY=0; CHANGES=""; NOW="$(now)"
  resume_all "resumed by hand"
  [ -z "$CHANGES" ] || logline "$CHANGES"
  printf '%s\n' "${CHANGES:-nothing was stopped or backgrounded}"
}

# One wake-up: a sample (unless the sampler is already sampling), a tick, and the sampler if cores are held.
cmd_event() {
  mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"
  NOW="$(now)"
  if alive "$SAMPLER"; then cmd_tick; else cmd_sample; [ "$TICKED" = 1 ] || cmd_tick; fi
  if [ "$(st held)" = 1 ] || [ "$(ek on)" = 1 ]; then
    alive "$SAMPLER" || { nohup sh "$0" sampler >/dev/null 2>&1 & }
  fi
  return 0
}

# Samples every sample_interval and ticks every tick_interval while cores are held or an emergency is on,
# then exits: the only loop in the governor, and it does not outlive the work.
cmd_sampler() {
  mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"
  alive "$SAMPLER" && exit 0
  pidfile "$SAMPLER"
  trap 'DRY=0; CHANGES=""; resume_all "the sampler stopped"; [ -z "$CHANGES" ] || logline "$CHANGES"; rm -f "$SAMPLER"; exit 0' TERM INT HUP
  LAST_TICK="$(num_or "$(st at)" 0)"; IN_SAMPLER=1; SAMPLE_N=0
  while :; do
    cmd_sample   # sets NOW, at the sample's start
    if [ $(( NOW - LAST_TICK )) -ge "$TICK_INTERVAL" ]; then cmd_tick; LAST_TICK="$NOW"; fi
    held_now; [ "$HELD_NOW" = 1 ] || [ "$EM_ON" = 1 ] || break
    SAMPLE_N=$(( (SAMPLE_N + 1) % SLOW_EVERY ))
    sleep "$SAMPLE_INTERVAL"
  done
  rm -f "$SAMPLER"
}

# A container job's trigger line becomes ci.job.start or ci.job.done on the event bus (harbor#1367, contracts/event-kinds.tsv),
# detached so the bus never delays a decision. An old three-field line, or one with an odd field, publishes nothing.
publish_job() { # <trigger line>
  [ -f "$HERE/event-bus.sh" ] || return 0
  [ "${#1}" -le 512 ] || return 0   # a job writes this line; the hook's own is under 400
  # The group's stdin is the line: a `</dev/null` on it would replace the pipe, and read would see nothing.
  printf '%s\n' "$1" | {
    read -r _ts _run _job _ph _repo _rest || exit 0
    case "$_ph" in start) _kind=ci.job.start ;; done) _kind=ci.job.done ;; *) exit 0 ;; esac
    case "$_run$_job$_repo" in *[!A-Za-z0-9._/-]*) exit 0 ;; esac
    case "$_repo" in */*) ;; *) exit 0 ;; esac
    sh "$HERE/event-bus.sh" emit "$_kind" "$_repo:$_run:$_job" --src ci-governor --repo "${_repo##*/}" \
      --data "{\"run_id\":\"$_run\",\"job\":\"$_job\",\"repo\":\"$_repo\"}" </dev/null
  } >/dev/null 2>&1 &
}

# follow_triggers [first line] — one tail a trigger file, started at listen (from its end, `0`) and again on every wake, so a
# runner made later is heard, from its first line.
# The folders are a job's to write (harbor#1895): a link or a pipe is never opened, and a file a job replaced is
# followed anew. $STATE_DIR/tails holds `pid<TAB>inode<TAB>file`.
follow_triggers() {
  for _f in "$TRIGGER" "${TRIGGER%/*}".d/*/trigger; do
    [ -f "$_f" ] && [ ! -L "$_f" ] || continue
    _ino="$(ls -i "$_f" 2>/dev/null | awk '{ print $1; exit }')"
    [ -n "$_ino" ] || continue   # unread: the tail there is left, a new one would replay the file
    _was="$(awk -F'\t' -v f="$_f" '$3 == f { print $1 " " $2 }' "$_tails")"
    _from="${1:-+1}"
    if [ "${_was#* }" = "$_ino" ]; then
      ! kill -0 "${_was%% *}" 2>/dev/null || continue
      _from=0   # the tail died: from the end, a replay would report every old job again; a line written since is missed
    elif [ -n "$_was" ]; then kill "${_was%% *}" 2>/dev/null || :; fi
    tail -n "$_from" -f "$_f" > "$_fifo" 2>/dev/null &
    { awk -F'\t' -v f="$_f" '$3 != f' "$_tails"; printf '%s\t%s\t%s\n' "$!" "$_ino" "$_f"; } > "$_tails.n" && mv "$_tails.n" "$_tails"
  done
}
stop_triggers() { while read -r _p _rest; do kill "$_p" 2>/dev/null || :; done < "$_tails"; rm -f "$_tails"; }

# What launchd keeps alive. Blocking streams into one FIFO; the read below is the only wait.
cmd_listen() {
  mkdir -p "$SLOT_BASE/slots" "$CACHE_DIR"
  alive "$LISTENER" && { log_fail "a listener already runs"; log_fix "sh $0 status"; log_end || :; exit 2; }
  pidfile "$LISTENER"
  # anything but a plain file there is a job's doing: a pipe would block the open below for ever
  { [ -f "$TRIGGER" ] && [ ! -L "$TRIGGER" ]; } || rm -rf "$TRIGGER"
  [ -f "$TRIGGER" ] || { mkdir -p "$(dirname "$TRIGGER")" && : > "$TRIGGER"; } 2>/dev/null || :
  _fifo="$STATE_DIR/events.fifo"; rm -f "$_fifo"; mkfifo "$_fifo"
  _np=""; _tails="$STATE_DIR/tails"; : > "$_tails"
  # shellcheck disable=SC2046,SC2086  # the key list, split on purpose
  notifyutil -w "$EVENT_KEY" $(for _k in $OS_KEYS; do printf ' -w %s' "$_k"; done) > "$_fifo" 2>/dev/null & _np=$!
  follow_triggers 0   # each tail opens the FIFO in its own process, so none waits here for the reader below
  trap 'kill $_np 2>/dev/null; stop_triggers; _sp="$(kv_pid "$SAMPLER")"; [ -z "$_sp" ] || kill "$_sp" 2>/dev/null; DRY=0; CHANGES=""; resume_all "the governor stopped"; [ -z "$CHANGES" ] || logline "$CHANGES"; rm -f "$LISTENER" "$_fifo"; exit 0' TERM INT HUP
  sh "$0" event start || :
  exec 3< "$_fifo"
  while read -r _line <&3; do
    case " $_line " in *" $EVENT_KEY "*|*" com.apple.system."*|*" kern.memorystatus"*) _what="notify" ;; *) _what="trigger" ;; esac
    [ "$_what" != trigger ] || publish_job "$_line"
    follow_triggers
    sh "$0" event "$_what" || :
  done
  kill $_np 2>/dev/null || :; stop_triggers
}

case "${1:-}" in
  listen) cmd_listen ;;
  event) cmd_event ;;
  sampler) cmd_sampler ;;
  sample) shift; cmd_sample "$@" ;;
  resume) cmd_resume ;;
  tick) shift; cmd_tick "$@" ;;
  status) cmd_status ;;
  run) shift; cmd_run "$@" ;;
  vm) shift; cmd_vm "$@" ;;
  prune) shift; cmd_prune "$@" ;;
  idle) cmd_idle ;;
  -h|--help|'') usage; exit 0 ;;
  *) log_fail "unknown command $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;;
esac
