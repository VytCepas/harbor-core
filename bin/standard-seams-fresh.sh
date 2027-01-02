#!/usr/bin/env sh
# standard-seams-fresh.sh (harbor#1425) — the weekly seam freshness check: check id standard.seam-fresh.
#
#   sh bin/standard-seams-fresh.sh [--register FILE] [--root SYSTEM=DIR]... [--fleet DIR] [--ref REF] [--checker CMD]
#                                  [--config-dir DIR] [--today YYYY-MM-DD]
#
# Every row of contracts/seams.tsv that names check.seam-fresh has its copy compared with its producer's checkout (a vendored tree
# by file hash, a vendored schema by what constrains data), and a copy that no row names is a finding. The comparison is fleet's
# fleet.seams, run read only over local checkouts: it generalises fleet's contract-freshness, which compared one
# contract with the network. --root defaults to this checkout (harbor) and the scope-roots checkouts for yard and fleet.
#
# THE REPORT IS THE DELTA AND THE AGES, NEVER THE CENSUS (contracts/finding.md). The last run's subjects are kept in
# <config>/cache/standard-seams-fresh.tsv with the day each was first seen; the report prints what is new, what is fixed and one line
# for what stands. A run that could not read a checkout keeps the earlier findings, never fixed.
#
# WHERE FINDINGS GO: a TICKET, never a red PR. One receipt, <config>/cache/checks/standard.seam-fresh.json (fresh 9 days), which the
# daily `lint.findings` reconcile files as the issue `check/standard.seam-fresh` on harbor and closes as fixed when a fresh receipt is
# green. Upstream moving is a reason to re-vendor on purpose, not to block a consumer's PR.
#
# A RUN THAT CRASHED IS NOT A CLEAN RUN. The comparison exits 1 both for findings and for a Python traceback; one that prints no
# finding is a crash, exit 3. In November the weekly job ran it under a Python too old for it and filed three weeks of green, which closed the ticket.
#
# Exit 0 no finding · 1 at least one finding, new or standing (so `harbor due` keeps naming it) · 2 usage · 3 unchecked: nothing
# could be judged, or no receipt says it was. A run that left a seam unjudged writes a stood-down receipt, never a green one: green closes the ticket.
set -u
LC_ALL=C; export LC_ALL

case "$0" in */*) _SRC="${0%/*}" ;; *) _SRC=. ;; esac
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$_SRC/.." && pwd)}"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$ROOT/bin/library-log.sh"
. "$ROOT/bin/library-hub.sh"
GITRC='"$@"; r=$?; [ "$r" != 128 ] || r=1; exit "$r"'   # git's own fatal is 128, which hub_bounded would read as its timeout
log_init standard-seams-fresh
ID="standard.seam-fresh"
REG=""; FLEET=""; REF=""; CHECKER=""; CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"; TODAY=""; ROOTS=""
TAB="$(printf '\t')"

usage_err() { log_fail "$1"; log_fix "sh bin/standard-seams-fresh.sh --help"; log_end || :; exit 2; }
while [ $# -gt 0 ]; do
  case "$1" in
    --register) [ $# -ge 2 ] || usage_err "--register takes a file"; REG="$2"; shift 2 ;;
    --root) [ $# -ge 2 ] || usage_err "--root takes SYSTEM=DIR"; ROOTS="$ROOTS $2"; shift 2 ;;
    --fleet) [ $# -ge 2 ] || usage_err "--fleet takes a directory"; FLEET="$2"; shift 2 ;;
    --ref) [ $# -ge 2 ] || usage_err "--ref takes a ref"; REF="$2"; shift 2 ;;
    --checker) [ $# -ge 2 ] || usage_err "--checker takes a command"; CHECKER="$2"; shift 2 ;;
    --config-dir) [ $# -ge 2 ] || usage_err "--config-dir takes a directory"; CFG="$2"; shift 2 ;;
    --today) [ $# -ge 2 ] || usage_err "--today takes YYYY-MM-DD"; TODAY="$2"; shift 2 ;;
    -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;;
    *) usage_err "unknown argument: $1" ;;
  esac
done
[ -n "$TODAY" ] || TODAY="$(date -u +%Y-%m-%d)"
case "$TODAY" in [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) ;; *) usage_err "--today takes YYYY-MM-DD, not: $TODAY" ;; esac
[ -n "$REG" ] || REG="$ROOT/contracts/seams.tsv"
[ -r "$REG" ] || usage_err "no seams register at $REG"

T="$(mktemp -d "${TMPDIR:-/tmp}/standard-seams-fresh.XXXXXX")" || usage_err "cannot make a temp dir"
trap 'rm -rf "$T"' EXIT INT TERM HUP
CACHE="$CFG/cache"; STATE="$CACHE/standard-seams-fresh.tsv"; CHECKS_LOG="$CACHE/checks.log"

# ── the checkouts: this one is harbor; yard and fleet come from the one reader of where repos live ──
case " $ROOTS " in *" harbor="*) ;; *) ROOTS="$ROOTS harbor=$ROOT" ;; esac
_get() { env -u HARBOR_SCOPE_ROOT sh "$ROOT/bin/scope-roots.sh" --get "$1" 2>/dev/null || :; }
case " $ROOTS " in *" yard="*) ;; *) _y="$(_get HARBOR_SCOPE_SCAFFOLDER)"; [ -z "$_y" ] || ROOTS="$ROOTS yard=$_y" ;; esac
case " $ROOTS " in *" fleet="*) ;; *) _f="$(_get HARBOR_SCOPE_FLEET_CONTROLLER)"; [ -z "$_f" ] || ROOTS="$ROOTS fleet=$_f" ;; esac
[ -n "$FLEET" ] || for _r in $ROOTS; do [ "${_r%%=*}" = fleet ] && FLEET="${_r#*=}"; done

# ── the comparison ───────────────────────────────────────────────────────────
# → $T/found: `seam TAB kind TAB detail` per finding; exit 3 of the checker is "nothing could be judged"
if [ -n "$CHECKER" ]; then
  sh -c "$CHECKER" > "$T/found" 2> "$T/err" < /dev/null; _rc=$?
else
  PKG=fleet   # projects_orchestrator in a checkout from before fleet#387
  [ -z "$FLEET" ] || [ -f "$FLEET/src/fleet/seams.py" ] || PKG=projects_orchestrator
  [ -n "$FLEET" ] && [ -f "$FLEET/src/$PKG/seams.py" ] || {
    log_fail "[check:$ID] no fleet checkout with src/fleet/seams.py: the comparison cannot run, so no result is claimed"
    log_fix "sh bin/standard-seams-fresh.sh --fleet <a fleet-controller checkout>"
    log_receipt "$(receipt_dir "$CFG")" "$ID" stood-down >/dev/null 2>&1 || :   # an earlier green must not stand in for this run
    log_end || :; exit 3; }
  set -- --no-scan harbor; for _r in $ROOTS; do set -- "$@" --root "$_r"; done
  [ -z "$REF" ] || set -- "$@" --ref "$REF"
  PYTHONPATH="$FLEET/src" python3 -m "$PKG.seams" --register "$REG" "$@" > "$T/found" 2> "$T/err" < /dev/null; _rc=$?
fi
_days() { awk -v a="$1" -v b="$2" 'function jd(s,  y, m, d) { y = substr(s,1,4)+0; m = substr(s,6,2)+0; d = substr(s,9,2)+0
    if (m <= 2) { y--; m += 12 } return int(365.25*y) + int(30.6001*(m+1)) + d }
  BEGIN { print jd(b) - jd(a) }'; }

# ── the core export (harbor#1436): a seam of kind export is the public mirror of the core layer ──
# Its pin is the `Source commit:` line of the mirror's last commit; its lag is the number of harbor commits that touch a core path
# (contracts/layers.tsv) since that pin; its age is the days since that export. Read only, over the local checkout of the consumer.
# A finding when the lag passes allowed_lag, `unchecked` when the checkout or the pin cannot be read; the age is on the report line.
: > "$T/export.age"
awk -F'\t' '!/^#/ && $1 != "id" && $2 == "export" && $8 == "check.seam-fresh" { print $1 "\t" $4 "\t" $10 }' "$REG" > "$T/export.rows"
while IFS="$TAB" read -r _xid _xcons _xlag; do
  _xd=""; for _r in $ROOTS; do [ "${_r%%=*}" = "$_xcons" ] && _xd="${_r#*=}"; done
  [ -n "$_xd" ] || _xd="$(_get "$_xcons")"
  [ -n "$_xd" ] || _xd="$(env -u HARBOR_SCOPE_ROOT sh "$ROOT/bin/scope-roots.sh" --repo "$_xcons" 2>/dev/null || :)"
  # not added to $ROOTS, so the comparison never scans the mirror for unregistered copies
  [ -n "$_xd" ] || [ ! -e "${PORT_ROOT:-$HOME/port}/$_xcons/.git" ] || _xd="${PORT_ROOT:-$HOME/port}/$_xcons"
  if [ -z "$_xd" ] || ! git -C "$_xd" rev-parse --git-dir >/dev/null 2>&1; then
    printf '%s\tunchecked\tno checkout of %s\n' "$_xid" "$_xcons" >> "$T/found.export"; continue; fi
  # which copy is behind: the remote's main is asked; when the checkout is older, its one commit is read into a temp repo
  _xref=HEAD; _xfrom="the local checkout; its remote main could not be read"
  _xrc=0; hub_bounded 60 sh -c "$GITRC" sh git -C "$_xd" ls-remote origin refs/heads/main > "$T/remote" 2>/dev/null || _xrc=$?
  _xr="$(cut -f1 "$T/remote")"
  if [ -n "$_xr" ] && [ "$_xr" = "$(git -C "$_xd" rev-parse HEAD 2>/dev/null)" ]; then _xfrom="the remote main; the local checkout matches it"
  elif [ -n "$_xr" ]; then _xfrom="the local checkout, which differs from the remote main that could not be fetched"
    if git init -q --bare "$T/$_xid.git" && git -C "$T/$_xid.git" remote add origin "$(git -C "$_xd" remote get-url origin)"; then
      # the commit alone, no files
      hub_bounded 60 sh -c "$GITRC" sh git -C "$T/$_xid.git" fetch -q --depth 1 --filter=tree:0 origin "$_xr" >/dev/null 2>&1 || _xrc=$?
      [ "$_xrc" != 0 ] || { _xd="$T/$_xid.git"; _xref=FETCH_HEAD; _xfrom="the remote main; the local checkout differs, so pull it"; }
    fi
  fi
  [ "$_xrc" != 124 ] || { printf '%s\tunchecked\tthe remote main of %s did not answer: timeout after 60 s\n' "$_xid" "$_xcons" >> "$T/found.export"; continue; }
  _xpin="$(git -C "$_xd" log -1 --format=%B "$_xref" 2>/dev/null | sed -n 's/^Source commit: *\([0-9a-f]\{7,40\}\).*/\1/p' | head -n 1)"
  _xdate="$(git -C "$_xd" log -1 --format=%cs "$_xref" 2>/dev/null)"
  if [ -z "$_xpin" ] || ! git -C "$ROOT" cat-file -e "$_xpin^{commit}" 2>/dev/null; then
    printf '%s\tunchecked\tthe pin %s of the last export is not a harbor commit\n' "$_xid" "${_xpin:-<none>}" >> "$T/found.export"; continue; fi
  set --; while IFS="$TAB" read -r _xp _xl _xn; do case "$_xp" in ''|'#'*|path) continue ;; esac; [ "$_xl" = core ] && set -- "$@" "$_xp"; done < "$ROOT/contracts/layers.tsv"
  _xn="$(git -C "$ROOT" rev-list --count "$_xpin..HEAD" -- "$@" 2>/dev/null || echo 0)"
  _xage="$(_days "${_xdate:-$TODAY}" "$TODAY")"
  printf '%s\t%s\t%s\t%s\t%s\n' "$_xid" "$_xage" "$_xn" "$_xlag" "$(printf '%s' "$_xpin" | cut -c1-7)" >> "$T/export.age"
  [ "$_xn" -le "$_xlag" ] || printf '%s\tstale\tthe %s export is pinned at %s, %s day(s) old and %s core commit(s) behind (allowed %s), read from %s\n' "$_xid" "$_xcons" "$(printf '%s' "$_xpin" | cut -c1-7)" "$_xage" "$_xn" "$_xlag" "$_xfrom" >> "$T/found.export"
done < "$T/export.rows"
# a crash after the first finding leaves rows and a traceback; a row with no detail is torn output
if [ "$_rc" -ge 2 ] || { [ "$_rc" -eq 1 ] && [ ! -s "$T/found" ]; } || grep -q '^Traceback ' "$T/err" \
  || awk -F'\t' 'NF && NF < 3 { t = 1 } END { exit !t }' "$T/found"; then
  log_fail "[check:$ID] the comparison exited $_rc, so nothing is judged: $(tail -n 1 "$T/err")"; log_fix "run it by hand: PYTHONPATH=<fleet>/src python3 -m ${PKG:-fleet}.seams --register $REG --root harbor=$ROOT ..."
  log_receipt "$(receipt_dir "$CFG")" "$ID" stood-down >/dev/null 2>&1 || :
  log_end || :; exit 3
fi

[ ! -f "$T/found.export" ] || cat "$T/found.export" >> "$T/found"
# subject: stable across runs (a commit count in the detail would make every run's finding new)
awk -F'\t' -v OFS='\t' 'NF >= 3 && $2 != "unchecked" { print $1, "check.seam-fresh " $1 ": " $2 }' "$T/found" > "$T/cur"
awk -F'\t' '$2 == "unchecked" { print $1 ": " $3 }' "$T/found" > "$T/notes"
awk -F'\t' '$2 == "unchecked" { print "seam@" $1 }' "$T/found" > "$T/unjudged"
LC_ALL=C sort -u "$T/cur" -o "$T/cur"

# ── the delta against the last run ───────────────────────────────────────────
# state: first_seen TAB unit TAB subject. A seam that could not be read keeps its earlier rows, standing.
mkdir -p "$CACHE" 2>/dev/null || :
[ -f "$STATE" ] || : > "$STATE"
awk -F'\t' '{ print "seam@" $1 "\t" $2 }' "$T/cur" > "$T/cur.u"; mv "$T/cur.u" "$T/cur"
if [ -s "$T/unjudged" ]; then
  awk -F'\t' 'FILENAME == ARGV[1] { u[$1] = 1; next } ($2 in u) { print $2 "\t" $3 }' "$T/unjudged" "$STATE" >> "$T/cur"
fi
LC_ALL=C sort -u "$T/cur" -o "$T/cur"
awk -F'\t' -v today="$TODAY" -v OFS='\t' 'FILENAME == ARGV[1] { old[$3] = $1; next }
  { print (($2 in old) ? old[$2] : today), $1, $2 }' "$STATE" "$T/cur" > "$T/next"
awk -F'\t' 'FILENAME == ARGV[1] { cur[$2] = 1; next } !($3 in cur) { print $3 }' "$T/cur" "$STATE" | LC_ALL=C sort > "$T/fixed"
awk -F'\t' 'FILENAME == ARGV[1] { s[$3] = 1; next } !($3 in s) { print $3 }' "$STATE" "$T/next" | LC_ALL=C sort > "$T/new"
NNEW="$(grep -c . "$T/new" | tr -d ' ')"; NFIX="$(grep -c . "$T/fixed" | tr -d ' ')"
NCUR="$(grep -c . "$T/next" | tr -d ' ')"; NSTAND=$((NCUR - NNEW))
NSEAM="$(awk -F'\t' '!/^#/ && $1 != "id" && $8 == "check.seam-fresh"' "$REG" | grep -c . | tr -d ' ')"


# ── the state and the receipt ────────────────────────────────────────────────
_tmp="$(mktemp "$CACHE/.standard-seams-fresh.XXXXXX" 2>/dev/null)" || _tmp=""
if [ -n "$_tmp" ] && cp "$T/next" "$_tmp" && mv -f "$_tmp" "$STATE"; then :; else
  [ -z "$_tmp" ] || rm -f "$_tmp"; log_warn "the state could not be written at $STATE, so the next run will report this one's findings as new again"
fi
if [ "$NCUR" -gt 0 ]; then _st=red; elif [ -s "$T/unjudged" ]; then _st=stood-down; else _st=green; fi
set --; while IFS="$TAB" read -r _fs _u _s; do set -- "$@" "$_s"; done < "$T/next"
_unseen=""
LOG_RECEIPT_FRESH_DAYS=9 log_receipt "$(receipt_dir "$CFG")" "$ID" "$_st" "$@" \
  || { _unseen=1; log_warn "no receipt could be written under $(receipt_dir "$CFG"), so the findings channel does not see this run"; }

# ── the report: delta and ages ───────────────────────────────────────────────
printf '[check:%s] %s: %s seam(s) with a freshness check, %s finding(s): %s new, %s fixed, %s standing\n' \
  "$ID" "$TODAY" "$NSEAM" "$NCUR" "$NNEW" "$NFIX" "$NSTAND"
if [ "$NNEW" -eq 0 ] && [ "$NFIX" -eq 0 ]; then printf '  nothing new\n'; fi
while IFS="$TAB" read -r _xid _xage _xn _xlag _xpin; do
  printf '  age      %s: pinned at %s, %s day(s) old, %s core commit(s) behind (allowed %s)\n' "$_xid" "$_xpin" "$_xage" "$_xn" "$_xlag"
done < "$T/export.age"
# the detail of a new finding is on the line: the subject stays stable, the detail carries this run's counts
while IFS= read -r _x; do
  _seam="${_x#check.seam-fresh }"; _seam="${_seam%%:*}"
  printf '  new      %s\n' "$_x"; awk -F'\t' -v s="$_seam" '$1 == s { print "           " $3 }' "$T/found" | cut -c1-240
done < "$T/new"
while IFS= read -r _x; do printf '  fixed    %s\n' "$_x"; done < "$T/fixed"
if [ "$NSTAND" -gt 0 ]; then
  awk -F'\t' 'FILENAME == ARGV[1] { n[$1] = 1; next } !($3 in n) { print $1 "\t" $3 }' "$T/new" "$T/next" | LC_ALL=C sort | head -n 1 > "$T/oldest"
  printf '  standing %s finding(s) already filed, oldest %s day(s): %s\n' "$NSTAND" \
    "$(_days "$(cut -f1 "$T/oldest")" "$TODAY")" "$(cut -f2 "$T/oldest" | cut -c1-120)"
fi
[ ! -s "$T/notes" ] || while IFS= read -r _n; do log_note "not judged (earlier findings stand): $_n"; done < "$T/notes"

if [ "$NNEW" -gt 0 ] || [ "$NFIX" -gt 0 ]; then
  if [ ! -e "$CHECKS_LOG" ] || { [ -f "$CHECKS_LOG" ] && [ ! -L "$CHECKS_LOG" ] && [ "$(ls -ln "$CHECKS_LOG" | awk '{ print $2 }')" = 1 ]; }; then
    printf '[check:%s] %s %s new, %s fixed, %s standing\n' "$ID" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$NNEW" "$NFIX" "$NSTAND" >> "$CHECKS_LOG" 2>/dev/null || :
  fi
fi
log_end || :
[ "$NCUR" -eq 0 ] || exit 1
[ -z "$_unseen" ] || exit 3
exit 0
