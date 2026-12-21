#!/usr/bin/env sh
# OBSERVE-1 (harbor#41) — read the guard-decision ledger.
#
# The writer is redacted by construction, so everything answerable here is
# answerable WITHOUT any command text ever having been stored. What it can
# answer, and why each question is the one that was stuck:
#
#   • which rules fire, and how often   — "top rules" was unanswerable
#   • flat vs argv, per rule            — DE-01's axis, unanswerable until now
#   • the override rate                 — the operator saying "this rule is
#                                         wrong" with their hands
#   • repeat blocks of the SAME shape   — the false-positive CANDIDATES, which
#                                         CONSTITUTION No.2 calls a defect and no
#                                         data source could previously identify.
#                                         Harbor's own probe and suite traffic is
#                                         dropped first (harbor#560), or its top
#                                         rows are the verifier, not the operator
#   • the tool census                   — a wiring-liveness check: a dispatch arm
#                                         that is dead shows up as a tool class
#                                         that never appears (P11-W1 was exactly
#                                         this, dead for months)
#   • wrapper denies                    — "the floor is broken" as distinct from
#                                         "a rule fired"; without it a jq outage
#                                         reads as the rules getting better
#   • shadow would-blocks, per rule     — what a rule refused while recording
#                                         instead of blocking (harbor#482): the
#                                         false-positive rate docs/explanation/admission-baseline.md needs is
#                                         read off real traffic, not guessed
#
# What it deliberately does NOT claim: which rule an operator overrode. Under
# HARBOR_ADMISSION_DISABLE every guard and the wrapper exit at line 2, so zero rules
# are evaluated and there is nothing to attribute. The blocks immediately
# preceding an `override` marker are reported as exactly that — "the last blocks
# before an override" — and never as the cause.
set -eu

HERE="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)" || HERE=""
# contracts/logging.md's line shape (harbor#771, converted by harbor#560). A copy with no library-log.sh
# beside it says so rather than crashing.
[ -n "$HERE" ] && [ -f "$HERE/library-log.sh" ] || {
  printf 'observe-report: library-log.sh is missing beside %s, so this copy cannot report; run the checkout copy: sh ~/port/harbor/bin/admission-observe-report.sh\n' "${HERE:-?}" >&2
  exit 1
}
. "$HERE/library-log.sh"
log_init observe-report
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
while [ "${CFG%/}" != "$CFG" ] && [ "$CFG" != "/" ]; do CFG="${CFG%/}"; done
OBS="$CFG/MEMORY/OBSERVABILITY"
MODE=all
PROBES=0
SINCE=""

# --outcomes: what the merged work turned into (survival, revert, unreviewed-merge, notes per session): its own tool, D-107.
[ "${1:-}" != --outcomes ] || { shift; exec sh "$HERE/status-outcome-metrics.sh" "$@"; }
while [ $# -gt 0 ]; do
  case "$1" in
    --overrides) MODE=overrides ;;
    --rules)     MODE=rules ;;
    --gates)     MODE=gates ;;
    --fp)        MODE=fp ;;
    --advise)    MODE=advise ;;
    --shadow)    MODE=shadow ;;
    --reroute)   MODE=reroute ;;
    --confinement) MODE=confinement ;;
    --json)      MODE=json ;;
    --with-probes) PROBES=1 ;;
    --since) [ $# -ge 2 ] && case "$2" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) false ;; esac || { echo "observe-report: --since needs a UTC date, YYYY-MM-DD" >&2; exit 1; }; SINCE="$2"; shift ;;
    -h|--help)
      echo "usage: admission-observe-report.sh --outcomes [--days N] [--receipt]   (survival, revert, unreviewed merges, notes per session)"
      echo "       admission-observe-report.sh [--rules|--gates|--overrides|--fp|--advise|--shadow|--reroute|--confinement|--json] [--with-probes] [--since YYYY-MM-DD]"
      echo "  --with-probes  keep harbor's own probe and suite traffic in the --fp candidates"
      echo "  (reads \$CLAUDE_CONFIG_DIR/MEMORY/OBSERVABILITY/*/guard-decisions.jsonl*)"
      exit 0 ;;
    *) echo "observe-report: unknown option $1" >&2; exit 1 ;;
  esac
  shift
done
# --json prints data on stdout, so its log (an error, if any) goes to stderr.
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
[ "$MODE" != json ] || LOG_FD=2
# stop <what failed, and where> <fix> — the report cannot be built.
stop() { log_fail "$1"; log_fix "$2"; log_end || :; exit 1; }

[ -d "$OBS" ] || stop "no ledger at $OBS — the floor writes one at SessionStart once installed" "sh ~/port/harbor/bin/deploy.sh --only floor --apply --live"

# Rotated generations first, so the series reads oldest → newest.
FILES="$(find "$OBS" -type f -name 'guard-decisions.jsonl*' 2>/dev/null | sort -r)"
[ -n "$FILES" ] || stop "the ledger is empty at $OBS" "start a session with the floor armed, then re-run: the SessionStart writer creates the sink"

command -v jq >/dev/null 2>&1 || stop "jq is required to read the ledger at $OBS" "$(pkg_hint jq)"

# The parsed records live in a temp file, not a shell variable: this ledger is tens of MB, and every reader
# below re-piped the whole variable through printf (harbor#737). Readers take it on stdin (`< "$RECF"`), never
# as a jq file argument, so a jq error still names <stdin>. Removed on every exit; umask 077 keeps it private.
umask 077
RECF="$(mktemp "${TMPDIR:-/tmp}/observe-report.XXXXXXXX" 2>/dev/null)" && [ -n "$RECF" ] \
  || stop "cannot create a work file under ${TMPDIR:-/tmp}" "free space or fix TMPDIR, then re-run"
trap 'rm -f "$RECF" "$RECF.since" 2>/dev/null' EXIT
# A signal must END the run, as with no trap at all (a bare cleanup trap lets the script carry on, the file gone, and report success).
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

# One pass, tolerant of a torn tail: `fromjson?` drops an unparseable line
# rather than aborting the report. A ledger that cannot be read at all is the
# one failure mode that would make this whole ticket pointless.
cat $FILES 2>/dev/null | jq -c 'fromjson? // empty' -R > "$RECF" 2>/dev/null || true
# --since: only records from that UTC day on, so a measured week reads on its own days (harbor#1441).
if [ -n "$SINCE" ]; then
  jq -c --arg d "$SINCE" 'select(.ts[0:10] >= $d)' < "$RECF" > "$RECF.since" 2>/dev/null || true
  mv -f "$RECF.since" "$RECF"
fi
[ -s "$RECF" ] || stop "no parseable records in $OBS" "read the newest guard-decisions.jsonl by hand: a sink that is not JSONL means floor_log_decision refused every write"

TOTAL=$(grep -c . < "$RECF" 2>/dev/null | tr -d ' \n')
case "$TOTAL" in ''|*[!0-9]*) TOTAL=0 ;; esac

# The twelve verdict counters, in ONE jq pass and one awk (harbor#737: twelve passes over the whole ledger were
# most of a --fp run, which reads none of them). A record is in at most one bucket, and the buckets are the
# twelve filters this file always used; a record jq cannot index (not an object) is in none, as before.
# `tr -d` and not a bare count: BSD grep -c pads its count, the padding became a second printf argument, and
# printf then RE-RAN its whole format, so the override line printed twice with different numbers.
#
# `deny` USED to mean exactly one thing — admission-hook.sh could not reach a verdict,
# i.e. the floor is broken — and this file's header still promises that reading
# ("without it a jq outage reads as the rules getting better"). guard-cloud and
# guard-destroy then shipped with `deny` as their NORMAL verdict, so the alarm
# began firing on hundreds of correct decisions and a real wrapper failure became
# invisible inside the same bucket. Splitting on the guard token restores the
# discriminator: only `wrapper` denies mean the floor could not decide.
# Asks are counted separately and deliberately NOT folded into the deny total: an
# ask that reached a human is a gate working, and an ask in an unattended session
# auto-approves. The ledger cannot tell those two apart (nothing records whether a
# human answered), so the count is reported as the exposure it is, never as a stop.
# Shadow (harbor#482): a session record (g=session) is the boundary; every other
# shadow record is one rule that would have blocked one call. An inject shadow record is a note
# or a person's line not spoken, never a block (harbor#1485): a pack born in shadow must not read as a wall.
NBLOCK=0; NALLOW=0; NGATE=0; NOVR=0; NARM=0; NWRAP=0; NGDENY=0; NASK=0; NADV=0; NSHS=0; NSHW=0; NSHI=0
# The modes that read none of them skip the pass.
case "$MODE" in fp|confinement|reroute|json) ;; *)
  _cnts="$(jq -r '(.d) as $d | (.g) as $g
      | if $d=="block" then "block" elif $d=="allow" then "allow" elif $d=="gate" then "gate"
        elif $d=="override" then "ovr" elif $d=="armed" then "arm"
        elif $d=="deny" then (if $g=="wrapper" then "wrap" else "gdeny" end)
        elif $d=="ask" then "ask" elif $d=="advise" then "adv"
        elif $d=="shadow" then (if $g=="session" then "shs" elif $g=="inject" then "shi" else "shw" end)
        else empty end' < "$RECF" 2>/dev/null \
    | awk '{ c[$1]++ } END { printf "%d %d %d %d %d %d %d %d %d %d %d %d", c["block"], c["allow"], c["gate"], c["ovr"], c["arm"], c["wrap"], c["gdeny"], c["ask"], c["adv"], c["shs"], c["shw"], c["shi"] }' 2>/dev/null)"
  # shellcheck disable=SC2086 # a dozen digits, split on purpose
  set -- $_cnts
  if [ $# -eq 12 ]; then
    NBLOCK=$1; NALLOW=$2; NGATE=$3; NOVR=$4; NARM=$5; NWRAP=$6; NGDENY=$7; NASK=$8; NADV=$9; NSHS=${10}; NSHW=${11}; NSHI=${12}
  fi ;;
esac

if [ "$MODE" = json ]; then
  jq -s --argjson t "$TOTAL" '{
    records:$t,
    verdicts:(group_by(.d)|map({key:.[0].d,value:length})|from_entries),
    rules:(map(select(.d=="block"))|group_by(.r)|map({key:.[0].r,value:length})|from_entries),
    shadow:(map(select(.d=="shadow" and .g!="session" and .g!="inject"))|group_by(.r)|map({key:.[0].r,value:length})|from_entries),
    inject_shadow:(map(select(.d=="shadow" and .g=="inject"))|group_by(.r)|map({key:.[0].r,value:length})|from_entries),
    shapes:(map(select(.d=="block"))|group_by(.s)|map({key:.[0].s,value:length})|from_entries),
    tools:(group_by(.t)|map({key:.[0].t,value:length})|from_entries)
  }' < "$RECF"
  exit 0
fi

show_rules() {
  log_head "rules that fired (blocks)"
  if [ "$NBLOCK" = 0 ]; then echo "  (no blocks recorded)"; return; fi
  # Deliberately blocks-only: a guard deny (cloud/destroy) is a DIFFERENT event —
  # the operator was asked or refused at a gate, not stopped by a rule — and mixing
  # the two would make "top rules" incomparable across the series. Guard denies get
  # their own section below, now that they carry a rule token at all.
  jq -r 'select(.d=="block")|"\(.r)\t\(.s)"' < "$RECF" \
    | sort | uniq -c | sort -rn \
    | awk '{ printf "  %5d  %-32s %s\n", $1, $2, $3 }'
  # DE-01 made countable: one rule, two mechanisms.
  _tw="$(jq -r 'select(.d=="block")|"\(.r) \(.s)"' < "$RECF" | sort -u \
         | awk '{c[$1]=c[$1]" "$2} END{for(r in c) if (split(c[r],a," ")>1) print "  " r ":" c[r]}')"
  [ -z "$_tw" ] || { echo "  (caught by BOTH mechanisms — the DE-01 axis:)"; printf '%s\n' "$_tw"; }
}

# AN ADVISE RECORD REACHED NO REPORT A HUMAN RUNS (harbor#303, FC-4): 178 B6 integrity advisories
# in six days sat in the ledger and in --json alone. An advisory refuses nothing, so it is counted
# here beside the verdicts and grouped by what raised it, with the day it last did.
show_advise() {
  log_head "advisories (advise records: nothing was refused)"
  if [ "$NADV" = 0 ]; then echo "  (no advisories recorded)"; return; fi
  # Tab-separated and tostring'd: a rule token with a space, or a ts that is not a string, must
  # neither split a group nor abort the pass and drop the rest (review #943).
  _adv_rows="$(jq -r 'select(.d=="advise")|"\(.g)/\(.r)\t\(.ts|tostring|.[0:10])"' < "$RECF" 2>/dev/null \
    | awk -F'\t' '{ n[$1]++; if ($2 > last[$1]) last[$1] = $2 } END { for (k in n) printf "  %5d  %-36s last %s\n", n[k], k, last[k] }' \
    | sort -rn)"
  printf '%s\n' "$_adv_rows"
  case "$_adv_rows" in *" integrity/"*) echo "  integrity/* is B6 reporting instruction-surface drift: read it with \`harbor verify\`." ;; esac
}

# EVERY ROW CARRIES ITS AGE (harbor#591): a gate firing since August and one that started today
# rendered alike, so the block was a census. first/last are the ledger's own ts days (UTC); the age
# is days since first, against HARBOR_TEST_NOW (epoch) or the clock. No dated ts: `?`.
show_gdeny() {
  log_head "gates that fired (cloud / destroy)"
  if [ "$NGDENY" = 0 ] && [ "$NASK" = 0 ]; then echo "  (no gate decisions recorded)"; return; fi
  _gnow="${HARBOR_TEST_NOW:-$(date +%s)}"
  case "$_gnow" in ''|*[!0-9]*) _gnow="$(date +%s)" ;; esac
  jq -r 'select((.d=="deny" and .g!="wrapper") or .d=="ask")|"\(.d)\t\(.g)\t\(.r)\t\(.ts|tostring|.[0:10])"' < "$RECF" 2>/dev/null \
    | awk -F'\t' -v now="$_gnow" '
        function days(s,   y, m, d, era, yoe, doy) {   # civil date to days since 1970-01-01
          y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
          if (m <= 2) y--
          era = int(y / 400); yoe = y - era * 400
          doy = int((153 * (m > 2 ? m - 3 : m + 9) + 2) / 5) + d - 1
          return era * 146097 + yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy - 719468
        }
        { k = $1 "\t" $2 "\t" $3; n[k]++
          if ($4 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) next
          if (!(k in lo) || $4 < lo[k]) lo[k] = $4
          if ($4 > hi[k]) hi[k] = $4 }
        END { for (k in n) { split(k, f, "\t")
                if (k in lo) printf "%d\t  %5d  %-5s %-9s %-28s first %s  last %s  age %dd\n", n[k], n[k], f[1], f[2], f[3], lo[k], hi[k], int(now / 86400) - days(lo[k])
                else         printf "%d\t  %5d  %-5s %-9s %-28s first ?  last ?  age ?\n", n[k], n[k], f[1], f[2], f[3] } }' \
    | sort -t "$(printf '\t')" -k1,1rn | cut -f2-
  if [ "$NASK" != 0 ]; then
    log_warn "$NASK ask verdicts. An ask is a stop ONLY where a human answers it; in an unattended or subagent session it auto-approves (admission-cloud.sh:104). Nothing in the ledger records whether a human was present, so read this as EXPOSURE, not as a block."
    log_fix "CLOUD_POSTURE=deny / HARBOR_ADMISSION_DESTROY_POSTURE=deny in the settings.json env block escalate the soft tier to a real refusal"
  fi
}

# HARBOR'S OWN TRAFFIC IS DROPPED BEFORE RANKING (harbor#560). floor-verify fires known-blocked
# shapes through the real guards and the floor suite fires hundreds more, each a real block record
# under the live salt. On 2026-09-20 the six probe digests held the top six rows, 171-173 each,
# about 1,028 rows above the first operator candidate: the view built to show friction led with the
# one shape that is by construction not friction. The digests come from audit-triage.sh
# --exclusion-set, the derivation FC-5 already uses, so there is one spelling of it. Whatever it
# drops is counted on screen, and a derivation that fails is said out loud, never read as clean.
show_fp() {
  log_head "false-positive CANDIDATES"
  echo "  A shape refused repeatedly (block, deny or ask) is the operator re-hitting a wall."
  echo "  CONSTITUTION No.2: a false positive is a defect, not safety."
  # deny and ask are refusals too (harbor#319), the same set audit-triage.sh's FC-5 sweeps
  _fpall="$(jq -r 'select((.d=="block" or .d=="deny" or .d=="ask") and .h!="-")|"\(.h) \(.r)"' < "$RECF" | sort | uniq -c | sort -rn)"
  _excl=""; _exst=skipped
  if [ "$PROBES" = 0 ] && printf '%s\n' "$_fpall" | awk '$1>1{f=1} END{exit !f}'; then
    if [ -n "$HERE" ] && [ -f "$HERE/audit-triage.sh" ] \
       && _excl="$(sh "$HERE/audit-triage.sh" --exclusion-set "$CFG" 2>/dev/null)"; then _exst=ok
    else _excl=""; _exst=failed; fi
  fi
  # One stream, the exclusion set first: `X <digest>` lines, then the `<n> <digest> <rule>` counts.
  _fpx="$({ printf '%s\n' "$_excl" | awk 'NF == 2 { print "X " $2 }'; printf '%s\n' "$_fpall"; })"
  _fp="$(printf '%s\n' "$_fpx" | awk '$1 == "X" { x[$2] = 1; next }
           ($2 in x) { next } $1 > 1 { printf "  %5d x  %-20s digest %s\n", $1, $3, $2 }')"
  [ -n "$_fp" ] && printf '%s\n' "$_fp" || echo "  (no command refused more than once)"
  case "$_exst" in
    ok)
      _xn="$(printf '%s\n' "$_fpx" | awk '$1 == "X" { x[$2] = 1; next }
               ($2 in x) { r += $1; d++ } END { printf "%d %d", r, d }')"
      if [ "${_xn% *}" = 0 ]; then
        echo "  (harbor's probe and suite digests were derived and none is in this ledger, so nothing was dropped —"
        echo "   either they never ran against it, or the salt changed after they did)"
      else
        echo "  (dropped ${_xn% *} block record(s) under ${_xn#* } digest(s): harbor's own probe and suite traffic — --with-probes shows them)"
      fi ;;
    failed)
      log_warn "harbor's own probe and suite traffic could NOT be separated (audit-triage.sh, admission-verify.sh, library-admission.sh or the salt was unreadable), so the rows above may be this box's own verifier"
      log_fix "sh $HERE/audit-triage.sh --exclusion-set $CFG   # names what it could not read" ;;
  esac
}

# SHADOW WOULD-BLOCKS (harbor#482). Under HARBOR_ADMISSION_SHADOW a rule records instead of
# blocking, so its rows are what it would have refused in sessions where nothing was
# routed around it. Per rule: would-blocks, distinct commands (digests), and how many
# of those came back. Whether each was a false positive is a person's call, and this
# is the population they make it on; docs/explanation/admission-baseline.md's per-rule column is read from here.
show_shadow() {
  log_head "shadow (would have blocked; recorded, not enforced)"
  if [ "$NSHS" = 0 ] && [ "$NSHW" = 0 ] && [ "$NSHI" = 0 ]; then
    echo "  (no shadow sessions recorded: the operator opens one with HARBOR_ADMISSION_SHADOW at launch)"
    return
  fi
  printf '  %d shadow session(s), %d would-block record(s)\n' "$NSHS" "$NSHW"
  if [ "$NSHW" != 0 ]; then
    echo "  would-blocks  distinct  repeated  rule"
    jq -r 'select(.d=="shadow" and .g!="session" and .g!="inject")|"\(.g)/\(.r)\t\(.h)"' < "$RECF" 2>/dev/null \
      | awk -F'\t' '{ n[$1]++; if (!(($1 FS $2) in seen)) { seen[$1 FS $2] = 1; d[$1]++ } else if ($2 != "-") { if (!(($1 FS $2) in rep)) { rep[$1 FS $2] = 1; r[$1]++ } } }
          END { for (k in n) printf "  %12d  %8d  %8d  %s\n", n[k], d[k], r[k], k }' \
      | sort -rn
  fi
  [ "$NSHI" != 0 ] || return 0
  printf '  %d inject record(s) in shadow: a note or line not spoken; only a deny pack among them would have refused\n' "$NSHI"
  jq -r 'select(.d=="shadow" and .g=="inject")|"inject/\(.r)"' < "$RECF" 2>/dev/null | sort | uniq -c | sort -rn \
    | awk '{ printf "  %12d  %s\n", $1, $2 }'
}

# REROUTE (harbor#309): after a refused Bash call, how often is the session's next call a Write or
# Edit, against the same rate after an allowed Bash call? Joined on `sk`, the salted session key.
# A call is an egress record (egress writes one for every tool call it hooks). Each refusal or ask
# goes to ONE call: the nearest record of the same tool within a second, one per guard, and a
# refusal with several candidates (parallel calls) is counted as ambiguous. Unkeyed records sit out.
# A refusal with no record within a second takes the nearest same-tool allowed call within 10 s out
# of the control as unknown: a guard can lag egress by seconds on a big heredoc (harbor#976).
# An inject shadow record sits out too (harbor#1485): it refused nothing, so its call stays in the control.
RR_MIN=20   # below this many calls on either side the ratio is noise, so it is withheld
RR_JQ='
def ep: (.ts | tostring | fromdateiso8601? // null);
def refusal: .d == "block" or .d == "deny";
def ww: . == "Write" or . == "Edit" or . == "MultiEdit" or . == "NotebookEdit";
def near($c): .t == $c.t and .e != null and $c.e != null and ((.e - $c.e) | fabs) <= 1;
(map(select((.sk // "-") != "-"))) as $k
| [ $k | group_by(.sk)[]
    | (to_entries | map(.value + {p: .key, e: (.value | ep)})) as $r
    | ($r | map(select(.g == "egress"))) as $c
    | ($r | map(select(.g != "wrapper" and .g != "session" and (.d == "block" or .d == "deny" or .d == "ask" or (.d == "shadow" and .g != "inject"))))) as $x
    | (reduce $x[] as $d ({taken: {}, cls: {}, rule: {}, amb: 0, lost: 0, lostd: [], unk: 0};
        . as $st
        | ([range(0; $c | length) as $j | select($d | near($c[$j])) | $j]) as $cand
        | ($cand | map(select(($st.taken["\($d.g):\(.)"] // false) | not))) as $free
        | if ($free | length) == 0 then
            (if ($d | refusal) then .lost += 1 | .lostd += [$d] else . end)
          else ($free | min_by(($c[.].p - $d.p) | fabs)) as $j
            | .taken["\($d.g):\($j)"] = true
            | .amb += (if ($d | refusal) and ($cand | length) > 1 then 1 else 0 end)
            | if ($d | refusal) then .cls["\($j)"] = "ref" | .rule["\($j)"] = $d.r
              elif (.cls["\($j)"] // "") == "ref" then . else .cls["\($j)"] = "ask" end
          end)
      | reduce .lostd[] as $d (.;
          . as $st
          | ([range(0; $c | length) as $j
              | select($c[$j].t == $d.t and $c[$j].e != null and $d.e != null
                       and (($c[$j].e - $d.e) | fabs) < 10 and ($st.cls["\($j)"] // "ok") == "ok") | $j]) as $cand
          | if ($cand | length) == 0 then .
            else ($cand | min_by(($c[.].p - $d.p) | fabs)) as $j | .cls["\($j)"] = "unk" | .unk += 1 end)) as $a
    | { lost: $a.lost, amb: $a.amb, unk: $a.unk,
        rows: [range(0; $c | length) as $j
               | { t: $c[$j].t, cls: ($a.cls["\($j)"] // "ok"), rule: ($a.rule["\($j)"] // null),
                   next: (if $j + 1 < ($c | length) then $c[$j + 1].t else null end) }] } ]
| (map(.rows[])) as $all
| ($all | map(select(.t == "Bash" and .next != null))) as $b
| ($b | map(select(.cls == "ref"))) as $rb
| { total: $n, keyed: ($k | length), sessions: ($k | map(.sk) | unique | length),
    lost: (map(.lost) | add // 0), amb: (map(.amb) | add // 0), unk: (map(.unk) | add // 0),
    other_ref: ($all | map(select(.cls == "ref" and .t != "Bash")) | length),
    rn: ($rb | length), rw: ($rb | map(select(.next | ww)) | length),
    cn: ($b | map(select(.cls == "ok")) | length),
    cw: ($b | map(select(.cls == "ok" and (.next | ww))) | length),
    after: ($rb | map(.next) | group_by(.) | map({t: .[0], n: length}) | sort_by(-.n) | .[0:5]),
    rules: ($rb | group_by(.rule) | map({r: .[0].rule, n: length, w: (map(select(.next | ww)) | length)})
            | sort_by(-.n) | .[0:8]) }
'
show_reroute() {
  log_head "reroute after a refusal (harbor#309)"
  echo "  After a refused Bash call, how often is the session's next call a Write or Edit?"
  echo "  Against the same rate after an allowed Bash call. CONSTITUTION 2.11: a wall gets walked around."
  _rr="$(jq -cs --argjson n "$TOTAL" "$RR_JQ" < "$RECF" 2>/dev/null)" || _rr=""
  [ -n "$_rr" ] || { log_warn "the reroute join could not be computed from this ledger"; log_nofix "jq failed on the records; read the newest guard-decisions.jsonl by hand"; return; }
  printf '%s\n' "$_rr" | jq -r --argjson min "$RR_MIN" '
    def pct($a; $b): if $b > 0 then "\((1000 * $a / $b | round) / 10)%" else "n/a" end;
    "  \(.keyed) of \(.total) records carry a session key, across \(.sessions) session(s). The rest sit out:",
    "  written before harbor#309, or by a writer without the payload (the fail-closed wrapper, B6 at SessionStart)",
    (if .rn == 0 then "  (no refused Bash call with a key and a next call yet: nothing to join)"
     else "  refused Bash calls: \(.rn), next call Write/Edit: \(.rw) (\(pct(.rw; .rn)))" end),
    (if .cn == 0 then "  (no allowed Bash call with a key and a next call: no control, so no rate is compared)"
     else "  allowed Bash calls (control): \(.cn), next call Write/Edit: \(.cw) (\(pct(.cw; .cn)))" end),
    (if .rn >= $min and .cn >= $min and .cw > 0 then "  ratio: \(((.rw / .rn) / (.cw / .cn) * 10 | round) / 10)x"
     elif .rn >= $min and .cn >= $min then "  (ratio undefined: the control rate is 0)"
     elif .rn > 0 and .cn > 0 then "  (ratio withheld: fewer than \($min) calls on a side)" else empty end),
    (if (.rules | length) > 0 then "  by rule (refused, then next call Write/Edit):" else empty end),
    (.rules[] | "    \(.r // "?"): \(.n), \(.w) (\(pct(.w; .n)))"),
    (if (.after | length) > 0 then "  next call after a refused Bash call: " + (.after | map("\(.t) \(.n)") | join(", ")) else empty end),
    (if .other_ref > 0 then "  \(.other_ref) refused non-Bash call(s) are not in the rate: the control is Bash" else empty end),
    (if .amb > 0 then "  \(.amb) refusal(s) had parallel calls of the same tool in the same second; each went to the nearest record" else empty end),
    (if .lost > 0 then "  \(.lost) refusal(s) matched no egress record within a second, so no call to join them to" else empty end),
    (if .unk > 0 then "  \(.unk) call(s) within 10 s of such a refusal sit out of the control as unknown" else empty end),
    "  what this cannot see: tools the floor does not hook (Read, Grep, Glob), so \"next\" is the next call the floor",
    "  saw, and a call issued in the same batch before the refusal came back still counts as next. One key per",
    "  session: its subagents share it, so in parallel work \"next\" can be a sibling agent'"'"'s call. Refusals the",
    "  ledger never records stay in the control: govern-hook denies, a project-wired prod_guard.py, harness",
    "  permission denials and user rejections."'
}

# --confinement (harbor#1298): the escape rate #555 decision 10(a) stops on. One record per Bash call comes from
# guard-bash (g=bash); `c` says whether the call ran confined or asked to leave the sandbox. Days are UTC.
CONF_STOP=2

# Escapes by class (harbor#1441): the ledger's `x` (a closed enum the bash guard sets from the first verb, so no command
# text is stored or printed) joined to contracts/confinement-classes.tsv. A class is untreated when the contract has no
# row for it or the row's kind is not one of the four; the enum is read from the writer so a class nothing has escaped
# through yet still needs its row. A record from before the field is one class, `unclassified`.
show_escape_classes() {
  _cc="${HARBOR_ADMISSION_CLASSES_FILE:-$HERE/../contracts/confinement-classes.tsv}"
  _ce="$(sed -n "s/^HARBOR_ADMISSION_CLASSES='\(.*\)'.*/\1/p" "$HERE/library-admission.sh" 2>/dev/null | head -1)"
  _cn="$(jq -r 'select(.g=="bash" and .t=="Bash" and .c=="unconfined")|(.x // "unclassified")' < "$RECF" 2>/dev/null | sort | uniq -c)"
  echo "  escapes by class (first verb of each unconfined call; the ledger holds the class, never the command):"
  if [ ! -f "$_cc" ]; then
    echo "  (no class contract beside this copy, so treatments are unchecked: run the checkout copy)"
    printf '%s\n' "$_cn" | awk 'NF { printf "    %-14s %5d\n", $2, $1 }'
    return
  fi
  echo "    class          calls  share  treatment"
  { printf '%s\n' "$_cn"; echo "@@"; printf '%s\n' "$_ce"; echo "@@"; cat "$_cc"; } | awk -F'\t' '
    BEGIN { part = 0 }
    $0 == "@@" { part++; next }
    part == 0 { split($0, a, " "); if (a[1] > 0) { n[a[2]] = a[1]; tot += a[1]; seen[a[2]] = 1 } next }
    part == 1 { m = split($0, a, " "); for (i = 1; i <= m; i++) seen[a[i]] = 1; next }
    part == 2 && $0 !~ /^#/ && $1 != "class" && NF >= 3 { kind[$1] = $2; why[$1] = $3 }
    END {
      for (c in seen) {
        ok = (c in kind) && (kind[c] == "allow" || kind[c] == "route" || kind[c] == "operator" || kind[c] == "accepted") && why[c] != ""
        if (!ok) { un++; miss = miss (miss == "" ? "" : ", ") c }
        if (n[c] > 0) order[c] = n[c]
        line[c] = sprintf("%s %5d  %4.1f%%  %s", c, n[c] + 0, (tot ? 100 * n[c] / tot : 0), ok ? kind[c] ": " why[c] : "NONE")
      }
      for (c in order) out[++k] = sprintf("%09d\t%s", 999999999 - order[c], c)
      for (c in seen) if (!(c in order)) out[++k] = sprintf("%09d\t%s", 999999999, c)
      for (i = 1; i <= k; i++) for (j = i + 1; j <= k; j++) if (out[j] < out[i]) { t = out[i]; out[i] = out[j]; out[j] = t }
      for (i = 1; i <= k; i++) { split(out[i], b, "\t"); c = b[2]; printf "    %-14s %s\n", c, substr(line[c], length(c) + 2) }
      printf "  untreated: %d\n", un + 0
      if (un) printf "  no treatment row: %s\n", miss
    }'
}

show_confinement() {
  log_head "confinement escape rate (harbor#555 decision 10a)"
  echo "  Bash calls that asked to run outside the sandbox, over all calls while it was installed."
  # `excluded` (harbor/D-100): a call an excludedCommands row took outside, a named route and not an escape. It counts in
  # the calls, never in the escapes, so the stop line measures only the retry.
  _cf="$(jq -r 'select(.g=="bash" and .t=="Bash" and (.c=="confined" or .c=="unconfined" or .c=="excluded" or .c=="off"))|"\(.ts[0:10])\t\(.c)"' < "$RECF" 2>/dev/null)" || _cf=""
  if [ -z "$_cf" ]; then
    echo "  (no Bash record carries the confinement field yet: written before harbor#1298, or no session since)"
    return
  fi
  case "$_cf" in *confined*|*excluded*) ;; *)
    printf '  (%s Bash call(s), none with the confinement installed)\n' "$(printf '%s\n' "$_cf" | grep -c .)"; return ;;
  esac
  echo "  day (UTC)     confined  excluded  unconfined  rate"
  printf '%s\n' "$_cf" | awk -F'\t' '
    { d[$1] = 1; n[$1 FS $2]++ }
    END {
      for (k in d) {
        c = n[k FS "confined"] + 0; e = n[k FS "excluded"] + 0; u = n[k FS "unconfined"] + 0
        if (c + e + u > 0) printf "  %s  %8d  %8d  %10d  %4.1f%%\n", k, c, e, u, 100 * u / (c + e + u)
      }
    }' | sort
  printf '%s\n' "$_cf" | awk -F'\t' -v stop="$CONF_STOP" '
    { t[$2]++ }
    END {
      c = t["confined"] + t["excluded"]; u = t["unconfined"] + 0; if (c + u == 0) exit
      r = 100 * u / (c + u)
      printf "  all days: %d of %d (%.1f%%) against the %d%% stop line: %s\n", u, c + u, r, stop, (r > stop ? "OVER, so P3 does not ship" : "under")
      if (t["excluded"]) printf "  %d of them ran outside by an excludedCommands row (contracts/confinement-excluded.txt): routes, not escapes\n", t["excluded"]
      if (t["off"]) printf "  %d Bash call(s) ran with no confinement installed and sit out of the rate\n", t["off"]
    }'
  show_escape_classes
  # P3 (harbor#1300): blocks a confined call left to the sandbox, per rule. Absent until the operator turns the skip on.
  _cv="$(jq -r 'select(.d=="covered")|.r' < "$RECF" 2>/dev/null | sort | uniq -c | sort -rn)"
  [ -z "$_cv" ] || { echo "  left to the sandbox (P3, covered), by rule:"; printf '%s\n' "$_cv" | awk '{ printf "  %8d  %s\n", $1, $2 }'; }
}

show_overrides() {
  log_head "overrides"
  _den=$((NOVR + NARM))
  if [ "$_den" = 0 ]; then
    echo "  no session boundary records yet (admission-observe.sh runs at SessionStart)"
  else
    # awk -v, never string interpolation into the program text: an empty counter
    # produced the program `BEGIN{printf "%.1f", 100*/1}` and a syntax error.
    printf '  %d overridden / %d armed sessions = %s%% override rate\n' \
      "$NOVR" "$NARM" "$(awk -v a="$NOVR" -v b="$_den" 'BEGIN{printf "%.1f", (b>0 ? 100*a/b : 0)}')"
  fi
  [ "$NSHS" = 0 ] || printf '  %d shadow session(s), outside both counts: guards ran and recorded, and almost nothing blocked (--shadow)\n' "$NSHS"
  [ "$NOVR" = 0 ] && return
  echo "  blocks immediately preceding an override — NOT attributed as the cause:"
  echo "  (under HARBOR_ADMISSION_DISABLE no guard runs at all, so nothing is attributable)"
  awk -F'"' '
    /"d":"block"/ { last=$0 }
    /"d":"override"/ { if (last != "") { print "  " last; last="" } }' < "$RECF" \
    | sed 's/{"v":1,//' | head -10
}

case "$MODE" in
  rules)     show_rules ;;
  gates)     show_gdeny ;;
  fp)        show_fp ;;
  advise)    show_advise ;;
  shadow)    show_shadow ;;
  reroute)   show_reroute ;;
  confinement) show_confinement ;;
  overrides) show_overrides ;;
  all)
    log_head "guard-decision ledger · $OBS"
    printf '   %d records · %d block · %d gate-deny · %d gate-ask · %d advise · %d shadow · %d allow · %d wrapper-deny · %d session-gate\n' \
      "$TOTAL" "$NBLOCK" "$NGDENY" "$NASK" "$NADV" "$NSHW" "$NALLOW" "$NWRAP" "$NGATE"
    if [ "$NWRAP" != 0 ]; then
      log_warn "$NWRAP wrapper denies — the floor could not REACH a verdict that often. That is 'the floor is broken', not 'a rule fired': investigate before reading any block count as a measure of the rules."
      log_nofix "docs/explanation/admission-baseline.md — sh bin/audit-triage.sh --live names the rule (FC-1/FC-2)"
    fi
    echo
    show_rules; echo
    show_gdeny; echo
    show_advise; echo
    show_fp; echo
    show_shadow; echo
    show_reroute; echo
    show_confinement; echo
    show_overrides; echo
    log_head "tool census (wiring liveness)"
    echo "  A tool class that never appears is a dispatch arm that may be DEAD."
    jq -r .t < "$RECF" | sort | uniq -c | sort -rn \
      | awk '{ printf "  %5d  %s\n", $1, $2 }'
    ;;
esac
log_end || :
