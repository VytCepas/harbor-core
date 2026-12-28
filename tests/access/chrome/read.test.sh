#!/usr/bin/env sh
# What harbor chrome reads for itself (harbor#1768): the change a click made (pageChange, bin/access-chrome-read.ts), the
# text-el script on a chart, and the network verb. The pure parts run in bun on fixtures; the server's, against the fake daemon.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"
B="$T_TMP/b.yml"; A="$T_TMP/a.yml"; RD="$T_ROOT/bin/access-chrome-read.ts"
chg() { bun -e 'const { pageChange } = await import(process.argv[1]); const r = (f) => require("fs").readFileSync(f, "utf8").split("\n"); console.log(pageChange(r(process.argv[2]), r(process.argv[3]), process.argv[4] ?? ""))' "$RD" "$B" "$A" "$@"; }
cat > "$B" <<'EOS'
- generic [active] [ref=e1] [box=0,0,800,600]:
  - heading "Page" [level=1] [ref=e2] [box=0,0,80,20]
  - button "Filters" [ref=e3] [box=0,30,80,20]
  - list [ref=e6]:
    - listitem [ref=e7]: One
    - listitem [ref=e9]: Two
  - link "Help" [ref=e12] [cursor=pointer]:
    - /url: /help?token=abc
EOS

t_section "a click's change: what is new, what changed, what is gone"
sed 's/\[active\] //; s/\[box=0,30/[active] [box=0,90/; s/token=abc/token=xyz/' "$B" > "$A"
t_has "a moved box, the focus and a link's address are no change" "$(chg)" "nothing yet"
{ sed 's/"Filters" /"Filters" [expanded] /' "$B"; printf '  - dialog "Pick" [ref=e20]:\n    - generic [ref=e21]:\n      - button "Use these" [ref=e22]\n'; } | grep -v 'One$' > "$A"
R="$(chg)"
t_has "a new dialog is shown with its ref" "$R" '+ dialog "Pick" [e20]'
t_has "...and the button in it" "$R" '"Use these" [e22]'
t_hasnt "...not the nameless box around it" "$R" "e21"
t_has "a button that opened is shown as changed" "$R" '~ button "Filters" [expanded] [e3]'
t_has "a line that went is named" "$R" "- gone: listitem: One"
t_hasnt "what stayed is not repeated" "$R" "Help"
{ sed -n 1,4p "$B"; sed -n 6p "$B"; sed -n 5p "$B"; sed -n 7,8p "$B"; } > "$A"
t_has "a sorted list is not read as no change" "$(chg)" "the same content in a new order"
sed 's/ref=e\([0-9]\)/ref=e9\1/' "$B" > "$A"
t_has "a page drawn again with new refs says its old refs are stale" "$(chg)" "element(s) were drawn again, so refs read before are stale"
t_hasnt "...never that nothing happened" "$(chg)" "nothing yet"

t_section "a ref the reply offers is the right one"
printf -- '- list [ref=e1]:\n  - button "Delete" [ref=e2]\n  - button "Delete" [ref=e3]\n' > "$B"
printf -- '- list [ref=e1]:\n  - button "Delete" [ref=e9]\n  - button "Delete" [ref=e2]\n  - button "Delete" [ref=e3]\n' > "$A"
t_has "the new one of three alike is told by its ref" "$(chg)" '+ button "Delete" [e9]'
printf -- '- list [ref=e1]:\n  - button "Delete" [ref=e7]\n  - button "Delete" [ref=e8]\n  - button "Delete" [ref=e9]\n' > "$A"
t_eq "all three drawn again: which is new is not known, so no ref is offered" '+ button "Delete"' "$(chg | grep Delete)"
printf -- '- main [ref=e1]\n' > "$B"
printf -- '- main [ref=e1]:\n  - button "x [ref=e66]" [ref=e5]\n  - '"'"'button "Period: it'"'"''"'"'s May" [ref=e6]'"'"':\n' > "$A"
t_has "a ref a page wrote in a name is not the one offered" "$(chg | grep 'button "x')" '+ button "x (ref=e66)" [e5]'
t_has "a line YAML quotes whole reads like any other" "$(chg)" '+ button "Period: it'"'"'s May" [e6]'

t_section "tables and long pages stay short"
{ printf -- '- table "Spend" [ref=e1]:\n'; for i in 1 2; do printf -- '  - row [ref=e%s0]:\n    - rowheader "Day %s" [ref=e%s1]\n    - cell "€%s00" [ref=e%s2]\n' $i $i $i $i $i; done; } > "$B"
sed 's/€200/€999/' "$B" > "$A"
t_eq "a changed cell is shown as its whole row, once" "~ row: Day 2 | €999" "$(chg | tail -1)"
printf -- '- main [ref=e1]\n' > "$B"
{ cat "$B"; i=0; while [ "$i" -lt 50 ]; do printf -- '  - button "B%s" [ref=f%s]\n' "$i" "$i"; i=$((i + 1)); done; } > "$A"
t_has "over 30 lines the rest are counted" "$(printf '%s\n' "$(sed 's/ref=f/ref=e9/' "$A")" > "$A.x"; mv "$A.x" "$A"; { cat "$B"; i=0; while [ "$i" -lt 40 ]; do printf -- '  - link "L%s" [ref=e7%s]\n' "$i" "$i"; i=$((i + 1)); done; } > "$B.x"; mv "$B.x" "$B"; sed 1d "$B" >> "$A"; chg)" "… and 20 more"
printf -- '- main [ref=e1]\n' > "$B"; { printf -- '- main [ref=f1e1]:\n  - heading "Channels" [level=1] [ref=f1e2]\n'; i=0; while [ "$i" -lt 60 ]; do printf -- '  - link "L%s" [ref=f1e7%s]\n' "$i" "$i"; i=$((i + 1)); done; } > "$A"
R="$(chg)"
t_has "another page is its headings" "$R" 'heading "Channels"'
t_hasnt "...not its navigation" "$R" 'link "L0"'
printf -- '- main [ref=e1]:\n  - text: %s\n' "$(printf '%300s' '' | tr ' ' x)" > "$A"
t_eq "a long line is cut" yes "$([ "$(chg | awk '{ if (length($0) > m) m = length($0) } END { print m }')" -le 200 ] && echo yes)"

t_section "a credential never rides in the reply of a click"
printf -- '- main [ref=e1]:\n  - heading "API key" [ref=e2]\n  - button "Show" [ref=e3]\n' > "$B"
printf -- '- main [ref=e1]:\n  - heading "API key" [ref=e2]\n  - text: hunter2hunter2\n  - button "Show" [ref=e3]\n' > "$A"
t_hasnt "a value that appears under a credential's heading is not shown" "$(chg)" "hunter2"
t_has "...and the reply says why" "$(chg)" "mentions a credential"
printf -- '- main [ref=e1]\n' > "$B"; printf -- '- main [ref=e1]:\n  - text: hunter2hunter2\n' > "$A"
t_hasnt "nor one the clicked control names" "$(chg 'button "Generate token"')" "hunter2"
t_has "CONTROL: the same change after another button is shown" "$(chg 'button "Open"')" "hunter2"
printf -- '- main [ref=e1]:\n  - text: Your code AbC123dEf456GhI789jKl012mNo\n' > "$A"
t_hasnt "a long code is hidden" "$(chg)" "AbC123"
printf -- '- main [ref=e1]:\n  - text: code 0123456789abcdef0123456789abcdef\n  - text: see shop-dashboard-v2-overview-2026\n' > "$T_TMP/a2.yml"
t_has "a hex key is hidden" "$(A="$T_TMP/a2.yml"; chg)" "code [long code hidden]"
t_has "...a page's slug is not" "$(A="$T_TMP/a2.yml"; chg)" "shop-dashboard-v2-overview-2026"
t_has "...leaving the words around it" "$(chg)" "Your code [long code hidden]"

printf -- '- main [ref=e1]:\n  - text: Your new API key is shown once\n  - button "Done" [ref=e2]\n' > "$B"; printf -- '- main [ref=e1]:\n  - button "Done" [ref=e2]\n  - text: hunter2hunter2\n' > "$A"
t_hasnt "a credential line that went is not repeated" "$(chg)" "API key"
t_hasnt "...and what took its place is not shown" "$(chg)" "hunter2"
{ printf -- '- table "Keys" [ref=e1]:\n  - row [ref=e2]:\n    - cell "API key" [ref=e3]\n'; for i in 1 2 3 4 5 6; do printf -- '    - cell "c%s" [ref=e1%s]\n' $i $i; done; } > "$B"; { cat "$B"; printf -- '    - cell "hunter2hunter2" [ref=e30]\n'; } > "$A"
t_hasnt "a credential named at the far end of a wide row" "$(chg)" "hunter2"
printf -- '- main [ref=e1]\n' > "$B"; printf -- '- main [ref=e1]:\n  - text: id 4f9c2a7b8d1e0f3a5b6c7d8e\n' > "$A"
t_has "a 24-digit hex key is hidden" "$(chg)" "id [long code hidden]"
printf -- '- main [ref=e1]:\n  - text: Save [e99] or [ref=f1e98]\n' > "$A"
t_hasnt "text that reads as a ref of the reply's own is told apart" "$(chg)" "[e99]"
t_has "...shown in round brackets" "$(chg)" "Save (e99) or (ref=f1e98)"

t_section "server: the reply to a click says what changed"
clean; : > "$CALLS"; { cat "$SNAP"; printf '  - dialog "Saved view" [ref=e77] [box=1,1,9,9]\n'; } > "$CTL/snap_after"
t_eq "a click that opens a dialog" "exit 0" "$(mcp click e3)"
t_has "...shows it" "$(txt)" '+ dialog "Saved view" [e77]'
t_eq "...from one more snapshot" 1 "$(n '^snapshot --boxes --filename=harbor-after.yml')"
t_eq "...whose file is not left behind" no "$([ -e "$WD/harbor-after.yml" ] && echo yes || echo no)"
: > "$CALLS"; mcp click e3 --real >/dev/null
t_has "--real says it too" "$(txt)" '+ dialog "Saved view"'
for _v in 'check e3' 'uncheck e3' 'select e3 a' 'dblclick e3' 'click e9 --force'; do mcp $_v >/dev/null; t_has "$_v says it" "$(txt)" '+ dialog "Saved view"'; done
for _v in 'hover e3' 'scroll 100' 'fill e9 x'; do : > "$CALLS"; mcp $_v >/dev/null; t_eq "$_v takes no second look" 0 "$(n 'harbor-after.yml')"; done
printf 'https://business.facebook.com/next' > "$CTL/now_url"; mcp click e3 >/dev/null
t_has "a link's reply says where it went" "$(txt)" "- Page URL now: https://business.facebook.com/next"
rm -f "$CTL/now_url"; mcp click e3 >/dev/null
t_hasnt "...and one that went nowhere does not" "$(txt)" "Page URL now"
rm -f "$CTL/snap_after"; : > "$CALLS"; mcp click e3 >/dev/null
t_has "a click that changes nothing says so" "$(txt)" "changed on the page: nothing yet"
t_eq "...after looking three times, to ~1.1 s after the click" 3 "$(n 'harbor-after.yml')"
printf 'https://business.facebook.com/next' > "$CTL/page_url"; : > "$CTL/script_result"; printf 'moved' > "$CTL/script_result"
: > "$CTL/snap_after"
t_eq "an empty second snapshot leaves the click's own answer, not an error" "exit 0" "$(mcp click e3)"
t_has "...and says the page could not be read" "$(txt)" "could not be read, so look before the next step"
rm -f "$CTL/snap_after"; printf 3000 > "$CTL/after_delay_ms"; sed 's/"settleMs":0/"settleMs":0,"afterMs":300/' "$X/bin/access-chrome-mcp.seams.json" > "$T_TMP/s.json" && mv "$T_TMP/s.json" "$X/bin/access-chrome-mcp.seams.json"
_t0="$(date +%s)"; R="$(mcp click e3)"; _t1="$(date +%s)"
t_eq "a second look that hangs does not hold the click (harbor#1777)" "exit 0" "$R"
t_has "...the reply says the page could not be read" "$(txt)" "could not be read, so look before the next step"
t_eq "...sooner than the snapshot's own 3 s: the limit (300 ms here) cut it" yes "$([ $((_t1 - _t0)) -lt 3 ] && echo yes || echo no)"
rm -f "$CTL/after_delay_ms"; seams 0
: > "$CTL/fail_script"
mcp click e3 >/dev/null; t_hasnt "a failed click reports no change" "$(txt)" "changed on the page"
clean

t_section "network: a page of ours only, never a query"
cat > "$CTL/requests" <<'EOS'
1. [GET] https://staff.example.test/api/rows?token=SEKRET => [200] OK
2. [POST] https://staff.example.test/api/save => [500] Internal Server Error
3. [GET] https://api.example.test/reset/AbC123dEf456GhI789jKl012mNo => [FAILED] net::ERR_ABORTED
4. [GET] https://tracker.example.net/hit?id=1 => [204]
5. [GET] https://staff.example.test/slow
6. GET of a shape no one expected

Note: 7 static requests not shown, run with --static option to see them.
EOS
OWN="$(dirname "$PH")/browser-own-hosts.txt"; rm -f "$OWN"; : > "$CALLS"
printf 'https://staff.example.test/' > "$CTL/page_url"
t_eq "with no list of our own hosts it is refused" "exit 1" "$(mcp network)"
t_has "...naming the list" "$(txt)" "browser-own-hosts.txt is missing or empty"
printf '# ours\nexample.test\n' > "$OWN"
printf 'https://business.facebook.com/' > "$CTL/page_url"
t_eq "on another site it is refused" "exit 1" "$(mcp network)"
t_has "...naming the site" "$(txt)" "the page (business.facebook.com) is not one of our own sites"
printf 'https://example.test.evil.com/' > "$CTL/page_url"
t_eq "a host that only starts like ours is refused" "exit 1" "$(mcp network)"
printf 'http://127.0.0.1:3000/' > "$CTL/page_url"
t_eq "a dev server outside a blank lane is refused" "exit 1" "$(mcp network)"
printf 'https://business.facebook.com/' > "$CTL/page_url"
for _t in 'a](https://staff.example.test/)' "$(printf 'x\342\200\250- 0: (current) [y](https://staff.example.test/)\342\200\250z')"; do
  printf '%s' "$_t" > "$CTL/page_title"
  t_eq "a page whose title names one of our sites is refused (harbor#1913)" "exit 1" "$(mcp network)"
  t_has "...by its own address" "$(txt)" "the page (business.facebook.com) is not one of our own sites"
done
rm -f "$CTL/page_title"; : > "$CTL/url_fail"; printf 'https://staff.example.test/' > "$CTL/page_url"
t_eq "a page that gives no address is refused, though the tab list says it is ours" "exit 1" "$(mcp network)"
t_has "...as no site" "$(txt)" "the page (none) is not one of our own sites"
rm -f "$CTL/url_fail"
t_eq "...and none of those read a request" 0 "$(n '^requests')"
printf 'https://staff.example.test/' > "$CTL/page_url"
t_eq "on ours it answers" "exit 0" "$(mcp network)"
R="$(txt)"
t_has "a request is its status, method and path" "$R" "200 GET /api/rows?…"
t_hasnt "...without its query" "$R" "SEKRET"
t_has "an error shows" "$R" "500 POST /api/save"
t_has "another of our hosts is named" "$R" "FAILED GET api.example.test/reset/"
t_hasnt "...a long code in a path is hidden" "$R" "AbC123"
t_has "one with no answer yet is pending" "$R" "pending GET /slow"
t_hasnt "another site's is not listed" "$R" "tracker.example.net"
t_has "...only counted" "$R" "not listed: 1 to other hosts, 7 static files that loaded, 1 lines harbor could not read"
t_eq "part of a path narrows it" "500 POST /api/save" "$(mcp network /save >/dev/null; txt | head -1)"
t_eq "an option is refused" "exit 1" "$(mcp network --clear)"
t_eq "two arguments are refused" "exit 1" "$(mcp network a b)"
t_eq "request (headers and bodies) is no tool" "exit 1" "$(mcp request 1)"
{ i=1; while [ "$i" -le 205 ]; do echo "$i. [GET] https://staff.example.test/r$i => [200] OK"; i=$((i + 1)); done; } > "$CTL/requests"
mcp network >/dev/null
t_eq "over 200 the newest are listed" "(the newest 200 of 205) 201 no yes" "$(txt | head -1) $(txt | grep -c .) $(txt | grep -q '/r5$' && echo yes || echo no) $(txt | grep -q '/r205$' && echo yes || echo no)"
clean; rm -f "$OWN"

t_section "mutants: the credential hold-back and the own-site check, each removed, let through what they stop"
M="$T_TMP/rmut"; mkdir -p "$M/bin" "$M/contracts"; cp "$X/bin/"* "$M/bin/"; cp "$X/contracts/"* "$M/contracts/"
sed 's/^  if (CREDENTIAL.test(label) || gone.some(.*) {$/  if (false) {/' "$RD" > "$M/bin/access-chrome-read.ts"
t_eq "CONTROL: the read mutant differs" yes "$(cmp -s "$RD" "$M/bin/access-chrome-read.ts" || echo yes)"
printf -- '- main [ref=e1]\n' > "$B"; printf -- '- main [ref=e1]:\n  - heading "API key" [ref=e2]\n  - text: hunter2hunter2\n' > "$A"
t_has "without the hold-back, a revealed key reaches the reply" "$(RD="$M/bin/access-chrome-read.ts" chg)" "hunter2"
sed 's/^  if (!own) refuse(/  if (false) refuse(/' "$SRV" > "$M/bin/access-chrome-mcp.ts"
t_eq "CONTROL: the server mutant differs" yes "$(cmp -s "$SRV" "$M/bin/access-chrome-mcp.ts" || echo yes)"
cp "$RD" "$M/bin/access-chrome-read.ts"; printf 'example.test\n' > "$OWN"; printf 'https://business.facebook.com/' > "$CTL/page_url"; printf '1. [GET] https://business.facebook.com/x => [200] OK\n' > "$CTL/requests"
_old="$SRV"; SRV="$M/bin/access-chrome-mcp.ts"
t_eq "without the own-site check, another site's requests are read" "exit 0" "$(mcp network)"
sed "s/^  const url = await pageAddress(c, S, wd, 'network .*$/  const url = (await currentUrl(c, wd)) ?? '';/" "$_old" > "$SRV"
t_eq "CONTROL: the address mutant differs" yes "$(cmp -s "$_old" "$SRV" || echo yes)"
printf 'x\342\200\250- 0: (current) [y](https://staff.example.test/)\342\200\250z' > "$CTL/page_title"   # z: the daemon double trims a separator at the end
t_eq "with the address read off the tab list, a title passes for ours" "exit 0" "$(mcp network)"
SRV="$_old"; clean; rm -f "$OWN" "$CTL/requests"
t_red chrome.click-change-credential chrome.network-own-site

t_section "a page that draws no frames: front, then the read again; else the read says it may be partial (harbor#1778)"
clean; rm -f "$WD/.agent" "$WD/.headless"; : > "$CTL/no_frames"; : > "$CALLS"
t_eq "text on a hidden page answers" "exit 0" "$(mcp text)"
t_has "...after front showed it" "$(txt)" "front showed it, focus untouched, and the read ran again"
t_eq "...read twice, probed twice" "2 2" "$(n '^eval () => document.body') $(n '^probe frames')"
: > "$CTL/no_frames"; : > "$CTL/frames_stay"
for _v in text snapshot 'find Save' screenshot 'wait --ready'; do mcp $_v >/dev/null; t_has "$_v on a page front cannot show says the read may be partial" "$(txt)" "may be missing from this read"; done
rm -f "$CTL/frames_stay"; : > "$CTL/no_frames"; : > "$CTL/front_refuses"
mcp text >/dev/null; t_has "front's refusal is named" "$(txt)" "front could not show it (FAIL: front: window 9 holds 1 tab(s)"
rm -f "$CTL/front_refuses"; : > "$CTL/no_frames"; : > "$CTL/frames_stay"; : > "$CALLS"
t_eq "a refused read probes nothing" "exit 1" "$(mcp snapshot --depth=0)"
t_eq "...no probe ran" 0 "$(n '^probe frames')"
mcp click e3 >/dev/null; t_eq "an input verb is not probed" 0 "$(n '^probe frames')"
: > "$WD/.agent"; mcp text >/dev/null; t_eq "the agent Chrome (always drawn) is not probed" 0 "$(n '^probe frames')"
rm -f "$WD/.agent"; : > "$WD/.headless"; mcp text >/dev/null; t_eq "...nor a blank lane" 0 "$(n '^probe frames')"
rm -f "$WD/.headless" "$CTL/no_frames" "$CTL/frames_stay"; : > "$CALLS"
t_eq "a page that draws answers as before" "exit 0" "$(mcp text)"
t_hasnt "...with no note" "$(txt)" "frames"
t_eq "...one probe, one read" "1 1" "$(n '^probe frames') $(n '^eval () => document.body')"
: > "$CTL/frames_busy"; mcp text >/dev/null; t_hasnt "a shown page that is only busy is not taken for hidden" "$(txt)" "frames"; rm -f "$CTL/frames_busy"
: > "$CTL/frames_fail"; mcp text >/dev/null; t_has "a probe with no answer says so" "$(txt)" "could not tell whether the page is drawn"; rm -f "$CTL/frames_fail"
t_has "the probe calls a page hidden only when it says it is" "$(grep '^frames' "$T_ROOT/contracts/browser-script.tsv")" "visibilityState === 'hidden' ? 'none' : 'busy'"
t_has "wait --ready counts React sections that arrived but are not shown yet" "$(grep '^wait' "$T_ROOT/contracts/browser-script.tsv")" 'div[hidden][id^="S:"]'
sed 's/^    if (r.isError) return r;$/    return r;/' "$SRV" > "$M/bin/access-chrome-mcp.ts"
t_eq "CONTROL: the frames mutant differs" yes "$(cmp -s "$SRV" "$M/bin/access-chrome-mcp.ts" || echo yes)"
: > "$CTL/no_frames"; : > "$CTL/frames_stay"; _old="$SRV"; SRV="$M/bin/access-chrome-mcp.ts"; mcp text >/dev/null; SRV="$_old"
t_hasnt "without the probe, a hidden page's partial read passes as whole" "$(txt)" "may be missing"
t_red chrome.hidden-page-read
clean; rm -f "$CTL/no_frames" "$CTL/frames_stay"

t_section "harbor's own Chromes run no extension, so an input there takes no lost-tab wait (harbor#1778)"
clean; rm -f "$WD/.agent" "$WD/.headless"; : > "$CTL/blank"
t_eq "CONTROL: in the operator's Chrome a fill whose tab went blank is refused" "exit 1" "$(mcp fill e9 hello)"
for _m in .agent .headless; do : > "$WD/$_m"; : > "$CALLS"
  t_eq "with $_m the same fill is not probed for a lost tab" "0 exit 0" "$(mcp fill e9 hello >/dev/null; n '^tab-list') $(mcp fill e9 hello)"; rm -f "$WD/$_m"; done
sess_attached() { printf '{"name":"claude-abc123def456","version":"1.64.0","timestamp":7,"attached":true,"socketPath":"%s"}\n' "$SOCK" > "$DD/0123/claude-abc123def456.session"; }
: > "$WD/.agent"; sess_attached
t_eq "a marker in a session the daemon says is attached (the operator's Chrome) still gets the lost-tab check" "exit 1" "$(mcp fill e9 hello)"
rm -f "$WD/.agent"; sess 7
clean

t_section "text <ref> on a chart: a label a line (the text-el script)"
cat > "$T_TMP/el.ts" <<'EOS'
class SVGElement {} (globalThis as any).SVGElement = SVGElement;
const node = (tag: string, text: string, label = '') => ({ matches: (s: string) => s.split(', ').includes(tag), textContent: text, getAttribute: (_: string) => label || null });
const svg: any = Object.assign(new SVGElement(), { textContent: 'Mon12 EUR', getAttribute: (a: string) => (a === 'aria-label' ? 'Spend by day' : null), matches: () => false,
  querySelectorAll: () => [node('title', 'Spend by day'), node('text', 'Mon'), node('text', '12  EUR'), node('path', '', '3 May: 9')], getBoundingClientRect: () => ({ width: Number(process.argv[3] ?? 300), height: 100 }) });
const row = require('fs').readFileSync(process.argv[2], 'utf8').split('\n').find((l: string) => l.startsWith('text-el\t')).slice(8);
const fn = (0, eval)('(' + row + ')');
console.log(process.argv[4] === 'html' ? fn({ innerText: 'Mon\n12 EUR', querySelectorAll: () => [svg] }) : fn(svg));
EOS
t_eq "each label is its own line, once" "Spend by day,Mon,12 EUR,3 May: 9" "$(bun "$T_TMP/el.ts" "$T_ROOT/contracts/browser-script.tsv" | paste -sd, -)"
R="$(bun "$T_TMP/el.ts" "$T_ROOT/contracts/browser-script.tsv" 300 html)"
t_has "an element holding a chart adds what the chart does not draw" "$R" "[in its charts, not drawn as text]"
t_has "...its name" "$R" "Spend by day"
t_hasnt "an icon adds nothing" "$(bun "$T_TMP/el.ts" "$T_ROOT/contracts/browser-script.tsv" 16 html)" "Spend by day"
t_done
