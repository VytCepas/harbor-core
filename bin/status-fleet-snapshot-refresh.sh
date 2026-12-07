#!/usr/bin/env sh
# L0-5-interim (harbor#21) — write the fleet snapshot cache the statusline glyph reads.
# The glyph NEVER invokes the orchestrator; only this refresher does. Atomic write; on failure the previous cache is kept and the
# glyph degrades to "fleet: unknown" via staleness. POSIX, jq only. No flag: the AUTOMATIC tick (launchd 300s, the event rule), only steps under 1 CPU-second and 64 MB with no
# fan-out; `--fleet`: the MANUAL pass, `harbor run status.fleet-pass` (the snapshot and the guard counts). Operator decision 2026-12-05, reversing harbor#1437: see contracts/manual-jobs.tsv.

set -eu

# --help BEFORE ANY WORK (S4, harbor#140): the first executable line, because a script that treats the flag as work makes a --help sweep run for minutes. The text is the header, read at runtime.
# Removed notes: docs/explanation/code-cases/bin-status-fleet-snapshot-refresh.md
case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"
             printf '\n(flags, if any, are in the header above and the source below.)\n'
             exit 0 ;;
esac
FULL=0
case "${1:-}" in
  '') ;;
  --fleet) FULL=1 ;;
  *) echo "status-fleet-snapshot-refresh: unknown argument: $1 (the manual pass is --fleet)" >&2; exit 2 ;;
esac
# One log format (contracts/logging.md): a scheduled job is silent while it works, and its one failure says what failed and how to see why.
. "$(dirname -- "$0")/library-log.sh"
log_init fleet-snapshot-refresh
CACHE_DIR="${HARBOR_SCOPE_CACHE_DIR:-$HOME/.claude/cache}"
CACHE="$CACHE_DIR/fleet-snapshot.json"
FLEET=""; ORCH=""
if [ "$FULL" = 1 ]; then  # only the manual pass reads the fleet: the automatic tick forks nothing for it
  FLEET="${HARBOR_SCOPE_FLEET_FILE:-$(sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_FLEET_FILE 2>/dev/null || :)}"
  ORCH="${HARBOR_SCOPE_FLEET_CONTROLLER_BIN:-$(sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_FLEET_CONTROLLER_BIN 2>/dev/null || :)}"
fi

mkdir -p "$CACHE_DIR"

# Under the event dispatcher (HARBOR_EVENT_JSON is the event it hands every handler) this returns at once and refreshes
# DETACHED: the dispatcher runs rules one at a time, and this tick took minutes before 2026-12-05 (the automatic tick no longer does the slow steps). Measured 2026-11-16 on the ledger: 76
# inline runs averaging 344 s, 7.3 h of dispatcher time, which held every other rule up to 95 min behind its events (a
# PR's CI watch started 90 min late). The child gets its own process group from the dispatcher's bounded(), so it outlives
# the handler. launchd keeps the inline run: it kills the job's group on exit, and its tick is the schedule this serves.
# The box's budget owner decides first (harbor#1630): under load or memory pressure this run is skipped, and a run deferred
# ci-governor's admit_max_defer runs anyway. A box without the governor beside this copy just runs.
_gov="$(dirname -- "$0")/ci-governor.sh"
# The manual pass is the operator's own request and is not deferred: a skipped run would stamp a job as done that did nothing.
[ "$FULL" = 1 ] || [ -n "${HARBOR_CI_GOVERNOR_ADMITTED:-}" ] || [ ! -f "$_gov" ] || exec sh "$_gov" admit status.fleet-snapshot -- sh "$0" "$@"
if [ -n "${HARBOR_EVENT_JSON:-}" ]; then
  ( env -u HARBOR_EVENT_JSON sh "$0" "$@" ) </dev/null >/dev/null 2>&1 &
  exit 0
fi
# Single flight: a refresh already running answers this trigger too. A lock whose holder is gone is taken over. The lock
# is a file holding the pid, made with O_EXCL (set -C), never mkdir: uutils mkdir exits 0 on a lost race (harbor#1378).
# A trigger answered by the run in flight is done (0) for the tick; a manual pass that did nothing must not stamp as done, so it exits 75 (EX_TEMPFAIL: run it again).
BUSY_RC=0; [ "$FULL" = 0 ] || BUSY_RC=75
LOCK="$CACHE_DIR/fleet-snapshot-refresh.lock"
if ! ( set -C; echo $$ > "$LOCK" ) 2>/dev/null; then
  _hp="$({ [ -f "$LOCK" ] && [ ! -L "$LOCK" ] && head -c 32 "$LOCK"; } 2>/dev/null || cat "$LOCK/pid" 2>/dev/null || :)"
  case "$_hp" in ''|*[!0-9]*) _hp="" ;; esac
  if [ -n "$_hp" ] && kill -0 "$_hp" 2>/dev/null; then exit "$BUSY_RC"; fi
  rm -rf "$LOCK" 2>/dev/null || :; ( set -C; echo $$ > "$LOCK" ) 2>/dev/null || exit "$BUSY_RC"
fi
TMP="$CACHE.tmp.$$"
OBS="$CACHE_DIR/guard-decisions.json"
OTMP="$OBS.tmp.$$"
trap 'rm -f "$TMP" "$OTMP"; rm -rf "$LOCK"' EXIT

SRC_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"

# Guard-decision counts (L1/OBSERVE-1, harbor#41, harbor#59), reduced here because reading the ledger scales with its size, which is why this is the
# MANUAL pass's: measured 2026-12-05 at 0.9 CPU-seconds and 77 MB peak against a 221 MB ledger, over the 64 MB line. Remove the cache on failure, never keep
# the last good value: an absent ledger must stay absent.
if [ "$FULL" = 1 ]; then
  if [ -x "$SRC_DIR/admission-observe-report.sh" ] || [ -f "$SRC_DIR/admission-observe-report.sh" ]; then
    if sh "$SRC_DIR/admission-observe-report.sh" --json 2>/dev/null \
         | jq -e '{blocks:(.verdicts.block // 0), overrides:(.verdicts.override // 0)}' >"$OTMP" 2>/dev/null; then
      mv "$OTMP" "$OBS"
    else
      rm -f "$OBS"
    fi
  else
    rm -f "$OBS"
  fi
fi

# What is BUILT here and NOT RUNNING there (harbor#44): piggybacked on this refresher, since a check for a schedule never installed cannot depend on a schedule the operator must install first.
# --live versus --dir is session-verdicts.sh's idiom: renew-check refuses --apply on the live dir unless it is NAMED --live, so passing the path would be a no-op that looks like a clean box.
# Automatic: 0.31 CPU-seconds, 4.8 MB (median of 3, 2026-12-05; the whole tick is 0.74-0.77 CPU-seconds and 45 MB, 5 runs, the org read online).
if [ -f "$SRC_DIR/drift-renew-check.sh" ]; then
  _cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
  _p() { CDPATH= cd -P -- "$1" 2>/dev/null && pwd -P || printf '%s' "$1"; }
  LIVE_DIR="$HOME/.claude"
  if [ "$(_p "$_cfg")" = "$(_p "$LIVE_DIR")" ]; then
    sh "$SRC_DIR/drift-renew-check.sh" --live --apply >/dev/null 2>&1 || true
  else
    sh "$SRC_DIR/drift-renew-check.sh" --dir "$_cfg" --apply >/dev/null 2>&1 || true
  fi
fi

# Free disk on the Mac (operator decision 2026-11-23): one df a tick; writes cache/disk-free.json (the statusline's DISK LOW) and one checks.log line per change.
# Automatic: 0.06 CPU-seconds, 2.5 MB.
if [ -f "$SRC_DIR/status-disk.sh" ]; then
  HARBOR_SCOPE_CACHE_DIR="$CACHE_DIR" sh "$SRC_DIR/status-disk.sh" >/dev/null 2>&1 || true
fi

# The runners' standby (harbor#1688, on demand since 2026-12-07): `ci-runners.sh tick` runs ONLY while the runners are off: cache/ci-runners-off.stamp (left by `ci-runners.sh down`) or
# docker not answering (`auto-up 0` in .harbor-ci-runners ends the second). It reads queued CI and starts the runners once when a job waits (measured 2026-12-07: 0.35 CPU-seconds, 48 MB). A file test when the
# stamp stands, one `docker ps -q` when it does not, no tick while docker answers; the full tick stays manual (ci.runners).
_off=0
if [ -e "$CACHE_DIR/ci-runners-off.stamp" ]; then _off=1
elif [ -f "$SRC_DIR/ci-runners.sh" ]; then
  _au=on; while read -r _k _v _; do [ "$_k" != auto-up ] || case "$_v" in 0|off) _au=off ;; esac; done 2>/dev/null < "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.harbor-ci-runners" || :
  [ "$_au" = off ] || "${HARBOR_CI_DOCKER:-docker}" ps -q >/dev/null 2>&1 || _off=1
fi
if [ "$_off" = 1 ] && [ -f "$SRC_DIR/ci-runners.sh" ]; then
  HARBOR_SCOPE_CACHE_DIR="$CACHE_DIR" sh "$SRC_DIR/ci-runners.sh" tick >/dev/null 2>&1 || true
fi

# Each `org ORG` in .harbor-ci-runners keeps its own verdict against its own cap (harbor#1060): one billing read an org, writing only cache/runner-switch.<ORG>.json and setting no
# variable. Automatic: 0.19 CPU-seconds, 45 MB (3 runs; the App identity's read answers "did not answer", so this is the cost up to and including that one gh call). (The personal account's verdict, which can set HARBOR_CI_RUNNER, is the manual ci.runner-switch.)
if [ -f "$SRC_DIR/ci-runner-switch.sh" ]; then
  for _org in $(awk '$1 == "org" && $2 ~ /^[A-Za-z0-9][A-Za-z0-9-]*$/ { print $2 }' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.harbor-ci-runners" 2>/dev/null); do
    HARBOR_SCOPE_CACHE_DIR="$CACHE_DIR" sh "$SRC_DIR/ci-runner-switch.sh" --org "$_org" >/dev/null 2>&1 || true
  done
fi

# harbor#1181 lane 5: the second-uid collector's findings land here, on this schedule (docs/reference/checks.md collector.health). It stands down when no
# collector is installed, and its red is its own receipt and checks.log line, not this job's. Automatic: 0.11 CPU-seconds, 2.7 MB (2026-12-05, a collector store
# of its own and the guard-ledger scan it does when the receiver counts decisions): the tamper alarm for the collector must not wait for a person.
HERE="$(dirname -- "$0")"
[ ! -f "$HERE/audit-collector-check.sh" ] || sh "$HERE/audit-collector-check.sh" >/dev/null 2>&1 || :

# THE STEPS THAT LEFT (operator decision 2026-12-05) are rows of contracts/manual-jobs.tsv, answered by `harbor run <id>`: housekeeping.clean, ci.queue (3.3 CPU-seconds online),
# ci.main-tip-verdict, status.obligations, ci.github-plan, ci.runner-switch (the personal verdict; the per-org one above stayed), ci.runners (the full tick), ci.runner-tidy, status.fleet-watch.

# The watch: are the schedulers this board depends on actually loaded? The statusline numbers are only as true as the launchd jobs that write them; if one stops, its tokens freeze and keep rendering as current.
# INSTALLED is the denominator, LOADED the numerator (drift-renew-check.sh answers built-here-installed-nowhere, not installed-and-not-loaded). `launchctl list` is matched on the LABEL, not parsed for status:
# `-` in the pid column is the NORMAL state of a periodic job, and reading it as dead would alarm every healthy one. Written only when launchctl or systemctl exists and something is installed;
# otherwise the file stays absent (never `watch 0 0`, which reads as no jobs needed rather than nobody looked). Automatic: 0.01 CPU-seconds.
WATCHF="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.helm-watch"
_inst=0; _load=0; _watched=0
if command -v launchctl >/dev/null 2>&1; then
  _watched=1
  _agents="$HOME/Library/LaunchAgents"
  _listing="$(launchctl list 2>/dev/null || printf '')"
  for _pl in "$_agents"/com.harbor.*.plist; do
    [ -f "$_pl" ] || continue
    _inst=$((_inst + 1))
    _lbl="${_pl##*/}"; _lbl="${_lbl%.plist}"
    # Anchored on both sides: a bare substring would count com.harbor.status.usage as loaded because com.harbor.status.usage-sessions is. The listing is wrapped in newlines because $(...) strips the last one.
    case "
$_listing
" in
      *"	$_lbl
"*) _load=$((_load + 1)) ;;
    esac
  done
elif command -v systemctl >/dev/null 2>&1; then
  # Linux (harbor#618): installed is a harbor-*.timer in the user unit dir; loaded is an active timer.
  _watched=1
  for _t in "${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"/harbor-*.timer; do
    [ -f "$_t" ] || continue
    _inst=$((_inst + 1))
    systemctl --user is-active --quiet "${_t##*/}" 2>/dev/null && _load=$((_load + 1))
  done
fi
if [ "$_watched" -eq 1 ]; then
  if [ "$_inst" -gt 0 ]; then
    _wtmp="$WATCHF.tmp"
    ( umask 077; printf 'watch %s %s\n' "$_load" "$_inst" > "$_wtmp" ) \
      && mv -f "$_wtmp" "$WATCHF" || rm -f "$_wtmp"
  else
    rm -f "$WATCHF"
  fi
fi

# The fleet snapshot itself is the manual pass: the controller walks every repo fleet.yaml names (10.6 CPU-seconds, 41 MB, 2026-12-05). The automatic tick ends here.
[ "$FULL" = 1 ] || exit 0

# `-s` is load-bearing: `jq -e 'type == "array"'` runs once per JSON document, so two concatenated arrays pass it (measured 2026-08-14: three statusline rows, two fleet counts); the consumer (bin/status-fleet-glyph.sh) degrades on this too.
# Every element must be an OBJECT (fleet#218): `[..., null]` passed the array check and moved the statusline from 15 to 16 berths (a phantom project). Fields inside an object stay unchecked on purpose: the seam is additive-only (pinned in tests/status/statusline/fleet.test.sh).
if "$ORCH" snapshot --fleet "$FLEET" --json >"$TMP" 2>/dev/null \
   && jq -e -s 'length == 1 and (.[0] | type == "array" and all(.[]; type == "object"))' "$TMP" >/dev/null 2>&1; then
  # An unchanged snapshot is not rewritten (155 KB a tick, 288 ticks a day): its mtime is what the glyph's staleness reads, so it is touched instead.
  if [ -f "$CACHE" ] && [ ! -L "$CACHE" ] && cmp -s "$TMP" "$CACHE" && touch "$CACHE" 2>/dev/null; then rm -f "$TMP"; else mv "$TMP" "$CACHE"; fi
else
  log_fail "the fleet snapshot failed, or failed the shape gate, so $CACHE keeps its previous value: $ORCH snapshot --fleet $FLEET"
  log_nofix "fleet — run $ORCH snapshot --fleet $FLEET --json to see why"
  log_end || :
  exit 1
fi

# harbor#1181: one counts-only line per refresh makes fleet state a stream (never project names, which can be client names). A missing library skips the history line, never the refresh.
HERE="$(dirname -- "$0")"
[ -f "$HERE/audit-stream-lib.sh" ] && . "$HERE/audit-stream-lib.sh" && \
harbor_emit fleet.snapshots "$(jq -c '{repos: length, dirty: (map(select(.status.dirty == true)) | length),
  ahead: (map(select((.status.ahead // 0) > 0)) | length), behind: (map(select((.status.behind // 0) > 0)) | length)}' \
  "$CACHE" 2>/dev/null)" || :

