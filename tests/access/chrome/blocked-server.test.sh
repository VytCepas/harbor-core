#!/usr/bin/env sh
# Sites that bar AI agents (harbor#1957), the MCP server's half: goto, tab_new and confirm_allow_host refuse one whatever is
# said; a click or a redirect that led to one is told apart from a network fault; a page that came through all the same is
# emptied; a human check is never answered; every page opened and every live change leaves a row. Against the fake daemon.
# The shell agent's half, and Chrome's own: tests/access/browser/blocked-hosts.test.sh.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"
PB="$T_TMP/browser-blocked-hosts.txt"; printf '# Its rules bar agents\nadtech.example\n' > "$PB"; printf 'adtech.example\n' > "$PH"
SITES="$HOME/.local/state/harbor/chrome-sites.tsv"; mkdir -p "$WD"
row() { tail -n 1 "$SITES" 2>/dev/null | cut -f2-; }
put() { printf '%s' "$2" > "$CTL/$1"; }
land() { put page_url "$1"; put landed_title "$2"; }
wipe() { clean; rm -f "$CTL/probe_fail" "$CTL/now_url" "$CTL/landed_title" "$CTL/error_page" "$CTL/snap_after"; : > "$CALLS"; }
class() { tail -n 1 "$T_TMP/timings.tsv" | cut -f9; }

t_section "a blocked site is refused at the address"
_bad=''
for u in https://www.facebook.com/adsmanager https://displayvideo.google.com/ https://campaignmanager.google.com/x https://ads.google.com/aw https://www.linkedin.com/ \
  https://ads.x.com/ https://ui.ads.microsoft.com/ https://adtech.example/ https://eu.adtech.example/x HTTPS://WWW.Facebook.com/; do
  [ "$(mcp goto "$u")" = "exit 1" ] || _bad="$_bad $u"
done
t_eq "goto refuses every one" "" "$_bad"
t_eq "...and the daemon was never asked" 0 "$(n '^goto')"
mcp goto http://www.facebook.com/ >/dev/null
t_has "typed as http:// it is refused as one too" "$(txt)" "blocked site: www.facebook.com bars AI agents"
t_eq "a --ui= reason does not pass it" "exit 1" "$(mcp goto https://business.facebook.com/ '--ui=the operator asked for this')"
t_has "...which says so, and that it is final" "$(txt)" "blocked site: business.facebook.com bars AI agents from its website, so no browser here opens it and no reason changes that"
t_eq "...classed as its own kind" blocked-site "$(class)"
t_eq "...with a row that keeps the reason" "claude-abc123def456	goto	business.facebook.com	blocked-site	the operator asked for this" "$(row)"
printf 'identity: a fixture\nui-hosts: business.facebook.com\nvia: api > browser\nuse: meta-api campaigns list\n' > "$ACC/meta.md"
mcp goto https://business.facebook.com/ >/dev/null
t_has "with a route card, the refusal carries its first move" "$(txt)" "take the route in meta.md: meta-api campaigns list"
jq -n '{permissions: {ask: ["mcp__harbor_chrome__confirm_allow_host"]}}' > "$SETF"; printf 'shop.example\n' > "$T_TMP/browser-client-hosts.txt"
t_eq "the operator's yes cannot add it" "exit 1" "$(mcp confirm_allow_host business.facebook.com 'they said yes')"
t_has "...as a blocked site" "$(txt)" "blocked site: business.facebook.com"
_q='{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"steps","arguments":{"steps":[{"verb":"goto","args":["https://analytics.google.com/"]},{"verb":"goto","args":["https://www.facebook.com/"]},{"verb":"goto","args":["https://github.com/"]}]}}}'
wipe; rpc "$_q" | jq -r '.result.content[0].text' > "$T_TMP/out"
t_has "steps stops at it" "$(txt)" "stopped at step 2 of 3"
t_eq "...after the page before it, and before the one after" "1 0" "$(n '^goto https://analytics') $(n '^goto https://github')"
t_eq "a neighbour on the same domain opens" "exit 0" "$(mcp goto https://tagmanager.google.com/)"

t_section "no list, no browsing"
wipe; BL="$X/contracts/browser-blocked-hosts.txt"; cp "$BL" "$T_TMP/bl.keep"
for c in 'rm -f "$BL"' 'printf "# only words\\n" > "$BL"' 'printf "facebook.com  # a note\\n" > "$BL"' 'printf "facebook.com \\n" > "$BL"' 'rm -f "$PB"'; do
  eval "$c"; t_eq "with this no page opens: $c" "exit 1" "$(mcp goto https://analytics.google.com/)"
  t_has "...and the refusal says it is the list" "$(txt)" "list of blocked sites"
  cp "$T_TMP/bl.keep" "$BL"; printf 'adtech.example\n' > "$PB"
done
cp "$PH" "$T_TMP/ph.keep"; rm -f "$PH"; chmod 000 "$PB"
if [ -r "$PB" ]; then echo "  skip: this user reads a chmod 000 file, so the unreadable list did not run"
else t_eq "a private list that cannot be read opens nothing, hosts beside it or not" "exit 1" "$(mcp goto https://analytics.google.com/)"; t_has "...naming it" "$(txt)" "missing list of blocked sites in the private layer"; fi
rm -f "$PB"; printf 'adtech.example\n' > "$PB"; cp "$T_TMP/ph.keep" "$PH"
_sj="$X/bin/access-chrome-mcp.seams.json"; cp "$_sj" "$T_TMP/seams.keep"
jq -c '.privHosts = null | .scopeEnv = {HARBOR_SCOPE_ROOTS_TABLE: "/nonexistent"}' "$T_TMP/seams.keep" > "$_sj"
t_eq "a private layer that cannot be found opens nothing" "exit 1" "$(mcp goto https://analytics.google.com/)"
t_has "...saying so" "$(txt)" "the private layer cannot be found"; cp "$T_TMP/seams.keep" "$_sj"
t_eq "...and the daemon was never asked" 0 "$(n '^goto')"
: > "$PB"; t_eq "an empty private list says there is none" "exit 0" "$(mcp goto https://analytics.google.com/)"; printf 'adtech.example\n' > "$PB"

t_section "a click or a redirect that led to one: nothing loaded, and the reply says why"
wipe; put now_url 'chrome-error://chromewebdata/'; put error_page "www.facebook.com This site can't be reached www.facebook.com's server IP address could not be found. ERR_NAME_NOT_RESOLVED"
t_eq "a click onto a blocked site is an error" "exit 1" "$(mcp click e3)"
t_has "...that is no network fault" "$(txt)" "blocked site: www.facebook.com bars AI agents from its website, so click led there and nothing was loaded: it is the block, not a network fault"
t_eq "...with a row" "claude-abc123def456	click	www.facebook.com	blocked-site	-" "$(row)"
wipe; land 'chrome-error://chromewebdata/' 'eu.adtech.example'; put error_page "eu.adtech.example This site can't be reached ERR_NAME_NOT_RESOLVED"
t_eq "a goto redirected onto one is too" "exit 1" "$(mcp goto https://analytics.google.com/out)"
t_has "...naming where it led" "$(txt)" "blocked site: eu.adtech.example"
wipe; put now_url 'chrome-error://chromewebdata/'; put error_page "wiki.example This site can't be reached wiki.example's server IP address could not be found."
t_eq "another name that does not resolve stays a plain reply" "exit 0" "$(mcp click e3)"
wipe; printf -- '- paragraph [ref=e2]: www.facebook.com ERR_NAME_NOT_RESOLVED\n' > "$CTL/snap_after"
t_eq "a page that writes about such an error is not one" "exit 0" "$(mcp click e3)"
t_eq "CONTROL: it was asked, and it is not Chrome's own page" 1 "$(n 'probe error-page')"
wipe; put now_url 'chrome-error://chromewebdata/'; : > "$CTL/probe_fail"
t_has "when Chrome cannot say which address failed, the reply says it may be the block" "$(mcp click e3 >/dev/null; txt)" "it may be a site on the blocked list"

t_section "a page that came through all the same is emptied"
wipe; put now_url 'https://www.facebook.com/ads'
t_eq "the click fails" "exit 1" "$(mcp click e3)"
t_has "...saying Chrome's half did not hold" "$(txt)" "click must not have reached it: Chrome's own block did not hold; the tab was emptied, and tell the operator"
t_eq "...and the tab was emptied" 1 "$(n '^goto about:blank')"

t_section "a human check is never answered"
wipe; cp "$SNAP" "$T_TMP/snap.keep"
cat > "$SNAP" <<'EOS'
- generic [active] [ref=e1] [box=8,16,1264,55]:
  - paragraph [ref=e2]: This site is protected by reCAPTCHA
  - button "Next" [ref=e3] [box=8,50,56,21]
  - link "CAPTCHA settings" [ref=e4] [box=8,80,56,21]
  - checkbox "Verify you are human" [ref=e5] [box=8,110,20,20]
  - iframe [ref=e6] [box=52,8,304,78]:
    - checkbox "I'm not a robot" [ref=f2e1] [box=8,8,24,24]
    - link "Privacy" [ref=f2e2] [box=200,50,40,12]
  - iframe [ref=e7] [box=52,108,304,78]:
    - paragraph [ref=f3e1]: Protected by reCAPTCHA
    - button "Next" [ref=f3e2] [box=8,8,24,24]
  - checkbox "Esu Žmogus" [ref=e8] [box=8,140,20,20]
  - button "Refresh challenge" [ref=e9] [box=8,170,56,21]
  - iframe [ref=e10] [box=52,208,304,78]:
    - button "Refresh Challenge." [ref=f4e1] [box=8,8,24,24]
    - button "Check" [ref=f4e2] [box=40,8,24,24]
EOS
jq -n '{permissions: {allow: ["mcp__harbor_chrome__confirm_click"]}}' > "$SETF"
for r in e5 e8 f2e1 f2e2 f4e2; do
  for v in click confirm_click; do
    : > "$CALLS"; t_eq "$v $r is refused" "exit 1" "$(mcp "$v" "$r")"
    t_has "...for the operator" "$(txt)" "hand-off: human check:"
    t_eq "...and nothing was clicked" 0 "$(n '^script \|^click')"
  done
done
t_eq "...classed as its own kind" human-check "$(class)"
for r in e3 e4 f3e2 e9; do t_eq "an ordinary control beside the words passes: $r" "exit 0" "$(mcp click "$r")"; done
wipe; land 'https://www.google.com/sorry/index?continue=x' 'https://www.google.com/search?q=x'
t_eq "a search refused as automated ends the goto" "exit 1" "$(mcp goto 'https://www.google.com/search?q=x')"
wipe; land 'https://claude.ai/api/challenge_redirect?to=https%3A%2F%2Fclaude.ai%2Fnew' ''
t_eq "Cloudflare's check by its address, before the page has a title, ends the goto" "exit 1" "$(mcp goto https://claude.ai/new)"
t_has "...naming the site" "$(txt)" "human check: claude.ai asks whether a person is here"
wipe; land 'https://claude.ai/new?from=/api/challenge_redirect' 'Claude'
t_eq "a page that only carries that address in its own opens" "exit 0" "$(mcp goto https://claude.ai/new)"
wipe; land https://analytics.google.com/x 'Just a moment...'
t_eq "a page that is only the question ends the goto" "exit 1" "$(mcp goto https://analytics.google.com/x)"
t_has "...naming the site" "$(txt)" "human check: analytics.google.com asks whether a person is here"
t_eq "...with a row" "claude-abc123def456	goto	analytics.google.com	human-check	-" "$(row)"
land https://analytics.google.com/x 'How to fix Just a moment... loops'
t_eq "a page about it opens" "exit 0" "$(mcp goto https://analytics.google.com/x)"
mv "$X/contracts/human-check-words.txt" "$T_TMP/words"
t_eq "with no list of words no click runs, and no page opens" "exit 1 exit 1" "$(mcp click e3) $(mcp goto https://analytics.google.com/x)"
{ cat "$T_TMP/words"; echo 'url: ^https://(x'; } > "$X/contracts/human-check-words.txt"
t_eq "...nor with a pattern that does not read" "exit 1" "$(mcp goto https://analytics.google.com/x)"
t_has "...naming the file" "$(txt)" "a url: pattern in contracts/human-check-words.txt does not read"; mv "$T_TMP/words" "$X/contracts/human-check-words.txt"

t_section "every page opened and every live change leaves a row"
wipe; rm -f "$SITES"; cp "$T_TMP/snap.keep" "$SNAP"
land 'https://analytics.google.com/private?token=abc' 'Reports'
mcp goto https://analytics.google.com/private '--ui=the funnel has no api' >/dev/null
t_eq "a goto, with its reason" "claude-abc123def456	goto	analytics.google.com	opened	the funnel has no api" "$(row)"
t_eq "...and no address beyond the host" 0 "$(grep -c 'private\|token' "$SITES")"
put page_url 'https://analytics.google.com/other'; mcp click e3 >/dev/null
t_eq "a click that stays on the site adds none" 1 "$(grep -c . "$SITES")"
put page_url 'https://tagmanager.google.com/'; mcp click e3 >/dev/null
t_eq "a click that leaves it does" "claude-abc123def456	click	tagmanager.google.com	opened	-" "$(row)"
mcp confirm_click e4 >/dev/null
t_eq "a confirmed live change does, by name" "claude-abc123def456	confirm-click	tagmanager.google.com	live-change	-" "$(row)"
land 'https://accounts.google.com/v3/signin/identifier?continue=x' 'Sign in'
t_eq "a goto that ends on a sign-in page is refused" "exit 1" "$(mcp goto https://console.cloud.google.com/ '--ui=a look')"
t_eq "...and leaves its row, by the site that was asked for" "claude-abc123def456	goto	console.cloud.google.com	signed-out	a look" "$(row)"
mcp goto 'https://accounts.google.com/v3/signin/identifier?continue=x' >/dev/null
t_eq "a sign-in page asked for by its own address is named as itself, not as the site before it" "claude-abc123def456	goto	accounts.google.com	signed-out	-" "$(row)"
land https://analytics.google.com/x 'Reports'; mcp goto https://analytics.google.com/x >/dev/null
put page_url 'https://tagmanager.google.com/'; mcp click e3 >/dev/null; put page_url 'https://accounts.google.com/v3/signin/identifier?continue=x'
t_eq "a click that ends on one is refused" "exit 1" "$(mcp click e3)"
t_eq "...with a row that names the site it left, not the last one typed" "claude-abc123def456	click	tagmanager.google.com	signed-out	-" "$(row)"
t_eq "a reload of the sign-in page is refused" "exit 1" "$(mcp reload)"
t_eq "...and adds none" 8 "$(grep -c . "$SITES")"
rm -f "$WD/.last-url" "$WD/.app-host"; put page_url 'https://me:secret@accounts.google.com:443/signin?x=1'; mcp click e3 >/dev/null
t_eq "with no site known the row names the sign-in page, its host alone" "claude-abc123def456	click	accounts.google.com	signed-out	-" "$(row)"
t_eq "each has its time in UTC" 9 "$(grep -cE '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z	' "$SITES")"

t_section "mutants: each check is what the cases above rest on"
wipe
mutant() { # <name> <sed program> <want> <tool> <arg>...
  _mn="$1"; _mw="$3"; cp "$SRV" "$T_TMP/srv.keep"; sed -i.bak "$2" "$SRV"; shift 3
  if cmp -s "$SRV" "$T_TMP/srv.keep"; then t_fail "mutant did not apply: $_mn"; else t_eq "MUTANT: $_mn" "$_mw" "$(mcp "$@")"; fi
  cp "$T_TMP/srv.keep" "$SRV"
}
mutant "without the two address checks a listed blocked site opens" 's/if (verb === .goto. \&\& blockedHost(/if (false \&\& blockedHost(/; s/if (!h || blockedHost(h)) return false;/if (!h) return false;/' "exit 0" goto https://eu.adtech.example/
rm -f "$BL"
mutant "without the preflight a missing list lets a page open" '/^  if (!bareLines(BLOCKED_FILE).length) refuse/d' "exit 0" goto https://analytics.google.com/; cp "$T_TMP/bl.keep" "$BL"
put now_url 'chrome-error://chromewebdata/'; put error_page 'www.facebook.com ERR_NAME_NOT_RESOLVED'
mutant "without the landing check the click reads as done" 's/^const LOST = .*/const LOST = \/(?!)\/;/' "exit 0" click e3
wipe; printf -- '- generic [ref=e1]:\n  - checkbox "I am human" [ref=e5] [box=8,110,20,20]\n' > "$SNAP"
mutant "without the word check the box is ticked" 's/^const asksHuman = .*/const asksHuman = (text: string, framed: boolean): boolean => false;/' "exit 0" click e5
t_done
