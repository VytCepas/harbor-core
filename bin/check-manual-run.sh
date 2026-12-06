#!/usr/bin/env sh
# check-manual-run.sh (harbor#1437) — `harbor run <id>`: run one MANUAL job and stamp that it ran (operator decision 2026-12-05, reversing harbor#1437).
#
#   sh check-manual-run.sh <id>       run the job's real command, then write the stamp
#   sh check-manual-run.sh --list     every manual job and when it last ran (from the stamps)
#   exit: the job's own exit code · 2 an unknown id or a usage error (nothing ran, nothing stamped)

# WHY. A scheduled job costs CPU whether or not anyone wants its answer; the Mac showed 80% of ten cores after boot with nothing running (the hourly
# fleet lint, ten RunAtLoad jobs). Only a near-free monitor runs by itself now; the rest are suggestions answered here (contracts/manual-jobs.tsv).

# THE STAMP. ${HARBOR_SCOPE_CACHE_DIR:-<config dir>/cache}/manual-runs/<id>.json = {"id":"<id>","at":<epoch seconds>,"rc":<exit code>}, written to a temp
# file and renamed, so a reader never sees half of it; the time is when the run ENDED. The statusline reads it: the shape does not change.

# WHICH COPY RUNS: the installed <config dir>/bin/<script>, as launchd did (a session cannot write it); one not installed runs from beside this file.

# THE TABLE BELOW IS THE SINGLE SOURCE OF WHAT EACH ID RUNS; tests/check/manual/run.test.sh holds it equal to contracts/manual-jobs.tsv both ways.
# check-run.sh runs a check from main as GitHub has it (the receipt wrapper of scheduled-checks.tsv).
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$HERE/library-log.sh"
log_init check-manual-run

# id TAB script and its arguments (relative to bin/)
JOBS="
alert.probe	alert-notify.sh
audit.reject-check-weekly	check-run.sh audit.reject-check-weekly
audit.triage	audit-triage-run.sh --live --apply
ci.github-plan	ci-github-plan.sh
ci.main-tip-verdict	ci-main-tip-verdict.sh
ci.queue	ci-queue.sh
ci.release-names	check-run.sh ci.release-names
ci.runner-switch	ci-runner-switch.sh
ci.runner-tidy	ci-runners.sh tidy --apply
ci.runners	ci-runners.sh tick
eval.redteam-corpus	eval-redteam-corpus-run.sh
gate.repo-drift	check-run.sh gate.repo-drift
housekeeping.clean	housekeeping-clean.sh --record --live
lint.findings	lint-findings-run.sh
lint.rule-health	check-run.sh lint.rule-health
memory.secret-scan	memory-secret-scan.sh
standard.coverage	check-run.sh standard.coverage
standard.fleet-names	standard-fleet-names-run.sh
standard.label-registered	check-run.sh standard.label-registered
standard.schedule-registered	check-run.sh standard.schedule-registered
standard.script-uncalled	check-run.sh standard.script-uncalled
standard.seam-fresh	check-run.sh standard.seam-fresh
status.fleet-pass	status-fleet-snapshot-refresh.sh --fleet
status.fleet-watch	status-fleet-watch.sh
status.obligations	status-obligations.sh reconcile
status.usage	status-usage-aggregate.sh --apply --live
status.usage-sessions	status-usage-aggregate.sh --sessions --apply --live
"

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
STAMPS="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}/manual-runs"

usage() { awk 'NR < 2 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$HERE/check-manual-run.sh" | sed -n 1,5p; }
die() { log_fail "$2"; log_fix "$3"; log_end || :; exit "$1"; }

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') die 2 "no job id" "harbor run --list" ;;
  --list)
    printf '%s\n' "$JOBS" | while IFS="$(printf '\t')" read -r _id _cmd; do
      [ -n "$_id" ] || continue
      _at="$(sed -n 's/.*"at":\([0-9][0-9]*\).*/\1/p' "$STAMPS/$_id.json" 2>/dev/null | head -n 1)"
      _rc="$(sed -n 's/.*"rc":\(-\{0,1\}[0-9][0-9]*\).*/\1/p' "$STAMPS/$_id.json" 2>/dev/null | head -n 1)"
      if [ -n "$_at" ]; then printf '%-30s last run %s, exit %s\n' "$_id" "$(date -r "$_at" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$_at")" "${_rc:-?}"
      else printf '%-30s never run\n' "$_id"; fi
    done
    exit 0 ;;
  -*) die 2 "unknown flag: $1" "sh $0 --help" ;;
esac
ID="$1"; shift
[ $# -eq 0 ] || die 2 "harbor run takes one id, not: $*" "harbor run $ID"
# the id is looked up, never interpolated: an id that is not a table row is refused before it is a file name
CMD="$(printf '%s\n' "$JOBS" | awk -F'\t' -v id="$ID" '$1 == id { print $2; exit }')"
[ -n "$CMD" ] || die 2 "unknown manual job: $ID" "harbor run --list"

# word-split on purpose: the table cell is a script name and plain arguments, none with a space
# shellcheck disable=SC2086
set -- $CMD
SCRIPT="$1"; shift
if [ -f "$CFG/bin/$SCRIPT" ]; then SRC="$CFG/bin/$SCRIPT"
elif [ -f "$HERE/$SCRIPT" ]; then SRC="$HERE/$SCRIPT"
else die 2 "$ID: $SCRIPT is installed neither in $CFG/bin nor beside check-manual-run.sh, so nothing ran and nothing was stamped" "harbor deploy --apply --live"; fi

sh "$SRC" "$@"
RC=$?

# the stamp: temp in the same directory, then rename; a failed write is said, and the job's own exit code still stands
NOW="$(date +%s)"
if mkdir -p "$STAMPS" 2>/dev/null && TMP="$(mktemp "$STAMPS/.$ID.XXXXXX" 2>/dev/null)" \
   && printf '{"id":"%s","at":%s,"rc":%s}\n' "$ID" "$NOW" "$RC" > "$TMP" && mv -f "$TMP" "$STAMPS/$ID.json"; then
  :
else
  [ -z "${TMP:-}" ] || rm -f "$TMP"
  log_warn "$ID ran (exit $RC) but its stamp could not be written to $STAMPS/$ID.json"
  log_fix "mkdir -p $STAMPS"
  log_end || :
fi
exit "$RC"
