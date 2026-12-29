#!/usr/bin/env sh
# `harbor chrome attach` and the agent profile (harbor#1778): the copy leaves out the service-worker cache, a plain copy stands
# in where a clone fails, an open sign-in window warns naming its opener instead of refusing, and network on the shell route
# names the MCP tool. Split from chrome.test.sh for its 500-line budget.
. "$(dirname "$0")/../../lib/core.sh"; t_init
AGENT="$T_ROOT/bin/access-browser-agent.sh"; unset HARBOR_ACCESS_CHROME
HARBOR_ACCESS_BROWSER_SETTLE=0; export HARBOR_ACCESS_BROWSER_SETTLE
. "$(dirname "$0")/../../cli/browser/agent-stub.sh"
AP="$T_TMP/agentprof"; W="$T_TMP/harbor-browser/claude-abc123def456"; REC="$T_TMP/.agent-chrome-sign-in"
aag() { HARBOR_ACCESS_AGENT_PROFILE="$AP"; export HARBOR_ACCESS_AGENT_PROFILE; ag "$@"; }
mkdir -p "$AP/Default/Service Worker/CacheStorage/c1" "$AP/Default/Service Worker/Database" "$AP/.hid"
for f in Default/Cookies 'Default/Service Worker/CacheStorage/c1/blob' 'Default/Service Worker/Database/MANIFEST' 'Default/Service Worker/.sw' 'Local State' .hid/x SingletonSocket; do : > "$AP/$f"; done
has() { for f in "$@"; do [ -f "$W/profile/$f" ] && printf 'yes ' || printf 'no '; done | sed 's/ $//'; }

t_section "the copy (harbor#1778: the cache was 3,528 of 4,551 files)"
t_eq "attach passes" "exit 0" "$(aag attach)"
t_eq "the copy carries the cookies, dot-files and the worker's database, not the lock files" "yes yes yes yes yes no" \
  "$(has Default/Cookies 'Local State' .hid/x 'Default/Service Worker/Database/MANIFEST' 'Default/Service Worker/.sw' SingletonSocket)"
t_eq "...nor the service-worker cache" no "$([ -e "$W/profile/Default/Service Worker/CacheStorage" ] && echo yes || echo no)"
aag detach >/dev/null
mkdir -p "$T_TMP/nocl"; printf '#!/bin/sh\ncase "$1" in -c*) exit 1 ;; esac\nexec /bin/cp "$@"\n' > "$T_TMP/nocl/cp"; chmod +x "$T_TMP/nocl/cp"
t_eq "where a clone fails (Linux, no APFS), attach still copies" "exit 0" "$(PATH="$T_TMP/nocl:$PATH" aag attach)"
t_eq "...by plain copy, the cache still left out" "yes yes no" "$(has Default/Cookies .hid/x 'Default/Service Worker/CacheStorage/c1/blob')"
aag detach >/dev/null

t_section "an open sign-in window warns, it does not refuse (harbor#1778: 19 refusals)"
: > "$CALLS"
t_eq "signin opens a window" "exit 0" "$(aag signin https://gist.github.com/)"
t_eq "...recording which session opened it" claude-abc123def456 "$(cut -f1 "$REC" 2>/dev/null)"
ln -s nowhere "$AP/SingletonLock"; printf 'claude-0pener0000000\t%s\n' "$(( $(date +%s) - 600 ))" > "$REC"
t_eq "with the window open, attach passes" "exit 0" "$(aag attach)"
t_has "...warning who opened it and when" "$(out)" "sign-in window is open (opened by session claude-0pener0000000 10 min ago)"
aag detach >/dev/null; rm -f "$REC"
t_eq "with no record of the opener, attach still passes" "exit 0" "$(aag attach)"
t_has "...warning without a name" "$(out)" "sign-in window is open; this copy"
t_hasnt "...and with no shell error about the record" "$(out)" "No such file"
aag detach >/dev/null; printf 'claude-x\tsoon\n' > "$REC"
t_eq "a record whose time is not a number" "exit 0" "$(aag attach)"
t_hasnt "...names no one" "$(out)" "opened by session"
aag detach >/dev/null
t_eq "signin --done while the window still holds the profile" "exit 0" "$(aag signin --done)"
t_eq "...keeps the record, so the next attach can name it" yes "$([ -e "$REC" ] && echo yes || echo no)"
rm -f "$AP/SingletonLock"
t_eq "signin --done once the window is gone" "exit 0" "$(aag signin https://gist.github.com/ >/dev/null; aag signin --done)"
t_eq "...forgets the opener" no "$([ -e "$REC" ] && echo yes || echo no)"

t_section "network is MCP only"
t_eq "network on the shell route is refused" "exit 1" "$(aag network)"
t_has "...pointing at the MCP tool, not at help" "$(out)" 'mcp__harbor_chrome__network'
t_done
