#!/usr/bin/env sh
# 65-browser-route-platform-chrome — a Claude-in-Chrome navigation to a vendor UI
# that `harbor chrome` covers is refused, and the refusal names the command.
#
# WHY (2026-09-30). contracts/browser-routing.md made `harbor chrome` row 4's first
# choice the same day, and a session still reached for Claude in Chrome twice,
# told the operator ads.reddit.com was "blocked", and only found the route when the
# operator named it. `harbor chrome` is a CLI, not an MCP, so ToolSearch never
# surfaces it; a memory line is a document the model must remember to consult. The
# operator asked for it to be enforced, so this rides the call and DENIES it.
#
# ONE LIST, NOT TWO. The hosts are read from contracts/browser-agent-hosts.txt —
# the allowlist `harbor chrome` itself enforces — so a host added there for the
# CLI is refused here in the same commit. The harbor checkout is found through
# projects.tsv beside this file, the registry the box packs already share.
#
# BLOCKED SITES FIRST (harbor#1957): a host in contracts/browser-blocked-hosts.txt, or the private layer's, is refused
# outright, and the refusal names no other browser.
#
# SILENT ON EVERYTHING ELSE. A host not on the list (a client site) is Claude in
# Chrome's to open; a lookalike (`ads.reddit.com.evil.test`) does not match,
# because the rule is "equal to a listed host or a subdomain of one" — the same
# test access-browser-agent.sh applies.
#
# EDITORS stay on Claude in Chrome: harbor chrome has no eval, so it cannot assert
# grid focus and wrote Sheets keys into the wrong cells after harbor#903 took
# docs.google.com (2026-10-06). harbor chrome still admits them for reading. Sheets WRITES go through the
# Google Sheets connector (harbor#1507, decided 2026-11-11; pack 67 sheets-write-route names it).
EDITORS="docs.google.com"
#
# FAIL-OPEN, like every path in this engine: no jq, no payload, no registry row,
# no hosts file — print nothing, exit 0.
set -eu
command -v jq >/dev/null 2>&1 || exit 0
P="$(cat)"
[ -n "$P" ] || exit 0

case "$0" in */*) SELF_DIR="${0%/*}" ;; *) SELF_DIR=. ;; esac
REG="$SELF_DIR/projects.tsv"
[ -f "$REG" ] || exit 0
H="$(awk -F'\t' '$1 == "harbor" { print $2; exit }' "$REG")"
case "$H" in "~"*) H="$HOME${H#\~}" ;; esac
HOSTS="$H/contracts/browser-agent-hosts.txt"
BLOCK="$H/contracts/browser-blocked-hosts.txt"
[ -n "$H" ] && [ -f "$HOSTS" ] || exit 0
# The private layer's own hosts (browser-hosts.txt: internal UIs and client tools, which core names none of), read
# beside the core list; absent is the core list alone (contracts/private-layer.md). A list of blocked sites that should be
# there and does not read is said below, never silent (harbor#1957).
PHOSTS=""; PBLOCK=""; _noblock=''
if [ -f "$H/bin/scope-roots.sh" ]; then
  _pd="$(sh "$H/bin/scope-roots.sh" --private 2>/dev/null)" || { _pd=''; _noblock=1; }
  [ -z "$_pd" ] || { PHOSTS="$_pd/browser-hosts.txt"; PBLOCK="$_pd/browser-blocked-hosts.txt"; }
fi
{ [ ! -e "$PHOSTS" ] && [ ! -e "$PBLOCK" ]; } || [ -r "$PBLOCK" ] || _noblock=1
[ -f "$PHOSTS" ] || PHOSTS="/dev/null"
[ -r "$PBLOCK" ] || PBLOCK="/dev/null"
grep -qE '^[[:space:]]*[^#[:space:]]' "$BLOCK" 2>/dev/null || { _noblock=1; BLOCK="/dev/null"; }
# Is <host> a listed host or a subdomain of one, in the lists on stdin?
listed() { # <host>
  grep -v '^[[:space:]]*#' | awk -v h="$1" '
       NF { l = tolower($1); n = length(l)
            if (h == l || (length(h) > n && substr(h, length(h) - n) == "." l)) { f = 1; exit } }
       END { exit !f }'
}

# navigate carries .url; browser_batch carries navigate items in .actions.
URLS="$(printf '%s' "$P" | jq -r '
  .tool_input as $i
  | ([$i.url] + [($i.actions // [])[] | select(.name == "navigate") | .input.url])
  | .[] | select(type == "string" and . != "" and . != "back" and . != "forward")' 2>/dev/null || true)"
[ -n "$URLS" ] || exit 0

printf '%s\n' "$URLS" | while IFS= read -r U; do
  # the host as a browser reads it: the scheme, any slashes, a user name, a port, %2E and a last dot aside
  h="$(printf '%s' "$U" | tr 'A-Z' 'a-z' | sed 's|^https\{0,1\}:||; s|^[a-z][a-z0-9+.-]*://||; s|^[\\/]*||; s|[\\/?#].*||; s|.*@||; s|:.*||; s|%2e|.|g; s|[.]$||')"
  [ -n "$h" ] || continue
  # A site whose own rules bar AI agents (harbor#1957): no browser tool opens it, so this refusal names none.
  if cat "$BLOCK" "$PBLOCK" | listed "$h"; then
    printf 'HARBOR-DECISION deny: %s bars AI agents from its website (contracts/browser-blocked-hosts.txt), so no browser tool opens it, harbor chrome included, not even to read. Use the platform'"'"'s official API or connector (its access card names the route); what neither covers, tell the person what to do there themselves.\n' "$h"
    exit 0
  fi
  _ed=0
  for e in $EDITORS; do
    case "$h" in "$e"|*."$e") _ed=1 ;; esac
  done
  [ "$_ed" = 0 ] || continue
  if cat "$HOSTS" "$PHOSTS" | listed "$h"; then
    printf 'HARBOR-DECISION deny: %s is a vendor UI that `harbor chrome` covers, and logged-in browser work there goes through it, not Claude in Chrome (contracts/browser-routing.md row 4; the operator'"'"'s own Chrome profile). Use the harbor_chrome MCP tools when they are listed (a confined Bash command cannot reach Chrome): mcp__harbor_chrome__attach, then mcp__harbor_chrome__goto with args ["%s"], and read it with mcp__harbor_chrome__snapshot. Without them, in Bash: harbor chrome attach  (once per session; the operator clicks Allow, then Connect), then: harbor chrome goto '"'"'%s'"'"'  and read it with: harbor chrome snapshot\n' "$h" "$U" "$U"
    exit 0
  fi
  [ -z "$_noblock" ] || printf 'Not checked: whether %s bars AI agents from its website. Harbor'"'"'s list of such sites (contracts/browser-blocked-hosts.txt, or the private layer'"'"'s) is missing or does not read. An ad platform, a social network or a shop admin usually does: take its API or connector there.\n' "$h"
done
