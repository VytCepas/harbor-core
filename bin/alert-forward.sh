#!/usr/bin/env sh
# alert-forward.sh (harbor#1809, check alert.forward: the alert-source pilot) — `harbor run alert.forward`: send the check receipts written since its last run to the alert hub.
#   sh alert-forward.sh             send what changed; one [check:alert.forward] line per receipt
#   sh alert-forward.sh --dry-run   print the events it would send; send nothing, mark nothing, write no receipt
#   exit 0 sent, or nothing new · 1 not sent (the hub, the token or the config: nothing is marked sent), or a receipt off the contract (the rest sent) · 2 usage · 3 stood down
# CONFIG <config dir>/.harbor-alert-forward, `key value` lines: `topic projects/<hub>/topics/events-harbor`, `account harbor-forwarder@<hub>.iam.gserviceaccount.com`,
# `checkout <the hub's checkout>`, `module <its python package with harbor_forward>`, `hub <its name, for messages; optional>`, and `watch on` only once a schedule runs this (the hub then opens no_data when receipts stop). No file: stood down.
# OFF: delete the file. It runs only by hand (contracts/manual-jobs.tsv): no launchd job, timer or rule runs it.
# WHAT LEAVES THE BOX is decided by the hub's adapter (run from the checkout): only its pilot ids, only allowlisted
# subject words, as WARNING results of the `harbor` group. This script hands it every changed receipt and parses none. The receipt shape both sides test against
# is fixtures/alert-forward/receipts/ here and the hub's copy of them there.
# NO CREDENTIAL: the adapter's forwarder mints a token with the operator's own gcloud login impersonating the account; nothing is written.
# STATE <cache>/alert-forward/sent: touched BEFORE the receipts are listed, and kept only when the send succeeded, so a receipt written mid-run goes next time and a
# failed run resends the whole batch. The verdict is the receipt alert.forward (green, red <why>, stood-down) and one line in cache/checks.log.
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd -P)"
. "$HERE/library-log.sh"
log_init alert-forward
ID=alert.forward
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CONF="$CFG/.harbor-alert-forward"
STATE="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}/alert-forward"
RD="$(receipt_dir "$CFG")"
DRY=0
case "${1:-}" in
  '') ;;
  --dry-run) DRY=1 ;;
  -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) log_fail "unknown argument $1"; log_nofix "sh bin/alert-forward.sh --help"; exit 2 ;;
esac
[ $# -le 1 ] || { log_fail "one argument at most"; log_nofix "sh bin/alert-forward.sh --help"; exit 2; }
note() { printf '[check:%s] %s %s\n' "$ID" "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$1" >> "$CFG/cache/checks.log" 2>/dev/null || :; }
verdict() { # <green|red|stood-down> [why] — the receipt and the checks.log line; a dry run leaves neither
  [ "$DRY" = 0 ] || return 0
  log_receipt "$RD" "$ID" "$@" || log_warn "[check:$ID] no receipt written to $RD"
  note "$*"
}
red() { # <why> <message> <fix>
  log_fail "[check:$ID] $2"; log_fix "$3"; verdict red "$1"; log_end || :; exit 1
}
if [ ! -f "$CONF" ]; then
  log_skip "[check:$ID] not configured ($CONF is absent): nothing read, nothing sent"
  verdict stood-down not-configured; log_end || :; exit 3
fi
conf() { awk -v k="$1" '$1 == k { v = ""; if (NF > 1) { sub(/^[^ \t]+[ \t]+/, ""); sub(/[ \t\r]+$/, ""); v = $0 } } END { if (v != "") print v }' "$CONF"; }
TOPIC="$(conf topic)"; ACCOUNT="$(conf account)"; CHECKOUT="$(conf checkout)"; WATCH="$(conf watch)"; MODULE="$(conf module)"; HUB="$(conf hub)"; : "${HUB:=hub}"
case "$MODULE" in
  ''|[0-9]*|*[!A-Za-z0-9_]*) red config-incomplete "$CONF has no usable module line (a python package name): nothing to run" "add \`module <package>\` to $CONF: the hub's python package that holds harbor_forward" ;;
esac
[ -f "$CHECKOUT/src/$MODULE/harbor_forward.py" ] \
  || red config-incomplete "checkout '$CHECKOUT' in $CONF is not the $HUB checkout with $MODULE.harbor_forward" "set \`checkout <path>\` in $CONF to the $HUB checkout that has the harbor adapter"
if [ "$DRY" = 0 ] && { [ -z "$TOPIC" ] || [ -z "$ACCOUNT" ]; }; then
  red config-incomplete "$CONF has no topic or no account line" "add \`topic projects/<hub>/topics/events-harbor\` and \`account harbor-forwarder@<hub>.iam.gserviceaccount.com\` to $CONF"
fi
command -v uv >/dev/null 2>&1 || red uv-missing "uv is not on PATH, so the forwarder cannot run" "$(pkg_hint uv)"
mkdir -p "$STATE" 2>/dev/null || red state-unwritable "cannot create $STATE" "check the permissions of $(dirname "$STATE")"
STAMP="$STATE/sent"; NEXT="$STATE/sent.next"
: > "$NEXT" 2>/dev/null || red state-unwritable "cannot write $NEXT" "check the permissions of $STATE"
# Receipt names are check ids, so a name holds no space or newline; the dir may. Its own receipt is not forwarded.
if [ -f "$STAMP" ]; then LIST="$(find "$RD" -type f -name '[a-z0-9]*.json' ! -name "$ID.json" -newer "$STAMP" 2>/dev/null | sort)"
else LIST="$(find "$RD" -type f -name '[a-z0-9]*.json' ! -name "$ID.json" 2>/dev/null | sort)"; fi
set --
while IFS= read -r _f; do [ -z "$_f" ] || set -- "$@" "$_f"; done <<EOF
$LIST
EOF
if [ $# -eq 0 ]; then
  log_ok "[check:$ID] no receipt changed since the last send"
  [ "$DRY" = 1 ] || mv -f "$NEXT" "$STAMP"
  rm -f "$NEXT"; verdict green; log_end; exit 0
fi
if [ "$DRY" = 1 ]; then set -- --dry-run "$@"; else set -- --topic "$TOPIC" --account "$ACCOUNT" "$@"; fi
[ "$WATCH" != on ] || set -- --watch "$@"
ERR="$STATE/last.err"
_rc=0
uv run --project "$CHECKOUT" --frozen --quiet python -m "$MODULE.harbor_forward" "$@" 2> "$ERR" || _rc=$?
while IFS= read -r _l; do [ -z "$_l" ] || log_note "[check:$ID] $_l"; done < "$ERR"
if [ "$_rc" -eq 4 ]; then
  # every good receipt went and the forwarder named the bad file above: mark the batch sent, or that one file blocks every later run
  [ "$DRY" = 1 ] || mv -f "$NEXT" "$STAMP"
  rm -f "$NEXT"
  red receipt-off-contract "a receipt is off the shared contract; the rest were sent" "read the \`bad <file>\` line above: the writer and the hub's adapter disagree on the receipt shape; change both together"
fi
if [ "$_rc" -ne 0 ]; then
  rm -f "$NEXT"
  red send-failed "the forwarder exited $_rc; nothing is marked sent, so the next run sends this batch again" "read the lines above; a token error wants \`gcloud auth login\` as the operator, then \`harbor run $ID\`"
fi
[ "$DRY" = 1 ] || mv -f "$NEXT" "$STAMP"
rm -f "$NEXT"
log_ok "[check:$ID] forwarded"; verdict green; log_end
