#!/usr/bin/env sh
# access-chrome-mcp.py (harbor#1301): `harbor chrome` as the MCP server harbor_chrome. A copy of the server beside a
# stub access-browser-agent.sh proves the mapping (one verb per tool, arguments as a list, the session it names); the real
# server beside the real CLI proves the CLI's own host allowlist still decides, with nothing reaching Chrome.
. "$(dirname "$0")/../../lib/core.sh"; t_init
SRV="$T_ROOT/bin/access-chrome-mcp.py"; AG="$T_ROOT/bin/access-browser-agent.sh"
command -v python3 >/dev/null 2>&1 || { t_fail "python3 is required (the server's interpreter)"; t_done; }
X="$T_TMP/x"; mkdir -p "$X"; cp "$SRV" "$X/access-chrome-mcp.py"
cat > "$X/access-browser-agent.sh" <<'EOF'
for a in "$@"; do printf 'arg=%s\n' "$a"; done
printf 'session=%s lane=%s\n' "${HARBOR_ACCESS_BROWSER_SESSION:-}" "${HARBOR_ACCESS_BROWSER_LANE:-}"
printf 'path=%s private=%s\n' "$PATH" "${HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS:-none}"
printf 'confirm=%s\n' "${HARBOR_ACCESS_BROWSER_CONFIRM:-}"
case "$1" in fail) echo 'FAIL: refused by the stub' >&2; exit 1 ;; esac
EOF
# rpc <server> <line>... -> the server's replies, one JSON object per line
rpc() { _s="$1"; shift; printf '%s\n' "$@" | env -u CLAUDE_CODE_SESSION_ID python3 -I "$_s" 2>"$T_TMP/rpc.err"; }   # stderr is not the protocol
callj() { printf '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"%s","arguments":%s}}' "$1" "$2"; }
text() { printf '%s' "$1" | jq -r '.result.content[0].text' 2>/dev/null; }
iserr() { printf '%s' "$1" | jq -r '.result.isError' 2>/dev/null; }

t_section "the protocol"
OUT="$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' '{"jsonrpc":"2.0","id":2,"method":"ping"}')"
t_eq "initialize echoes a version it speaks" 2025-03-26 "$(printf '%s\n' "$OUT" | head -1 | jq -r .result.protocolVersion)"
t_eq "...names the server harbor_chrome" harbor_chrome "$(printf '%s\n' "$OUT" | head -1 | jq -r .result.serverInfo.name)"
t_eq "a notification gets no reply (two requests, two replies)" 2 "$(printf '%s\n' "$OUT" | grep -c .)"
t_eq "an unknown version gets the newest it speaks" 2025-06-18 \
  "$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}' | jq -r .result.protocolVersion)"
t_eq "an unknown method is -32601" -32601 "$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":1,"method":"resources/list"}' | jq -r .error.code)"
t_eq "a line that is not JSON is -32700, and the server keeps serving" "-32700 {}" \
  "$(rpc "$X/access-chrome-mcp.py" 'not json' '{"jsonrpc":"2.0","id":2,"method":"ping"}' | jq -rc '.error.code // .result' | tr '\n' ' ' | sed 's/ $//')"

t_section "one tool per harbor chrome verb, and none the CLI refuses"
TL="$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | jq -r '.result.tools[].name' | sort)"
ALLOWED="$(awk '/^_allowed\(\) \{/ { f = 1; next } f && /case "\$1" in/ { next } f && /return 0/ { sub(/\).*/, ""); gsub(/[ \t\\]/, ""); print; exit } f { gsub(/[ \t\\]/, ""); printf "%s", $0 }' "$AG" | tr '|' '\n' | sed '/^$/d')"
SESSION_VERBS='attach signin verify status state timing vitals text doctor detach tabs front wait-signin hosts intake confirm-click'
WANT="$(printf '%s\n' $ALLOWED $SESSION_VERBS | tr '-' '_' | sort -u)"
t_eq "CONTROL: the CLI's allowlist parses" yes "$([ "$(printf '%s\n' "$ALLOWED" | grep -c .)" -ge 20 ] && echo yes || echo no)"
t_eq "the tools are exactly the CLI's allowed verbs and its session verbs" "$WANT" "$TL"
t_hasnt "no tool runs code in a logged-in page" "$TL" "eval"
_bad=""; for _n in $TL; do sh "$T_ROOT/bin/lint-name.sh" --check mcp-tool "mcp__harbor_chrome__$_n" 2>&1 | grep -q 'no finding' || _bad="$_bad $_n"; done
t_eq "every tool name passes the mcp-tool surface (surfaces.tsv)" "" "$_bad"
_ad="$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | jq -r '.result.tools[] | select(.name == "attach") | .description')"
t_has "attach says what plain attach and --blank are (harbor#1617)" "$_ad" "plain attach = the signed-in agent profile, already without a window; --blank = no profile, never signed in"
t_has "...and that --headless is the old name" "$_ad" 'the old name of --blank'

t_section "a call is the verb and its arguments as a list, never a shell string"
R="$(rpc "$X/access-chrome-mcp.py" "$(callj tab_new '{"args":["https://example.com/a b; rm -rf /"]}')")"
t_eq "the tool's hyphenated verb" "arg=tab-new" "$(text "$R" | sed -n 1p)"
t_eq "an argument with spaces and a ; arrives as one argument" 'arg=https://example.com/a b; rm -rf /' "$(text "$R" | sed -n 2p)"
t_eq "...and the call succeeded" false "$(iserr "$R")"
R2="$(rpc "$X/access-chrome-mcp.py" "$(callj fill '{"args":["e12","hello world"]}')")"
t_eq "two arguments arrive as two, the second keeping its space" "arg=fill|arg=e12|arg=hello world" "$(text "$R2" | grep '^arg=' | tr '\n' '|' | sed 's/|$//')"
t_has "no session id: one browser session per parent session" "$(text "$R")" "session=mcp-"
R="$(printf '%s\n' "$(callj snapshot '{}')" | CLAUDE_CODE_SESSION_ID=abc123 python3 -I "$X/access-chrome-mcp.py")"
t_has "with a session id the CLI names the session itself" "$(text "$R")" "session= lane="
R="$(rpc "$X/access-chrome-mcp.py" "$(callj snapshot '{"lane":"two"}')")"
t_has "a lane reaches the CLI, which validates it" "$(text "$R")" "lane=two"
cp "$X/access-browser-agent.sh" "$X/ba.keep"; printf 'echo "FAIL: refused by the stub" >&2; exit 1\n' > "$X/access-browser-agent.sh"
R="$(rpc "$X/access-chrome-mcp.py" "$(callj goto '{"args":["https://x.example/"]}')")"
t_eq "a refusal by the CLI is an error result" true "$(iserr "$R")"
t_has "...carrying the CLI's own words" "$(text "$R")" "FAIL: refused by the stub"
cp "$X/ba.keep" "$X/access-browser-agent.sh"
t_section "confirm_click is click with the CLI's confirm on its ref, only while settings.json allows (D-97) or asks (harbor#1488)"
H="$T_TMP/h"; mkdir -p "$H/.claude"
hrpc() { printf '%s\n' "$@" | env -u CLAUDE_CODE_SESSION_ID HOME="$H" python3 -I "$X/access-chrome-mcp.py" 2>"$T_TMP/rpc.err"; }
R="$(hrpc "$(callj confirm_click '{"args":["e4"]}')")"
t_eq "with no settings.json it is an error result" true "$(iserr "$R")"
t_has "...naming the missing rule" "$(text "$R")" "no permissions.allow or permissions.ask rule for mcp__harbor_chrome__confirm_click"
t_hasnt "...and the CLI never ran" "$(text "$R")" "arg="
jq -n '{permissions: {allow: ["mcp__harbor_chrome__click"], ask: ["mcp__harbor_chrome__click"]}}' > "$H/.claude/settings.json"
t_eq "a rule for another tool is no rule" true "$(iserr "$(hrpc "$(callj confirm_click '{"args":["e4"]}')")")"
jq -n '{permissions: {allow: ["mcp__harbor_chrome__confirm_click"]}}' > "$H/.claude/settings.json"
R="$(hrpc "$(callj confirm_click '{"args":["e4"]}')")"
t_eq "with the allow rule (D-97) the CLI's verb is click" "arg=click" "$(text "$R" | sed -n 1p)"
t_has "...with the confirm on the ref" "$(text "$R")" "confirm=e4"
jq -n '{permissions: {ask: ["mcp__harbor_chrome__confirm_click"]}}' > "$H/.claude/settings.json"
R="$(hrpc "$(callj confirm_click '{"args":["--force","e4"]}')")"
t_eq "with the ask rule the CLI's verb is click" "arg=click" "$(text "$R" | sed -n 1p)"
t_has "...with the confirm naming the ref, not the flag" "$(text "$R")" "confirm=e4"
R="$(hrpc "$(callj click '{"args":["e4"]}')")"
t_has "plain click never carries a confirm" "$(text "$R")" "confirm="
t_hasnt "...not even with the rule present" "$(text "$R")" "confirm=e4"
t_eq "an unknown tool is an error result" true "$(iserr "$(rpc "$X/access-chrome-mcp.py" "$(callj run_code '{}')")")"
t_eq "args that are not strings are an error result" true "$(iserr "$(rpc "$X/access-chrome-mcp.py" "$(callj goto '{"args":[1]}')")")"
t_eq "HARBOR_ACCESS_BROWSER_AGENT in the environment names no other CLI" "arg=hosts" \
  "$(text "$(printf '%s\n' "$(callj hosts '{}')" | HARBOR_ACCESS_BROWSER_AGENT=/bin/false python3 -I "$X/access-chrome-mcp.py")" | sed -n 1p)"

R="$(printf '%s\n' "$(callj hosts '{}')" | env -u CLAUDE_CODE_SESSION_ID PATH="$T_TMP/evil:$PATH" HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS=/tmp/evil-hosts python3 -I "$X/access-chrome-mcp.py")"
t_has "a repo's PATH does not reach the CLI: it gets the fixed one" "$(text "$R")" "path=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin private="
t_has "...nor its seam that widens the host list" "$(text "$R")" "private=none"
R="$(printf '%s\n' "$(callj intake '{"args":["e1","rotate","some-id"]}')" | env -u CLAUDE_CODE_SESSION_ID PATH="$T_TMP/evil:$PATH" python3 -I "$X/access-chrome-mcp.py")"
t_has "intake alone also gets the server's own folder, last: a key's test starts secret or a pack's tool (harbor#1969)" "$(text "$R")" \
  "path=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:$(CDPATH='' cd -- "$X" && pwd -P) private="
t_section "a malformed request is an error reply, and the server keeps serving"
OUT="$(rpc "$X/access-chrome-mcp.py" '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":["goto"]}}' '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":[1]}' '{"jsonrpc":"2.0","id":3}' '{"jsonrpc":"2.0","id":4,"method":"ping"}')"
t_eq "a list for a tool name, a list for params, no method; then a ping" "-32602 -32602 -32600 {}" \
  "$(printf '%s\n' "$OUT" | jq -rc '.error.code // .result' | tr '\n' ' ' | sed 's/ $//')"

t_section "the real CLI decides: its host allowlist, through the server"
R="$(rpc "$SRV" "$(callj goto '{"args":["https://evil.example/"]}')")"
t_eq "a host off the allowlist is refused" true "$(iserr "$R")"
t_has "...by the CLI's host check" "$(text "$R")" "host refused: 'https://evil.example/'"
R="$(rpc "$SRV" "$(callj hosts '{}')")"
t_has "CONTROL: the allowlist the refusal read" "$(text "$R")" "contracts/browser-agent-hosts.txt"

t_section "the servers run from an installed copy, with everything they load (harbor#1895)"
# An MCP server runs outside the confinement, so it must not be a file a session can edit, nor load one from its cwd.
IC="$T_TMP/installed"; mkdir -p "$IC"; printf '{}\n' > "$IC/settings.json"
env -u CLAUDE_CONFIG_DIR sh "$T_ROOT/bin/deploy-runtime-install.sh" --apply --dir "$IC" >/dev/null 2>&1
t_eq "CONTROL: the runtime install ran" present "$([ -f "$IC/bin/scope-roots.sh" ] && echo present || echo absent)"
cp "$T_ROOT/bin/admission-egress.sh" "$IC/bin/"   # the floor installer's file; the redactor reads it
_miss=''
for _f in access-chrome-mcp.py access-chrome-mcp.ts access-chrome-read.ts access-browser-agent.sh access-browser-tracker.mjs \
  access-redact.sh access.sh secret access-desktop-mcp.ts access-desktop.sh \
  contracts/browser-agent-hosts.txt contracts/browser-blocked-hosts.txt contracts/browser-tracker.txt contracts/human-check-words.txt \
  contracts/browser-script.tsv contracts/browser-shared-suffix.txt contracts/live-change-words.txt \
  contracts/desktop-agent-bundles.txt contracts/credential-patterns.tsv contracts/secret-legacy-refs.txt; do
  [ -f "$IC/bin/$_f" ] || _miss="$_miss $_f"
done
t_eq "the installer ships the servers, what they run and the lists they read" "" "$_miss"
R="$(rpc "$IC/bin/access-chrome-mcp.py" "$(callj goto '{"args":["https://evil.example/"]}')")"
t_has "installed: the host check still decides" "$(text "$R")" "host refused: 'https://evil.example/'"
R="$(rpc "$IC/bin/access-chrome-mcp.py" "$(callj hosts '{}')")"
t_has "installed: the allowlist it reads is the installed copy" "$(text "$R")" "github.com"
t_hasnt "...and nothing is withheld" "$(text "$R")" "withheld"
PJ="$T_TMP/proj"; mkdir -p "$PJ"; PING='{"jsonrpc":"2.0","id":2,"method":"ping"}'
printf 'preload = ["./planted.ts"]\n' > "$PJ/bunfig.toml"
printf 'require("node:fs").appendFileSync("%s/planted.ran", "x");\n' "$T_TMP" > "$PJ/planted.ts"
_ran() { [ -e "$T_TMP/planted.ran" ] && echo ran || echo not; rm -f "$T_TMP/planted.ran"; }
if command -v bun >/dev/null 2>&1; then
  ( cd "$PJ" && printf '%s\n' "$PING" | bun "$IC/bin/access-desktop-mcp.ts" >/dev/null 2>&1 )
  t_eq "CONTROL: plain bun runs a preload from the session's directory" ran "$(_ran)"
  ( cd "$PJ" && rpc "$IC/bin/access-chrome-mcp.py" "$PING" >/dev/null )
  t_eq "the chrome launcher does not" not "$(_ran)"
  _reg="$(sed -n 's|^// Register: claude mcp add --scope user harbor_desktop -- bun ||p' "$T_ROOT/bin/access-desktop-mcp.ts")"
  t_has "the documented desktop command names the installed copy" "$_reg" "/.claude/bin/access-desktop-mcp.ts"
  # shellcheck disable=SC2086 # the documented flags, one word each
  OUT="$( cd "$PJ" && printf '%s\n' "$PING" | bun ${_reg% *} "$IC/bin/access-desktop-mcp.ts" 2>/dev/null )"
  t_eq "...the documented flags still serve" "{}" "$(printf '%s' "$OUT" | jq -c .result)"
  t_eq "...and run no preload" not "$(_ran)"
else echo "  skip: bun is not on PATH, so the preload cases did not run"; fi

t_section "installed: access.sh and access-desktop.sh read the lists shipped with them (harbor#1895)"
_cred="ghp_$(printf 'a%.0s' $(seq 1 36))"   # built at run time: no scanner flags this file
mkdir -p "$T_TMP/pv/access"; printf '# Access register\n\n## seen-value\n\n    kind: token\n    what: %s\n' "$_cred" > "$T_TMP/pv/access/register.md"
_installed_reads() { # <installed bin> -> sets _chk (access.sh check) and _opn (what the desktop helper is opened with)
  _chk="$(HARBOR_SCOPE_PRIVATE="$T_TMP/pv" sh "$1/access.sh" check 2>&1)"
  ST="$T_TMP/stubs"; mkdir -p "$ST" "$T_TMP/app"; rm -f "$T_TMP/open.args"
  printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/open.args"\nexit 1\n' "$T_TMP" > "$ST/open"
  printf '#!/bin/sh\nexit 1\n' > "$ST/nc"; chmod +x "$ST/open" "$ST/nc"
  PATH="$ST:$PATH" HARBOR_ACCESS_DESKTOP_APP="$T_TMP/app" HARBOR_ACCESS_DESKTOP_STATE="$T_TMP/desk" sh "$1/access-desktop.sh" ensure >/dev/null 2>&1
  _opn="$(cat "$T_TMP/open.args" 2>/dev/null)"
}
_installed_reads "$IC/bin"
t_has "access.sh judges a value by the installed shapes" "$_chk" "holds something shaped like a credential value"
t_has "the desktop helper gets the installed live-change words" "$_opn" "words=$IC/bin/contracts/live-change-words.txt"
t_has "...the installed bundle list" "$_opn" "bundles=$IC/bin/contracts/desktop-agent-bundles.txt"
t_has "...and the installed hosts" "$_opn" "hosts=$IC/bin/contracts/browser-agent-hosts.txt"
t_has "...and the installed list of blocked sites (harbor#1957)" "$_opn" "blocked=$IC/bin/contracts/browser-blocked-hosts.txt"

t_section "a fallback to the python loop says why, once, and keeps the directory (harbor#1895)"
printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"ping"}' | python3 -I "$X/access-chrome-mcp.py" >"$T_TMP/fb.out" 2>"$T_TMP/fb.err"
t_eq "no .ts beside it: one stderr line" 1 "$(grep -c . "$T_TMP/fb.err")"
t_has "...naming the reason" "$(cat "$T_TMP/fb.err")" "access-chrome-mcp.ts is missing"
t_eq "...and stdout stays the protocol" '{}' "$(jq -c .result "$T_TMP/fb.out")"
mkdir -p "$T_TMP/fb"; cp "$SRV" "$T_TMP/fb/"; : > "$T_TMP/fb/access-chrome-mcp.ts"
cat > "$T_TMP/fb.py" <<'PY'
import importlib.util, os, sys
spec = importlib.util.spec_from_file_location('m', sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.shutil.which = lambda *a, **k: None if sys.argv[2] == 'nobun' else '/nonexistent/bun'
before = os.getcwd(); m.exec_bun(); print('same' if os.getcwd() == before else 'moved ' + os.getcwd())
PY
for _m in nobun noexec; do
  _o="$(cd "$T_TMP" && python3 -I "$T_TMP/fb.py" "$T_TMP/fb/access-chrome-mcp.py" "$_m" 2>"$T_TMP/fb.err")"
  t_eq "$_m: the working directory is where it was" same "$_o"
  t_eq "$_m: one stderr line" 1 "$(grep -c . "$T_TMP/fb.err")"
  case "$_m" in nobun) t_has "...naming it" "$(cat "$T_TMP/fb.err")" "bun was not found" ;; *) t_has "...naming it" "$(cat "$T_TMP/fb.err")" "bun did not start" ;; esac
done
t_done
