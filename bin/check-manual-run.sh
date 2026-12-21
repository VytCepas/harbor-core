#!/usr/bin/env sh
# check-manual-run.sh (harbor#1437) — `harbor run <id>`: run one MANUAL job and stamp that it ran (operator decision 2026-12-05, reversing harbor#1437).
#
#   sh check-manual-run.sh <id>       run the job's real command, then write the stamp
#   sh check-manual-run.sh --list     every manual job and when it last ran (from the stamps), core's and the private layer's
#   sh check-manual-run.sh --private-rows [--file F]   the private layer's rows, checked: `ok id cadence command why` and `bad line why`, TAB-separated
#   exit: the job's own exit code · 2 an unknown id or a usage error (nothing ran, nothing stamped)

# WHY. A scheduled job costs CPU whether or not anyone wants its answer; the Mac showed 80% of ten cores after boot with nothing running (the hourly
# fleet lint, ten RunAtLoad jobs). Only a near-free monitor runs by itself now; the rest are suggestions answered here (contracts/manual-jobs.tsv).

# THE STAMP. ${HARBOR_SCOPE_CACHE_DIR:-<config dir>/cache}/manual-runs/<id>.json = {"id":"<id>","at":<epoch seconds>,"rc":<exit code>}, written to a temp
# file and renamed, so a reader never sees half of it; the time is when the run ENDED. The statusline reads it: the shape does not change.

# WHICH COPY RUNS: the installed <config dir>/bin/<script>, as launchd did (a session cannot write it); a core job not installed runs from beside this file, a private one never does.

# THE PRIVATE LAYER'S JOBS (harbor#1630, operator decision 2026-12-06): a job that belongs to the private layer is a row of <private layer>/manual-jobs.tsv, so no private job
# is ever a row of core's contracts/manual-jobs.tsv. Columns, TAB-separated: id, cadence (<N>h or <N>d), the script and its arguments, why. Read from the
# INSTALLED copy (<config dir>/bin/manual-jobs-private.tsv, which deploy-runtime-install.sh writes from the layer; for the installed runner, the one beside
# it). `harbor` itself runs from a checkout, so a checkout run takes the installed copy when there is one and reads the live layer only when none was installed
# yet; the installed runner never reads the live checkout. A session can edit the live file, and once a copy is installed what `harbor run` may run changes
# only when the operator deploys. A private row runs ONLY a script installed in <config dir>/bin, never one from beside this file or
# from the layer; the script is a bare file name and its arguments plain words. A private id that is a core id is refused (core's row stands), and a row
# that does not parse is dropped and said on stderr, every run; no file at all is no private jobs, said nowhere.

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
alert.forward	alert-forward.sh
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
eval.guard-sample	eval-guard-sample.sh --report
eval.redteam-corpus	eval-redteam-corpus-run.sh
gate.repo-drift	check-run.sh gate.repo-drift
housekeeping.clean	housekeeping-clean.sh --record --live
lint.findings	lint-findings-run.sh
lint.rule-health	check-run.sh lint.rule-health
memory.secret-scan	memory-secret-scan.sh
proposal.propose	proposal-propose.sh
standard.coverage	check-run.sh standard.coverage
standard.fleet-names	standard-fleet-names-run.sh
standard.label-registered	check-run.sh standard.label-registered
standard.schedule-registered	check-run.sh standard.schedule-registered
standard.script-uncalled	check-run.sh standard.script-uncalled
standard.seam-fresh	check-run.sh standard.seam-fresh
status.fleet-pass	status-fleet-snapshot-refresh.sh --fleet
status.fleet-watch	status-fleet-watch.sh
status.outcome-metrics	status-outcome-metrics.sh --receipt
status.obligations	status-obligations.sh reconcile
status.usage	status-usage-aggregate.sh --apply --live
status.usage-sessions	status-usage-aggregate.sh --sessions --apply --live
"

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
STAMPS="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}/manual-runs"

private_file() { # the one file the private rows come from: the copy deploy installed wins; the live layer is read only by a checkout run that has no installed copy
  if [ -f "$HERE/../contracts/manual-jobs.tsv" ]; then
    if [ -f "$CFG/bin/manual-jobs-private.tsv" ]; then printf '%s' "$CFG/bin/manual-jobs-private.tsv"
    else printf '%s' "${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}/manual-jobs.tsv"; fi
  else printf '%s' "$HERE/manual-jobs-private.tsv"; fi
}
private_rows() { # [file] -> `ok id cadence command why` / `bad line why`; nothing for a file that is not there
  _pf="${1:-$(private_file)}"
  [ -e "$_pf" ] || return 0
  if [ ! -f "$_pf" ] || [ ! -r "$_pf" ]; then printf 'bad\t0\t%s is not a readable file\n' "$_pf"; return 0; fi
  { printf '%s\n' "$JOBS" | awk -F'\t' 'NF { print "C\t" $1 }'; awk '{ print "R\t" NR "\t" $0 }' "$_pf"; } | awk -F'\t' '
    function bad(l, why) { printf "bad\t%s\t%s\n", l, why }
    $1 == "C" { core[$2] = 1; next }
    { ln = $2; raw = $0; sub(/^R\t[0-9]+\t?/, "", raw)
      if (raw ~ /^#/ || raw ~ /^[ \t\r]*$/) next
      n = split(raw, f, "\t")
      if (n != 4) { bad(ln, "wants 4 tab-separated columns (id, cadence, script and arguments, why), has " n); next }
      id = f[1]; cad = f[2]; cmd = f[3]; why = f[4]
      if (id !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/ || length(id) > 64) { bad(ln, "the id is not [A-Za-z0-9][A-Za-z0-9._-]* of at most 64 characters"); next }
      if (id in core) { bad(ln, id " is a core manual job: the private row is refused and core'"'"'s stands"); next }
      if (id in seen) { bad(ln, id " is listed twice: the second row is refused"); next }
      if (cad !~ /^[1-9][0-9]*[hd]$/ || length(cad) > 7) { bad(ln, id ": the cadence is <N>h or <N>d, not " cad); next }
      m = split(cmd, w, / /); ok = (m >= 1)
      if (w[1] !~ /^[A-Za-z0-9][A-Za-z0-9._-]*$/) ok = 0
      for (i = 2; i <= m; i++) if (w[i] !~ /^(--|-)?[A-Za-z0-9][A-Za-z0-9._=:,@+-]*$/) ok = 0
      if (!ok) { bad(ln, id ": the command is a bare script name and plain arguments separated by single spaces (no path, quote or glob)"); next }
      if (why ~ /^[ \r]*$/) { bad(ln, id ": no why"); next }
      seen[id] = 1
      printf "ok\t%s\t%s\t%s\t%s\n", id, cad, cmd, why }'
}
list_row() { # <id> [suffix]
  _at="$(sed -n 's/.*"at":\([0-9][0-9]*\).*/\1/p' "$STAMPS/$1.json" 2>/dev/null | head -n 1)"
  _rc="$(sed -n 's/.*"rc":\(-\{0,1\}[0-9][0-9]*\).*/\1/p' "$STAMPS/$1.json" 2>/dev/null | head -n 1)"
  if [ -n "$_at" ]; then printf '%-30s last run %s, exit %s%s\n' "$1" "$(date -r "$_at" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$_at")" "${_rc:-?}" "${2:-}"
  else printf '%-30s never run%s\n' "$1" "${2:-}"; fi
}
usage() { awk 'NR < 2 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$HERE/check-manual-run.sh" | sed -n 1,5p; }
die() { log_fail "$2"; log_fix "$3"; log_end || :; exit "$1"; }

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
  '') die 2 "no job id" "harbor run --list" ;;
  --list)
    printf '%s\n' "$JOBS" | while IFS="$(printf '\t')" read -r _id _cmd; do
      [ -n "$_id" ] || continue
      list_row "$_id"
    done
    _pr="$(private_rows)"
    printf '%s\n' "$_pr" | while IFS="$(printf '\t')" read -r _k _id _x; do
      case "$_k" in
        ok) list_row "$_id" '  (private layer)' ;;
        bad) log_warn "private manual-jobs.tsv line $_id: $_x"; log_fix "fix the row in the private layer's manual-jobs.tsv, then harbor deploy --apply --live" ;;
      esac
    done
    exit 0 ;;
  --private-rows)
    shift
    _f=""
    case "${1:-}" in --file) [ $# -eq 2 ] || die 2 "--file takes one path" "sh $0 --private-rows --file F"; _f="$2" ;; '') ;; *) die 2 "unknown argument: $1" "sh $0 --help" ;; esac
    private_rows "$_f"
    exit 0 ;;
  -*) die 2 "unknown flag: $1" "sh $0 --help" ;;
esac
ID="$1"; shift
[ $# -eq 0 ] || die 2 "harbor run takes one id, not: $*" "harbor run $ID"
# the id is looked up, never interpolated: an id that is not a table row is refused before it is a file name
CMD="$(printf '%s\n' "$JOBS" | awk -F'\t' -v id="$ID" '$1 == id { print $2; exit }')"
# the private layer's rows: a row that does not parse is said every run; a private row is looked up only for an id core does not have
PRIVATE=0
_pr="$(private_rows)"
_pbad="$(printf '%s\n' "$_pr" | awk -F'\t' '$1 == "bad" { printf "line %s: %s; ", $2, $3 }')"
[ -z "$_pbad" ] || { log_warn "private manual-jobs.tsv: ${_pbad%; }"; log_fix "fix the rows in the private layer's manual-jobs.tsv, then harbor deploy --apply --live"; }
if [ -z "$CMD" ]; then
  CMD="$(printf '%s\n' "$_pr" | awk -F'\t' -v id="$ID" '$1 == "ok" && $2 == id { print $4; exit }')"
  [ -z "$CMD" ] || PRIVATE=1
fi
[ -n "$CMD" ] || die 2 "unknown manual job: $ID" "harbor run --list"

# word-split on purpose: the table cell is a script name and plain arguments, none with a space
# shellcheck disable=SC2086
set -- $CMD
SCRIPT="$1"; shift
if [ -f "$CFG/bin/$SCRIPT" ]; then SRC="$CFG/bin/$SCRIPT"
elif [ "$PRIVATE" = 1 ]; then die 2 "$ID: $SCRIPT is not installed in $CFG/bin, and a private job runs only an installed script (never one beside this file or in the layer), so nothing ran and nothing was stamped" "install the script (the layer's pack: harbor deploy --apply --live)"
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
