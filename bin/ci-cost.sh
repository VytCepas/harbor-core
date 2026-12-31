#!/usr/bin/env sh
# ci-cost.sh (harbor#1833) — what CI costs, made visible (D-107): the flake ledger, the slowest suites, a shard plan.
#
#   sh ci-cost.sh flakes [--days N] [--ledger F]      every red that passed on rerun, per suite, most often first
#   sh ci-cost.sh slow [--over S] [--top N]           the slowest suites with their CPU-s (tests/suite-durations.tsv)
#   sh ci-cost.sh plan [--over S]                     a PROPOSED split/skip plan for the suites over S seconds (default 100); applies nothing
#   sh ci-cost.sh record-flake <suite> <kind> <detail>   one ledger row; test-suite-run.sh calls this when it labels a red FLAKY
#
# THE LEDGER (check ci.flake-ledger). bin/test-suite-run.sh re-runs each red suite once and labels it REAL or FLAKY (harbor#1809); a FLAKY
# label used to live in that run's log only. It now also appends <epoch> <suite> <kind> <detail> to
# ${HARBOR_CI_FLAKE_LEDGER:-<state>/harbor/ci-governor/flake-ledger.tsv}; HARBOR_CI_FLAKE_LEDGER=off writes nothing (the off switch).
# kind: rerun-green (red, then green), flipped-assertions, flipped-exit. The destination of a finding is the report below, read
# by `sh bin/ci-cost.sh flakes`; a suite with 3 or more rows in 30 days is the one to fix, and `plan` prints the cost of the rest.
# Durations are tests/suite-durations.tsv's seconds (CI's own medians, bin/ci-suite-durations.sh). A seconds figure is wall time of
# one suite on one slot, which is the CPU-s the governor budgets (one suite = one core).
# Exit 0 reported · 1 record-flake could not write the ledger (test-suite-run.sh ignores it) · 2 usage.
set -u
LC_ALL=C; export LC_ALL
case "$0" in */*) _SRC="${0%/*}" ;; *) _SRC=. ;; esac
_SRC="$(CDPATH='' cd -- "$_SRC" && pwd)"
ROOT="$(CDPATH='' cd -- "$_SRC/.." && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh; stdout is the report
LOG_FD=2
. "$_SRC/library-log.sh"
log_init ci-cost
LEDGER="${HARBOR_CI_FLAKE_LEDGER:-${XDG_STATE_HOME:-$HOME/.local/state}/harbor/ci-governor/flake-ledger.tsv}"
DUR="${HARBOR_CI_SUITE_DURATIONS:-$ROOT/tests/suite-durations.tsv}"
usage_err() { log_fail "$1"; log_fix "sh bin/ci-cost.sh --help"; log_end || :; exit 2; }
sub="${1:-}"; [ $# -eq 0 ] || shift
DAYS=30; OVER=100; TOP=20
while [ $# -gt 0 ] && [ "$sub" != record-flake ]; do
  case "$1" in
    --days) [ $# -ge 2 ] || usage_err "--days takes a number"; DAYS="$2"; shift 2 ;;
    --over) [ $# -ge 2 ] || usage_err "--over takes seconds"; OVER="$2"; shift 2 ;;
    --top) [ $# -ge 2 ] || usage_err "--top takes a number"; TOP="$2"; shift 2 ;;
    --ledger) [ $# -ge 2 ] || usage_err "--ledger takes a file"; LEDGER="$2"; shift 2 ;;
    *) usage_err "unknown argument: $1" ;;
  esac
done
for _n in "$DAYS" "$OVER" "$TOP"; do case "$_n" in ''|*[!0-9]*) usage_err "numbers are whole: $_n" ;; esac; done
W="$(mktemp -d "${TMPDIR:-/tmp}/ci-cost.XXXXXX")" || usage_err "cannot make a temp dir"
trap 'rm -rf "$W"' EXIT INT TERM HUP
durations() { grep -v '^#' "$DUR" 2>/dev/null | awk -F'\t' 'NF >= 2 && $1 ~ /^[0-9]+$/'; }
case "$sub" in
  record-flake)
    [ $# -ge 3 ] || usage_err "record-flake takes <suite> <kind> <detail>"
    [ "$LEDGER" != off ] || exit 0
    mkdir -p "$(dirname "$LEDGER")" 2>/dev/null || :
    printf '%s\t%s\t%s\t%s\n' "$(date +%s)" "$1" "$2" "$(printf '%s' "$3" | tr '\t\n' '  ' | cut -c1-200)" 2>/dev/null >> "$LEDGER" || {
      log_warn "flake not recorded: cannot write $LEDGER"; log_end || :; exit 1; }
    ;;
  flakes)
    [ -s "$LEDGER" ] || { printf 'flake ledger: no rows yet (%s)\n' "$LEDGER"; exit 0; }
    _from=$(( $(date +%s) - DAYS * 86400 ))
    awk -F'\t' -v f="$_from" '$1 >= f { n[$2]++; last[$2] = $1; k[$2] = $3 } END { for (s in n) printf "%d\t%s\t%s\t%s\n", n[s], s, k[s], last[s] }' "$LEDGER" | sort -rn > "$W/flk"
    _t="$(awk -F'\t' '{ s += $1 } END { print s + 0 }' "$W/flk")"
    printf 'flakes in the last %s days: %s red(s) that passed or flipped on rerun, %s suite(s)\n' "$DAYS" "$_t" "$(grep -c . "$W/flk" | tr -d ' ')"
    while IFS="$(printf '\t')" read -r _n _s _k _l; do
      _secs="$(durations | awk -F'\t' -v s="$_s" '$2 == s { print $1; exit }')"
      printf '  %3sx  %-60s %-18s %ss each rerun%s\n' "$_n" "$_s" "$_k" "${_secs:-?}" "$([ "$_n" -lt 3 ] || printf '   <- fix this one')"
    done < "$W/flk"
 ;;
  slow)
    [ -s "$DUR" ] || usage_err "no durations at $DUR"
    printf 'slowest suites (CPU-s = seconds on one slot; total %s over %s suites)\n' \
      "$(durations | awk -F'\t' '{ s += $1 } END { print s + 0 }')" "$(durations | grep -c . | tr -d ' ')"
    durations | sort -rn | head -n "$TOP" | awk -F'\t' '{ printf "  %5ss  %s\n", $1, $2 }'
    printf '  %s suite(s) over %ss hold %s%% of the total\n' "$(durations | awk -F'\t' -v o="$OVER" '$1 > o' | grep -c . | tr -d ' ')" "$OVER" \
      "$(durations | awk -F'\t' -v o="$OVER" '{ t += $1; if ($1 > o) b += $1 } END { printf "%.0f", t ? 100 * b / t : 0 }')" ;;
  plan)
    [ -s "$DUR" ] || usage_err "no durations at $DUR"
    _tot="$(durations | awk -F'\t' '{ s += $1 } END { print s + 0 }')"
    durations | awk -F'\t' -v o="$OVER" '$1 > o' | sort -rn > "$W/plan"
    printf 'PROPOSED, not applied: a split or skip for the %s suite(s) over %ss (%s of %s CPU-s)\n' \
      "$(grep -c . "$W/plan" | tr -d ' ')" "$OVER" "$(awk -F'\t' '{ s += $1 } END { print s + 0 }' "$W/plan")" "$_tot"
    printf '  rule: over 300s = split the file by section into suites of at most 100s; 100-300s with at most 20 trigger paths = already selected by\n'
    printf '        path (contracts/suite-paths.txt), leave it; otherwise narrow its trigger list so a docs or unrelated change skips it.\n'
    while IFS="$(printf '\t')" read -r _s _n; do
      _trig="$(awk -v n="$_n" '$1 == n { print NF - 1; exit }' "$ROOT/contracts/suite-paths.txt" 2>/dev/null)" || _trig=""
      if [ "$_s" -gt 300 ]; then _a="split into ~$(( (_s + 99) / 100 )) suites of <=100s"
      elif [ -z "$_trig" ]; then _a="unknown: no row in contracts/suite-paths.txt, so it runs on every change"
      elif [ "$_trig" -le 20 ]; then _a="keep: selected by $_trig path(s)"
      else _a="narrow: $_trig trigger paths, skip unless one is touched"; fi
      printf '  %5ss  %-58s %s\n' "$_s" "$_n" "$_a"
    done < "$W/plan"
 ;;
  -h|--help|'') awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; [ -n "$sub" ] || exit 2 ;;
  *) usage_err "unknown subcommand: $sub" ;;
esac
log_end || :
exit 0
