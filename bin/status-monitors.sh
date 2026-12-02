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
# Speed (harbor#737): a handful of spawns for the whole run, not several a row — the jobs are read in parallel (merged in order)
# and joined in one jq; the checks' origins come from one awk over the pack files and their receipts from one jq.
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
MODE="$1"
TAB="$(printf '\t')"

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
  seen="
"
  { template_dirs | while IFS= read -r d; do [ ! -d "$d" ] || find "$d" -maxdepth 1 -type f -name 'com.*.plist' | sort; done
    [ ! -d "$AGENTS" ] || find "$AGENTS" -maxdepth 1 -type f -name 'com.harbor.*.plist' | sort; } | while IFS= read -r f; do
    l="${f##*/}"; l="${l%.plist}"
    case "$seen" in *"
$l
"*) continue ;; esac
    seen="$seen$l
"
    inst=0; [ ! -f "$AGENTS/$l.plist" ] || inst=1
    src="$f"; [ "$inst" = 0 ] || src="$AGENTS/$l.plist"
    printf '%s\t%s\t%s\n' "$l" "$inst" "$src"
  done
}
job_work() { # <nnnnn> <label> <installed> <plist>: the plist as JSON in w.<n>.pj (+ w.<n>.ok), then a TSV line in w.<n>.info:
  # label, installed, loaded, runs, last exit (raw). One awk reads `launchctl print`; the jobs run in parallel and merge in order.
  plist_json "$4" > "$T/w.$1.pj" || return 0
  : > "$T/w.$1.ok"
  [ -s "$T/w.$1.pj" ] || return 0
  lr="false${TAB}null${TAB}"
  if [ "$3" = 1 ] && [ "$HAS_LAUNCHCTL" = 1 ]; then
    # "Could not find service" is launchd saying the job is not loaded; any other failure (a denial) says nothing either way
    lr="$(launchctl print "gui/$UID_N/$2" 2>&1 | awk '
      /^[[:space:]]*state = / { st = 1 }
      /Could not find service/ { nf = 1 }
      !hr && /^[[:space:]]*runs = [0-9]*$/ { hr = 1; r = $0; sub(/^[[:space:]]*runs = /, "", r) }
      !hl && /^[[:space:]]*last exit code = / { hl = 1; l = $0; sub(/^[[:space:]]*last exit code = /, "", l) }
      END { if (st) print "true\t" (r == "" ? "null" : r) "\t" l
            else if (nf) print "false\tnull\t"
            else print "null\tnull\t" }')"
  fi
  printf '%s\t%s\t%s\n' "$2" "$3" "$lr" > "$T/w.$1.info"
}
jobs_unreadable() { # the row jq refused a plist (a root that is not a dictionary, a schedule of the wrong type): exit 3, naming the first plist that is not a dictionary
  f=""; i=1
  while [ "$i" -le "$n" ]; do
    p="$T/w.$(printf '%05d' "$i").pj"
    if [ -s "$p" ] && ! jq -e 'type == "object"' "$p" >/dev/null 2>&1; then f="$(sed -n "${i}p" "$T/jobs.tsv" | cut -f3)"; break; fi
    i=$((i + 1))
  done
  log_fail "${f:-a launchd plist} does not read as a launchd job (its root is not a dictionary, or a schedule key has the wrong type)"
  log_fix "plutil -p ${f:-<plist>}"; log_end || :; exit 3
}
HAS_LAUNCHCTL=0; ! command -v launchctl >/dev/null 2>&1 || HAS_LAUNCHCTL=1
UID_N="$(id -u)"
jobs_tsv > "$T/jobs.tsv"
n=0
while IFS="$TAB" read -r l inst f; do
  n=$((n + 1))
  job_work "$(printf '%05d' "$n")" "$l" "$inst" "$f" &
  [ $((n % 8)) -ne 0 ] || wait
done < "$T/jobs.tsv"
wait
i=1
while [ "$i" -le "$n" ]; do
  k="$(printf '%05d' "$i")"
  if [ ! -f "$T/w.$k.ok" ]; then
    f="$(sed -n "${i}p" "$T/jobs.tsv" | cut -f3)"
    log_fail "$f does not parse as a plist"; log_fix "plutil -lint $f"; log_end || :; exit 3
  fi
  if [ -s "$T/w.$k.pj" ] && [ ! -f "$T/w.$k.info" ]; then
    log_fail "job $i could not be read"; log_fix "sh $0 jobs --json"; log_end || :; exit 3
  fi
  i=$((i + 1))
done
: > "$T/jobs.jsonl"
if [ "$n" -gt 0 ]; then
  : > "$T/all.pj"; : > "$T/all.info"
  cat "$T"/w.*.pj > "$T/all.pj"  # the zero-padded names sort in row order
  [ -z "$(find "$T" -maxdepth 1 -name 'w.*.info' -print -quit)" ] || cat "$T"/w.*.info > "$T/all.info"
  [ ! -s "$T/all.pj" ] || jq -c -s --rawfile meta "$T/all.info" '
    def two: tostring | if length < 2 then "0" + . else . end;
    def day: ["Sun","Mon","Tue","Wed","Thu","Fri","Sat","Sun"][.];
    def cal: if .Weekday != null then "\(.Weekday | day) \((.Hour // 0) | two):\((.Minute // 0) | two)"
             elif .Day != null then "monthly day \(.Day) \((.Hour // 0) | two):\((.Minute // 0) | two)"
             elif .Hour != null then "daily \(.Hour | two):\((.Minute // 0) | two)"
             elif .Minute != null then "hourly at :\(.Minute | two)" else "every minute" end;
    def every: if . % 86400 == 0 then "every \(. / 86400)d" elif . % 3600 == 0 then "every \(. / 3600)h"
               elif . % 60 == 0 then "every \(. / 60)m" else "every \(.)s" end;
    ($meta | split("\n") | map(select(length > 0) | split("\t"))) as $m
    | . as $p
    | range(0; $p | length) as $i
    | $m[$i] as $x
    | ($x[2] | fromjson) as $loaded
    | $p[$i]
    | {label: $x[0],
       schedule: (if .StartCalendarInterval != null then ([.StartCalendarInterval] | flatten | map(cal) | join(", "))
                  elif .StartInterval != null then (.StartInterval | every)
                  elif (.KeepAlive // false) != false then "always on"
                  elif .WatchPaths != null then "on file change"
                  elif (.RunAtLoad // false) then "at login" else "on demand" end),
       weekly: ([.StartCalendarInterval // empty] | flatten | any(.Weekday != null)),
       installed: ($x[1] == "1"), loaded: $loaded, runs: ($x[3] | fromjson),
       last_exit: (if $loaded == true then ($x[4:] | join("\t")) else null end)}' "$T/all.pj" > "$T/jobs.jsonl" || jobs_unreadable
fi
if [ "$MODE" = jobs ]; then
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
# origin: the first checks.d/*.md pack (in glob order) that holds `| `id` |` anywhere, else the private register, else core;
# one awk over those files (the first claim of an id wins) prints id<TAB>origin in register order. A "| `x` |" can overlap the
# one before it ("| `a` | `b` |"), so the scan resumes at the closing bar of each hit.
set -- /dev/null
for f in "$CFG"/checks.d/*.md; do [ ! -f "$f" ] || set -- "$@" "$f"; done
[ ! -f "$PRIV/checks.md" ] || set -- "$@" "$PRIV/checks.md"
IDS="$T/register.tsv" PRIVF="$PRIV/checks.md" awk '
  BEGIN { while ((getline ln < ENVIRON["IDS"]) > 0) { split(ln, a, "\t"); ord[++n] = a[1]; want[a[1]] = 1 } }
  FNR == 1 { o = FILENAME; if (o == ENVIRON["PRIVF"]) o = "private"; else { sub(/.*\//, "", o); sub(/\.md$/, "", o) } }
  { s = $0
    while (match(s, /\| `[^`]*` \|/)) {
      x = substr(s, RSTART + 3, RLENGTH - 6)
      if ((x in want) && !(x in org)) org[x] = o
      s = substr(s, RSTART + RLENGTH - 1) } }
  END { for (i = 1; i <= n; i++) print ord[i] "\t" ((ord[i] in org) ? org[ord[i]] : "core") }' "$@" > "$T/origins.tsv"
# receipts: $RECEIPTS/<id>.json, else packs/<origin>/<id>.json; aux holds origin<TAB>receipt path a row (empty = none)
set --
while IFS="$TAB" read -r id origin; do
  rf="$RECEIPTS/$id.json"; [ -f "$rf" ] || rf="$RECEIPTS/packs/$origin/$id.json"
  if [ -f "$rf" ]; then set -- "$@" "$rf"; printf '%s\t%s\n' "$origin" "$rf"; else printf '%s\t\n' "$origin"; fi
done < "$T/origins.tsv" > "$T/aux.tsv"
NOW="$(date -u +%s)"
# <file>...: one {f, rc} a file. awk puts a marker line naming each file before its lines and ends the last line with a newline
# (jq's input_filename names the NEXT file after a bare scalar with no newline, so it is not trusted); jq assigns the values to
# the marker before them. rc is the receipt when the file holds exactly one object; empty, several values, a scalar or an array
# is {"status":"unreadable"}. Unparseable JSON fails the whole jq.
receipts_json() {
  awk -v m="$MARK" '
    function esc(s,   o, i, c) { o = ""; for (i = 1; i <= length(s); i++) { c = substr(s, i, 1)
      o = o (c == "\\" ? "\\\\" : c == "\"" ? "\\\"" : c == "\t" ? "\\t" : c) } return o }
    BEGIN { for (i = 1; i < ARGC; i++) { print "\"" m esc(ARGV[i]) "\""
      while ((getline l < ARGV[i]) > 0) print l; close(ARGV[i]) } }' "$@" \
  | jq -cn --arg m "$MARK" '
    reduce inputs as $v ([];
      if ($v | type) == "string" and ($v | startswith($m)) then . + [{f: $v[($m | length):], n: 0, rc: null}]
      else .[-1].n += 1 | .[-1].rc = $v end)
    | .[] | {f, rc: (if .n == 1 and (.rc | type) == "object" then .rc else {"status": "unreadable"} end)}'
}
MARK="@status-monitors:$$:$NOW:"
: > "$T/rcs.jsonl"
if [ $# -gt 0 ]; then
  # one pass over every receipt; if it fails or loses a file, each is read alone and one that cannot be parsed is "unreadable"
  if receipts_json "$@" > "$T/rcs.jsonl" 2>/dev/null && [ $(($(wc -l < "$T/rcs.jsonl"))) -eq $# ]; then :
  else
    : > "$T/rcs.jsonl"
    for rf in "$@"; do
      receipts_json "$rf" >> "$T/rcs.jsonl" 2>/dev/null || jq -cn --arg f "$rf" '{f: $f, rc: {"status": "unreadable"}}' >> "$T/rcs.jsonl"
    done
  fi
fi
jq -cn --rawfile reg "$T/register.tsv" --rawfile aux "$T/aux.tsv" --slurpfile jobs "$T/jobs.jsonl" --slurpfile rcs "$T/rcs.jsonl" \
  --argjson now "$NOW" '
  ($reg | split("\n") | map(select(length > 0) | split("\t"))) as $r
  | ($aux | split("\n") | map(select(length > 0) | split("\t"))) as $a
  | ($rcs | map({(.f): .rc}) | add // {}) as $byfile
  | range(0; $r | length) as $i
  | $r[$i][0] as $id | ($r[$i][1] // "") as $sched | $a[$i][0] as $origin | ($a[$i][1] // "") as $rf
  | (($jobs | map(select(.label | endswith("." + $id))) | first) // null) as $job
  | (if $rf == "" then null else $byfile[$rf] end) as $rc
  | ($rc.ran_at // null) as $at
  | (if ($at | type) == "string" then (try (($now - ($at | fromdateiso8601)) / 3600 | floor) catch null) else null end) as $age
  | ($rc.fresh_days // (if ($job.weekly // false) then 8 else 2 end)) as $fresh
  | {id: $id, origin: $origin, schedule: (($job.schedule // null) // $sched), job: ($job.label // null),
     verdict: (if $rc == null then "no receipt"
               elif ($rc.status == "red") then "red"
               elif ($rc.status == "stood-down") then "stood-down"
               elif ($rc.status != "green" or $age == null) then "unreadable"
               elif ($age != null and $age > $fresh * 24) then "stale" else "green" end),
     ran_at: $at, age_h: $age, subjects: (($rc.subjects // []) | length)}' > "$T/checks.jsonl"
[ -s "$T/checks.jsonl" ] || die "the composed register has no check rows" "sh bin/check-registry-generate.sh" 3
jq -s '
  def rank: {"red": 0, "unreadable": 1, "stood-down": 2, "stale": 3, "green": 4, "no receipt": 5}[.verdict];
  sort_by([rank, .id])' "$T/checks.jsonl"
jq -s -e 'any(.verdict == "red" or .verdict == "unreadable")' "$T/checks.jsonl" >/dev/null && exit 1
exit 0
