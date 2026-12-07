#!/usr/bin/env sh
# ci-suite-durations.sh (harbor#1706 item 13) — rewrite tests/suite-durations.tsv from CI's own timings: the median of each
# suite's seconds over the last governance runs on harbor-core, so bin/test-suite-run.sh splits shards by what CI measures.
#
#   sh ci-suite-durations.sh [--runs N] [--since YYYY-MM-DD]   N completed runs, newest first (default 20); none created before the date
#
# THE SOURCE. Each `suites K/M` leg's log carries one `ok: <N>s <suite>` line per passing suite (bin/test-suite-run.sh), and
# leg 1's "Enforce contracts/naming.md" step time is the linter's head start (the table's bin/lint-conventions.sh row). Per suite
# the median over the runs read, so one slow runner moves nothing; a failed or stood-down suite gives no sample. The table is
# written through `test-suite-run.sh --record-from`: suites with no sample keep their row, suites gone from the manifest go.
# WHY A COMMAND AND NOT A CI STEP. CI cannot push to protected main, and per-run timings swing 2x (item 13), so a run writing its
# own table would be noise; the refresh lands as a PR. A leg log the API will not serve is counted and skipped, never zero.
# POSIX sh, gh, jq. HARBOR_TEST_GH swaps in a fake gh; HARBOR_CI_CORE_SLUG names the repo (default VytCepas/harbor-core).
set -eu

case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"; exit 0 ;;
esac
DIR="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH='' cd -- "$DIR/.." && pwd)}"
. "$DIR/library-log.sh"
log_init ci-suite-durations
die() { log_fail "$1"; log_fix "${2:-sh $0 --help}"; log_end || :; exit "${3:-2}"; }

GH="${HARBOR_TEST_GH:-gh}"
CORE="${HARBOR_CI_CORE_SLUG:-VytCepas/harbor-core}"
LINTSTEP="Enforce contracts/naming.md"
command -v jq >/dev/null 2>&1 || die "jq is required and is not on PATH" "$(pkg_hint jq)"

RUNS=20; SINCE=''
while [ $# -gt 0 ]; do
  case "$1" in
    --runs) [ $# -ge 2 ] || die "--runs needs a number"; RUNS="$2"; shift 2 ;;
    --since) [ $# -ge 2 ] || die "--since needs a date"; SINCE="$2"; shift 2 ;;
    *) die "unknown option $1" ;;
  esac
done
case "$RUNS" in ''|*[!0-9]*|0) die "--runs wants a positive number, got '$RUNS'" ;; esac
case "$SINCE" in ''|[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) die "--since wants YYYY-MM-DD, got '$SINCE'" ;; esac
[ -f "$ROOT/tests/suite-durations.tsv" ] || die "no tests/suite-durations.tsv under $ROOT" "run it from a harbor checkout"

T="$(mktemp -d "${TMPDIR:-/tmp}/ci-suite-durations.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM
TAB="$(printf '\t')"

log_head "read $CORE governance runs"
_q="per_page=100&status=completed"; [ -z "$SINCE" ] || _q="$_q&created=%3E%3D$SINCE"
"$GH" api "repos/$CORE/actions/workflows/governance.yml/runs?$_q" > "$T/runs.json" \
  || die "could not list the governance runs of $CORE" "gh auth status"
jq -r --argjson n "$RUNS" '[.workflow_runs[] | select(.conclusion == "success" or .conclusion == "failure") | .id][:$n][]' \
  "$T/runs.json" > "$T/ids" || die "unreadable run list for $CORE"
[ -s "$T/ids" ] || die "no completed governance run on $CORE${SINCE:+ since $SINCE}: the table is left as it is" "sh $0 --runs $RUNS"

# Every leg of every run: <run> <job id> <leg name>; leg 1's linter step seconds -> lint.tsv.
: > "$T/legs"; : > "$T/lint"
while IFS= read -r _id; do
  "$GH" api "repos/$CORE/actions/runs/$_id/jobs?per_page=100" > "$T/jobs.$_id" || die "the jobs of run $_id could not be read" "run it again"
  jq -r --arg id "$_id" '.jobs[] | select(.name | test("^suites [0-9]+/[0-9]+$"))
      | select(.conclusion == "success" or .conclusion == "failure") | [$id, .id, .name] | @tsv' "$T/jobs.$_id" >> "$T/legs"
  jq -r --arg s "$LINTSTEP" '.jobs[] | select(.name | test("^suites 1/")) | .steps[]? | select(.conclusion == "success")
      | select(.name | startswith($s)) | (.completed_at | fromdateiso8601) - (.started_at | fromdateiso8601)' "$T/jobs.$_id" >> "$T/lint"
done < "$T/ids"
NRUN="$(grep -c . "$T/ids" || :)"; NLEG="$(grep -c . "$T/legs" || :)"
[ "$NLEG" -gt 0 ] || die "$NRUN run(s) and no suites K/M leg in any: nothing to time" "the leg names in .github/workflows/governance.yml"

# Each leg's log -> samples: <suite> TAB <secs> TAB <run>. Only bin/test-suite-run.sh's own `  ok: <N>s <suite>` lines count
# (a failed suite's log tail is indented further, so a suite that prints the same words is not read).
mkdir -p "$T/l"; _n=0
while IFS="$TAB" read -r _id _job _name; do
  ( "$GH" api --allow-escape-sequences "repos/$CORE/actions/jobs/$_job/logs" > "$T/l/$_job.log" 2>/dev/null \
      && tr -d '\r' < "$T/l/$_job.log" | sed -n "s/^[^ ]*Z   ok: \([0-9][0-9]*\)s \([^ ]*\)\$/\2$TAB\1$TAB$_id/p" > "$T/l/$_job.s" ) \
    || : > "$T/l/$_job.fail" &
  _n=$((_n + 1)); [ $((_n % 8)) -ne 0 ] || wait
done < "$T/legs"
wait
NBAD="$(find "$T/l" -name '*.fail' | grep -c . || :)"
[ "$NBAD" -lt "$NLEG" ] || die "none of the $NLEG leg log(s) could be read: the table is left as it is" "gh api repos/$CORE/actions/jobs/<id>/logs"
find "$T/l" -name '*.s' -exec cat {} + | sort -t "$TAB" -k1,1 -k3,3 -u > "$T/samples"
[ -s "$T/samples" ] || die "$NLEG leg log(s) read and not one ok: line: the log format moved" "bin/test-suite-run.sh's log_ok line"

# The median per suite (the mid value; the rounded mean of the middle two), as a results file --record-from takes.
sort -t "$TAB" -k1,1 -k2,2n "$T/samples" | awk -F '\t' -v OFS='\t' '
  function out() { if (n) { m = (n % 2) ? v[(n + 1) / 2] : int((v[n / 2] + v[n / 2 + 1]) / 2 + 0.5); print "pass", m, 0, n, s, "median of " n " CI run(s)" } }
  $1 != s { out(); s = $1; n = 0 } { v[++n] = $2 } END { out() }' > "$T/median.tsv"
LINT="$(sort -n "$T/lint" | awk '{ v[++n] = int($1) } END { if (n) print (n % 2) ? v[(n + 1) / 2] : int((v[n / 2] + v[n / 2 + 1]) / 2 + 0.5) }')"

awk -F '\t' '!/^#/ { print $2 }' "$ROOT/tests/suite-durations.tsv" | sort > "$T/had"
log_note "$NRUN run(s), $((NLEG - NBAD)) of $NLEG leg log(s) read, $(grep -c . "$T/median.tsv" || :) suite(s) timed"
[ "$NBAD" = 0 ] || log_warn "$NBAD leg log(s) could not be read: their suites keep fewer samples (or their old row)"
cut -f5 "$T/median.tsv" | sort | comm -13 "$T/had" - | while IFS= read -r _s; do
  log_note "new in the table: $(awk -F '\t' -v s="$_s" '$5 == s { print $2 "s " s }' "$T/median.tsv")"
done
if [ -n "$LINT" ]; then set -- --lint "$LINT"; log_note "linter head start: median ${LINT}s over $(grep -c . "$T/lint" || :) leg-1 run(s)"
else set --; log_warn "no '$LINTSTEP' step in any leg 1: the bin/lint-conventions.sh row is kept"; fi
log_end || :
HARBOR_SCOPE_ROOT="$ROOT" sh "$DIR/test-suite-run.sh" --record-from "$T/median.tsv" "$@"
