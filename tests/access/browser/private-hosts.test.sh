#!/usr/bin/env sh
# `harbor chrome` reads the private layer's browser-hosts.txt beside the core allowlist (harbor#1149).
# Core names no internal or client host; the operator's own are data in the private layer. The CLI is a stub.
. "$(dirname "$0")/../../lib/core.sh"; t_init
AGENT="$T_ROOT/bin/access-browser-agent.sh"
STUB="$T_TMP/pw-stub"; printf '#!/bin/sh\necho "STUB $*"\n' > "$STUB"; chmod +x "$STUB"
PH="$T_TMP/private-hosts.txt"; : > "$T_TMP/browser-blocked-hosts.txt"   # a private layer says which sites it blocks, even if none (harbor#1957)
rc() { "$@" >"$T_TMP/out" 2>&1 && echo "exit 0" || echo "exit $?"; }
out() { cat "$T_TMP/out"; }
ag() { rc env -u PLAYWRIGHT_MCP_EXTENSION_TOKEN HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS="$PH" HARBOR_ACCESS_PLAYWRIGHT_CLI="$STUB" CLAUDE_CODE_SESSION_ID=abc-123-def-456-789 TMPDIR="$T_TMP" sh "$AGENT" "$@"; }

t_section "with no private list only the core allowlist counts"
t_eq "a core vendor UI opens" "exit 0" "$(ag goto https://gist.github.com/)"
t_eq "an internal host is refused" "exit 1" "$(ag goto https://wiki.example.invalid/)"
t_has "and the refusal names the private file" "$(out)" "browser-hosts.txt"

t_section "a line in the private list admits the host and its subdomains"
printf '# An internal wiki, exact host\nwiki.example.invalid\n# A client media-plan app\nplan.example.invalid\n' > "$PH"
t_eq "a listed host opens" "exit 0" "$(ag goto https://wiki.example.invalid/page)"
t_eq "a subdomain of a listed line opens, the core rule" "exit 0" "$(ag goto https://a.plan.example.invalid/)"
t_eq "an unlisted sibling is still refused" "exit 1" "$(ag goto https://other.example.invalid/)"
t_eq "the parent of a listed host is not admitted" "exit 1" "$(ag goto https://example.invalid/)"
t_eq "a lookalike suffix is not admitted" "exit 1" "$(ag goto https://notwiki.example.invalid/)"
t_eq "http is refused whatever the list holds" "exit 1" "$(ag goto http://wiki.example.invalid/)"
t_eq "a core vendor still opens beside a private list" "exit 0" "$(ag goto https://gist.github.com/)"

t_section "a missing or unreadable private list leaves the core list alone"
rm -f "$PH"
t_eq "a core vendor opens" "exit 0" "$(ag goto https://gist.github.com/)"
t_eq "the formerly listed host is refused again" "exit 1" "$(ag goto https://wiki.example.invalid/)"

t_section "the private layer is found through the resolver when no seam is given"
PV="$T_TMP/priv"; mkdir -p "$PV"; : > "$PV/browser-blocked-hosts.txt"
printf '# An internal wiki\nwiki.example.invalid\n' > "$PV/browser-hosts.txt"
rc env -u PLAYWRIGHT_MCP_EXTENSION_TOKEN -u HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS HARBOR_SCOPE_PRIVATE="$PV" HARBOR_ACCESS_PLAYWRIGHT_CLI="$STUB" CLAUDE_CODE_SESSION_ID=abc-123-def-456-789 TMPDIR="$T_TMP" sh "$AGENT" goto https://wiki.example.invalid/ >/dev/null
t_eq "HARBOR_SCOPE_PRIVATE/browser-hosts.txt admits its host" "exit 0" "$(rc env -u PLAYWRIGHT_MCP_EXTENSION_TOKEN -u HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS HARBOR_SCOPE_PRIVATE="$PV" HARBOR_ACCESS_PLAYWRIGHT_CLI="$STUB" CLAUDE_CODE_SESSION_ID=abc-123-def-456-789 TMPDIR="$T_TMP" sh "$AGENT" goto https://wiki.example.invalid/)"
rm -f "$PV/browser-hosts.txt"
t_eq "and without the file it is refused" "exit 1" "$(rc env -u PLAYWRIGHT_MCP_EXTENSION_TOKEN -u HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS HARBOR_SCOPE_PRIVATE="$PV" HARBOR_ACCESS_PLAYWRIGHT_CLI="$STUB" CLAUDE_CODE_SESSION_ID=abc-123-def-456-789 TMPDIR="$T_TMP" sh "$AGENT" goto https://wiki.example.invalid/)"

t_section "a client's live site, and a host the operator said yes to (harbor#1768)"
printf '# a client\nshop.example.invalid\n' > "$T_TMP/browser-client-hosts.txt"; : > "$PH"
t_eq "a client's site is refused in the signed-in lane" "exit 1" "$(ag goto https://www.shop.example.invalid/)"
t_has "...naming the blank lane" "$(out)" "harbor chrome attach --blank"
W="$T_TMP/harbor-browser/claude-abc123def456"; mkdir -p "$W" "$HOME/.cache/ms-playwright/daemon/x"
printf '{"attached":false}\n' > "$HOME/.cache/ms-playwright/daemon/x/claude-abc123def456.session"; : > "$W/.headless"
t_eq "a blank lane without the tracker block refuses it" "exit 1" "$(ag goto https://www.shop.example.invalid/)"
t_eq "attach --blank takes a stale marker away" "exit 0" "$(: > "$W/.trackers-blocked"; ag attach --blank)"
t_eq "...and the stub browser, which runs no init page, leaves none" no "$([ -e "$W/.trackers-blocked" ] && echo yes || echo no)"
t_has "...which it says" "$(out)" "the tracker block did not start"
t_eq "its config names the init page and turns service workers off" "$W/trackers.init.cjs block" "$(jq -r '.browser | .initPage[0] + " " + .contextOptions.serviceWorkers' "$W/cli.config.json")"
t_has "...and the init page loads the tracker block with this lane's marker" "$(cat "$W/trackers.init.cjs")" "access-browser-tracker.mjs\").init(\"$W/.trackers-blocked\")"
: > "$W/.trackers-blocked"
t_eq "a blank lane with it opens it" "exit 0" "$(ag goto https://www.shop.example.invalid/)"
rm -f "$W/.headless" "$W/.trackers-blocked"; printf 'shop.example.invalid\n' > "$PH"
t_eq "a line in the private list does not open it signed in" "exit 1" "$(ag goto https://www.shop.example.invalid/)"; : > "$PH"
t_has "an unlisted host's refusal is a question for the operator" "$(ag goto https://docs.example.invalid/ >/dev/null; out)" 'mcp__harbor_chrome__confirm_allow_host with args ["docs.example.invalid", "<why>"]'
mkdir -p "$HOME/.local/state/harbor"; printf '# yes\ndocs.example.invalid\n' > "$HOME/.local/state/harbor/chrome-hosts.txt"
t_eq "...and once they said yes it opens" "exit 0" "$(ag goto https://docs.example.invalid/)"
t_has "hosts lists it" "$(ag hosts >/dev/null; out)" "docs.example.invalid"
t_has "...and the client's site apart" "$(out)" "blank lane only, trackers blocked"
rm -f "$HOME/.local/state/harbor/chrome-hosts.txt" "$T_TMP/browser-client-hosts.txt"

t_section "the Claude-in-Chrome route hook reads the same list"
HK="$T_ROOT/context-rules/user/browser-route.sh"
HR="$T_TMP/hookroot"; mkdir -p "$HR/contracts" "$HR/bin" "$T_TMP/inj"
cp "$T_ROOT/bin/scope-roots.sh" "$T_ROOT/bin/library-log.sh" "$HR/bin/"; cp "$T_ROOT/contracts/roots.tsv" "$HR/contracts/"
printf '# A vendor\nads.example.net\n' > "$HR/contracts/browser-agent-hosts.txt"; cp "$T_ROOT/contracts/browser-blocked-hosts.txt" "$HR/contracts/"
cp "$HK" "$T_TMP/inj/browser-route.sh"
printf 'harbor\t%s\n' "$HR" > "$T_TMP/inj/projects.tsv"
hook() { printf '{"tool_input":{"url":"%s"}}' "$1" | env HARBOR_SCOPE_PRIVATE="$PV" sh "$T_TMP/inj/browser-route.sh" 2>/dev/null; }
t_eq "a core vendor is refused toward harbor chrome" "yes" "$(hook https://ads.example.net/x | grep -q 'harbor chrome' && echo yes || echo no)"
t_eq "an unlisted host is silent" "" "$(hook https://wiki.example.invalid/)"
printf '# An internal wiki\nwiki.example.invalid\n' > "$PV/browser-hosts.txt"
t_eq "a host only the private list holds is refused toward harbor chrome" "yes" "$(hook https://wiki.example.invalid/ | grep -q 'harbor chrome' && echo yes || echo no)"
rm -f "$PV/browser-blocked-hosts.txt"
t_has "hosts and no blocked list beside them: the hook says the site was not checked (harbor#1957)" "$(hook https://news.example.invalid/)" "Not checked: whether news.example.invalid bars AI agents"
: > "$PV/browser-blocked-hosts.txt"; t_eq "...with an empty one it is silent" "" "$(hook https://news.example.invalid/)"
rm -f "$HR/contracts/roots.tsv"
t_has "...and a layer that cannot be found is said too" "$(hook https://news.example.invalid/)" "Not checked: whether news.example.invalid bars AI agents"
t_done
