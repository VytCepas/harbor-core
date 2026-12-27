#!/usr/bin/env sh
# power.test.sh (harbor#1692) — Colima and the runners are MANUAL (operator decision 2026-12-05): `down` stops the runner containers and then the VM and
# refuses a running job, `up --apply` starts the VM and brings every stopped runner back, and while the runners are off `tick` is one light read that
# says when queued self-hosted work waits for them (cache/ci-runners-suggest.json) and never raises the docker-down alarm. Stubbed gh, docker and colima.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/ci/ci-runners-fixture.sh"
# a VM that is off answers no docker call: colima stop leaves docker.fail, colima start removes it (colima.startfail: it will not start)
COLIMA="$T_TMP/colima"
cat > "$COLIMA" <<'STUB'
#!/bin/sh
echo "$*" >> "$FX/colima.log"
case "$1" in
  status) if [ -f "$FX/colima.unknown" ]; then echo "level=fatal msg=\"error retrieving current status: boom\"" >&2; exit 1; fi
          if [ -f "$FX/docker.fail" ] && [ ! -f "$FX/colima.up" ]; then echo "level=fatal msg=\"colima [profile=default] is not running\"" >&2; exit 1; fi
          echo "colima is running using macOS Virtualization.Framework" ;;
  stop) [ ! -f "$FX/colima.stopfail" ] || exit 1; : > "$FX/docker.fail" ;;
  start) [ ! -f "$FX/colima.startfail" ] || { echo "FATA[0000] error starting vm" >&2; exit 1; }; rm -f "$FX/docker.fail" ;;
  *) echo "UNEXPECTED colima call: $*" >> "$FX/unexpected.log"; exit 1 ;;
esac
STUB
chmod +x "$COLIMA"
PLIST="$T_TMP/sh.brew.colima.plist"
export HARBOR_CI_COLIMA="$COLIMA" HARBOR_CI_AUTOSTART_PLIST="$PLIST" HARBOR_STATUS_DIR="$FX/state"
STAMP="$CACHE/ci-runners-off.stamp"; SUG="$CACHE/ci-runners-suggest.json"; AL="$CACHE/ci-runner-alarm.json"
ncol() { if [ -f "$FX/colima.log" ]; then grep -c "^$1" "$FX/colima.log" || true; else echo 0; fi; }
nstop() { nlines "$FX/stops.log"; }
cstate() { awk -v n="$1" '$1 == n { print $3 }' "$FX/containers"; }
ago() { date -u -r "$(($1))" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$(($1))" +%Y-%m-%dT%H:%M:%SZ; }
sug() { jq -r "$1" "$SUG"; }
# fleet — two fleet runners and the governance one, all up; the VM answers
fleet() { reset; rm -f "$PLIST"; container alpha-linux port-linux-runner:local running; container beta-linux port-linux-runner:local running
          container harbor-linux port-linux-runner:local running; runner alpha online false 7; runner beta online false 8
          # the sections above test the read-only standby: the start is off unless a section sets AUTOUP_ON=1 (the on-demand ones below)
          [ "${AUTOUP_ON:-0}" = 1 ] || printf 'auto-up 0\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"; }
# queue <repo> <run-id> <run-age-s> <job-labels-json> <job-age-s> — one queued run and its one queued job
queue() {
  mkdir -p "$FX/queue" "$FX/jobs"; _f="$FX/queue/$1.queued.json"; [ -f "$_f" ] || echo '{"workflow_runs":[]}' > "$_f"
  jq -c --argjson id "$2" --arg at "$(ago "NOW - $3")" '.workflow_runs += [{id: $id, created_at: $at}]' "$_f" > "$_f.n" && mv "$_f.n" "$_f"
  printf '{"jobs":[{"id":%s,"status":"queued","labels":%s,"created_at":"%s"}]}\n' "$(($2 * 10))" "$4" "$(ago "NOW - $5")" > "$FX/jobs/$2.json"
}
SELF='["self-hosted","Linux","ARM64"]'

t_section "down: a dry run changes nothing"
fleet; OUT="$(run down)"; RC=$?
t_eq "exit 0" 0 "$RC"
t_has "it names every runner it would stop, the governance one too" "$OUT" "alpha-linux beta-linux harbor-linux"
t_has "...and the VM" "$OUT" "then stop Colima"
t_eq "no container stopped, no colima call, no stamp" "0 0 no" "$(nstop) $(ncol st) $([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "no GitHub call: it works with no network" 0 "$(nlines "$FX/gh.log")"

t_section "down: refuses while a runner executes a job"
fleet; : > "$FX/busy.beta-linux"; OUT="$(run down --apply)"; RC=$?
t_eq "exit 1" 1 "$RC"
t_has "it names the busy runner" "$OUT" "running a job: beta-linux"
t_eq "nothing stopped, the VM left up, no stamp" "0 0 no" "$(nstop) $(ncol st) $([ -f "$STAMP" ] && echo yes || echo no)"
t_has "the way out is named" "$OUT" "down --apply --force"
fleet; : > "$FX/busy.harbor-linux"; OUT="$(run down --apply)"
t_has "a busy governance runner counts too" "$OUT" "running a job: harbor-linux"
t_eq "...nothing stopped" 0 "$(nstop)"

t_section "down --apply: runners first, then the VM, and a stamp that names them"
fleet; OUT="$(run down --apply)"; RC=$?
t_eq "exit 0" 0 "$RC"
t_eq "every runner container was stopped (not removed)" "3 0" "$(nstop) $(grep -c '^rm ' "$FX/docker.log" || true)"
t_eq "...they read exited" "exited exited exited" "$(cstate alpha-linux) $(cstate beta-linux) $(cstate harbor-linux)"
t_eq "the VM was stopped once, after the runners" "1" "$(ncol stop)"
t_eq "the stamp names when and what" "at $NOW stopped alpha-linux stopped beta-linux stopped harbor-linux" "$(grep -v '^repo ' "$STAMP" | tr '\n' ' ' | sed 's/ $//')"
t_eq "no GitHub registration was touched" 0 "$(nlines "$FX/deletes.log")"
t_eq "no stub call off script" 0 "$(nlines "$FX/unexpected.log")"

t_section "down --apply --force ends a job; another container keeps the VM up"
fleet; : > "$FX/busy.beta-linux"; container devdb postgres:16 running; OUT="$(run down --apply --force)"; RC=$?
t_eq "exit 0" 0 "$RC"
t_has "it says which job it ended" "$OUT" "--force: ending the job of beta-linux"
t_eq "the runners are stopped, devdb is not" "3 running" "$(nstop) $(cstate devdb)"
t_eq "the VM stays up, because devdb lives in it" 0 "$(ncol stop)"
t_has "...and says so" "$OUT" "Colima left up: it also runs devdb"
t_eq "the stamp is still left" yes "$([ -f "$STAMP" ] && echo yes || echo no)"
t_exit "--force belongs to a bare down only" 2 env FX="$FX" HARBOR_TEST_GH="$GH" HARBOR_CI_DOCKER="$DOCKER" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_ROOT/bin/ci-runners.sh" down alpha --apply --force
t_exit "--force on another verb is refused" 2 env FX="$FX" HARBOR_TEST_GH="$GH" HARBOR_CI_DOCKER="$DOCKER" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_ROOT/bin/ci-runners.sh" up --force

t_section "down --apply when docker is silent but Colima is not known to be down: no stamp, non-zero"
fleet; : > "$FX/docker.fail"; : > "$FX/colima.unknown"; OUT="$(run down --apply)"; RC=$?
t_eq "colima status unreadable: exit 1" 1 "$RC"
t_eq "...no stamp left, nothing stopped" "no 0" "$([ -f "$STAMP" ] && echo yes || echo no) $(nstop)"
t_has "...and it says why" "$OUT" "not known to be down"
fleet; : > "$FX/docker.fail"; : > "$FX/colima.up"
OUT="$(run down --apply)"; RC=$?
t_eq "colima says running while docker is silent (a broken socket, not a stopped VM): exit 1, no stamp" "1 no" "$RC $([ -f "$STAMP" ] && echo yes || echo no)"

t_section "down --apply when the VM is already down: the stamp, no container to stop"
fleet; : > "$FX/docker.fail"; OUT="$(run down --apply)"; RC=$?
t_eq "exit 0" 0 "$RC"
t_eq "stamp left with no names, colima asked its status only (never stopped or started)" "at $NOW 1 00" "$(grep -v '^repo ' "$STAMP" | tr '\n' ' ' | sed 's/ $//') $(ncol status) $(ncol stop)$(ncol start)"

t_section "down names the login job that would bring Colima back"
fleet; : > "$PLIST"; OUT="$(run down)"
t_has "while the brew job is installed, the dry run says Colima is not manual yet" "$OUT" "Colima still starts at login"
t_has "...and the operator step" "$OUT" "brew services stop colima"
fleet; OUT="$(run down)"
t_hasnt "no job installed: no such line" "$OUT" "Colima still starts at login"
fleet; : > "$PLIST"; OUT="$(run list)"
t_has "list says it too" "$OUT" "Colima still starts at login"

t_section "up: with the VM down it starts Colima and brings every runner back"
fleet; run down --apply >/dev/null; rm -f "$FX/colima.log" "$EVENTS/trigger"
OUT="$(run up)"; RC=$?
t_eq "a dry run exits 0" 0 "$RC"
t_eq "...and wakes no governor" 0 "$(nlines "$EVENTS/trigger")"
t_has "...says it would start Colima" "$OUT" "would start Colima"
t_eq "...and starts nothing" "0 yes" "$(ncol start) $([ -f "$STAMP" ] && echo yes || echo no)"
OUT="$(run up --apply)"; RC=$?
t_eq "up --apply exits 0" 0 "$RC"
t_eq "Colima was started once" 1 "$(ncol start)"
t_eq "the fleet runners are running again" "running running" "$(cstate alpha-linux) $(cstate beta-linux)"
t_eq "...and the governance runner too, without --include-governance" running "$(cstate harbor-linux)"
t_eq "the stamp is gone" no "$([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "...and one line on the governor's trigger, so its idle clock starts (runners_auto_down)" 1 "$(nlines "$EVENTS/trigger")"
t_eq "no stub call off script" 0 "$(nlines "$FX/unexpected.log")"

t_section "up: an extra the fleet does not list comes back from the stamp"
fleet; container orphan-linux port-linux-runner:local running; run down --apply >/dev/null; run up --apply >/dev/null
t_eq "orphan-linux was started although no fleet row asks for it" running "$(cstate orphan-linux)"

t_section "up: a stamped container whose state cannot be read keeps the stamp"
fleet; run down --apply >/dev/null; rm -f "$FX/docker.fail"; : > "$FX/state.fail.harbor-linux"
OUT="$(run up --apply)"; RC=$?
t_eq "exit 1" 1 "$RC"
t_has "it names the container" "$OUT" "harbor-linux: its state could not be read"
t_eq "the stamp stays, and the runners-are-back line is not said" "yes 0" "$([ -f "$STAMP" ] && echo yes || echo no) $(printf '%s' "$OUT" | grep -c 'the runners are back')"
rm -f "$FX/state.fail.harbor-linux"; OUT="$(run up --apply)"; RC=$?
t_eq "once it can be read, up finishes and the stamp goes" "0 no" "$RC $([ -f "$STAMP" ] && echo yes || echo no)"
fleet; run down --apply >/dev/null; rm -f "$FX/docker.fail"; printf 'at %s\nstopped ghost-linux\n' "$NOW" > "$STAMP"
OUT="$(run up --apply)"; RC=$?
t_eq "a stamped container docker no longer lists is gone, not unknown: exit 0, stamp cleared" "0 no" "$RC $([ -f "$STAMP" ] && echo yes || echo no)"

t_section "up: Colima that will not start leaves the stamp"
fleet; run down --apply >/dev/null; : > "$FX/colima.startfail"; OUT="$(run up --apply)"; RC=$?
t_eq "exit 1" 1 "$RC"
t_has "it says why" "$OUT" "colima start failed"
t_eq "the stamp stays, so the tick stays quiet about an outage that was meant" yes "$([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "nothing was started" "exited" "$(cstate alpha-linux)"

t_section "up with the VM running and no stamp is the old up"
fleet; container gamma-linux port-linux-runner:local exited; OUT="$(run up --apply)"
t_eq "no colima call" 0 "$(ncol st)"

t_section "standby: runners off, queued self-hosted work waiting is said, the docker-down alarm is not"
fleet; run down --apply >/dev/null; rm -f "$FX/gh.log" "$CACHE/checks.log"
queue alpha 501 600 "$SELF" 500
AT=$((NOW + 300)) run tick >/dev/null
t_eq "one job waits, in alpha" "1 VytCepas/alpha up" "$(sug '"\(.waiting.jobs) \(.waiting.repos | join(" ")) \(.suggest)"')"
t_eq "the state and the stamp's time are in the file" "off $NOW" "$(sug '"\(.state) \(.off_since)"')"
t_has "the text names the command" "$(sug .text)" "harbor runners up --apply"
t_eq "the command field is exact" "harbor runners up --apply" "$(sug .command)"
t_eq "the glyph's alarm cache shows the waiting job and no DOCKER DOWN" "false 0 1 false" "$(jq -r '"\(.docker_down) \(.offline | length) \(.stuck.jobs) \(.unread)"' "$AL")"
t_eq "the stamp keeps the repos the standby reads: the fleet's, the governance repo, not a foreign owner's" "VytCepas/alpha VytCepas/beta VytCepas/harbor VytCepas/held" "$(awk '$1 == "repo" { print $2 }' "$STAMP" | tr '\n' ' ' | sed 's/ $//')"
t_eq "one read of a repo's newest runs each, no status-filtered read (a call is ~40 ms of CPU)" "4 0" "$(grep -c 'runs?per_page=' "$FX/gh.log" || true) $(grep -c 'runs?status=' "$FX/gh.log" || true)"
t_eq "the standby tick read no CI_RUNS_ON variable and no runner list (it is light)" 0 "$(grep -c -e '^variable' -e '/actions/runners' "$FX/gh.log" || true)"
t_eq "a repo of an owner no runner serves was not asked about" 0 "$(grep -c -i -e stranger -e OtherOrg "$FX/gh.log" || true)"
t_eq "one [check:ci.runners] line said so" 1 "$(grep -c 'standby: 1 self-hosted job' "$CACHE/checks.log" || true)"
AT=$((NOW + 600)) run tick >/dev/null
t_eq "a standing wait is one line, not one per tick" 1 "$(grep -c 'standby:' "$CACHE/checks.log" || true)"
t_eq "stuck.oldest is when the job was queued" "$((NOW - 500))" "$(jq -r '.stuck.oldest' "$AL")"
rm -f "$FX/queue/alpha.queued.json"; AT=$((NOW + 900)) run tick >/dev/null
t_eq "the wait ends: no suggestion" "0 null" "$(sug '"\(.waiting.jobs) \(.suggest)"')"
t_eq "...and a line says it ended" 1 "$(grep -c 'no queued job waits' "$CACHE/checks.log" || true)"
t_eq "the stamp is untouched by a tick" yes "$([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "the tick started nothing" 0 "$(ncol start)"
t_eq "no stub call off script" 0 "$(nlines "$FX/unexpected.log")"

t_section "standby: a jobs read that fails is an unread tick, never 'no queued job waits'"
fleet; run down --apply >/dev/null
queue alpha 506 600 "$SELF" 500; AT=$((NOW + 300)) run tick >/dev/null
t_eq "baseline: one job waits" "1 false" "$(sug '"\(.waiting.jobs) \(.unread)"')"
: > "$FX/jobs.fail"; AT=$((NOW + 600)) run tick >/dev/null
t_eq "its jobs read fails: the last answer is kept and the tick says unread" "true 1 up" "$(sug '"\(.unread) \(.waiting.jobs) \(.suggest)"')"
t_eq "...the glyph's cache says unread too, not an empty queue" "true" "$(jq -r .unread "$AL")"
t_eq "...and no 'no queued job waits' line was written" 0 "$(grep -c 'no queued job waits' "$CACHE/checks.log" || true)"
rm -f "$FX/jobs.fail"; AT=$((NOW + 900)) run tick >/dev/null
t_eq "answered again: read, one job" "false 1" "$(sug '"\(.unread) \(.waiting.jobs)"')"
fleet; run down --apply >/dev/null; queue alpha 507 600 "$SELF" 500; : > "$FX/jobs.fail"; AT=$((NOW + 300)) run tick >/dev/null
t_eq "a first tick whose jobs read fails is unread too" true "$(sug .unread)"

t_section "standby: what is not work for the local runners is not a wait"
fleet; run down --apply >/dev/null
queue alpha 502 600 '["ubuntu-24.04"]' 500; queue beta 503 600 "$SELF" 30
AT=$NOW run tick >/dev/null
t_eq "a hosted job, and a self-hosted one queued under two minutes: nothing waits" "0 null" "$(sug '"\(.waiting.jobs) \(.suggest)"')"
queue beta 504 600 "$SELF" 500
AT=$NOW run tick >/dev/null
t_eq "the older self-hosted job in beta does" "1 VytCepas/beta" "$(sug '"\(.waiting.jobs) \(.waiting.repos | join(" "))"')"
touch "$FX/queue.fail"; AT=$((NOW + 5)) run tick >/dev/null
t_eq "GitHub not answering: unread, and the last answer is kept, never read as nothing waiting" "true 1" "$(sug '"\(.unread) \(.waiting.jobs)"')"
t_eq "...the glyph's cache says unread too" true "$(jq -r .unread "$AL")"

t_section "standby: a run already in progress can hold a queued self-hosted job too (a mixed workflow)"
fleet; run down --apply >/dev/null
mkdir -p "$FX/queue" "$FX/jobs"; printf '{"workflow_runs":[{"id":601,"created_at":"%s"}]}\n' "$(ago "NOW - 900")" > "$FX/queue/beta.in_progress.json"
printf '{"jobs":[{"id":6010,"status":"in_progress","labels":["ubuntu-24.04"],"created_at":"%s"},{"id":6011,"status":"queued","labels":%s,"created_at":"%s"}]}\n' "$(ago "NOW - 800")" "$SELF" "$(ago "NOW - 700")" > "$FX/jobs/601.json"
AT=$NOW run tick >/dev/null
t_eq "the queued self-hosted job of an in-progress run is a wait; its running hosted sibling is not" "1 VytCepas/beta" "$(sug '"\(.waiting.jobs) \(.waiting.repos | join(" "))"')"

t_section "standby reads only the repos on self-hosted at the last full tick (a hosted repo has no job to wait)"
fleet; printf 'self-hosted\n' > "$FX/var/alpha"; AT=$NOW run tick >/dev/null
t_eq "a full tick records who is on self-hosted" "VytCepas/alpha" "$(jq -r '.selfhosted | join(" ")' "$CACHE/ci-runners.json")"
run down --apply >/dev/null
t_eq "down keeps alpha and the governance repo, not beta or held" "VytCepas/alpha VytCepas/harbor" "$(awk '$1 == "repo" { print $2 }' "$STAMP" | tr '\n' ' ' | sed 's/ $//')"
fleet; printf '{"at":1,"selfhosted":[]}\n' > "$CACHE/ci-runners.json"; run down --apply >/dev/null
t_eq "nobody on self-hosted: the governance repo alone (its gate runners take labelled jobs)" "VytCepas/harbor" "$(awk '$1 == "repo" { print $2 }' "$STAMP" | tr '\n' ' ' | sed 's/ $//')"
fleet; : > "$FX/var.denied"; AT=$NOW run tick >/dev/null; rm -f "$FX/var.denied"
t_eq "CI_RUNS_ON unreadable (HTTP 403): who is on self-hosted is unknown, never 'nobody'" null "$(jq -c '.selfhosted' "$CACHE/ci-runners.json")"
run down --apply >/dev/null
t_eq "...so down keeps every repo for the standby to read" 4 "$(grep -c '^repo ' "$STAMP")"
fleet; printf 'self-hosted\n' > "$FX/var/alpha"; : > "$FX/var.denied.beta"; AT=$NOW run tick >/dev/null; rm -f "$FX/var.denied.beta"
t_eq "one repo read self-hosted, another unreadable: still unknown, not 'alpha alone'" null "$(jq -c '.selfhosted' "$CACHE/ci-runners.json")"
fleet; printf '{"at":1,"ok":[]}\n' > "$CACHE/ci-runners.json"; run down --apply >/dev/null
t_eq "a cache from before the field existed: every repo, as without a cache" 4 "$(grep -c '^repo ' "$STAMP")"

t_section "standby reads the repos the stamp names, and the fleet only when it names none"
fleet; run down --apply >/dev/null; printf 'at %s\nrepo VytCepas/beta\n' "$NOW" > "$STAMP"; rm -f "$FX/gh.log"
queue alpha 505 600 "$SELF" 500; AT=$((NOW + 5)) run tick >/dev/null
t_eq "a stamp naming only beta: alpha's wait is not read (and the fleet was not walked)" "0 1" "$(sug .waiting.jobs) $(grep -c 'runs?per_page=' "$FX/gh.log" || true)"
printf 'at %s\nstopped x-linux\n' "$NOW" > "$STAMP"; AT=$((NOW + 10)) run tick >/dev/null
t_eq "a stamp with no repo lines falls back to reading the fleet" "1 VytCepas/alpha" "$(sug '"\(.waiting.jobs) \(.waiting.repos | join(" "))"')"

t_section "standby ends when a runner runs again, and a full tick is back"
fleet; run down --apply >/dev/null; rm -f "$FX/docker.fail"; container alpha-linux port-linux-runner:local running
printf '{"at":%s,"state":"off","unread":false,"suggest":"up"}\n' "$NOW" > "$SUG"
AT=$((NOW + 300)) run tick >/dev/null
t_eq "the full tick drops the standby's suggestion with the stamp" no "$([ -f "$SUG" ] && echo yes || echo no)"
t_eq "the stamp is dropped" no "$([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "the full tick wrote its drift cache" yes "$([ -f "$CACHE/ci-runners.json" ] && echo yes || echo no)"

t_section "no stamp, docker down: the alarm is still the alarm"
fleet; : > "$FX/docker.fail"; AT=$NOW run tick >/dev/null; AT=$((NOW + 300)) run tick >/dev/null
t_eq "auto-up 0, docker down on two ticks, no stamp: docker_down is true" true "$(jq -r .docker_down "$AL")"
t_eq "...and the full tick leaves no suggestion file" no "$([ -f "$SUG" ] && echo yes || echo no)"

t_section "idle with nothing queued: no suggestion to go down, and nothing is stopped (the governor's idle-down is its own, harbor#1630)"
fleet; printf 'idle-down 5\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"
printf '{"at":%s,"repos":[{"repo":"VytCepas/alpha","runners":1,"left":0,"eta":null}]}\n' "$NOW" > "$CACHE/ci-queue.json"
AT=$NOW run tick >/dev/null
printf '{"at":%s,"repos":[{"repo":"VytCepas/alpha","runners":1,"left":0,"eta":null}]}\n' "$((NOW + 2400))" > "$CACHE/ci-queue.json"
AT=$((NOW + 2400)) run tick >/dev/null
t_eq "forty minutes idle, idle-down 5: no suggestion file" no "$([ -f "$SUG" ] && echo yes || echo no)"
t_eq "...no idle line in the log" 0 "$(grep -c 'idle: every runner idle' "$CACHE/checks.log" || true)"
t_eq "...and no runner was stopped" 0 "$(nstop)"

t_section "the cache dir follows the config dir, as the readers resolve it"
fleet; rm -rf "$CLAUDE_CONFIG_DIR/cache"; : > "$FX/docker.fail"
FX="$FX" HARBOR_TEST_GH="$GH" HARBOR_CI_DOCKER="$DOCKER" HARBOR_TEST_NOW="$NOW" HARBOR_SCOPE_FLEET_CONTROLLER_BIN=/nonexistent-orch env -u HARBOR_SCOPE_CACHE_DIR sh "$T_ROOT/bin/ci-runners.sh" down --apply >/dev/null 2>&1
t_eq "with no HARBOR_SCOPE_CACHE_DIR the stamp lands under CLAUDE_CONFIG_DIR/cache" yes "$([ -f "$CLAUDE_CONFIG_DIR/cache/ci-runners-off.stamp" ] && echo yes || echo no)"
t_eq "...and not under HOME/.claude/cache" no "$([ -f "$HOME/.claude/cache/ci-runners-off.stamp" ] && echo yes || echo no)"
rm -f "$CLAUDE_CONFIG_DIR/cache/ci-runners-off.stamp"

# ── on demand (operator decision 2026-12-07): a waiting job starts the runners, once ──
AUTOUP_ON=1
AU="$CACHE/ci-runners-autoup.json"
t_section "on demand: a job waiting over the threshold runs up --apply once"
fleet; run down --apply >/dev/null; rm -f "$FX/colima.log" "$CACHE/checks.log"
queue alpha 801 600 "$SELF" 500
AT=$((NOW + 300)) run tick >/dev/null
t_eq "Colima was started once and the runners are running" "1 running running running" "$(ncol start) $(cstate alpha-linux) $(cstate beta-linux) $(cstate harbor-linux)"
t_eq "the stamp is gone, and the suggestion and the alarm with it" "no no no" "$([ -f "$STAMP" ] && echo yes || echo no) $([ -f "$SUG" ] && echo yes || echo no) $([ -f "$AL" ] && echo yes || echo no)"
t_eq "one line in the log says it" 1 "$(grep -c 'standby: .*the runners were started' "$CACHE/checks.log" || true)"
t_eq "no stub call off script" 0 "$(nlines "$FX/unexpected.log")"

t_section "on demand: a job waiting under the threshold starts nothing"
fleet; run down --apply >/dev/null; rm -f "$FX/colima.log"
queue alpha 802 600 "$SELF" 100
AT=$NOW run tick >/dev/null
t_eq "100 s old, threshold 120: no start, stamp stands, no suggestion" "0 yes null" "$(ncol start) $([ -f "$STAMP" ] && echo yes || echo no) $(sug .suggest)"
queue beta 803 600 "$SELF" 500; (HARBOR_CI_STANDBY_SEC=900; export HARBOR_CI_STANDBY_SEC; AT=$NOW; run tick >/dev/null)   # a subshell: a prefix on a function call outlives it
t_eq "HARBOR_CI_STANDBY_SEC=900 moves the threshold: a 500 s job starts nothing" 0 "$(ncol start)"
t_eq "nothing queued: no start" "0" "$(fleet; run down --apply >/dev/null; rm -f "$FX/colima.log"; AT=$NOW run tick >/dev/null; ncol start)"

t_section "on demand: harbor's own public-ci job (labels with harbor-pool) is seen and starts the runners"
fleet; run down --apply >/dev/null; rm -f "$FX/colima.log"
HP='["self-hosted","Linux","ARM64","harbor-pool"]'
queue harbor 804 600 "$HP" 500; printf 'auto-up 0\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"
AT=$((NOW + 300)) run tick >/dev/null
t_eq "seen: one job in VytCepas/harbor (read-only, auto-up 0)" "1 VytCepas/harbor 0" "$(sug '"\(.waiting.jobs) \(.waiting.repos | join(" "))"') $(ncol start)"
: > "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"; AT=$((NOW + 600)) run tick >/dev/null
t_eq "with the switch on it starts them" "1 running" "$(ncol start) $(cstate harbor-linux)"

t_section "on demand: no stamp and docker not answering is off too"
fleet; : > "$FX/docker.fail"; rm -f "$STAMP"; queue alpha 805 600 "$SELF" 500
AT=$((NOW + 300)) run tick >/dev/null
t_eq "Colima started once and the runners run, with no stamp ever left" "1 running no" "$(ncol start) $(cstate alpha-linux) $([ -f "$STAMP" ] && echo yes || echo no)"
fleet; : > "$FX/docker.fail"; AT=$((NOW + 300)) run tick >/dev/null
t_eq "nothing waits: no start, and no DOCKER DOWN (off is a state, not a fault)" "0 false 0" "$(ncol start) $(jq -r .docker_down "$AL") $(jq -r .stuck.jobs "$AL")"
AT=$((NOW + 600)) run tick >/dev/null
t_eq "the repos it reads are kept (no fleet walk each tick): written once, reused by the next tick" "VytCepas/alpha VytCepas/beta VytCepas/harbor VytCepas/held $((NOW + 300))" "$(jq -r '.repos | join(" ")' "$CACHE/ci-runners-standby.json") $(jq -r .at "$CACHE/ci-runners-standby.json")"
fleet; queue alpha 806 600 "$SELF" 500; AT=$((NOW + 300)) run tick >/dev/null
t_eq "docker answering and no stamp: the full tick, no standby read of the queue, no start" "0 0" "$(grep -c 'runs?per_page=' "$FX/gh.log" || true) $(ncol start)"

t_section "on demand: auto-up 0 is the kill-switch"
fleet; printf 'auto-up 0\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"; run down --apply >/dev/null; rm -f "$FX/colima.log"
queue alpha 807 600 "$SELF" 500; AT=$((NOW + 300)) run tick >/dev/null
t_eq "stamped: the wait is said, nothing is started" "1 0 yes" "$(sug .waiting.jobs) $(ncol start) $([ -f "$STAMP" ] && echo yes || echo no)"
fleet; printf 'auto-up off\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"; : > "$FX/docker.fail"; queue alpha 808 600 "$SELF" 500; AT=$((NOW + 300)) run tick >/dev/null
t_eq "unstamped, docker silent, 'off' spelt out: nothing started, the old full tick ran (no suggestion file)" "0 no" "$(ncol start) $([ -f "$SUG" ] && echo yes || echo no)"

t_section "on demand: a failed start is not retried in a loop and raises the alarm"
fleet; run down --apply >/dev/null; rm -f "$FX/colima.log" "$CACHE/checks.log"; : > "$FX/colima.startfail"
queue alpha 809 600 "$SELF" 500; AT=$((NOW + 300)) run tick >/dev/null
t_eq "one start attempt, recorded; the stamp stays" "1 yes yes" "$(ncol start) $([ -f "$AU" ] && echo yes || echo no) $([ -f "$STAMP" ] && echo yes || echo no)"
t_eq "the existing alarm is raised: docker_down, and the glyph's job count still shows" "true 1" "$(jq -r '"\(.docker_down) \(.stuck.jobs)"' "$AL")"
t_eq "a WARN line and an ALARM line say it" "1 1" "$(grep -c 'WARN standby:.*up --apply failed' "$CACHE/checks.log" || true) $(grep -c 'ALARM: the runners are off' "$CACHE/checks.log" || true)"
AT=$((NOW + 600)) run tick >/dev/null; AT=$((NOW + 900)) run tick >/dev/null; AT=$((NOW + 1200)) run tick >/dev/null
t_eq "three more ticks inside the back-off: still one attempt, the alarm stands" "1 true" "$(ncol start) $(jq -r .docker_down "$AL")"
AT=$((NOW + 300 + 1800)) run tick >/dev/null
t_eq "after the back-off, one more attempt" 2 "$(ncol start)"
rm -f "$FX/colima.startfail"; AT=$((NOW + 4000)) run up --apply >/dev/null
t_eq "a hand-run up that works clears the failure record and the alarm" "no no" "$([ -f "$AU" ] && echo yes || echo no) $([ -f "$AL" ] && echo yes || echo no)"
t_eq "no stub call off script" 0 "$(nlines "$FX/unexpected.log")"

t_section "on demand: an automatic start recreates a known project's runner, never a new project's (harbor#1425)"
fleet; : > "$FX/containers"; container harbor-linux port-linux-runner:local exited
rm -f "$STAMP" "$FX/docker.log"; : > "$FX/docker.fail"; queue alpha 830 600 "$SELF" 500
# the cache is old and knows alpha, not beta; Fleet lists both
jq 'map(select(.descriptor.name != "beta"))' "$FX/snap.json" > "$CACHE/fleet-snapshot.json"; touch -t 202601010000 "$CACHE/fleet-snapshot.json"
printf '#!/bin/sh\ncat "%s"\n' "$FX/snap.json" > "$FX/orch"; chmod +x "$FX/orch"; ORCH_BIN="$FX/orch"
AT=$((NOW + 300)) run tick >/dev/null
t_eq "the known project with no container gets its runner back" running "$(cstate alpha-linux)"
t_eq "...the new one gets none" "" "$(cstate beta-linux)"
t_eq "...and the log names it" 1 "$(grep -c 'VytCepas/beta is new to the project list' "$CACHE/checks.log" || true)"
fleet; : > "$FX/containers"; _o="$(run up)"
t_has "a person's up creates the known one" "$_o" "would create alpha-linux"
t_has "...and the new one" "$_o" "would create beta-linux"
t_hasnt "the automatic start leaves the new one out" "$(run up --known-only)" "would create beta-linux"
printf 'repo VytCepas/beta\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-runners"
t_has "...unless the configuration names it" "$(run up --known-only)" "would create beta-linux"
unset ORCH_BIN; cp "$FX/snap.json" "$CACHE/fleet-snapshot.json"

t_section "the stubs were told every call"
t_eq "no unexpected gh, docker or colima call" 0 "$(nlines "$FX/unexpected.log")"
t_red check.ci-runners   # the falsifier this suite names for them (harbor#1422)
t_done
