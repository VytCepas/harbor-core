#!/usr/bin/env sh
# ci-health.sh (harbor#1706 items 14, 15, 4) — one week of harbor's CI health, from the GitHub API, so CI speed work is
# measured instead of counted by hand.
#
#   sh ci-health.sh [--week YYYY-MM-DD]   the Monday of the week (Vilnius time); default: the last full week
#
# public-ci on VytCepas/harbor: successful runs, a real mirror run (its "public mirror" job ran the "Mirror the core files"
# step) apart from a PR-close run (the "public mirror close" job; the closed event never mirrors). The split reads the job and
# step names, not a duration: a close run that waits for a runner lasts as long as a mirror. governance on VytCepas/harbor-core:
# the runs, each suites N/M leg, the slowest leg. Then the successful runs over 40 min, with the step (or runner queue) that
# took the time. Median is the mid value (mean of the two middle ones); p90 is nearest-rank. Every time is Europe/Vilnius.
# POSIX sh, gh, jq. HARBOR_TEST_GH swaps in a fake gh; HARBOR_TEST_NOW (epoch) fixes "today".
set -eu

case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"
             exit 0 ;;
esac
. "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/library-log.sh"
log_init ci-health
die() { log_fail "$1"; log_fix "${2:-sh $0 --help}"; log_end || :; exit "${3:-2}"; }

GH="${HARBOR_TEST_GH:-gh}"
PUB=VytCepas/harbor; CORE=VytCepas/harbor-core
SLOW=2400   # a run over 40 min
TZV=Europe/Vilnius
command -v jq >/dev/null 2>&1 || die "jq is required and is not on PATH" "$(pkg_hint jq)"

# <epoch> <date format>: GNU date takes -d @N, BSD date takes -r N
fmt_at() { # <tz> <epoch> <format>
  TZ="$1" date -d "@$2" "+$3" 2>/dev/null || TZ="$1" date -r "$2" "+$3"
}
# <YYYY-MM-DD> in Vilnius -> epoch of that day's 00:00 there
midnight() {
  TZ=$TZV date -d "$1 00:00:00" +%s 2>/dev/null || TZ=$TZV date -j -f '%Y-%m-%d %H:%M:%S' "$1 00:00:00" +%s
}
day_add() { # <YYYY-MM-DD> <days> -> date; noon UTC steps over any DST edge
  _e="$(TZ=UTC date -d "$1 12:00:00" +%s 2>/dev/null || TZ=UTC date -j -f '%Y-%m-%d %H:%M:%S' "$1 12:00:00" +%s)"
  fmt_at UTC $((_e + $2 * 86400)) %F
}
weekday() { fmt_at UTC "$(TZ=UTC date -d "$1 12:00:00" +%s 2>/dev/null || TZ=UTC date -j -f '%Y-%m-%d %H:%M:%S' "$1 12:00:00" +%s)" %u; }

WEEK=''
case "${1:-}" in
  --week) WEEK="${2:-}"; [ "$#" -eq 2 ] || die "--week needs a date" ;;
  "") ;;
  *) die "unknown option $1" ;;
esac
if [ -z "$WEEK" ]; then
  _now="${HARBOR_TEST_NOW:-$(date +%s)}"
  _today="$(fmt_at $TZV "$_now" %F)"
  WEEK="$(day_add "$_today" $((-7 - $(weekday "$_today") + 1)))"
fi
case "$WEEK" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) die "--week wants YYYY-MM-DD, got '$WEEK'" ;; esac
[ "$(weekday "$WEEK" 2>/dev/null)" = 1 ] || die "--week $WEEK is not a Monday" "give the Monday of the week"
SUN="$(day_add "$WEEK" 6)"
FROM="$(fmt_at UTC "$(midnight "$WEEK")" %Y-%m-%dT%H:%M:%SZ)"
TO="$(fmt_at UTC $(($(midnight "$(day_add "$WEEK" 7)") - 1)) %Y-%m-%dT%H:%M:%SZ)"

T="$(mktemp -d "${TMPDIR:-/tmp}/ci-health.XXXXXX")"
trap 'rm -rf "$T"' EXIT INT TERM

# <repo> <workflow file> <tag>: the week's runs -> $T/<tag>.runs, then each successful run's jobs -> $T/<tag>.jobs
collect() {
  "$GH" api --paginate "repos/$1/actions/workflows/$2/runs?per_page=100&created=$FROM..$TO" > "$T/$3.raw" \
    || die "could not list the runs of $1 $2" "gh auth status"
  jq -s '[.[].workflow_runs[]]' "$T/$3.raw" > "$T/$3.runs" || die "unreadable run list for $1 $2"
  mkdir -p "$T/$3.d"; _n=0
  for _id in $(jq -r '.[] | select(.conclusion == "success") | .id' "$T/$3.runs"); do
    ( "$GH" api "repos/$1/actions/runs/$_id/jobs?per_page=100" > "$T/$3.d/$_id.raw" 2>/dev/null \
        && jq -c --arg id "$_id" '{id: ($id | tonumber), jobs: .jobs}' "$T/$3.d/$_id.raw" > "$T/$3.d/$_id.json" ) \
      || : > "$T/$3.d/$_id.fail" &
    _n=$((_n + 1)); [ $((_n % 8)) -ne 0 ] || wait
  done
  wait
  [ -z "$(find "$T/$3.d" -name '*.fail')" ] || die "a jobs read failed for $1; the table would be short" "run it again"
  find "$T/$3.d" -name '*.json' -exec cat {} + | jq -s '.' > "$T/$3.jobs"
}
collect "$PUB" public-ci.yml pub
collect "$CORE" governance.yml core

# One jq pass: the report as TSV rows `kind<TAB>label<TAB>n<TAB>median<TAB>p90`, and `slow` rows for the runs over 40 min.
# $repo "pub"|"core"; a run's seconds are run_started_at to updated_at (queue for a runner counts: it is what a PR waits).
cat > "$T/health.jq" <<'EOF'
def secs: (fromdateiso8601);
def span($a; $b): if $a == null or $b == null then null else ($b | secs) - ($a | secs) end;
def med: sort | length as $n | if $n == 0 then null elif $n % 2 == 1 then .[($n - 1) / 2] else (.[$n / 2 - 1] + .[$n / 2]) / 2 end;
def p90: sort | length as $n | if $n == 0 then null else .[((($n * 9 + 9) / 10) | floor) - 1] end;
def row($kind; $label; $all): ($all | map(select(. != null))) as $xs | [$kind, $label, ($xs | length), ($xs | med // "-"), ($xs | p90 // "-")] | @tsv;
def runtime: span(.run_started_at; .updated_at);
def stepsecs($name): [.jobs[] | .steps[]? | select(.name | startswith($name)) | span(.started_at; .completed_at)] | map(select(. != null));
def mirrored: (.jobs | any(.[]; .name == "public mirror" and .conclusion == "success" and
              (.steps | any(.[]; (.name | startswith("Mirror the core files")) and .conclusion == "success"))));
def closed: (.jobs | any(.[]; .name == "public mirror close" and .conclusion == "success"));
def slowest: ([ .jobs[] as $j | ($j.steps[]? | select(.started_at != null) | {s: span(.started_at; .completed_at), w: ($j.name + " / " + .name)}),
                {s: span($j.created_at; $j.started_at), w: ($j.name + " / waiting for a runner")} ] | map(select(.s != null)) | max_by(.s)) // {s: 0, w: "-"};
[$runs[] | select(.conclusion == "success") | . as $r | ($jobs | map(select(.id == $r.id)) | first // {jobs: []}) as $j
   | {id, start: (.run_started_at | secs), secs: runtime, jobs: $j.jobs}] as $ok
| if $repo == "pub" then
    ($ok | map(select(mirrored))) as $m | ($ok | map(select(mirrored | not) | select(closed))) as $c
    | row("run"; "all successful runs"; $ok | map(.secs)),
      row("run"; "real mirror runs"; $m | map(.secs)),
      row("run"; "PR-close runs (no mirror)"; $c | map(.secs)),
      (($ok | length) - ($m | length) - ($c | length)) as $o | (if $o > 0 then ["note", "\($o) successful runs are neither a mirror nor a close", $o, "-", "-"] | @tsv else empty end),
      row("run"; "mirror: Mirror the core files"; $m | map(stepsecs("Mirror the core files")[0])),
      row("run"; "mirror: Wait for the hosted run"; $m | map(stepsecs("Wait for the hosted run")[0])),
      row("run"; "mirror: job queued for a runner"; $m | map(.jobs[] | select(.name == "public mirror") | span(.created_at; .started_at)))
  else
    row("run"; "all successful runs"; $ok | map(.secs)),
    ( [$ok[] | .jobs[] | select(.name | test("^suites [0-9]+/[0-9]+$")) | {n: .name, s: span(.started_at; .completed_at)}] as $legs
      | row("run"; "suite-shard legs, pooled"; $legs | map(.s)),
        ($legs | group_by(.n) | map(row("run"; "leg " + .[0].n; map(.s)))[]),
        ($legs | group_by(.n) | map({n: .[0].n, m: (map(.s) | med)}) | if length == 0 then empty else max_by(.m) | ["slow", "slowest leg: " + .n, "-", .m, "-"] | @tsv end) )
  end,
  ($ok | sort_by(.start)[] | select(.secs > $slow) | . as $x | (. | slowest) as $w | ["over", $repo, ($x.id | tostring), ($x.start | tostring), ($x.secs | tostring), ($w.s | tostring), $w.w] | @tsv)
EOF

report() { # <tag> <pub|core>
  jq -n -r --arg repo "$2" --argjson slow "$SLOW" --slurpfile runs_s "$T/$1.runs" --slurpfile jobs_s "$T/$1.jobs" \
     "\$runs_s[0] as \$runs | \$jobs_s[0] as \$jobs | $(cat "$T/health.jq")"
}
report pub pub > "$T/pub.out" || die "could not compute the public-ci rows"
report core core > "$T/core.out" || die "could not compute the governance rows"

dur() { # <seconds> -> 27m48s
  case "$1" in ''|-|null) printf -- '-'; return 0 ;; esac
  awk -v s="$1" 'BEGIN { s = int(s + 0.5); if (s < 60) printf "%ds", s; else if (s < 3600) printf "%dm%02ds", s / 60, s % 60; else printf "%dh%02dm", s / 3600, (s % 3600) / 60 }'
}
TAB="$(printf '\t')"
table() { # <rows file> : the `run`, `slow` rows
  while IFS="$TAB" read -r kind label n med p90; do
    case "$kind" in
      run)  printf '  %s%s%s%s%s%s%s\n' "$label" "$TAB" "$n" "$TAB" "$(dur "$med")" "$TAB" "$(dur "$p90")" ;;
      slow) printf '  %s%s%s%s%s%s%s\n' "$label" "$TAB" "-" "$TAB" "$(dur "$med")" "$TAB" "-" ;;
      note) printf '  (%s)\n' "$label" ;;
    esac
  done < "$1" | column -t -s "$TAB"
}

printf 'CI health, week %s to %s (Vilnius time, %s)\n\n' "$WEEK" "$SUN" "$TZV"
printf 'public-ci on %s, successful runs\n  %-34s %4s  %7s  %7s\n' "$PUB" "" n median p90
table "$T/pub.out"
printf '\ngovernance on %s, successful runs\n  %-34s %4s  %7s  %7s\n' "$CORE" "" n median p90
table "$T/core.out"
printf '\nruns over 40 min (successful), and the step that took the time\n'
cat "$T/pub.out" "$T/core.out" | awk -F'\t' '$1 == "over"' > "$T/over.tsv"
if [ ! -s "$T/over.tsv" ]; then printf '  none\n'; else
  while IFS="$TAB" read -r _ repo id start secs stepsecs what; do
    case "$repo" in pub) _r=$PUB ;; *) _r=$CORE ;; esac
    printf '  %s%s%s%s%s%s%s%s%s\n' "$_r" "$TAB" "$id" "$TAB" "$(fmt_at $TZV "$start" '%F %H:%M')" "$TAB" "$(dur "$secs")" "$TAB" "$what $(dur "$stepsecs")"
  done < "$T/over.tsv" | column -t -s "$TAB"
fi
log_end || :
