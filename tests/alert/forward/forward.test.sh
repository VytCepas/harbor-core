#!/usr/bin/env sh
# bin/alert-forward.sh (check alert.forward): `harbor run alert.forward` sends the receipts written since its last run to the alert hub through
# the hub's own forwarder, and marks them sent only when that succeeded. Fixture: receipts and a config in the sandboxed config dir, and a fake `uv`
# on PATH that records what it was handed; nothing is sent anywhere. Also holds fixtures/alert-forward/receipts/ equal to what log_receipt writes: those
# files are the contract the hub's adapter tests read (its copy of the receipts).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/alert-forward.sh"
RD="$CLAUDE_CONFIG_DIR/cache/checks"; mkdir -p "$RD"
CONF="$CLAUDE_CONFIG_DIR/.harbor-alert-forward"
OM="$T_TMP/example-hub"; mkdir -p "$OM/src/hubfwd"; : > "$OM/src/hubfwd/harbor_forward.py"
CALLS="$T_TMP/uv.calls"
cat > "$T_BIN/uv" <<'EOF'
#!/usr/bin/env sh
# fake uv: one line of arguments per call; FAKE_UV_RC is its exit, and it speaks on stderr as the forwarder does
printf '%s\n' "$*" >> "$FAKE_UV_CALLS"
printf 'sent agent.idle harbor.agent.idle.infrastructure_health pass\n' >&2
exit "${FAKE_UV_RC:-0}"
EOF
chmod +x "$T_BIN/uv"
FAKE_UV_CALLS="$CALLS"; export FAKE_UV_CALLS
RC="$RD/alert.forward.json"
run() { sh "$TOOL" "$@" > "$T_TMP/out" 2>&1; echo "exit $?"; }
calls() { if [ -f "$CALLS" ]; then wc -l < "$CALLS" | tr -d ' '; else echo 0; fi; }
receipt() { # <id> <status> [subject...] — written by the real log_receipt
  sh -c '. "$1/bin/library-log.sh"; d="$2"; shift 2; log_receipt "$d" "$@"' x "$T_ROOT" "$RD" "$@"
}
STAMP="$CLAUDE_CONFIG_DIR/cache/alert-forward/sent"
settle() { # every receipt so far older than the last send, whatever the clock's resolution
  find "$RD" -name '*.json' -exec touch -t 201901010000 {} +; [ ! -f "$STAMP" ] || touch -t 202001010000 "$STAMP"
}

t_section "the shared contract: the fixtures are what log_receipt writes"
FX="$T_ROOT/fixtures/alert-forward/receipts"
CT="$T_TMP/contract"; mkdir -p "$CT"
same() { # <fixture> <id> <status> [subject...] — log_receipt's bytes, ran_at taken from the fixture
  _fx="$1"; shift
  sh -c '. "$1/bin/library-log.sh"; d="$2"; shift 2; log_receipt "$d" "$@"' x "$T_ROOT" "$CT" "$@"
  _at="$(sed -n 's/.*"ran_at":"\([^"]*\)".*/\1/p' "$FX/$_fx.json")"
  sed "s/\"ran_at\":\"[^\"]*\"/\"ran_at\":\"$_at\"/" "$CT/$1.json" > "$CT/got.json"
  t_eq "$_fx.json is log_receipt's output" "$(cat "$FX/$_fx.json")" "$(cat "$CT/got.json")"
}
same agent-idle-green agent.idle green
same agent-idle-red agent.idle red 11111111/aidle00001:433m 22222222/anotr00001:120m
same audit-collector-health-red audit.collector-health red heartbeat-stale guard-silent
same audit-collector-health-stood-down audit.collector-health stood-down not-installed
same event-dispatch-red event.dispatch red "following=no pid=gone [path]"
CTF="$CT/fresh"; mkdir -p "$CTF"
sh -c '. "$1/bin/library-log.sh"; LOG_RECEIPT_FRESH_DAYS=8 log_receipt "$2" lint.rule-health green' x "$T_ROOT" "$CTF"
_at="$(sed -n 's/.*"ran_at":"\([^"]*\)".*/\1/p' "$FX/lint-rule-health-green.json")"
t_eq "lint-rule-health-green.json (fresh_days) is log_receipt's output" "$(cat "$FX/lint-rule-health-green.json")" \
  "$(sed "s/\"ran_at\":\"[^\"]*\"/\"ran_at\":\"$_at\"/" "$CTF/lint.rule-health.json")"
t_eq "six fixtures, no more: each is one case the adapter reads" 6 "$(find "$FX" -name '*.json' | wc -l | tr -d ' ')"

t_section "provenance: the work is harbor#1809 (Harbor's checks as an alert source), not the events lane"
t_has "the script header cites #1809" "$(sed -n 2p "$TOOL")" "harbor#1809"
t_hasnt "...and not #1045" "$(cat "$TOOL" "$T_ROOT/contracts/bin.tsv" | grep -F alert-forward)" "#1045"

t_section "not configured: stood down, nothing run"
receipt agent.idle green
t_eq "no config file: exit 3" "exit 3" "$(run)"
t_eq "...the forwarder never ran" 0 "$(calls)"
t_eq "...and the receipt says stood-down" stood-down "$(jq -r .status "$RC")"
t_has "...stamped with the check id" "$(cat "$T_TMP/out")" "[check:alert.forward]"
t_red check.alert.forward

t_section "configured: the first run sends every receipt but its own, through the hub's forwarder"
printf 'topic projects/hub-proj/topics/events-harbor\naccount harbor-forwarder@hub-proj.iam.gserviceaccount.com\nmodule hubfwd\nhub example-hub\ncheckout %s\n' "$OM" > "$CONF"
receipt audit.collector-health red heartbeat-stale
t_eq "one run, exit 0" "exit 0" "$(run)"
t_eq "...one call" 1 "$(calls)"
LAST="$(tail -n 1 "$CALLS")"
t_has "...uv runs the checkout's forwarder, frozen" "$LAST" "run --project $OM --frozen --quiet python -m hubfwd.harbor_forward"
t_has "...to the configured topic as the configured account" "$LAST" "--topic projects/hub-proj/topics/events-harbor --account harbor-forwarder@hub-proj.iam.gserviceaccount.com"
t_has "...with agent.idle's receipt" "$LAST" "$RD/agent.idle.json"
t_has "...and audit.collector-health's" "$LAST" "$RD/audit.collector-health.json"
t_hasnt "...but never its own" "$LAST" "alert.forward.json"
t_hasnt "...and no --watch while the config does not say so" "$LAST" "--watch"
t_has "the forwarder's lines are relayed with the check id" "$(cat "$T_TMP/out")" "[check:alert.forward] sent agent.idle"
t_eq "the receipt is green" green "$(jq -r .status "$RC")"
t_has "...and checks.log has the line" "$(cat "$CLAUDE_CONFIG_DIR/cache/checks.log")" "[check:alert.forward]"

t_section "a second run sends only what changed"
settle
t_eq "nothing new: exit 0" "exit 0" "$(run)"
t_eq "...and the forwarder did not run" 1 "$(calls)"
t_eq "its own receipt, rewritten by that run after the stamp, is not news: exit 0" "exit 0" "$(run)"
t_eq "...and the forwarder still did not run" 1 "$(calls)"
receipt agent.idle red 11111111/aidle00001:61m
t_eq "one receipt rewritten: exit 0" "exit 0" "$(run)"
LAST="$(tail -n 1 "$CALLS")"
t_has "...it is sent" "$LAST" "$RD/agent.idle.json"
t_hasnt "...and the unchanged one is not" "$LAST" "audit.collector-health.json"

t_section "a failed send marks nothing sent, so the next run sends the batch again"
settle; receipt event.dispatch red x
t_eq "the forwarder exits 1: exit 1" "exit 1" "$(FAKE_UV_RC=1; export FAKE_UV_RC; run)"
t_eq "...the receipt is red" red "$(jq -r .status "$RC")"
t_has "...naming why" "$(jq -r '.subjects | join(" ")' "$RC")" "send-failed"
t_has "...and the fix" "$(cat "$T_TMP/out")" "gcloud auth login"
t_red check.alert.forward
_n="$(calls)"
t_eq "the next run succeeds" "exit 0" "$(run)"
t_eq "...with a call of its own" "$((_n + 1))" "$(calls)"
t_has "...sending the same receipt again" "$(tail -n 1 "$CALLS")" "$RD/event.dispatch.json"

t_section "a receipt off the contract is red, but holds back nothing it named"
settle; receipt agent.idle red x
t_eq "the forwarder sent the rest and named a bad file (exit 4): exit 1" "exit 1" "$(FAKE_UV_RC=4; export FAKE_UV_RC; run)"
t_has "...red, receipt-off-contract" "$(jq -r '.subjects | join(" ")' "$RC")" "receipt-off-contract"
t_red check.alert.forward
_n="$(calls)"
t_eq "...and the batch is marked sent, so the bad file does not block every later run" "exit 0" "$(run)"
t_eq "...nothing new was handed over" "$_n" "$(calls)"

t_section "--dry-run prints and marks nothing; watch on adds --watch"
settle; receipt agent.idle green
_before="$(jq -r .ran_at "$RC")"
touch -t 202001010000 "$T_TMP/ref"; _log="$(wc -l < "$CLAUDE_CONFIG_DIR/cache/checks.log" | tr -d ' ')"
t_eq "--dry-run: exit 0" "exit 0" "$(run --dry-run)"
t_eq "...its receipt file is not touched" "" "$(find "$RC" -newer "$T_TMP/ref")"
t_eq "...and checks.log gains no line" "$_log" "$(wc -l < "$CLAUDE_CONFIG_DIR/cache/checks.log" | tr -d ' ')"
LAST="$(tail -n 1 "$CALLS")"
t_has "...hands --dry-run" "$LAST" "python -m hubfwd.harbor_forward --dry-run $RD/agent.idle.json"
t_hasnt "...and no topic" "$LAST" "--topic"
t_eq "...writes no receipt of its own" "$_before" "$(jq -r .ran_at "$RC")"
printf 'watch on\n' >> "$CONF"
t_eq "the receipt is still unsent after the dry run: exit 0" "exit 0" "$(run)"
t_has "...and with watch on, --watch goes first" "$(tail -n 1 "$CALLS")" "harbor_forward --watch --topic"

t_section "a config it cannot use is red, never a silent skip"
printf 'checkout %s\n' "$OM" > "$CONF"
t_eq "no topic or account: exit 1" "exit 1" "$(run)"
t_has "...red, config-incomplete" "$(jq -r '.subjects | join(" ")' "$RC")" "config-incomplete"
printf 'topic t\naccount a\nhub example-hub\ncheckout %s\n' "$OM" > "$CONF"
t_eq "no module line: exit 1" "exit 1" "$(run)"
t_has "...red, config-incomplete" "$(jq -r '.subjects | join(" ")' "$RC")" "config-incomplete"
t_has "...says which key" "$(cat "$T_TMP/out")" "module"
printf 'topic t\naccount a\nmodule hubfwd\nhub example-hub\ncheckout %s/nowhere\n' "$T_TMP" > "$CONF"
t_eq "a checkout without the forwarder: exit 1" "exit 1" "$(run)"
t_has "...names the checkout" "$(cat "$T_TMP/out")" "is not the example-hub checkout"
printf 'topic t\naccount a\nmodule hubfwd\nhub example-hub\ncheckout %s\n' "$OM" > "$CONF"
_n="$(calls)"
t_eq "no uv on PATH: exit 1" "exit 1" "$(PATH=/usr/bin:/bin; run)"
t_has "...red, uv-missing" "$(jq -r '.subjects | join(" ")' "$RC")" "uv-missing"
t_eq "...and nothing ran" "$_n" "$(calls)"
t_eq "a bad argument: exit 2" "exit 2" "$(run --nope)"

t_section "the config is read the way it is written: trailing space and CR trimmed, a key with no value is empty"
settle; receipt agent.idle green
printf 'topic t\naccount a\nmodule hubfwd\nhub example-hub\ncheckout %s\nwatch on \n' "$OM" > "$CONF"
t_eq "'watch on ' with a trailing space: exit 0" "exit 0" "$(run)"
t_has "...still turns --watch on" "$(tail -n 1 "$CALLS")" "harbor_forward --watch --topic t --account a"
settle; receipt agent.idle green
printf 'topic t\r\naccount a\r\nmodule hubfwd\r\nhub example-hub\r\ncheckout %s\r\n' "$OM" > "$CONF"
t_eq "CRLF lines: exit 0" "exit 0" "$(run)"
t_has "...topic and account carry no CR" "$(tail -n 1 "$CALLS")" "--topic t --account a $RD/"
printf 'topic\naccount a\nmodule hubfwd\nhub example-hub\ncheckout %s\n' "$OM" > "$CONF"
t_eq "a bare 'topic' line has no value: exit 1" "exit 1" "$(run)"
t_has "...red, config-incomplete" "$(jq -r '.subjects | join(" ")' "$RC")" "config-incomplete"

t_section "a receipt written between the stamp and the listing is sent next time, not lost"
printf 'topic t\naccount a\nmodule hubfwd\nhub example-hub\ncheckout %s\n' "$OM" > "$CONF"
cat > "$T_BIN/sort" <<'EOF'
#!/usr/bin/env sh
# fake sort: when FAKE_SORT_WRITE names a file, wait for the whole listing, then write that receipt after it, as a writer racing the run would
if [ -n "${FAKE_SORT_WRITE:-}" ]; then
  cat > "$FAKE_SORT_WRITE.in"; sleep 1; printf '{}' > "$FAKE_SORT_WRITE"
  /usr/bin/sort "$@" < "$FAKE_SORT_WRITE.in"; _r=$?; rm -f "$FAKE_SORT_WRITE.in"; exit "$_r"
fi
exec /usr/bin/sort "$@"
EOF
chmod +x "$T_BIN/sort"
settle; receipt agent.idle green
t_eq "a receipt lands right after the run listed its batch: exit 0" "exit 0" "$(FAKE_SORT_WRITE="$RD/late.writer.json"; export FAKE_SORT_WRITE; run)"
t_hasnt "...it was not in that batch" "$(tail -n 1 "$CALLS")" "late.writer.json"
t_eq "the next run: exit 0" "exit 0" "$(run)"
t_has "...sends it" "$(tail -n 1 "$CALLS")" "$RD/late.writer.json"
t_hasnt "...and not the one already sent" "$(tail -n 1 "$CALLS")" "agent.idle.json"

t_done
