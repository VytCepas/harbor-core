#!/usr/bin/env sh
# status-monitors.sh (harbor#738) — what this box watches, when each watch runs and what it last said: the console's
# Monitoring and Schedules tabs. Read-only: every row is derived at read time and nothing is stored.
#   sh status-monitors.sh checks --json   one row per check in the composed register (core, the private layer, installed packs):
#        id, origin, schedule, job, verdict, ran_at, age_h, subjects. A check's result is its receipt (contracts/finding.md,
#        <config dir>/cache/checks/<id>.json; a pack check's is under packs/<pack>/, out of the reconcile's reach). verdict: red | unreadable | stood-down | stale | green | no receipt. unreadable is a receipt that is not
#        JSON, not an object, has no status we know or no parseable ran_at. "no receipt" is not
#        "never ran": a check that runs at commit or in CI writes none. Rows come worst first.
#   sh status-monitors.sh jobs --json     one row per launchd job of this box's systems: every template in this repo's launchd/,
#        the private layer's jobs/ and each governed repo's launchd/ (scope-roots.sh --repos), and every installed
#        com.harbor.* in ~/Library/LaunchAgents: label, schedule, installed, loaded, runs, last_exit. loaded is null when
#        launchctl could not answer (a denial is not "not loaded"); an unreadable governed-repo list is a warning and exit 1
#   exit 0 = rows printed, all clear · 1 = rows printed, something to look at (a check red or unreadable; an installed job not
#   loaded or whose last exit was not 0) · 2 = usage · 3 = a source could not be read (the register, a plist): no rows
# platform: macOS-only — launchctl and plutil read this Mac's launchd jobs behind `command -v`; elsewhere the jobs come from the repo's
# templates through python3's plistlib and none reads as loaded.
# Freshness: a receipt counts as current for its own fresh_days, else 8 days when its job runs weekly, else 2 (the reconcile's window).
set -eu
case "$0" in */*) SRC="${0%/*}" ;; *) SRC=. ;; esac
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH='' cd -- "$SRC/.." && pwd)}"
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
RECEIPTS="${HARBOR_CHECK_RECEIPTS:-$CFG/cache/checks}"
AGENTS="$HOME/Library/LaunchAgents"
PRIV="${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}"
. "$SRC/library-log.sh"
log_init status-monitors
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh; stdout is the rows
LOG_FD=2
die() { log_fail "$1"; log_fix "$2"; log_end || :; exit "$3"; } # <what> <fix> <exit>
usage() { die "usage: status-monitors.sh checks --json | jobs --json" "sh bin/status-monitors.sh --help" 2; }
case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"; exit 0 ;;
  checks|jobs) [ "${2:-}" = --json ] && [ $# -eq 2 ] || usage ;;
  *) usage ;;
esac
command -v jq >/dev/null 2>&1 || die "jq is not installed" "brew install jq" 3
T="$(mktemp -d "${TMPDIR:-/tmp}/status-monitors.XXXXXX")"
trap 'rm -rf "$T"' EXIT
trap 'rm -rf "$T"; trap - EXIT; exit 130' INT TERM HUP

# ── jobs: every launchd plist of ours, the repo's templates and what is installed, one row a label ──
plist_json() { # plutil on macOS; python3's plistlib where there is none (a Linux runner reads the repo's templates)
  if command -v plutil >/dev/null 2>&1; then plutil -convert json -o - "$1" 2>/dev/null
  else python3 -c 'import json, plistlib, sys; print(json.dumps(plistlib.load(open(sys.argv[1], "rb"))))' "$1" 2>/dev/null; fi
}
template_dirs() { # this repo's, the private layer's, then each governed repo's (a repo keeps its own scheduled jobs, harbor#1433)
  printf '%s\n' "$ROOT/launchd" "$PRIV/jobs"
  if sh "$ROOT/bin/scope-roots.sh" --repos > "$T/repos" 2> "$T/repos.err"; then cut -f2 "$T/repos" | sed 's#$#/launchd#'
  else : > "$T/repos.unread"; fi
}
jobs_tsv() { # label <TAB> installed(0|1) <TAB> plist path; the first template of a label wins
  : > "$T/labels"
  { template_dirs | while IFS= read -r d; do [ ! -d "$d" ] || find "$d" -maxdepth 1 -type f -name 'com.*.plist' | sort; done
    [ ! -d "$AGENTS" ] || find "$AGENTS" -maxdepth 1 -type f -name 'com.harbor.*.plist' | sort; } | while IFS= read -r f; do
    l="$(basename "$f" .plist)"
    grep -qx "$l" "$T/labels" && continue
    printf '%s\n' "$l" >> "$T/labels"
    inst=0; [ ! -f "$AGENTS/$l.plist" ] || inst=1
    src="$f"; [ "$inst" = 0 ] || src="$AGENTS/$l.plist"
    printf '%s\t%s\t%s\n' "$l" "$inst" "$src"
  done
}
job_row() { # <label> <installed> <plist> -> one JSON object
  pj="$(plist_json "$3")" || { log_fail "$3 does not parse as a plist"; log_fix "plutil -lint $3"; return 1; }
  loaded=false; runs=null; last=null
  if [ "$2" = 1 ] && command -v launchctl >/dev/null 2>&1; then
    launchctl print "gui/$(id -u)/$1" > "$T/lc" 2>&1 || :
    # "Could not find service" is launchd saying the job is not loaded; any other failure (a denial) says nothing either way
    grep -qE '^[[:space:]]*state = |Could not find service' "$T/lc" || loaded=null
    if grep -q '^[[:space:]]*state = ' "$T/lc"; then
      loaded=true
      runs="$(sed -n 's/^[[:space:]]*runs = \([0-9]*\)$/\1/p' "$T/lc" | head -1)"; [ -n "$runs" ] || runs=null
      last="$(sed -n 's/^[[:space:]]*last exit code = \(.*\)$/\1/p' "$T/lc" | head -1)"
      last="$(printf '%s' "${last:-}" | jq -Rs .)"
    fi
  fi
  printf '%s' "$pj" | jq -c --arg label "$1" --argjson installed "$([ "$2" = 1 ] && echo true || echo false)" \
    --argjson loaded "$loaded" --argjson runs "$runs" --argjson last "$last" '
    def two: tostring | if length < 2 then "0" + . else . end;
    def day: ["Sun","Mon","Tue","Wed","Thu","Fri","Sat","Sun"][.];
    def cal: if .Weekday != null then "\(.Weekday | day) \((.Hour // 0) | two):\((.Minute // 0) | two)"
             elif .Day != null then "monthly day \(.Day) \((.Hour // 0) | two):\((.Minute // 0) | two)"
             elif .Hour != null then "daily \(.Hour | two):\((.Minute // 0) | two)"
             elif .Minute != null then "hourly at :\(.Minute | two)" else "every minute" end;
    def every: if . % 86400 == 0 then "every \(. / 86400)d" elif . % 3600 == 0 then "every \(. / 3600)h"
               elif . % 60 == 0 then "every \(. / 60)m" else "every \(.)s" end;
    {label: $label,
     schedule: (if .StartCalendarInterval != null then ([.StartCalendarInterval] | flatten | map(cal) | join(", "))
                elif .StartInterval != null then (.StartInterval | every)
                elif (.KeepAlive // false) != false then "always on"
                elif .WatchPaths != null then "on file change"
                elif (.RunAtLoad // false) then "at login" else "on demand" end),
     weekly: ([.StartCalendarInterval // empty] | flatten | any(.Weekday != null)),
     installed: $installed, loaded: $loaded, runs: $runs, last_exit: $last}'
}
jobs_tsv > "$T/jobs.tsv"
: > "$T/jobs.jsonl"
while IFS="$(printf '\t')" read -r l inst f; do job_row "$l" "$inst" "$f" >> "$T/jobs.jsonl" || { log_end || :; exit 3; }; done < "$T/jobs.tsv"
if [ "$1" = jobs ]; then
  [ -s "$T/jobs.jsonl" ] || die "no launchd job found: no template in $ROOT/launchd, the private layer's jobs/ or a governed repo, and none installed" "ls $ROOT/launchd" 3
  jq -s 'sort_by(.label)' "$T/jobs.jsonl"
  if [ -f "$T/repos.unread" ]; then
    log_warn "the governed repos could not be listed, so their launchd/ templates are missing: $(head -1 "$T/repos.err")"; log_fix "sh $ROOT/bin/scope-roots.sh --repos"; exit 1
  fi
  jq -s -e 'any(.installed and (.loaded == false or ((.last_exit // "0") | test("^-?[0-9]+$") and . != "0")))' "$T/jobs.jsonl" >/dev/null && exit 1
  exit 0
fi

# ── checks: the composed register's rows, each joined to its receipt and its job ──
PACKS=""; [ ! -d "$CFG/checks.d" ] || PACKS="$CFG/checks.d"
sh "$ROOT/bin/check-registry-generate.sh" ${PACKS:+--packs "$PACKS"} > "$T/register.md" 2> "$T/register.err" \
  || die "the register did not compose: $(head -1 "$T/register.err")" "sh bin/check-registry-generate.sh --packs $CFG/checks.d" 3
# A register row is | `id` | watches | schedule | notifies | red means |; an escaped \| inside a cell is not a border.
awk '/^\| `[^`]+` \|/ { gsub(/\\\|/, "\001"); n = split($0, c, "|"); id = c[2]; gsub(/[` ]/, "", id)
  s = c[4]; gsub(/\001/, "|", s); gsub(/\*\*|`/, "", s); gsub(/^ +| +$/, "", s); gsub(/[\t ]+/, " ", s)
  if (length(s) > 110) s = substr(s, 1, 107) "..."; print id "\t" s }' "$T/register.md" > "$T/register.tsv"
origin_of() {
  for f in "$CFG"/checks.d/*.md; do
    [ -f "$f" ] || continue
    if grep -qF "| \`$1\` |" "$f"; then basename "$f" .md; return; fi
  done
  if [ -f "$PRIV/checks.md" ] && grep -qF "| \`$1\` |" "$PRIV/checks.md"; then echo private; return; fi
  echo core
}
NOW="$(date -u +%s)"
: > "$T/checks.jsonl"
while IFS="$(printf '\t')" read -r id sched; do
  job="$(jq -c --arg id "$id" 'select(.label | endswith("." + $id))' "$T/jobs.jsonl" | head -1)"
  [ -n "$job" ] || job=null
  origin="$(origin_of "$id")"
  rf="$RECEIPTS/$id.json"; [ -f "$rf" ] || rf="$RECEIPTS/packs/$origin/$id.json"
  rc=null; [ ! -f "$rf" ] || rc="$(jq -c 'if type == "object" then . else {"status": "unreadable"} end' "$rf" 2>/dev/null || echo '{"status":"unreadable"}')"
  jq -cn --arg id "$id" --arg origin "$origin" --arg sched "$sched" --argjson job "$job" --argjson rc "$rc" \
    --argjson now "$NOW" '
    ($rc.ran_at // null) as $at
    | (if ($at | type) == "string" then (try (($now - ($at | fromdateiso8601)) / 3600 | floor) catch null) else null end) as $age
    | ($rc.fresh_days // (if ($job.weekly // false) then 8 else 2 end)) as $fresh
    | {id: $id, origin: $origin, schedule: (($job.schedule // null) // $sched), job: ($job.label // null),
       verdict: (if $rc == null then "no receipt"
                 elif ($rc.status == "red") then "red"
                 elif ($rc.status == "stood-down") then "stood-down"
                 elif ($rc.status != "green" or $age == null) then "unreadable"
                 elif ($age != null and $age > $fresh * 24) then "stale" else "green" end),
       ran_at: $at, age_h: $age, subjects: (($rc.subjects // []) | length)}' >> "$T/checks.jsonl"
done < "$T/register.tsv"
[ -s "$T/checks.jsonl" ] || die "the composed register has no check rows" "sh bin/check-registry-generate.sh" 3
jq -s '
  def rank: {"red": 0, "unreadable": 1, "stood-down": 2, "stale": 3, "green": 4, "no receipt": 5}[.verdict];
  sort_by([rank, .id])' "$T/checks.jsonl"
jq -s -e 'any(.verdict == "red" or .verdict == "unreadable")' "$T/checks.jsonl" >/dev/null && exit 1
exit 0
