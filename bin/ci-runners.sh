#!/usr/bin/env sh
# ci-runners.sh (harbor#1060) — one Linux runner container per fleet repo that wants local CI, owned by this box.
#
# Verbs: list [--json] (desired against actual, writes nothing) | up [--apply] (create missing <repo>-linux containers, start stopped
# ones, set an adopted one's memory live; when docker does not answer it first starts Colima and then brings back EVERY runner, governance
# ones too, that `down` stopped) | down [--apply] [--force] (no name: stop every runner container, then Colima, and leave
# cache/ci-runners-off.stamp; refuses while a runner executes a job, --force ends the job) | down <repo|org> [--apply] (REMOVE one container and its registration; refuses a busy runner) | refresh [--apply] [--include-governance]
# (recreate containers on a stale image, one at a time, skipping busy ones; tick never runs it) | switch [--apply] (CI_RUNS_ON=self-hosted
# per ci-runner-switch.sh's verdict) | rerun-refused, rerun-lost [--apply] (once, last 48h) | tick (switch + both reruns + drift report;
# manual: harbor run ci.runners; status-fleet-snapshot-refresh.sh runs it only as the standby, while cache/ci-runners-off.stamp exists) | unwedge <container> [--apply] (TERM then KILL on the step processes of a runner the alarm confirmed wedged) |
# tidy [--apply] [--if-due] (check ci.runner-tidy: per runner container drop update staging, old versions, old _diag logs, an over-cap json log,
# an idle runner's caches unless the network is metered; then fstrim the VM and report MB freed. --if-due: Sundays from 04:00; manual: harbor run ci.runner-tidy).
# `up --known-only` (the automatic start) makes no runner for a project new since the cached list: it names it, and a person's `up` creates it (harbor#1425).
# THE FLEET is the fleet snapshot, under 1 h old or else asked of Fleet (library-fs.sh fleet_list): a repo wants a runner when its workflows read vars.CI_RUNS_ON, unless `ci_runner: hosted` or it has no GitHub origin; other owners are `foreign`.
# CONFIG $CLAUDE_CONFIG_DIR/.harbor-ci-runners: image, cpus, memory, hold REPO why, governance N, gate N (harbor#1286), repo OWNER/NAME,
# org ORG [cap] [runners N], personal 0 (ci-runner-switch.sh: never hosted), limits NAME [memory SIZE] [cpus N], mount REPO HOST-PATH CONTAINER-PATH (always read-only), lost-rerun off,
# harden NAME on|off (NAME a container, a group or `all`; default off: no-new-privileges and --cap-drop ALL, which ends sudo in a job, harbor#1895),
# logsize SIZE and logfiles N (the json-file log cap a container is CREATED with, default 20m x 2; HARBOR_CI_LOG_SIZE / HARBOR_CI_LOG_FILES win),
# idle-down MINUTES (default 30, 0 off; read by ci-governor.sh only, which switches idle runners off when runners_auto_down=1, its default, and `up --apply` wakes
# it so its idle clock starts; `tick` neither stops runners nor suggests it).
# POWER ON DEMAND (operator decisions 2026-12-05 and 2026-12-07): Colima and the runners do not start at login or boot, only `up --apply` starts them, and the
# standby tick runs it once when a self-hosted job has waited over HARBOR_CI_STANDBY_SEC (120 s). The standby is `tick` while `down`'s stamp stands or docker
# does not answer: one light read of queued jobs -> cache/ci-runners-suggest.json and the glyph's CI NO RUNNER, no docker-down alarm. A failed start is not retried
# for HARBOR_CI_AUTOUP_BACKOFF s (1800) and raises the docker-down alarm. `auto-up 0` in CONF turns the start off. Why and the login-job step: docs/design/ci-tests-on-this-host.md.
# A container that exists is ADOPTED (up never recreates or removes one, and stops only a public repo's, once idle); CPUS are set at creation, the governor moves them live. Per owner: personal repos follow cache/runner-switch.json, an org cache/runner-switch.<ORG>.json. No billing is read or written here.
# Removed notes: docs/explanation/code-cases/bin-ci-runners.md
# A public repo gets no runner and no CI_RUNS_ON, and `up --apply` and `tick` stop one it has once idle; a repo whose visibility GitHub will not say
# gets nothing new and keeps the CI_RUNS_ON and container it has (harbor#1895). Each container has its own events
# folder (<events>.d/<name>, at /gov-events) and reads the job hook read-only (<events>/../hook, at /gov-hook); what is in either events folder is a job's to write.
# THE TOKEN goes GitHub -> 0600 file -> docker --env-file -> deleted: never an argv, a URL, a log line or the screen.
# Findings: one `[check:ci.runners]` line in cache/checks.log per change, plus cache/ci-runners.json. Needs POSIX sh, jq, gh, docker (HARBOR_TEST_GH and HARBOR_CI_DOCKER swap in fakes).
# SPLIT (harbor#1060): this file is the entry point, flags and config; each verb group is a sourced lib (ci-runners-{fleet,provision,github,watch}-lib.sh).
set -eu
. "$(dirname -- "$0")/library-log.sh"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2; log_init ci-runners

case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"
             printf '\n(flags, if any, are in the header above and the source below.)\n'
             exit 0 ;;
esac
CMD="${1:-}"; [ "$#" -gt 0 ] && shift
APPLY=0; JSON=0; INCGOV=0; IFDUE=0; FORCE=0; KNOWNONLY=0; TARGET=""
for _a in "$@"; do
  # shellcheck disable=SC2034 # APPLY: read by the ci-runners-*-lib.sh this sources
  case "$_a" in
    --apply) APPLY=1 ;;
    --json) JSON=1 ;;
    --include-governance) INCGOV=1 ;;
    --force) FORCE=1 ;;
    --known-only) KNOWNONLY=1 ;;
    --if-due) IFDUE=1 ;;
    -*) log_fail "unknown option $_a"; log_fix "sh $0 --help"; exit 2 ;;
    *) TARGET="$_a" ;;
  esac
done
case "$CMD" in
  list|up|refresh|switch|rerun-refused|rerun-lost|tick|tidy) ;;
  unwedge) case "$TARGET" in *[!A-Za-z0-9._-]*|''|-*) log_fail "unwedge needs a container name (letters, digits . _ -)"; log_fix "sh $0 unwedge <name>-linux"; exit 2 ;; esac ;;
  down) case "$TARGET" in *[!A-Za-z0-9._-]*) log_fail "down needs a repo name (letters, digits . _ -), or none to stop everything"; log_fix "sh $0 down <repo>"; exit 2 ;; esac
        case "$TARGET" in harbor|harbor-[0-9]) log_fail "$TARGET-linux is a governance runner, not a fleet runner"; log_fix "docker rm -f harbor-linux-N, then governance 1 in the config (see --help)"; exit 2 ;; esac ;;
  *) log_fail "unknown command '$CMD'"; log_fix "sh $0 --help"; exit 2 ;;
esac

[ "$FORCE" = 0 ] || { [ "$CMD" = down ] && [ -z "$TARGET" ]; } || { log_fail "--force belongs to a bare down only (it ends a running job)"; log_fix "sh $0 down --apply --force"; exit 2; }
[ "$IFDUE" = 0 ] || [ "$CMD" = tidy ] || { log_fail "--if-due belongs to tidy only"; log_fix "sh $0 tidy --apply --if-due"; exit 2; }
[ "$INCGOV" = 0 ] || [ "$CMD" = refresh ] || [ "$CMD" = up ] || { log_fail "--include-governance belongs to refresh and up only"; log_fix "sh $0 refresh --apply --include-governance"; exit 2; }

OWNER="${HARBOR_CI_OWNER:-VytCepas}"
GH="${HARBOR_TEST_GH:-gh}"
# shellcheck disable=SC2034 # DOCKER: read by the ci-runners-*-lib.sh this sources
DOCKER="${HARBOR_CI_DOCKER:-docker}"
# shellcheck disable=SC2034 # GOV_REPO: read by the ci-runners-*-lib.sh this sources
GOV_REPO="${HARBOR_CI_SWITCH_REPO:-$OWNER/harbor}"   # the repo harbor's own checks run on (the governance runners)
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CONF="$CFG/.harbor-ci-runners"
CACHE_DIR="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}"
LOG="$CACHE_DIR/checks.log"
# shellcheck disable=SC2034 # SNAP: read by the ci-runners-*-lib.sh this sources
SNAP="${HARBOR_STATUS_FLEET_SNAPSHOT:-$CACHE_DIR/fleet-snapshot.json}"
# shellcheck disable=SC2034 # FLEET: read by the ci-runners-*-lib.sh this sources
FLEET="${HARBOR_SCOPE_FLEET_FILE:-$(sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_FLEET_FILE 2>/dev/null || :)}"
# shellcheck disable=SC2034 # ORCH: read by the ci-runners-*-lib.sh this sources
ORCH="${HARBOR_SCOPE_FLEET_CONTROLLER_BIN:-$(sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_FLEET_CONTROLLER_BIN 2>/dev/null || :)}"
# shellcheck disable=SC2034 # EVENTS: read by the ci-runners-*-lib.sh this sources
EVENTS="${HARBOR_CI_EVENTS_DIR:-$HOME/runners/harbor-linux/events}"
# one events folder a container, and the job hook in a folder no container writes (harbor#1895)
# shellcheck disable=SC2034 # RUNNER_EVENTS: read by the ci-runners-*-lib.sh this sources
RUNNER_EVENTS="$EVENTS.d"
# shellcheck disable=SC2034 # HOOKS: read by the ci-runners-*-lib.sh this sources
HOOKS="${EVENTS%/*}/hook"
# shellcheck disable=SC2034 # LABELS: read by the ci-runners-*-lib.sh this sources
LABELS="${HARBOR_CI_LABELS:-self-hosted,Linux,ARM64}"
NOW="${HARBOR_TEST_NOW:-$(date +%s)}"
case "$NOW" in ''|*[!0-9]*) NOW="$(date +%s)" ;; esac
command -v jq >/dev/null 2>&1 || { log_fail "jq is required"; log_fix "$(pkg_hint jq)"; exit 2; }

conf() { [ -f "$CONF" ] && awk -v k="$1" '$1 == k { print $2; exit }' "$CONF" 2>/dev/null || :; }
IMAGE="${HARBOR_CI_IMAGE:-$(conf image)}"; IMAGE="${IMAGE:-port-linux-runner:local}"
CPUS="$(conf cpus)"; CPUS="${CPUS:-1}"
MEMORY="$(conf memory)"; MEMORY="${MEMORY:-1g}"
GOVN="$(conf governance)"; case "$GOVN" in [1-9]) ;; *) GOVN=1 ;; esac   # how many governance runners; anything else is the default 1
# the json-file log cap every container is created with (harbor#1060, 2026-11-23: unrotated logs held 6 GB, one runner 2.7 GB of it)
LOGSIZE="${HARBOR_CI_LOG_SIZE:-$(conf logsize)}"
case "$LOGSIZE" in [1-9]*[kKmMgG]) case "${LOGSIZE%?}" in *[!0-9]*) LOGSIZE=20m ;; esac ;; *) LOGSIZE=20m ;; esac   # N[kmg], else the default
LOGFILES="${HARBOR_CI_LOG_FILES:-$(conf logfiles)}"; case "$LOGFILES" in [1-9]|[1-9][0-9]) ;; *) LOGFILES=2 ;; esac
GATEN="$(conf gate)"; case "$GATEN" in [1-9]) ;; *) GATEN=0 ;; esac   # how many gate runners (harbor#1286); anything else is the default 0
is_hold() { [ -f "$CONF" ] && awk -v r="$1" '$1 == "hold" && $2 == r { f = 1 } END { exit !f }' "$CONF"; }
ORGS="$( [ -f "$CONF" ] && awk '$1 == "org" && $2 ~ /^[A-Za-z0-9][A-Za-z0-9-]*$/ { printf "%s ", $2 }' "$CONF" 2>/dev/null || :)"
is_org() { case " $ORGS " in *" $1 "*) return 0 ;; esac; return 1; }
org_n() { # <ORG> — how many runners `org ORG [cap] [runners N]` asks for: N when a digit 1-9, else 1
  _on="$( [ -f "$CONF" ] && awk -v o="$1" '$1 == "org" && $2 == o { for (i = 3; i < NF; i++) if ($i == "runners") { print $(i + 1); exit } }' "$CONF" 2>/dev/null || :)"
  case "$_on" in [1-9]) printf '%s' "$_on" ;; *) printf 1 ;; esac
}
orgrow() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }     # ExampleOrg -> exampleorg (its container: exampleorg-linux)
api_base() { case "$1" in */*) printf 'repos/%s' "$1" ;; *) printf 'orgs/%s' "$1" ;; esac; }
var_get() { case "$1" in */*) "$GH" variable get CI_RUNS_ON -R "$1" ;; *) "$GH" variable get CI_RUNS_ON --org "$1" ;; esac; }
var_set() { case "$1" in */*) "$GH" variable set CI_RUNS_ON --body self-hosted -R "$1" ;;
                         *) "$GH" variable set CI_RUNS_ON --body self-hosted --org "$1" --visibility private ;; esac; }
var_del() { case "$1" in */*) "$GH" variable delete CI_RUNS_ON -R "$1" ;; *) "$GH" variable delete CI_RUNS_ON --org "$1" ;; esac; }
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }

umask 077
T="$(mktemp -d "${TMPDIR:-/tmp}/ci-runners.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM
mkdir -p "$CACHE_DIR"
logline() { # <message> — one checks.log line, only ever called on a write path
  printf '[check:ci.runners] %s %s\n' "$(iso "$NOW")" "$1" >> "$LOG" 2>/dev/null || :
}
# shellcheck disable=SC2034 # TAB: read by the ci-runners-*-lib.sh this sources
TAB="$(printf '\t')"
_here="$(dirname -- "$0")"
. "$_here/ci-runners-fleet-lib.sh"
. "$_here/ci-runners-provision-lib.sh"
. "$_here/ci-runners-github-lib.sh"
. "$_here/ci-runners-watch-lib.sh"
# gov_wake — after `up --apply`, one line on the events dir's trigger, the file the governor's `listen` follows by default (any platform;
# HARBOR_CI_GOVERNOR_TRIGGER, a test override, can point it elsewhere), so its tick sees the runners
# and starts the idle clock (runners_auto_down). The line has no job fields, so it publishes no ci.job event.
# A job in an old container may have planted a link or a pipe there: only a plain file is appended to.
gov_wake() {
  [ "$APPLY" = 1 ] && [ -d "$EVENTS" ] || return 0
  [ ! -L "$EVENTS/trigger" ] || rm -f "$EVENTS/trigger"
  [ ! -e "$EVENTS/trigger" ] || [ -f "$EVENTS/trigger" ] || return 0
  printf '%s up\n' "$(date +%s)" >> "$EVENTS/trigger" 2>/dev/null || :
}
# autoup_clear — after `up --apply` worked, an automatic-start failure and its alarm are history
autoup_clear() {
  [ "$APPLY" != 1 ] || { rm -f "$AUTOUP_F"; jq -e '(.sig // "") | startswith("the runners are off and the automatic")' "$CACHE_DIR/ci-runner-alarm.json" >/dev/null 2>&1 && rm -f "$CACHE_DIR/ci-runner-alarm.json"; } || :
}
RC=0
case "$CMD" in
  down) if [ -z "$TARGET" ]; then do_down_all; else do_down; fi ;;
  tick) do_tick ;;
  tidy) do_tidy ;;
  unwedge) do_unwedge ;;
  *) POWER_SKIP=0
     [ "$CMD" != up ] || power_on || RC=$?
     if [ "$RC" = 0 ] && [ "$POWER_SKIP" = 0 ]; then
       collect
       case "$CMD" in list) harden_warn; do_list; [ "$JSON" = 1 ] || { do_mounts; do_memory; autostart_warn; } ;; up) _rr=0; { do_up && restart_stamped; } || _rr=1; gov_wake; [ "$_rr" = 0 ] && autoup_clear ;; refresh) _rr=0; do_refresh || _rr=1; gov_wake; [ "$_rr" = 0 ] ;; switch) do_switch ;; rerun-refused) do_rerun ;; rerun-lost) do_rerun_lost ;; esac
     fi ;;
esac || RC=$?
[ "$JSON" = 1 ] || log_end || RC=1
exit "$RC"
