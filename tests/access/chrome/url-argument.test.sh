#!/usr/bin/env sh
# access-chrome-mcp.ts (harbor#1778): goto and tab-new take {url} as agents send it, both at once is refused, and the error
# ledger names a misuse and a gone relay by class, not `other`. Split from session.test.sh for its 500-line budget.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"

t_section "goto takes {url} (harbor#1778)"
: > "$CALLS"
rpc '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"goto","arguments":{"url":"https://gist.github.com/account/u"}}}' >/dev/null
t_eq "goto takes {url} as well as {args: [url]}: agents send both" 1 "$(n 'goto https://gist.github.com/account/u')"
t_eq "...and other verbs do not: a url beside no args stays nothing" "exit 1" "$(rpc '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"click","arguments":{"url":"x"}}}' | jq -r 'if .result.isError then "exit 1" else "exit 0" end')"
t_has "...as does tab-new, through the shell agent" "$(rpc '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"tab_new","arguments":{"url":"https://gist.github.com/account/t"}}}' | jq -r '.result.content[0].text')" "arg=https://gist.github.com/account/t"
: > "$CALLS"
t_eq "args and url together are refused, not one silently dropped" "args or url, not both" "$(rpc '{"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"goto","arguments":{"args":["https://gist.github.com/a"],"url":"https://gist.github.com/b"}}}' | jq -r '.result.content[0].text' | grep -o 'args or url, not both')"
t_eq "...and nothing reached the daemon" 0 "$(grep -c . "$CALLS")"

t_section "the ledger names the class of a failure (harbor#1778: 66 of 87 errors were other)"
ledger() { tail -n 1 "$T_TMP/timings.tsv" | cut -f8,9 | tr '\t' ' '; }
t_eq "two urls are refused" "exit 1" "$(mcp goto https://gist.github.com/a https://gist.github.com/b)"
t_eq "...a misuse, classed usage" "error usage" "$(ledger)"
printf '%s\n' "$(jq -cn '{jsonrpc:"2.0",id:9,method:"tools/call",params:{name:"tab_list",arguments:{lane:"gone1"}}}')" | envs bun "$SRV" >/dev/null 2>&1
t_eq "a lane with no Chrome connected is classed no-chrome" "error no-chrome" "$(ledger)"
t_done
