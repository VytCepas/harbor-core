#!/usr/bin/env sh
# The live-change guard (harbor#1541): a label from contracts/live-change-words.txt is refused on click, and on Enter, Space
# and --submit when the focused control or its form's submit button carries one, on both routes: the MCP server against the
# fake daemon, the shell agent against the stub CLI. A refusal is proved by the call log, never by the message alone.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"

t_section "server: a commit label is refused on click, phrases and Lithuanian capitals included"
clean; : > "$CALLS"
t_eq "Save changes is refused" "exit 1" "$(mcp click e24)"
t_has "...naming the word" "$(txt)" "matches 'save'"
t_has "...with confirm_click as the way through" "$(txt)" 'mcp__harbor_chrome__confirm_click with args ["e24"]'
t_eq "Turn on is refused (a phrase)" "exit 1" "$(mcp click e25)"
t_has "...as the phrase" "$(txt)" "matches 'turn on'"
t_eq "ĮJUNGTI is refused (Į folds to į)" "exit 1" "$(mcp click e26)"
t_eq "none of them reached the daemon" 0 "$(n '^script click e2[456]\|^click e2[456]')"
t_eq "status text passes (Saved, Applied: whole words)" "exit 0" "$(mcp click e27)"
jq -n '{permissions: {ask: ["mcp__harbor_chrome__confirm_click"]}}' > "$SETF"
t_eq "confirm_click runs a Save" "exit 0" "$(mcp confirm_click e24)"
t_eq "...once" 1 "$(n '^script click e24')"

t_section "server: Enter, Space and --submit ask what they would commit"
clean; : > "$CALLS"; printf 'Publish' > "$CTL/submit_label"
t_eq "press Enter on a Publish button is refused" "exit 1" "$(mcp press Enter)"
t_has "...as a hand-off naming the label" "$(txt)" "hand-off: destructive press refused: 'Enter' would commit 'Publish', which matches 'publish'"
t_eq "...after the focus probe, raw" 1 "$(n '^probe submit \[raw\]')"
t_eq "...and the key never reached the daemon" 0 "$(n '^press')"
t_eq "Control+Enter is the same commit" "exit 1" "$(mcp press Control+Enter)"
t_eq "Space too" "exit 1" "$(mcp press Space)"
t_eq "keydown Enter too" "exit 1" "$(mcp keydown Enter)"
t_eq "type --submit too" "exit 1" "$(mcp type hello --submit)"
t_eq "fill --submit too" "exit 1" "$(mcp fill e9 x --submit)"
t_eq "...probing its ref" 1 "$(n '^probe submit e9 \[raw\]')"
t_eq "fill --submit on a selector is refused (no label to check)" "exit 1" "$(mcp fill 'text=Name' x --submit)"
t_eq "inside steps too" "exit 1" "$(steps() { _r="$(printf '%s\n' "$(jq -cn '{jsonrpc:"2.0",id:9,method:"tools/call",params:{name:"steps",arguments:{steps:[{verb:"press",args:["Enter"]}]}}}')" | envs bun "$SRV" 2>&1)"; [ "$(printf '%s' "$_r" | jq -r .result.isError)" = false ] && echo "exit 0" || echo "exit 1"; }; steps)"
t_eq "none of those reached the daemon" 0 "$(n '^press\|^keydown\|^type\|^fill')"
: > "$CALLS"; printf 'Search' > "$CTL/submit_label"
t_eq "Enter on a Search form goes through" "exit 0" "$(mcp press Enter)"
t_eq "...to the daemon" 1 "$(n '^press Enter')"
t_eq "fill --submit on it goes through" "exit 0" "$(mcp fill e9 x --submit)"
: > "$CALLS"
t_eq "a letter key is not probed" "exit 0" "$(mcp press a)"
t_eq "...no probe ran" 0 "$(n '^probe submit')"
t_eq "plain fill is not probed" "exit 0" "$(mcp fill e9 x)"
t_eq "...no probe ran" 0 "$(n '^probe submit')"
: > "$CTL/submit_fail"; : > "$CALLS"
t_eq "a probe that cannot answer refuses" "exit 1" "$(mcp press Enter)"
t_eq "...and the key never went" 0 "$(n '^press')"
clean

t_section "server: the same keys by another name: a raw line break, a chord, keyup, a typed character (harbor#1913)"
_cr="$(printf '\r')"; _nl='
'
clean; : > "$CALLS"; printf 'Publish' > "$CTL/submit_label"; printf 'Publish' > "$CTL/own_label"
no() { t_eq "$1 is refused" "exit 1" "$(shift; mcp "$@")"; t_has "...as that" "$(txt)" "$1 would commit 'Publish', which matches 'publish'"; }
no "a line break" press "$_cr"; no "a line break" press "$_nl"; no "a line break" keydown "$_cr"; no "a line break" press "Shift+$_cr"
no "'Enter+a'" press Enter+a; no "' +a'" press ' +a'
no "'Space'" keyup Space; no "' '" keyup ' '; no "'Enter'" keyup Enter
no "a typed line break" type "a${_nl}b"; no "a typed line break" type "$_cr"; no "a typed space" type ' '; no "a typed space" type 'a b'
t_has "...with fill, which presses no key, as a way" "$(txt)" "fill <ref> <text>"
no "a typed line break" type "$_nl"; t_has "...for a line break too" "$(txt)" "fill <ref> <text>"
no "'NumpadEnter'" press NumpadEnter; t_hasnt "...a pressed key is offered no fill" "$(txt)" "fill <ref> <text>"
t_eq "none of them reached the daemon" 0 "$(n '^press\|^key\|^type')"
printf 'Publish \033[2J\007now' > "$CTL/submit_label"
t_eq "a label with control characters is refused" "exit 1" "$(mcp press Enter)"
t_has "...printed without them (harbor#1913)" "$(txt)" "would commit 'Publish  [2J now'"
printf 'Search' > "$CTL/submit_label"; printf 'Search' > "$CTL/own_label"; : > "$CALLS"
for _k in "$_cr" "$_nl" Enter+a; do t_eq "on Search it goes through" "exit 0" "$(mcp press "$_k")"; done
t_eq "...keyup Space too" "exit 0" "$(mcp keyup Space)"
t_eq "...a typed line break too" "exit 0" "$(mcp type "a${_nl}b")"
t_eq "...a typed space too" "exit 0" "$(mcp type 'a b')"
t_eq "...all six to the daemon" 6 "$(n '^press\|^keyup\|^type')"
printf 'Save' > "$CTL/submit_label"; : > "$CTL/own_label"; : > "$CALLS"
t_eq "typing words in a field passes, though its form has a Save" "exit 0" "$(mcp type 'two words')"
t_eq "...asked of the focused control alone" "1 0" "$(n '^probe space \[raw\]') $(n '^probe submit')"
t_eq "...while a line break there is Enter: refused" "exit 1" "$(mcp type "two${_nl}lines")"
: > "$CALLS"
t_eq "a word with no space is not probed" "exit 0" "$(mcp type word)"
t_eq "...nor the names of keys as text" "exit 0" "$(mcp type Enter)"
t_eq "...nor another key's keyup or chord" "exit 0 exit 0" "$(mcp keyup a) $(mcp press Control+a)"
t_eq "...no probe ran" 0 "$(n '^probe')"
: > "$CTL/submit_fail"; : > "$CALLS"
t_eq "a space whose probe cannot answer refuses" "exit 1" "$(mcp type 'a b')"
t_eq "...and never went" 0 "$(n '^type')"
clean

t_section "the space-focus probe, run on a page: the focused control alone"
cat > "$T_TMP/probe.ts" <<'EOF'
import * as fs from 'node:fs';
const fn = (k: string) => (0, eval)(fs.readFileSync(process.argv[2], 'utf8').split('\n').find((l) => l.startsWith(k + '\t'))!.slice(k.length + 1));
const el = (tagName: string, innerText: string, form: unknown) => ({ tagName, innerText, type: '', value: '', form, getAttribute: () => null, closest: () => form, matches: (s: string) => s.split(', ').includes(tagName.toLowerCase()) });
const save = el('BUTTON', 'Save  now', null), form = { querySelectorAll: () => [save] };
for (const e of [el('INPUT', '', form), save, null]) { (globalThis as any).document = { activeElement: e, body: {}, documentElement: {} }; console.log(`${fn('space-focus')()}|${fn('submit-focus')()}`); }
EOF
t_eq "a field is no control (its form's Save is Enter's); a button is its own label; no focus is nothing" "|Save now Save now|Save now |" "$(bun "$T_TMP/probe.ts" "$T_ROOT/contracts/browser-script.tsv" | tr '\n' ' ' | sed 's/ $//')"

t_section "server: a missing list refuses every guarded verb, and the guard line can fail"
mv "$X/contracts/live-change-words.txt" "$T_TMP/lcw.keep"; : > "$CALLS"
t_eq "an ordinary click is refused with no list" "exit 1" "$(mcp click e3)"
t_has "...naming the file" "$(txt)" "contracts/live-change-words.txt is missing or empty"
printf 'Search' > "$CTL/submit_label"
t_eq "Enter is refused with no list" "exit 1" "$(mcp press Enter)"
t_eq "nothing reached the daemon" 0 "$(n '^script click\|^press')"
mv "$T_TMP/lcw.keep" "$X/contracts/live-change-words.txt"; clean
mkdir -p "$T_TMP/lmut/bin" "$T_TMP/lmut/contracts"; cp "$X/bin/access-chrome-mcp.seams.json" "$X/bin/access-chrome-read.ts" "$X/bin/access-browser-agent.sh" "$X/bin/scope-roots.sh" "$X/bin/access-redact.sh" "$X/bin/library-log.sh" "$X/bin/admission-egress.sh" "$T_TMP/lmut/bin/"; cp "$X/contracts/"* "$T_TMP/lmut/contracts/"
sed 's/^  await submitGuard(c, S, wd, verb, args);$/  \/\/ removed/' "$SRV" > "$T_TMP/lmut/bin/access-chrome-mcp.ts"
t_eq "CONTROL: the mutant differs from the server" yes "$(cmp -s "$SRV" "$T_TMP/lmut/bin/access-chrome-mcp.ts" || echo yes)"
_old="$SRV"; SRV="$T_TMP/lmut/bin/access-chrome-mcp.ts"; printf 'Publish' > "$CTL/submit_label"; : > "$CALLS"
t_eq "without the submit guard, Enter on Publish goes through" "exit 0" "$(mcp press Enter)"
printf 'Publish' > "$CTL/own_label"
mut() { # <what> <sed script> <verb> <arg> — one judgement removed lets its key through
  sed "$2" "$_old" > "$SRV"; t_eq "CONTROL: the mutant differs ($1)" yes "$(cmp -s "$_old" "$SRV" || echo yes)"
  t_eq "without $1 it goes through" "exit 0" "$(mcp "$3" "$4")"
}
mut "the raw line break" 's/|Space|\[ \\r\\n\])/|Space|[ ])/' press "$_cr"
mut "the chord's other parts" '/^const SUBMIT_KEY/s/(?:\\+|\$)/$/' press Enter+a
mut "keyup" "s/^  if (\\['press', 'keydown', 'keyup'\\].includes(verb)) { if (!SUBMIT/  if (['press', 'keydown'].includes(verb)) { if (!SUBMIT/" keyup Space
mut "the typed line break" "s/by = 'a typed line break';/return;/" type "$_nl"
mut "the typed space" "s/{ by = 'a typed space'; row = 'space-focus'; }/return;/" type 'a b'
SRV="$_old"; clean

t_section "server: a Copy click with no window is refused: that Chrome's clipboard is not the operator's (2026-11-23)"
cat >> "$SNAP" <<'EOF'
  - button "Copy & Close" [ref=e28] [box=8,230,80,20]
  - button "Copy API key \"Example API\" to clipboard" [ref=e29] [box=100,230,80,20]
  - button "Copy campaign" [ref=e30] [box=200,230,80,20]
  - button "Copy token" [ref=e33] [box=300,230,80,20]
  - button "Paste from clipboard" [ref=e34] [box=400,230,80,20]
EOF
mkdir -p "$WD"; rm -f "$WD/.shown"; : > "$WD/.agent"; : > "$CALLS"
t_eq "Copy & Close (RTB House) is refused in the headless agent Chrome" "exit 1" "$(mcp click e28)"
t_has "...naming the label" "$(txt)" "copy click refused: 'button \"Copy & Close\"' (e28)"
t_has "...and the intake verb as the way" "$(txt)" "use harbor chrome intake e28 rotate <id>"
t_eq "Copy API key ... to clipboard (a partner UI, measured) is refused" "exit 1" "$(mcp click e29)"
t_eq "...by name too" "exit 1" "$(mcp click '--text=Copy & Close')"
t_eq "...and past confirm_click: a confirm reaches no clipboard" "exit 1" "$(mcp confirm_click e28)"
t_eq "none of them reached the daemon" 0 "$(n 'click e2[89]')"
t_eq "Copy campaign passes headless: a duplicate, not a copy" "exit 0" "$(mcp click e30)"
t_eq "Copy token, naming no clipboard, is refused" "exit 1" "$(mcp click e33)"
t_eq "Paste from clipboard passes headless: it copies nothing" "exit 0" "$(mcp click e34)"
cp "$CTL/submit_label" "$T_TMP/sl0" 2>/dev/null || rm -f "$T_TMP/sl0"; printf 'Copy & Close' > "$CTL/submit_label"; : > "$CALLS"
t_eq "Enter on a focused Copy & Close is refused headless" "exit 1" "$(mcp press Enter)"
t_has "...as a copy key" "$(txt)" "copy key refused"
t_eq "...and never reached the daemon" 0 "$(n 'press Enter')"
printf 'Copy & Close' > "$CTL/own_label"
for _v in "keyup Space:'Space'" "type  :a typed space" "type $_nl:a typed line break"; do
  _w="${_v%%:*}"; t_eq "${_v#*:} on it is refused too" "exit 1" "$(mcp "${_w%% *}" "${_w#* }")"
  t_has "...as a copy key" "$(txt)" "copy key refused: ${_v#*:} on"
done
t_eq "...and none reached the daemon" 0 "$(n '^keyup\|^type')"; rm -f "$CTL/own_label"
if [ -e "$T_TMP/sl0" ]; then mv "$T_TMP/sl0" "$CTL/submit_label"; else rm -f "$CTL/submit_label"; fi
rm -f "$WD/.agent"; : > "$WD/.headless"
t_eq "the headless lane refuses it too" "exit 1" "$(mcp click e28)"
t_has "...as the copy click" "$(txt)" "copy click refused"
rm -f "$WD/.headless"; : > "$CALLS"
t_eq "the operator's Chrome is not refused" "exit 0" "$(mcp click e28)"
t_eq "...the click reached the daemon" 1 "$(n '^script click e28')"
: > "$WD/.agent"; : > "$WD/.shown"; : > "$CALLS"
t_eq "after attach --show (.shown) the same click passes" "exit 0" "$(mcp click e28)"
t_eq "...and the clipboard one" "exit 0" "$(mcp click e29)"
t_eq "...both reaching the daemon" 2 "$(n '^script click e2[89]')"
rm -f "$WD/.shown"; : > "$CALLS"
t_eq "intake is the shell agent's: the value never passes through this server" "exit 0" "$(mcp intake e28 rotate rtbhouse-api-analytics)"
t_has "...its args reach the agent as a list" "$(txt)" "$(printf 'arg=intake\narg=e28\narg=rotate\narg=rtbhouse-api-analytics')"
t_has "...as an agent's call" "$(txt)" "enforce=1"
_sys=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
t_has "...with the server's own folder last on PATH, where a key's test finds its tool (harbor#1969)" "$(txt)" "path=$_sys:$(CDPATH='' cd -- "$X/bin" && pwd -P) private="
t_eq "...and the server sent the daemon nothing" 0 "$(grep -c . "$CALLS")"
sed 's/ \&\& noWindow(wd) \&\& copyClick(lab)) refuse(/ \&\& false) refuse(/' "$SRV" > "$T_TMP/lmut/bin/access-chrome-mcp.ts"
t_eq "CONTROL: the copy mutant differs from the server" yes "$(cmp -s "$SRV" "$T_TMP/lmut/bin/access-chrome-mcp.ts" || echo yes)"
_old="$SRV"; SRV="$T_TMP/lmut/bin/access-chrome-mcp.ts"; : > "$CALLS"
t_eq "without the copy guard, Copy & Close goes through headless" "exit 0" "$(mcp click e28)"
SRV="$_old"; rm -f "$WD/.agent"; clean

t_section "shell agent: the same list and the same probe"
AGENT="$T_ROOT/bin/access-browser-agent.sh"; CALLS="$T_TMP/calls"; : > "$CALLS"
t_eq "Save changes is refused" "exit 1" "$(ag click e24)"
t_has "...naming the word" "$(out)" "matches 'save'"
t_eq "Turn on is refused" "exit 1" "$(ag click e25)"
t_eq "ĮJUNGTI is refused" "exit 1" "$(ag click e26)"
t_eq "status text passes" "exit 0" "$(ag click e27)"
t_eq "press Enter on Publish is refused" "exit 1" "$(STUB_SUBMIT_LABEL=Publish; export STUB_SUBMIT_LABEL; ag press Enter)"
t_has "...naming the label" "$(out)" "'Enter' would commit 'Publish', which matches 'publish'"
t_eq "fill --submit on Save is refused" "exit 1" "$(STUB_SUBMIT_LABEL='Save'; export STUB_SUBMIT_LABEL; ag fill e9 x --submit)"
t_eq "the Enter never reached the CLI" 0 "$(called ' press Enter')"
t_eq "...nor the fill" 0 "$(called ' fill e9')"
t_eq "Enter on Search goes through" "exit 0" "$(STUB_SUBMIT_LABEL=Search; export STUB_SUBMIT_LABEL; ag press Enter)"
t_eq "...to the CLI" 1 "$(called ' press Enter')"
t_eq "a probe that cannot answer refuses" "exit 1" "$(STUB_SUBMIT_FAIL=1; export STUB_SUBMIT_FAIL; ag press Enter)"
: > "$CALLS"; STUB_SUBMIT_LABEL=Publish; STUB_OWN_LABEL=Publish; export STUB_SUBMIT_LABEL STUB_OWN_LABEL
ano() { t_eq "$1 is refused" "exit 1" "$(shift; ag "$@")"; t_has "...as that" "$(out)" "$1 would commit 'Publish', which matches 'publish'"; }
ano "a line break" press "$_cr"; ano "a line break" press "$_nl"; ano "a line break" keydown "$_cr"; ano "a line break" press "Shift+$_cr"
ano "'Enter+a'" press Enter+a; ano "'Space'" keyup Space; ano "' '" keyup ' '
ano "a typed line break" type "a${_nl}b"; ano "a typed space" type ' '; ano "a typed space" type 'a b'
t_has "...with fill as a way" "$(out)" "fill <ref> <text>"
ano "a typed line break" type "$_nl"; t_has "...for a line break too" "$(out)" "fill <ref> <text>"
ano "'NumpadEnter'" press NumpadEnter; t_hasnt "...a pressed key is offered no fill" "$(out)" "fill <ref> <text>"
STUB_SUBMIT_LABEL='Publish \u001b[2J\u0007now'
t_eq "a label with control characters is refused" "exit 1" "$(ag press Enter)"
t_has "...printed without them (harbor#1913)" "$(out)" "would commit 'Publish [2J now'"
STUB_SUBMIT_LABEL='Copy & Close'; STUB_OWN_LABEL='Copy & Close'; mkdir -p "$WD"; : > "$WD/.agent"; rm -f "$WD/.shown"
for _v in "keyup Space:'Space'" "type  :a typed space" "type $_nl:a typed line break"; do
  _w="${_v%%:*}"; t_eq "${_v#*:} on a focused Copy is refused headless" "exit 1" "$(ag "${_w%% *}" "${_w#* }")"
  t_has "...as a copy key" "$(out)" "copy key refused: ${_v#*:} on"
done
rm -f "$WD/.agent"
t_eq "none of them reached the CLI" 0 "$(called ' press \| keydown \| keyup \| type ')"
STUB_SUBMIT_LABEL=Search; STUB_OWN_LABEL=Search
t_eq "on Search each goes through" "exit 0 exit 0 exit 0 exit 0" "$(ag press "$_cr") $(ag keyup Space) $(ag type "a${_nl}b") $(ag type 'a b')"
STUB_SUBMIT_LABEL=Save; STUB_OWN_LABEL=
t_eq "typing words in a field passes, though its form has a Save" "exit 0" "$(ag type 'two words')"
t_eq "another key's keyup and a chord are not judged" "exit 0 exit 0" "$(ag keyup a) $(ag press Control+a)"
unset STUB_SUBMIT_LABEL STUB_OWN_LABEL
M="$T_TMP/agmut"; mkdir -p "$M/bin" "$M/contracts"; cp "$AGENT" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/access-redact.sh" "$T_ROOT/bin/admission-egress.sh" "$M/bin/"; cp "$T_ROOT/contracts/browser-agent-hosts.txt" "$T_ROOT/contracts/browser-blocked-hosts.txt" "$T_ROOT/contracts/human-check-words.txt" "$T_ROOT/contracts/browser-script.tsv" "$M/contracts/"
_oa="$AGENT"; AGENT="$M/bin/access-browser-agent.sh"
t_eq "with no list the shell agent refuses an ordinary click" "exit 1" "$(ag click e3)"
t_has "...naming the file" "$(out)" "contracts/live-change-words.txt is missing or empty"
cp "$T_ROOT/contracts/live-change-words.txt" "$M/contracts/"
sed 's/^    case "$VERB" in press|keydown|keyup|type|fill) _submit_guard "$@" ;; esac$/    : removed/' "$_oa" > "$M/bin/access-browser-agent.sh"
t_eq "CONTROL: the shell mutant differs" yes "$(cmp -s "$_oa" "$M/bin/access-browser-agent.sh" || echo yes)"
t_eq "without the submit guard, the shell agent sends Enter on Publish" "exit 0" "$(STUB_SUBMIT_LABEL=Publish; export STUB_SUBMIT_LABEL; ag press Enter)"
STUB_SUBMIT_LABEL=Publish; STUB_OWN_LABEL=Publish; export STUB_SUBMIT_LABEL STUB_OWN_LABEL
amut() { # <what> <sed script> <verb> <arg>
  sed "$2" "$_oa" > "$AGENT"; t_eq "CONTROL: the shell mutant differs ($1)" yes "$(cmp -s "$_oa" "$AGENT" || echo yes)"
  t_eq "without $1 the shell agent sends it" "exit 0" "$(ag "$3" "$4")"
}
amut "the raw line break" 's/^  if _has_break "$1"; then return 0; fi$/  :/' press "$_cr"
amut "the chord's other parts" 's/\*+Enter+\*|/*+Enter+|/' press Enter+a
amut "keyup" 's/^    case "$VERB" in press|keydown|keyup|type|fill) _submit_guard/    case "$VERB" in press|keydown|type|fill) _submit_guard/' keyup Space
amut "the typed line break" "s/_sw='a typed line break'\$/return 0/" type "$_nl"
amut "the typed space" "s/_sw='a typed space'; _sn=space-focus ;;/return 0 ;;/" type 'a b'
unset STUB_SUBMIT_LABEL STUB_OWN_LABEL
AGENT="$_oa"
t_done
