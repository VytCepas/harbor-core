#!/usr/bin/env sh
# access-chrome-mcp.ts and `vitals` (harbor#1778): it runs its own fixed row through the daemon, refuses an argument before
# the daemon, and is refused, not run blind, with no row. Split from session.test.sh for its 500-line budget.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"

t_section "vitals through the daemon"
: > "$CALLS"
t_eq "vitals runs through the daemon" "exit 0" "$(mcp vitals)"
t_eq "...as its fixed row of browser-script.tsv, by eval" 1 "$(n "^eval async () => { const ms = .*'long-animation-frame'")"
t_eq "...and refuses an argument before the daemon" "exit 1 0" "$(mcp vitals document.cookie) $(n "document.cookie")"
t_has "...naming vitals, not timing" "$(txt)" "vitals takes no arguments"
: > "$CALLS"; grep -v "^vitals	" "$X/contracts/browser-script.tsv" > "$T_TMP/bs.tsv" && cp "$T_TMP/bs.tsv" "$X/contracts/browser-script.tsv"
t_eq "with no vitals row, vitals is refused, not run blind" "exit 1" "$(mcp vitals)"
t_has "...naming the missing row" "$(txt)" "no vitals row in contracts/browser-script.tsv"
t_eq "...and the daemon never ran it" 0 "$(n "long-animation-frame")"
t_done
