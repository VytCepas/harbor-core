#!/usr/bin/env sh
# Sites that bar AI agents (harbor#1957), the shell agent's half: contracts/browser-blocked-hosts.txt and the private layer's
# outrank every allow list on every verb that takes an address; Chrome is started unable to resolve them and without the flag
# that hides automation; a human check is never answered; every page opened leaves a row. A stub CLI, no browser.
# The MCP server's half: tests/access/chrome/blocked-server.test.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
AGENT="$T_ROOT/bin/access-browser-agent.sh"; unset HARBOR_ACCESS_CHROME
HARBOR_ACCESS_BROWSER_SETTLE=0; export HARBOR_ACCESS_BROWSER_SETTLE
. "$(dirname "$0")/../../cli/browser/agent-stub.sh"
AP="$T_TMP/agentprof"; W="$T_TMP/harbor-browser/claude-abc123def456"; mkdir -p "$AP/Default"; : > "$AP/Default/Cookies"
aag() { HARBOR_ACCESS_AGENT_PROFILE="$AP"; export HARBOR_ACCESS_AGENT_PROFILE; ag "$@"; }
LIST="$T_ROOT/contracts/browser-blocked-hosts.txt"; PB="$T_TMP/browser-blocked-hosts.txt"; SITES="$HOME/.local/state/harbor/chrome-sites.tsv"
row() { tail -n 1 "$SITES" 2>/dev/null | cut -f2-; }   # the newest row without its time

t_section "a blocked site is refused at the address, whatever else is said"
printf '# A vendor the operator added, both lists\nadtech.example\n' > "$PH"; printf '# Its rules bar agents\nadtech.example\n' > "$PB"
_bad=''; : > "$CALLS"
for u in https://www.facebook.com/adsmanager https://business.facebook.com/ https://displayvideo.google.com/ https://campaignmanager.google.com/x \
  https://searchads360.google.com/ https://admanager.google.com/ https://ads.google.com/aw/overview https://www.linkedin.com/feed https://ads.x.com/ \
  https://ads.reddit.com/ https://ui.ads.microsoft.com/campaign/ https://ads.openai.com/ https://adtech.example/ https://eu.adtech.example/x HTTPS://WWW.Facebook.com/; do
  for v in goto tab-new; do [ "$(ag "$v" "$u")" = "exit 1" ] || _bad="$_bad $v:$u"; done
done
t_eq "goto and tab-new refuse every one" "" "$_bad"
t_eq "...and the browser was never asked" 0 "$(called ' goto \| tab-new ')"
t_eq "a --ui= reason does not pass it" "exit 1" "$(ag goto https://business.facebook.com/ '--ui=the operator asked for this screen')"
t_has "...which says so, and that it is final" "$(out)" "blocked site: business.facebook.com bars AI agents from its website, so no browser here opens it and no reason changes that"
t_has "...and who can" "$(out)" "a person does in their own browser"
printf 'identity: a fixture\nui-hosts: business.facebook.com\nvia: api > browser\nuse: meta-api campaigns list\n' > "$ACC/meta.md"
ag goto https://business.facebook.com/ >/dev/null
t_has "with a route card, the refusal carries its first move" "$(out)" "take the route in meta.md: meta-api campaigns list"
t_eq "the operator's added hosts do not outrank it" "exit 1" "$(mkdir -p "$HOME/.local/state/harbor"; printf 'facebook.com\n' > "$HOME/.local/state/harbor/chrome-hosts.txt"; ag goto https://www.facebook.com/)"
rm -f "$HOME/.local/state/harbor/chrome-hosts.txt"
t_eq "nor a client's live site in a blank lane" "exit 1" "$(printf 'adtech.example\n' > "$T_TMP/browser-client-hosts.txt"; ag goto https://adtech.example/)"; rm -f "$T_TMP/browser-client-hosts.txt"
_bad=''
for u in https://analytics.google.com/ https://tagmanager.google.com/ https://lookerstudio.google.com/ https://search.google.com/search-console \
  https://merchants.google.com/ https://docs.google.com/ https://script.google.com/ https://portal.azure.com/ https://platform.openai.com/; do
  [ "$(ag goto "$u")" = "exit 0" ] || _bad="$_bad $u"
done
t_eq "its neighbours on the same domains still open" "" "$_bad"
t_has "a blocked site typed as http:// is refused as one" "$(ag goto http://www.facebook.com/ >/dev/null; out)" "blocked site: www.facebook.com bars AI agents"
t_eq "...with its row" "claude-abc123def456	goto	www.facebook.com	blocked-site	-" "$(row)"
t_has "...and as HTTPS://" "$(ag goto HTTPS://WWW.LinkedIn.com/ >/dev/null; out)" "blocked site: www.linkedin.com"
t_eq "a lookalike is not a blocked site" "" "$(ag goto https://notfacebook.com/ >/dev/null; out | grep 'blocked site' || :)"

t_section "signin and verify refuse it too"
: > "$CALLS"
t_eq "signin <url>" "exit 1" "$(aag signin https://ads.google.com/)"
t_has "...as a blocked site" "$(out)" "blocked site: ads.google.com"
printf 'identity: a fixture\nui-hosts: www.linkedin.com\nvia: browser\nuse: x\ncheck: harbor chrome goto https://www.linkedin.com/campaignmanager\nexpect: `Accounts`\n' > "$ACC/linkedin.md"
t_eq "signin --cards" "exit 1" "$(ACCESS_DIR="$ACC"; export ACCESS_DIR; aag signin --cards linkedin)"
t_has "...as a blocked site" "$(out)" "blocked site: www.linkedin.com"
t_eq "...and no window opened" 0 "$(called ' open ')"
ACCESS_DIR="$ACC"; export ACCESS_DIR; ag verify linkedin >/dev/null; unset ACCESS_DIR
t_has "verify reports the check as failed, with the reason" "$(out)" "check: FAIL blocked site: www.linkedin.com"

t_section "Chrome itself resolves none of them, and does not hide what it is"
: > "$PB"; printf '# Its rules bar agents\nadtech.example\n' > "$PB"
args() { jq -r '.browser.launchOptions.args[]' "$W/cli.config.json"; }
rules() { args | sed -n 's/^--host-resolver-rules=//p'; }
want() { grep -hvE '^[[:space:]]*(#|$)' "$LIST" "$PB" | awk '{ printf "%sMAP %s ~NOTFOUND,MAP *.%s ~NOTFOUND", (NR > 1 ? "," : ""), $0, $0 }'; }
t_eq "attach passes" "exit 0" "$(aag attach)"
t_eq "the signed-in Chrome maps every line of both lists, and its subdomains, to nothing" "$(want)" "$(rules)"
t_has "...the private one among them" "$(rules)" "MAP *.adtech.example ~NOTFOUND"
t_eq "...and is given an empty --disable-blink-features, so the CLI adds none that hides automation" "--disable-blink-features=" "$(args | grep -- '--disable-blink-features')"
t_eq "...and no flag beyond the three" "--enable-features=CDPScreenshotNewSurface,SkipListAccountsWithoutGaiaCookies,WebMCP --disable-blink-features= --host-resolver-rules= " "$(args | sed 's/^\(--host-resolver-rules=\).*/\1/' | tr '\n' ' ')"
aag detach >/dev/null
t_eq "attach --blank passes" "exit 0" "$(aag attach --blank)"
t_eq "the blank lane maps the same" "$(want)" "$(rules)"
aag detach >/dev/null
printf 'adtech.example,MAP analytics.google.com 127.0.0.1\n' > "$PB"; : > "$CALLS"
t_eq "a line that is no plain host starts no Chrome" "exit 1" "$(aag attach)"
t_has "...naming the lists" "$(out)" "the list of blocked sites does not read"
t_eq "...and nothing was opened" 0 "$(called ' open ')"
t_eq "...and no copy of the signed-in profile is left behind" "" "$(ls -d "$W/profile" "$W/.agent" 2>/dev/null)"
t_eq "...nor does a page open in a Chrome started before" "exit 1" "$(ag goto https://analytics.google.com/)"
t_has "...for the same reason" "$(out)" "the list of blocked sites does not read"
rm -f "$PH"; printf 'adtech.example\n' > "$PB"; chmod 000 "$PB"
if [ -r "$PB" ]; then echo "  skip: this user reads a chmod 000 file, so the unreadable list did not run"
else t_eq "a private list that cannot be read opens nothing, hosts beside it or not" "exit 1" "$(ag goto https://analytics.google.com/)"; fi
rm -f "$PB"; printf 'wiki.example\n' > "$PH"
t_eq "a private layer with hosts and no blocked list opens nothing" "exit 1" "$(ag goto https://analytics.google.com/)"
t_has "...naming the file" "$(out)" "missing list of blocked sites in the private layer: $PB"
: > "$PB"; t_eq "an empty one says there is none" "exit 0" "$(ag goto https://analytics.google.com/)"; printf 'adtech.example\n' > "$PB"

t_section "no list, no browsing"
MU="$T_TMP/mu"; mkdir -p "$MU/bin" "$MU/contracts"; cp "$AGENT" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/access-redact.sh" "$T_ROOT/bin/admission-egress.sh" "$T_ROOT/bin/scope-roots.sh" "$MU/bin/"
cp "$T_ROOT/contracts/browser-agent-hosts.txt" "$T_ROOT/contracts/browser-script.tsv" "$T_ROOT/contracts/live-change-words.txt" "$T_ROOT/contracts/human-check-words.txt" "$T_ROOT/contracts/roots.tsv" "$MU/contracts/"
mu() { AGENT="$MU/bin/access-browser-agent.sh"; ag "$@"; }
t_eq "a missing list refuses an ordinary page" "exit 1" "$(mu goto https://analytics.google.com/)"
t_has "...naming the file" "$(out)" "missing list of blocked sites"
printf '# only words\n' > "$MU/contracts/browser-blocked-hosts.txt"; t_eq "...and so does one with no line in it" "exit 1" "$(mu goto https://analytics.google.com/)"
cp "$LIST" "$MU/contracts/"; chmod 000 "$MU/contracts/browser-blocked-hosts.txt"
if [ -r "$MU/contracts/browser-blocked-hosts.txt" ]; then echo "  skip: this user reads a chmod 000 file, so the unreadable list did not run"
else t_eq "...or one that cannot be read" "exit 1" "$(mu goto https://analytics.google.com/)"; fi
rm -f "$MU/contracts/browser-blocked-hosts.txt"; cp "$LIST" "$MU/contracts/"
t_eq "with it the page opens" "exit 0" "$(mu goto https://analytics.google.com/)"
mv "$MU/contracts/roots.tsv" "$T_TMP/roots.off"
t_eq "a private layer that cannot be found opens nothing: what it blocks is unknown" "exit 1" "$(PH=''; mu goto https://analytics.google.com/)"
t_has "...saying so" "$(out)" "the private layer cannot be found"; mv "$T_TMP/roots.off" "$MU/contracts/roots.tsv"
sed 's/^      ! _blocked_host "\$1" || _blocked_refuse "\$1"$/      :/; s/^  ! _blocked_host "\$1" || return 1$/  :/' "$AGENT" > "$MU/bin/access-browser-agent.sh"
printf 'facebook.com\n' > "$PH"
t_eq "MUTANT: without the two checks an allowed blocked site opens" "exit 0" "$(mu goto https://www.facebook.com/)"

t_section "the two lists never name the same site"
_both="$(grep -hvE '^[[:space:]]*(#|$)' "$LIST" | while IFS= read -r h; do grep -vE '^[[:space:]]*(#|$)' "$T_ROOT/contracts/browser-agent-hosts.txt" | awk -v h="$h" '$0 == h || (length($0) > length(h) && substr($0, length($0) - length(h)) == "." h)'; done)"
t_eq "no allowed line is a blocked site or lives under one" "" "$_both"
t_eq "every blocked line sits under a comment saying why" "" "$(awk '/^#/ { why = 1; next } /^[[:space:]]*$/ { why = 0; next } !why { print }' "$LIST")"
ag hosts >/dev/null
t_has "hosts lists them apart" "$(out)" "browser-blocked-hosts.txt (blocked: no browser here opens these, whatever a list above says)"

t_section "the anonymous probes keep the same list"
for v in probe hosts cdp; do
  t_eq "harbor browser $v refuses it" "exit 1" "$(rc env HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$T_ROOT/bin/access-browser.sh" "$v" https://www.facebook.com/ads/library)"
  t_has "...as a blocked site" "$(out)" "blocked site: www.facebook.com"
done
t_eq "...the private layer's too, port, userinfo and a last dot aside" "exit 1" "$(rc env HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$T_ROOT/bin/access-browser.sh" cdp https://a@EU.adtech.example.:443/x)"
t_has "...by name" "$(out)" "blocked site: eu.adtech.example"
if command -v node >/dev/null 2>&1; then
  _bad=''; for u in HTTPS://www.facebook.com/ https://www.facebook%2Ecom/ 'https://www.facebook.com\@evil.example/' https:www.facebook.com \
    www.facebook.com //www.facebook.com/x www.facebook.com:443/x; do
    rc env HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$T_ROOT/bin/access-browser.sh" cdp "$u" >/dev/null; case "$(out)" in *'blocked site: www.facebook.com bars'*) ;; *) _bad="$_bad $u" ;; esac
  done
  t_eq "an odd spelling is read as a browser reads it" "" "$_bad"
  mkdir -p "$T_TMP/half"; : > "$T_TMP/half/browser-hosts.txt"
  t_has "a private layer with hosts and no blocked list probes nothing" "$(rc env HARBOR_SCOPE_PRIVATE="$T_TMP/half" sh "$T_ROOT/bin/access-browser.sh" cdp https://example.com/ >/dev/null; out)" "missing list of blocked sites in the private layer"
  mkdir -p "$T_TMP/shut" "$T_TMP/badnode"; printf 'adtech.example\n' > "$T_TMP/shut/browser-blocked-hosts.txt"; chmod 000 "$T_TMP/shut/browser-blocked-hosts.txt"
  if [ -r "$T_TMP/shut/browser-blocked-hosts.txt" ]; then echo "  skip: this user reads a chmod 000 file, so the unreadable list did not run"
  else t_has "...nor does one whose list cannot be read" "$(rc env HARBOR_SCOPE_PRIVATE="$T_TMP/shut" sh "$T_ROOT/bin/access-browser.sh" cdp https://example.com/ >/dev/null; out)" "missing list of blocked sites in the private layer"; fi
  t_has "...nor one that cannot be found" "$(rc env HARBOR_SCOPE_ROOTS_TABLE="$T_TMP/none" sh "$T_ROOT/bin/access-browser.sh" cdp https://example.com/ >/dev/null; out)" "the private layer cannot be found"
  printf '#!/bin/sh\nexit 1\n' > "$T_TMP/badnode/node"; chmod +x "$T_TMP/badnode/node"
  t_has "an address nobody could read is not probed" "$(rc env PATH="$T_TMP/badnode:$PATH" HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$T_ROOT/bin/access-browser.sh" cdp https://example.com/ >/dev/null; out)" "the address could not be read"
  cp "$T_ROOT/bin/access-browser.sh" "$MU/bin/"; _bad=''
  for l in 'facebook.com  # a note' FACEBOOK.COM 'facebook.com ' https://facebook.com; do
    printf '# Why\n%s\n' "$l" > "$MU/contracts/browser-blocked-hosts.txt"
    rc env HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$MU/bin/access-browser.sh" cdp https://www.facebook.com/ >/dev/null; case "$(out)" in *'the list of blocked sites does not read'*) ;; *) _bad="$_bad [$l]" ;; esac
  done
  t_eq "a line that is no plain host probes nothing" "" "$_bad"
fi
cp "$T_ROOT/bin/access-browser.sh" "$MU/bin/"; rm -f "$MU/contracts/browser-blocked-hosts.txt"
t_eq "with no list no page is probed" "exit 1" "$(rc env HARBOR_SCOPE_PRIVATE="$T_TMP" sh "$MU/bin/access-browser.sh" cdp https://example.com/)"
t_has "...naming the list" "$(out)" "missing list of blocked sites"

t_section "a human check is never answered"
cat > "$SNAP" <<'EOF'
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
EOF
for r in e5 e8 f2e1 f2e2 f4e2; do
  : > "$CALLS"; t_eq "click $r is refused" "exit 1" "$(ag click "$r")"
  t_has "...as a human check, for the operator" "$(out)" "hand-off: human check:"
  t_eq "...and nothing was clicked" 0 "$(called ' eval \| click ')"
done
t_eq "check is refused the same way" "exit 1" "$(ag check e5)"
t_eq "the operator's confirm does not pass it either" "exit 1" "$(HARBOR_ACCESS_BROWSER_CONFIRM=e5; export HARBOR_ACCESS_BROWSER_CONFIRM; ag click e5)"
for r in e3 e4 f3e2 e9; do t_eq "an ordinary control beside the words passes: $r" "exit 0" "$(ag click "$r")"; done
land() { STUB_PAGE_URL="$1"; STUB_PAGE_TITLE="$2"; export STUB_PAGE_URL STUB_PAGE_TITLE; ag goto https://analytics.google.com/; }
t_eq "a page that is only the question ends the goto" "exit 1" "$(land https://analytics.google.com/x 'Just a moment...')"
t_has "...naming the site" "$(out)" "human check: analytics.google.com asks whether a person is here"
t_eq "...and leaves its row" "claude-abc123def456	goto	analytics.google.com	human-check	-" "$(row)"
t_eq "a search refused as automated too" "exit 1" "$(land 'https://www.google.com/sorry/index?continue=x' 'https://www.google.com/search?q=x')"
t_eq "Cloudflare's check by its address, before the page has a title" "exit 1" "$(land 'https://claude.ai/api/challenge_redirect?to=https%3A%2F%2Fclaude.ai%2Fnew' '')"
t_has "...naming the site" "$(out)" "human check: claude.ai asks whether a person is here"
t_eq "...and a page that only carries that address in its own opens" "exit 0" "$(land 'https://claude.ai/new?from=/api/challenge_redirect' 'Claude')"
t_eq "a page about it opens" "exit 0" "$(land https://analytics.google.com/x 'How to fix Just a moment... loops')"
t_eq "...and one that only carries such an address in its own" "exit 0" "$(land 'https://analytics.google.com/x?q=.google.x/sorry/' 'Reports')"
mv "$MU/contracts/human-check-words.txt" "$T_TMP/words"; cp "$AGENT" "$MU/bin/access-browser-agent.sh"; cp "$LIST" "$MU/contracts/"
t_eq "with no list of words no click runs" "exit 1" "$(mu click e3)"
t_has "...saying why" "$(out)" "no human-check words"
t_eq "...nor does a page open" "exit 1" "$(mu goto https://analytics.google.com/)"
{ cat "$T_TMP/words"; echo 'url: ^https://(x'; } > "$MU/contracts/human-check-words.txt"
t_eq "...nor with a pattern awk cannot read, which would pass for no match" "exit 1" "$(mu goto https://analytics.google.com/)"
t_has "...naming the pattern" "$(out)" "a url: pattern in contracts/human-check-words.txt does not read"

t_section "every page opened leaves a row that outlives the session"
rm -f "$SITES"
land 'https://analytics.google.com/private/path?token=abc' 'Reports' >/dev/null
t_eq "a goto: session, verb, host, outcome, reason" "claude-abc123def456	goto	analytics.google.com	opened	-" "$(row)"
t_eq "...and no address beyond the host" 0 "$(grep -c 'private\|token' "$SITES")"
unset STUB_PAGE_URL STUB_PAGE_TITLE
ag tab-new https://tagmanager.google.com/ '--ui=the version has no api' >/dev/null
t_eq "a tab-new, with its reason" "claude-abc123def456	tab-new	tagmanager.google.com	opened	the version has no api" "$(row)"
ag goto https://ads.google.com/ '--ui=a look' >/dev/null
t_eq "a refused site, with the reason given" "claude-abc123def456	goto	ads.google.com	blocked-site	a look" "$(row)"
aag signin https://analytics.google.com/ >/dev/null; aag signin --done >/dev/null
t_eq "a sign-in window" "claude-abc123def456	signin	analytics.google.com	signin	a window for the operator" "$(row)"
STUB_PAGE_URL='https://accounts.google.com/v3/signin/identifier?continue=x'; STUB_PAGE_TITLE='Sign in'; export STUB_PAGE_URL STUB_PAGE_TITLE
t_eq "a goto that ends on a sign-in page is refused" "exit 1" "$(ag goto https://console.cloud.google.com/ '--ui=a look')"
t_eq "...and leaves one row, by the site that was asked for" "claude-abc123def456	goto	console.cloud.google.com	signed-out	a look" "$(row)"
ag goto 'https://accounts.google.com/v3/signin/identifier?continue=x' >/dev/null
t_eq "a sign-in page asked for by its own address is named as itself" "claude-abc123def456	goto	accounts.google.com	signed-out	-" "$(row)"
t_eq "a reload of that page is refused" "exit 1" "$(ag reload)"
t_eq "...and adds no row" 6 "$(grep -c . "$SITES")"
ag tab-new https://console.cloud.google.com/ '--ui=a look' >/dev/null
t_eq "a tab-new that ends on one leaves its row too" "claude-abc123def456	tab-new	console.cloud.google.com	signed-out	a look" "$(row)"
STUB_PAGE_URL='https://me:secret@analytics.google.com:443/x'; ag goto https://analytics.google.com/ >/dev/null
t_eq "a user name or a port in the landing address stays out of the row" "claude-abc123def456	goto	analytics.google.com	opened	-" "$(row)"
unset STUB_PAGE_URL STUB_PAGE_TITLE
t_eq "each with its time in UTC" 8 "$(grep -cE '^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z	' "$SITES")"
t_done
