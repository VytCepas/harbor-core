#!/usr/bin/env sh
# access-chrome-mcp.ts (harbor#1768): a client's live site opens in a blank lane only, with the trackers blocked; a refused
# host is the operator's yes or no (confirm_allow_host, behind an ask rule alone), kept in this machine's own list; and the
# read options reach the daemon as options. Against the fake daemon.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/server-env.sh"
CH="$T_TMP/browser-client-hosts.txt"; printf '# a client\nshop.example\n' > "$CH"
ADDED="$HOME/.local/state/harbor/chrome-hosts.txt"; mkdir -p "$WD"
TOOL=mcp__harbor_chrome__confirm_allow_host
ask() { jq -n --arg t "$TOOL" '{permissions: {ask: [$t]}}' > "$SETF"; }

t_section "a client's live site: a blank lane only, and only with the trackers blocked"
t_eq "in the signed-in lane it is refused" "exit 1" "$(mcp goto https://www.shop.example/)"
t_eq "...classed as a host refusal" host-refused "$(tail -n 1 "$T_TMP/timings.tsv" | cut -f9)"
t_has "...as a client's site, naming the blank lane" "$(txt)" 'mcp__harbor_chrome__attach with lane set and args ["--blank"]'
: > "$WD/.trackers-blocked"
t_eq "a stray marker does not open it in the signed-in lane" "exit 1" "$(mcp goto https://www.shop.example/)"
rm -f "$WD/.trackers-blocked"; : > "$WD/.headless"
t_eq "a blank lane with no tracker block refuses it" "exit 1" "$(mcp goto https://www.shop.example/)"
t_eq "...and the daemon never ran" 0 "$(n 'goto https://www.shop.example/')"
: > "$WD/.trackers-blocked"
t_eq "a blank lane with the trackers blocked opens it" "exit 0" "$(mcp goto https://www.shop.example/)"
t_eq "...over https alone" "exit 1" "$(mcp goto http://www.shop.example/)"
printf 'shop.example\n' > "$PH"; rm -f "$WD/.headless"
t_eq "a line in the private list does not open a client's site signed in" "exit 1" "$(mcp goto https://shop.example/)"
: > "$PH"; rm -f "$WD/.trackers-blocked"

t_section "a refused host is the operator's yes or no"
t_eq "an unlisted host is refused" "exit 1" "$(mcp goto https://docs.example.org/x)"
t_has "...naming the question and the call" "$(txt)" "quoting this call, and make it on a yes: $TOOL with args [\"docs.example.org\", \"<why>\"]"
t_eq "with no rule the call is refused" "exit 1" "$(mcp confirm_allow_host docs.example.org 'its docs')"
jq -n --arg t "$TOOL" '{permissions: {allow: [$t], ask: [$t]}}' > "$SETF"
t_eq "an allow rule, which would answer for the operator, is refused" "exit 1" "$(mcp confirm_allow_host docs.example.org 'its docs')"
t_eq "...and nothing was added" no "$([ -e "$ADDED" ] && echo yes || echo no)"
ask
t_eq "with the ask rule it runs" "exit 0" "$(mcp confirm_allow_host Docs.Example.org 'its docs')"
t_eq "...one line, lower-cased, under its why" "# the operator's yes: its docs|docs.example.org" "$(sed 's/^# [0-9-]*, /# /' "$ADDED" | paste -sd '|' -)"
t_eq "the host now opens" "exit 0" "$(mcp goto https://docs.example.org/x)"
t_eq "...and its subdomain" "exit 0" "$(mcp goto https://a.docs.example.org/)"
t_eq "...not its parent" "exit 1" "$(mcp goto https://example.org/)"
t_eq "asked again it is already allowed" "exit 0" "$(mcp confirm_allow_host docs.example.org 'again please')"
t_eq "...and the list did not grow" 2 "$(grep -c . "$ADDED")"
for _h in com github.io run.app 10.0.0.1 localhost 'https://x.example' 'a b.example' '*.example.org' '.example.org' 'x..example'; do
  t_eq "refused: $_h" "exit 1" "$(mcp confirm_allow_host "$_h" 'a reason')"
done
t_eq "one host under a shared domain is allowed" "exit 0" "$(mcp confirm_allow_host me.github.io 'own pages')"
t_eq "a client's site is refused" "exit 1" "$(mcp confirm_allow_host www.shop.example 'a look')"
t_eq "a why of two characters is refused" "exit 1" "$(mcp confirm_allow_host x.example.org no)"
mv "$X/contracts/browser-shared-suffix.txt" "$T_TMP/suffixes"
t_eq "with no list of shared domains every host is refused" "exit 1" "$(mcp confirm_allow_host x.example.org 'a reason')"
mv "$T_TMP/suffixes" "$X/contracts/browser-shared-suffix.txt"; mv "$CH" "$CH.off"
t_eq "...and with no list of clients' sites" "exit 1" "$(mcp confirm_allow_host x.example.org 'a reason')"
mv "$CH.off" "$CH"
printf 'www.deep.example\n' >> "$CH"
t_eq "the parent of a client's site is refused" "exit 1" "$(mcp confirm_allow_host deep.example 'a look')"
t_eq "no why is refused" "exit 1" "$(mcp confirm_allow_host x.example.org)"
t_eq "a why with a line break is refused" "exit 1" "$(mcp confirm_allow_host x.example.org "$(printf 'a\nevil.example')")"
t_eq "...and the list holds the two yeses" "docs.example.org me.github.io" "$(grep -v '^#' "$ADDED" | paste -sd ' ' -)"

t_section "the read options reach the daemon as options"
: > "$CALLS"
t_eq "find --regex with no pattern is refused" "exit 1" "$(mcp find --regex)"
t_eq "...and with two" "exit 1" "$(mcp find --regex a b)"
t_eq "a pattern passes" "exit 0" "$(mcp find --regex 'a|b')"
t_eq "...as the option's value" 1 "$(n '^find --regex=a|b$')"

t_section "a mutant without the ask-only check lets an allow rule answer"
jq -n --arg t "$TOOL" '{permissions: {allow: [$t]}}' > "$SETF"
sed -i.bak 's/if (askOnly \&\& /if (false \&\& askOnly \&\& /' "$SRV"
t_eq "the mutant runs it" "exit 0" "$(mcp confirm_allow_host m.example.org 'mutant')"
mv "$SRV.bak" "$SRV"
t_done
