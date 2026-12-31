#!/usr/bin/env sh
# proposal-propose.sh (harbor#1833, D-104) — the manual job `proposal.propose`: turn what the guard ledger observed into
# proposal packets a person reads with `proposal.sh list` and applies, or not, with `proposal.sh apply --apply`.
#
#   sh proposal-propose.sh [--dry-run] [--days N] [--min-age N] [--min-fires N] [--min-sessions N] [--cap N]
#
# WHAT IT PROPOSES. A one-cell mode edit in standards/naming/controls.tsv, the edit that register's header says a person makes:
#   R1  a `warn` row of type check or admission, with a red_proof, that the ledger saw fire (advise, gate, block, deny) on at
#       least --min-fires records (5) from at least --min-sessions sessions (3), the first of them at least --min-age days ago
#       (28), and never overridden in the window: propose warn -> block
#   R2  a `shadow` row of any type meeting the same numbers: propose shadow -> warn
# A record joins a row when its rule token is the row's emitted cell, `<guard>:<rule>` is, or the rule is the row id after its
# family (check.done-gate <- session/done-gate). An `override` record for a row is the ledger's one sign that a person judged a
# fire false, so any override in the window rules the row out; nothing else in the ledger says "false", which is why the
# falsifier sends the reader to judge the fires themselves.
# THE HUMAN GATE STAYS. It writes packets and never applies one: the patch is built from temp copies, the working tree is never
# touched, and `proposal.sh new --patch` refuses a patch that does not apply. At most --cap packets a run (3), the strongest
# first; a packet that exists is skipped, so a re-run adds only what is new.
# WHERE. The ledger is <config>/MEMORY/OBSERVABILITY/*/guard-decisions.jsonl* and its archive, read only. The checkout the patch
# is for, and whose proposals/ holds the packets, is HARBOR_SCOPE_REPO, else the tree above this script when it carries
# standards/naming/controls.tsv, else the harbor checkout scope-roots.sh --repo harbor names. Evidence holds counts, dates and
# session digests only.
# Exit 0 nothing new to propose · 1 new packets written (or, with --dry-run, would be) · 2 usage · 3 stood down: no ledger or
# no register, so nothing was judged. Every line carries [check:proposal.propose]. Off: run it, or do not (manual job).
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$HERE/library-log.sh"
log_init proposal-propose
ID='[check:proposal.propose]'
usage() { awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0" >&"${2:-2}"; exit "${1:-2}"; }

DRY=0; DAYS=56; MINAGE=28; MINF=5; MINS=3; CAP=3
num() { case "$2" in ''|*[!0-9]*) log_fail "$1 takes a whole number, not '$2'"; log_fix "sh $0 --help"; log_end || :; exit 2 ;; esac; }
while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run) DRY=1 ;;
    --days) num "$1" "${2:-}"; DAYS="$2"; shift ;;
    --min-age) num "$1" "${2:-}"; MINAGE="$2"; shift ;;
    --min-fires) num "$1" "${2:-}"; MINF="$2"; shift ;;
    --min-sessions) num "$1" "${2:-}"; MINS="$2"; shift ;;
    --cap) num "$1" "${2:-}"; CAP="$2"; shift ;;
    -h|--help) usage 0 1 ;;
    *) log_fail "unknown argument '$1'"; log_fix "sh $0 --help"; log_end || :; exit 2 ;;
  esac
  shift
done
[ "$MINAGE" -le "$DAYS" ] || { log_fail "--min-age $MINAGE is longer than the --days $DAYS window: nothing could pass"; log_fix "sh $0 --days $MINAGE"; log_end || :; exit 2; }

stand_down() { log_skip "$ID STOOD DOWN: $1, so nothing was judged"; log_fix "$2"; log_end || :; exit 3; }
command -v jq >/dev/null 2>&1 || stand_down "jq is missing" "$(pkg_hint jq 2>/dev/null || echo 'install jq')"

if [ -n "${HARBOR_SCOPE_REPO:-}" ]; then ROOT="$HARBOR_SCOPE_REPO"
elif [ -f "$HERE/../standards/naming/controls.tsv" ]; then ROOT="$(CDPATH='' cd -- "$HERE/.." && pwd)"
else ROOT="$(sh "$HERE/scope-roots.sh" --repo harbor 2>/dev/null)" || ROOT=""; fi
REG="$ROOT/standards/naming/controls.tsv"
[ -f "$REG" ] || stand_down "no controls register at $REG" "HARBOR_SCOPE_REPO=<a harbor checkout> sh $0"
PROPOSAL="$HERE/proposal.sh"; [ -f "$PROPOSAL" ] || PROPOSAL="$ROOT/bin/proposal.sh"
[ -f "$PROPOSAL" ] || stand_down "no proposal.sh beside this script or in $ROOT/bin" "sh $ROOT/bin/proposal-propose.sh"

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
OBS="$CFG/MEMORY/OBSERVABILITY"
FILES="$(find "$OBS" -type f -name 'guard-decisions*.jsonl*' 2>/dev/null | sort)"
[ -n "$FILES" ] || stand_down "no guard ledger under $OBS" "sh bin/admission-verify.sh --live   # is the floor writing its ledger?"

NOW="$(date -u +%s)"
day() { date -u -r "$1" +%Y-%m-%d 2>/dev/null || date -u -d "@$1" +%Y-%m-%d; }
SINCE="$(day $((NOW - DAYS * 86400)))"; OLDEST="$(day $((NOW - MINAGE * 86400)))"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/proposal-propose.XXXXXX")" || stand_down "no temp dir" "ls -ld \${TMPDIR:-/tmp}"
trap 'rm -rf "$TMP"' EXIT INT TERM

# One pass over the ledger: per rule key, the fires, the overrides, the distinct sessions, the first and last fire.
# A fire is a decision that did something or would have: advise, gate, block, deny, shadow. Keys are the rule token and guard:rule.
printf '%s\n' "$FILES" | while IFS= read -r f; do
  jq -r --arg s "$SINCE" 'select((.ts // "") >= $s) | select(.d | test("^(advise|gate|block|deny|shadow|override)$"))
    | [.g, .r, .d, .ts[0:10], (.sk // "-")] | @tsv' "$f" 2>/dev/null
done > "$TMP/fires.tsv"
awk -F'\t' '
  { for (k = 0; k < 2; k++) {
      key = (k == 0) ? $2 : $1 ":" $2
      if ($3 == "override") { ov[key]++; continue }
      n[key]++; if (!(key in first) || $4 < first[key]) first[key] = $4; if ($4 > last[key]) last[key] = $4
      if ($5 != "-" && !((key, $5) in seen)) { seen[key, $5] = 1; ses[key]++ } } }
  END { for (key in n) printf "%s\t%d\t%d\t%d\t%s\t%s\n", key, n[key], ses[key] + 0, ov[key] + 0, first[key], last[key] }' \
  "$TMP/fires.tsv" > "$TMP/agg.tsv"

# Candidates: register rows joined to the aggregate, the rules applied, strongest (most fires) first.
awk -F'\t' -v minf="$MINF" -v mins="$MINS" -v oldest="$OLDEST" '
  FNR == NR { a[$1] = $0; next }
  /^#/ || NF < 12 { next }
  {
    id = $1; mode = $2; type = $3; proof = $11; em = $12; slug = id; sub(/^[^.]*\./, "", slug)
    if (mode == "warn" && (type == "check" || type == "admission") && proof != "-") to = "block"
    else if (mode == "shadow") to = "warn"
    else next
    hit = ""; if (em != "-" && (em in a)) hit = em; else if (slug in a) hit = slug
    if (hit == "") next
    split(a[hit], f, "\t")
    if (f[2] < minf || f[3] < mins || f[4] > 0 || f[5] > oldest) next
    printf "%s\t%s\t%s\t%s\t%d\t%d\t%s\t%s\n", id, mode, to, hit, f[2], f[3], f[5], f[6]
  }' "$TMP/agg.tsv" "$REG" | sort -t "$(printf '\t')" -k5,5nr > "$TMP/cand.tsv"

if [ ! -s "$TMP/cand.tsv" ]; then
  log_ok "$ID no row meets the numbers ($MINF fires, $MINS sessions, first fire by $OLDEST, no override) over $(wc -l < "$TMP/fires.tsv" | tr -d ' ') ledger records since $SINCE"
  log_end || :; exit 0
fi

WROTE=0
while IFS="$(printf '\t')" read -r id mode to key fires sess first last; do
  [ "$WROTE" -lt "$CAP" ] || { log_note "$ID cap of $CAP reached: $id waits for the next run"; continue; }
  slug="promote-$(printf '%s' "$id" | tr '.' '-')"
  [ -d "$ROOT/proposals/$slug" ] && { log_skip "$ID $slug exists: proposal.sh show $slug"; continue; }
  if [ "$DRY" = 1 ]; then
    log_note "$ID would propose $id $mode -> $to: $fires fires from $sess sessions, $first to $last (ledger key $key)"
    WROTE=$((WROTE + 1)); continue
  fi
  awk -F'\t' -v OFS='\t' -v id="$id" -v to="$to" '!/^#/ && $1 == id { $2 = to } { print }' "$REG" > "$TMP/new.tsv"
  diff -u --label a/standards/naming/controls.tsv --label b/standards/naming/controls.tsv "$REG" "$TMP/new.tsv" > "$TMP/$slug.diff"
  [ -s "$TMP/$slug.diff" ] || { log_warn "$ID $id: the edit changed nothing, so no packet"; continue; }
  {
    printf '# %s: %s -> %s\n\n' "$id" "$mode" "$to"
    printf 'Observed in the guard ledger (ledger key `%s`), %s to %s, window from %s:\n\n' "$key" "$first" "$last" "$SINCE"
    printf -- '- fires: %s\n- distinct sessions: %s\n- overrides in the window: 0\n\n' "$fires" "$sess"
    printf 'The rule applied: standards/naming/controls.tsv header, "a control is born warn; block needs a person'"'"'s PR after\n'
    printf 'the control went red and ran 4 weeks with no finding accepted as false" (shadow to warn is the same step one tier down).\n'
    printf 'The ledger records no "false" verdict except an override, so read the fires before applying:\n'
    printf 'and where the row'"'"'s engine takes its mode from code or the environment rather than this cell (its title says),\n'
    printf 'the cell edit is only half the change: the engine'"'"'s default moves in the same PR.\n'
    printf '`sh bin/admission-observe-report.sh --rules --since %s`.\n\nWritten by proposal-propose.sh (manual job proposal.propose); nothing was applied.\n' "$first"
  } > "$TMP/$slug.md"
  if HARBOR_SCOPE_REPO="$ROOT" sh "$PROPOSAL" new "$slug" --patch "$TMP/$slug.diff" --evidence "$TMP/$slug.md" \
       --falsifier "a fire of $id in the window that a person judges false (its session did the right thing and the control was wrong); then refute this packet" >/dev/null 2>&1; then
    log_warn "$ID proposed $id $mode -> $to ($fires fires, $sess sessions): sh bin/proposal.sh show $slug"
    WROTE=$((WROTE + 1))
  else
    log_fail "$ID proposal.sh refused the packet for $id"; log_fix "HARBOR_SCOPE_REPO=$ROOT sh $PROPOSAL new $slug --patch <diff> --falsifier <text>"
  fi
done < "$TMP/cand.tsv"
log_end || :
[ "$WROTE" -gt 0 ] && exit 1
exit 0
