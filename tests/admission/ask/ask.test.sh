#!/usr/bin/env sh
# admission-ask.sh (harbor#1545): a call matching a permissions.ask rule gets a PreToolUse ask (a deny in auto mode or with no human); anything else gets no output.
set -u
. "$(dirname "$0")/../../lib/core.sh"
t_init

G="$T_ROOT/bin/admission-ask.sh"
cat > "$CLAUDE_CONFIG_DIR/settings.json" <<'JSON'
{"permissions":{"allow":["Bash(acme-write mutate *)"],"ask":["Bash(acme-write mutate *--apply*)","Bash(acme --write *)","Bash(git push:*)","mcp__harbor_chrome__confirm_click","mcp__harbor_chrome__confirm_consent","mcp__danger","mcp__glob_*","Monitor"]}}
JSON
mkdir -p "$HOME/proj/.claude"
printf '%s' '{"permissions":{"ask":["Bash(acme-sync set *--yes*)"]}}' > "$HOME/proj/.claude/settings.local.json"

verdict() { # <tool> [command] [extra json] — the decision the guard prints, "none" for a clean silence, "rc=N" for a crash
  _x="${3:-}"; [ -n "$_x" ] || _x='{}'
  _p="$(jq -cn --arg t "$1" --arg c "${2:-}" --arg d "$HOME/proj" --argjson x "$_x" '{tool_name:$t,tool_input:{command:$c},cwd:$d} + $x')" || { printf 'bad-payload'; return 0; }
  _o="$(printf '%s' "$_p" | sh "$G")"; _rc=$?
  [ "$_rc" = 0 ] || { printf 'rc=%s' "$_rc"; return 0; }
  _v="$(printf '%s' "$_o" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
  printf '%s' "${_v:-none}"
}

t_section "a Bash command that matches an ask rule asks"
t_eq "apply flag"            ask  "$(verdict Bash 'acme-write mutate 1 campaigns ops.json --apply')"
t_eq "after cd &&"           ask  "$(verdict Bash 'cd /x && acme --write foo')"
t_eq "after a pipe"          ask  "$(verdict Bash 'echo hi | acme-write mutate 1 c x --apply')"
t_eq "after a semicolon"     ask  "$(verdict Bash 'echo hi; acme --write x')"
t_eq "bare prefix of ' *'"   ask  "$(verdict Bash 'acme --write')"
t_eq "legacy :* form"        ask  "$(verdict Bash 'git push origin main')"
t_eq "Monitor runs it too"   ask  "$(verdict Monitor 'acme-write mutate 1 c x --apply')"
t_eq "project-local rule"    ask  "$(verdict Bash 'acme-sync set w1 tag.json --yes')"

t_section "a near miss does not ask"
t_eq "validate-only"         none "$(verdict Bash 'acme-write mutate 1 campaigns ops.json')"
t_eq "longer word"           none "$(verdict Bash 'acme --writex')"
t_eq "longer verb"           none "$(verdict Bash 'git pushy')"
t_eq "not at segment start"  none "$(verdict Bash 'echo acme --write x')"

t_section "a tool call matches by name"
t_eq "listed tool"           ask  "$(verdict mcp__harbor_chrome__confirm_click)"
t_eq "sibling tool"          none "$(verdict mcp__harbor_chrome__click)"
t_eq "server entry"          ask  "$(verdict mcp__danger__drop)"
t_eq "server name prefix"    none "$(verdict mcp__dangerous__x)"
t_eq "glob tool rule"        ask  "$(verdict mcp__glob_x__y)"
t_eq "glob tool near miss"   none "$(verdict mcp__glo__y)"

t_section "where no human can answer, the ask becomes a deny"
t_eq "bypass mode"           deny "$(verdict Bash 'acme --write x' '{"permission_mode":"bypassPermissions"}')"
t_eq "subagent transcript"   deny "$(verdict mcp__harbor_chrome__confirm_click '' '{"transcript_path":"/x/subagents/a.jsonl"}')"
t_eq "auto mode denies (its asks reach the classifier, harbor#1545)" deny "$(verdict Bash 'acme --write x' '{"permission_mode":"auto"}')"
t_eq "auto mode denies an MCP click too" deny "$(verdict mcp__harbor_chrome__confirm_click '' '{"permission_mode":"auto"}')"
t_eq "default mode still asks" ask  "$(verdict Bash 'acme --write x' '{"permission_mode":"default"}')"
t_eq "acceptEdits still asks"  ask  "$(verdict Bash 'acme --write x' '{"permission_mode":"acceptEdits"}')"

t_section "auto mode: the operator's yes to a question quoting this exact call lets it through once"
_iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%S.000Z; }
NOW="$(_iso "$(date +%s)")"; OLD="$(_iso $(( $(date +%s) - 7200 )))"
TP="$T_TMP/t.jsonl"
use() { jq -cn --arg i "$1" --arg n "$2" --argjson in "$3" '{type:"assistant",message:{content:[{type:"tool_use",id:$i,name:$n,input:$in}]}}' >> "$TP"; }
res() { jq -cn --arg i "$1" --arg c "$2" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:$i,content:[{type:"text",text:$c}]}]}}' >> "$TP"; }
ans() { # <id> <question> <answer> [timestamp] [sidechain] [offered labels, default the answer itself: a pick] [note] - the record Claude Code writes
  jq -cn --arg i "$1" --arg q "$2" --arg a "$3" --arg ts "${4:-$NOW}" --argjson sc "${5:-false}" --argjson o "${6:-null}" --arg n "${7:-}" \
    '{type:"user",isSidechain:$sc,timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:$i,content:"answered"}]},toolUseResult:{questions:[{question:$q,options:(($o // [$a, "No"]) | map({label:.}))}],answers:{($q):$a},annotations:(if $n == "" then {} else {($q):{notes:$n}} end)}}' >> "$TP"; }
refusal() { use c1 mcp__harbor_chrome__click '{"args":["e4"]}'; res c1 "  FAIL: hand-off: destructive click refused: 'button \"Delete campaign\"' (e4) matches 'delete' — the operator confirms one call"; }
ASKQ='Click `e4`, button "Delete campaign", in the ads console?'
cc() { verdict mcp__harbor_chrome__confirm_click '' "$(jq -cn --arg tp "$TP" --argjson a "${1:-[\"e4\"]}" '{permission_mode:"auto",transcript_path:$tp,tool_input:{args:$a}}')"; }
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'Yes, run it once'
t_eq "a yes quoting the ref and the refused label allows confirm_click" allow "$(cc)"
_ry="$(jq -cn --arg tp "$TP" '{tool_name:"mcp__harbor_chrome__confirm_click",tool_input:{args:["e4"]},permission_mode:"auto",transcript_path:$tp}' | sh "$G")"
t_has "...saying it runs once" "$_ry" 'runs once'
t_eq "...for that ref only" deny "$(cc '["e5"]')"
use k1 mcp__harbor_chrome__confirm_click '{"args":["e4"]}'; res k1 'clicked button by script'
t_eq "a completed confirm_click spends the yes" deny "$(cc)"
use q2 AskUserQuestion '{}'; ans q2 "$ASKQ" 'yes'
t_eq "a new yes after it allows the next one" allow "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 'Click `e4`?' 'Yes'
t_eq "a yes that names the ref but not the label is not enough" deny "$(cc)"
: > "$TP"; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'Yes'
t_eq "a yes with no refusal on record has no label to check" deny "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'No, leave it'
t_eq "a no denies" deny "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'Yes' "$OLD"
t_eq "a yes older than 30 min has lapsed" deny "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'Yes' "$NOW" true
t_eq "a subagent's record is not the operator's yes" deny "$(cc)"
: > "$TP"; refusal; use q1 Bash '{"command":"true"}'; ans q1 "$ASKQ" 'Yes'
t_eq "answers on another tool's result are not an AskUserQuestion" deny "$(cc)"
printf 'not json at all\n' > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" 'Yes'
t_eq "a broken transcript line is skipped, not fatal" allow "$(cc)"
t_eq "no transcript: the deny stands" deny "$(verdict mcp__harbor_chrome__confirm_click '' '{"permission_mode":"auto","transcript_path":"/nonexistent/t.jsonl","tool_input":{"args":["e4"]}}')"
: > "$TP"; use q1 AskUserQuestion '{}'; ans q1 'Run `acme --write x` now?' 'Yes, run it'
bv() { verdict Bash "$1" "$(jq -cn --arg tp "$TP" --arg c "$1" '{permission_mode:"auto",transcript_path:$tp,tool_input:{command:$c}}')"; }
t_eq "a command quoted whole in the question is allowed" allow "$(bv 'acme --write x')"
t_eq "...not a longer one" deny "$(bv 'acme --write x --all')"
_cfg3="$(cat "$CLAUDE_CONFIG_DIR/settings.json")"
printf '%s' '{"permissions":{"ask":["Bash(/cfg/bin/gate-approve.sh *)"]}}' > "$CLAUDE_CONFIG_DIR/settings.json"
: > "$TP"; use q1 AskUserQuestion '{}'; ans q1 'Run `/cfg/bin/gate-approve.sh merge 12` now?' 'Yes'
t_eq "the merge/deploy approval gate takes the operator's quoted yes too (D-97)" allow "$(bv '/cfg/bin/gate-approve.sh merge 12')"
t_eq "...for the quoted call only, not another PR" deny "$(bv '/cfg/bin/gate-approve.sh merge 13')"
use r1 Bash '{"command":"/cfg/bin/gate-approve.sh merge 12"}'; res r1 'merged'
t_eq "...and once: the completed run spends it" deny "$(bv '/cfg/bin/gate-approve.sh merge 12')"
: > "$TP"; use q1 AskUserQuestion '{}'; ans q1 'Run `/cfg/bin/gate-approve.sh merge 12` now?' 'No'
t_eq "...a no leaves it denied" deny "$(bv '/cfg/bin/gate-approve.sh merge 12')"
printf '%s' "$_cfg3" > "$CLAUDE_CONFIG_DIR/settings.json"
_rd="$(jq -cn --arg tp "$TP" '{tool_name:"mcp__harbor_chrome__confirm_click",tool_input:{args:["e9"]},permission_mode:"auto",transcript_path:$tp}' | sh "$G")"
t_has "the auto-mode deny names the AskUserQuestion way" "$_rd" 'Ask the operator with AskUserQuestion'
t_has "...and what confirm_click must quote" "$_rd" '`e9` and the label from the click'
t_eq "default mode still shows the dialog, yes or not" ask "$(verdict Bash 'acme --write x' "$(jq -cn --arg tp "$TP" '{permission_mode:"default",transcript_path:$tp}')")"
# The label requirement removed, a yes naming only the ref passes: the "not enough" arm above can fail.
MU="$T_TMP/mut-bin"; mkdir -p "$MU"; cp "$T_ROOT/bin/library-admission.sh" "$MU/"
sed 's/and ((\$labels\[lanekey(\$call.lane; \$call.ref)\] \/\/ "") as \$l | \$l != "" and (\$qq | contains(\$l | norm)))//' "$G" > "$MU/admission-ask.sh"
t_eq "the label mutant differs from the guard" yes "$(cmp -s "$G" "$MU/admission-ask.sh" || echo yes)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 'Click `e4`?' 'Yes'
_G="$G"; G="$MU/admission-ask.sh"
t_eq "and without the label check a ref-only yes is allowed" allow "$(cc)"
G="$_G"

t_section "a yes clears only what it says yes to: both readers, ask_approved and floor_question_yes, on the same record"
AC='acme --write x'
fq() { ( DIR="$T_ROOT/bin"; . "$T_ROOT/bin/library-admission.sh"; floor_question_yes "$TP" "$1" ) >/dev/null 2>&1 && printf allow || printf deny; }
both() { printf '%s %s' "$(bv "$1")" "$(fq "$1")"; }
one() { : > "$TP"; use q1 AskUserQuestion '{}'; ans q1 "$1" "$2" "$NOW" false "${3:-null}" "${4:-}"; }
YN='["Yes, run it once (Recommended)","No, leave it"]'
for _a in 'Yes' 'Yes (Recommended)' 'Yes, run it once (Recommended)' 'Yes, allow 30 min (Recommended)' 'Yes, go ahead' 'Yes, approve it' 'Yes - do it once'; do
  one "Run \`$AC\`?" "$_a"; t_eq "picked: $_a" "allow allow" "$(both "$AC")"
done
for _a in 'Yes' 'yes' ' YES. '; do one "Run \`$AC\`?" "$_a" "$YN"; t_eq "typed: '$_a'" "allow allow" "$(both "$AC")"; done
for _a in 'Yes, but not this one' 'Yes, only after the backup' 'Yes, if CI is green' 'Yes, once CI is green' "Yes, don't delete it" "Yes, don$(printf '\342\200\231')t delete it" \
  'Yes, without the flag' 'Yes, except prod' 'Yes, the other one instead' 'Yes, when I am back' 'Yes, no changes' 'Yes/No in auto mode' 'Yesterday it was fine' 'No' 'No, yes to the rest'; do
  one "Run \`$AC\`?" "$_a"; t_eq "picked, a condition or no yes: $_a" "deny deny" "$(both "$AC")"
  one "Run \`$AC\`?" "$_a" "$YN"; t_eq "typed: $_a" "deny deny" "$(both "$AC")"
done
for _a in 'Yes, wait for Monday' 'Yes, bet ne prod' 'Yes, run it once (Recommended), No, leave it' 'yes, run it once'; do
  one "Run \`$AC\`?" "$_a" "$YN"; t_eq "typed, more than a bare yes and no offered label: $_a" "deny deny" "$(both "$AC")"
done
one "Run \`$AC\`?" 'Yes' '["Yes","No"]' 'only on staging'
t_eq "a pick the operator wrote a note beside is not a plain yes" "deny deny" "$(both "$AC")"
for _q in "Run \`$AC --all\`?" "Run \`cd /y && $AC\`?" "Run $AC?" "Run \`acme --write 'x'\`?" "Run \`acme  --write x\`?" "After \`ls\` $AC then \`pwd\`?"; do
  one "$_q" Yes; t_eq "a yes to another text clears nothing: $_q" "deny deny" "$(both "$AC")"
done
one "Run \` $AC \`?" Yes; t_eq "blanks at the ends of the quote do not count" "allow allow" "$(both "$AC")"
one "Run \`echo hi $AC\`?" Yes
t_eq "a line break is not a blank: it makes two commands of one" "deny deny" "$(both "echo hi
$AC")"
one "Run \`echo hi
$AC\`?" Yes; t_eq "...and a command of two lines quoted as it is clears" "allow allow" "$(both "echo hi
$AC")"
one "Run \`$AC\`?" Yes; ans q1 "Run \`$AC\` now?" No
t_eq "a later no to the same command ends the yes" "deny deny" "$(both "$AC")"
one "Run \`$AC\`?" Yes; ans q1 "Run \`$AC\` now?" 'Yes, but not today'
t_eq "...and so does a later yes with a condition" "deny deny" "$(both "$AC")"
one "Run \`$AC\`?" Yes; ans q1 "Run \`$AC --all\`?" No
t_eq "...a later no to another command does not" "allow allow" "$(both "$AC")"
one "Run \`$AC\`?" Yes; ans q1 "Still run $AC?" No
t_eq "...a later no that names it with no backticks does" "deny deny" "$(both "$AC")"
one "Run \`$AC\`?" Yes; use r1 Bash "$(jq -cn --arg c " acme  --write x" '{command:$c}')"; res r1 ok
t_eq "a respaced run spends the yes" "deny deny" "$(both "$AC")"
one "Run \`$AC\`?" Yes; use r1 Monitor "$(jq -cn --arg c "$AC" '{command:$c}')"; res r1 ok
t_eq "...and so does a run by Monitor" "deny deny" "$(both "$AC")"
_rq="$(jq -cn --arg c "$AC" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:"auto"}' | sh "$G")"
t_has "the deny says to quote exactly the command" "$_rq" 'exactly the whole command between backticks'
t_has "...and which answers clear it" "$_rq" 'Yes, run it once'

t_section "a vendor's consent: one quoted yes, one click (harbor#1910)"
cs() { verdict mcp__harbor_chrome__confirm_consent '' "$(jq -cn --arg tp "$TP" --argjson i "$1" '{permission_mode:"auto",transcript_path:$tp,tool_input:$i}')"; }
CJ='{"args":["e40","Allow","Example App","accounts.google.com"]}'
one "Allow Example App?" Yes
t_eq "a yes that quotes no call is none" deny "$(cs "$CJ")"
one "Click \`mcp__harbor_chrome__confirm_consent $CJ\`?" Yes
t_eq "a yes to the quoted call" allow "$(cs "$CJ")"
t_eq "...not for another app" deny "$(cs '{"args":["e40","Allow","Other App","accounts.google.com"]}')"
t_eq "...nor another host" deny "$(cs '{"args":["e40","Allow","Example App","evil.example"]}')"
t_eq "...nor from a subagent, whose clicks this transcript never shows" deny "$(verdict mcp__harbor_chrome__confirm_consent '' "$(jq -cn --arg tp "$TP" --argjson i "$CJ" '{permission_mode:"auto",transcript_path:$tp,tool_input:$i,agent_id:"a1"}')")"
use c1 mcp__harbor_chrome__confirm_consent "$CJ"; res c1 'clicked button by script'
t_eq "...and it runs once" deny "$(cs "$CJ")"
one "Click \`mcp__harbor_chrome__confirm_consent $CJ\`?" No
t_eq "a no" deny "$(cs "$CJ")"

t_section "a yes to a tool call names the tool and each value whole; a click's label is the one on record"
tl() { verdict mcp__danger__drop '' "$(jq -cn --arg tp "$TP" --argjson i "$1" '{permission_mode:"auto",transcript_path:$tp,tool_input:$i}')"; }
J='{"name":"db-1","id":12}'
one "Run \`mcp__danger__drop $J\`?" 'Yes, allow it (Recommended)'
t_eq "the call quoted as its name and its whole input as JSON" allow "$(tl "$J")"
t_eq "...the same input with its keys in another order" allow "$(tl '{"id":12,"name":"db-1"}')"
t_eq "...another value" deny "$(tl '{"name":"db-2","id":12}')"
t_eq "...fewer values" deny "$(tl '{"name":"db-1"}')"
t_eq "...no value" deny "$(tl '{}')"
t_eq "...one more value" deny "$(tl '{"name":"db-1","id":12,"force":true}')"
use k1 mcp__danger__drop '{"id":12,"name":"db-1"}'; res k1 ok
t_eq "...and the completed call spends it" deny "$(tl "$J")"
for _q in "Call mcp__danger__drop with \`$J\`?" "Call mcp__danger__archive with \`$J\`, in place of mcp__danger__drop?" "Run \`mcp__danger__archive $J\`, not \`mcp__danger__drop\`?"; do
  one "$_q" Yes; t_eq "the input quoted without its own tool's name before it clears nothing: $_q" deny "$(tl "$J")"
done
one 'Run `mcp__danger__drop {"id":1,"id":2}`?' Yes
t_eq "a key given twice is not the call it reads as" deny "$(tl '{"id":2}')"
one "Run \`mcp__danger__drop $J\`?" Yes; ans q1 'Still call mcp__danger__drop on db-1?' No
t_eq "a later no that names the tool in words ends the yes" deny "$(tl "$J")"
one 'Run `mcp__danger__drop {"dry_run":true,"force":false}`?' Yes
t_eq "values swapped between two names" deny "$(tl '{"dry_run":false,"force":true}')"
one 'Run `mcp__danger__drop {"from":"a","note":"","q":"SELECT \"x\""}`?' Yes
t_eq "an empty value and a quoted one inside" allow "$(tl '{"from":"a","note":"","q":"SELECT \"x\""}')"
for _q in 'Run mcp__danger__drop on table `x`, limit 10?' 'Run `mcp__danger__drop(table="x", dry_run=true)`?' 'Run mcp__danger__drop with table "x" and dry_run true?'; do
  one "$_q" Yes; t_eq "a call told in words clears nothing: $_q" deny "$(tl '{"table":"x"}')"
done
one 'Run `mcp__danger__drop {}`?' Yes
t_eq "a call with no input is quoted with its empty input" allow "$(tl '{}')"
t_eq "...and that is no yes to one with input" deny "$(tl "$J")"
for _q in 'Run `mcp__danger__drop`?' 'Run `mcp__danger__drop` on table x only?' "Call \`mcp__danger__drop\` with \`$J\`?"; do
  one "$_q" Yes; t_eq "the bare name is no yes to a call with no input: $_q" deny "$(tl '{}')"
done
one "Run \`mcp__danger__drop_all $J\`?" Yes
t_eq "a yes to a tool with a longer name" deny "$(tl "$J")"
_rj="$(jq -cn --argjson i '{"name":"a`b"}' '{tool_name:"mcp__danger__drop",tool_input:$i,permission_mode:"auto"}' | sh "$G" | jq -r .hookSpecificOutput.permissionDecisionReason)"
t_has "the refusal prints the text to quote, a backtick inside it escaped" "$_rj" 'mcp__danger__drop {"name":"a\u0060b"}`'
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" Yes
use c2 mcp__harbor_chrome__click '{"args":["e4"]}'; res c2 "destructive click refused: 'button \"Delete account\"' (e4) matches 'delete'"
t_eq "the ref now names another button: the old yes is not for it" deny "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" Yes; refusal
t_eq "...the same button refused again keeps it" allow "$(cc)"
# A lane is another browser session: the yes names it, the refusal comes from it, and one click in any lane spends the yes.
cl() { verdict mcp__harbor_chrome__confirm_click '' "$(jq -cn --arg tp "$TP" --arg l "$1" '{permission_mode:"auto",transcript_path:$tp,tool_input:{args:["e4"],lane:$l}}')"; }
t_eq "a yes that names no lane is not for a click in lane b" deny "$(cl b)"
use k1 mcp__harbor_chrome__confirm_click '{"args":["e4"],"lane":"a"}'; res k1 clicked
t_eq "a click on that ref in another lane spends the yes" deny "$(cc)"
refusal_b() { use c3 mcp__harbor_chrome__click '{"args":["e4"],"lane":"b"}'; res c3 "destructive click refused: 'button \"Delete campaign\"' (e4) matches 'delete'"; }
: > "$TP"; refusal_b; use q1 AskUserQuestion '{}'; ans q1 'Click `lane b e4`, button "Delete campaign"?' Yes
t_eq "a yes that names the lane is for that lane" allow "$(cl b)"
t_eq "...not for another one" deny "$(cl c)"
t_eq "...nor for the session without a lane" deny "$(cc)"
# e4 of another lane is another element: its refusal does not end this yes, and a yes for one session is not for the other.
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" Yes
use c4 mcp__harbor_chrome__click '{"args":["e4"],"lane":"b"}'; res c4 "destructive click refused: 'button \"Delete account\"' (e4) matches 'delete'"
t_eq "a refusal of e4 in lane b leaves the yes for e4 without a lane" allow "$(cc)"
: > "$TP"; refusal; refusal_b; use q1 AskUserQuestion '{}'; ans q1 'Click `lane b e4`, button "Delete campaign"?' Yes
t_eq "a yes for lane b is not for the session without a lane, refused there too" deny "$(cc)"
: > "$TP"; use c5 mcp__harbor_chrome__click '{"args":["e4"],"lane":"a"}'; res c5 "destructive click refused: 'button \"Delete campaign\"' (e4) matches 'delete'"
use q1 AskUserQuestion '{}'; ans q1 'Click `e4`, a button "Delete campaign"?' Yes
t_eq "the article a does not name lane a" deny "$(cl a)"
for _q in 'Click `lane b-2 e4`, button "Delete campaign"?' 'Click `e4`, button "Delete campaign", never in lane b?' 'Click e4, button "Delete campaign", in lane b?'; do
  : > "$TP"; refusal_b; use q1 AskUserQuestion '{}'; ans q1 "$_q" Yes; t_eq "no yes for lane b: $_q" deny "$(cl b)"; done
for _q in 'Click `e4`, button "Delete campaign", in lane b?' 'Click `e4`, button "Delete campaign" (lanes: b)?' 'Click e4, button "Delete campaign"?'; do
  : > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$_q" Yes; t_eq "no yes for the session without a lane: $_q" deny "$(cc)"; done
: > "$TP"; use c6 mcp__harbor_chrome__click '{"args":["e4"]}'; res c6 "destructive click refused: 'button \"Delete lane 3\"' (e4) matches 'delete'"
use q1 AskUserQuestion '{}'; ans q1 'Click `e4`, button "Delete lane 3"?' Yes
t_eq "a label that holds the word lane names no lane" allow "$(cc)"
: > "$TP"; refusal; use q1 AskUserQuestion '{}'; ans q1 "$ASKQ" Yes; ans q1 'Still click e4?' No
t_eq "a later no that names the ref in words ends the yes" deny "$(cc)"
_rc="$(jq -cn '{tool_name:"mcp__harbor_chrome__confirm_click",tool_input:{args:["e4"],lane:"b"},permission_mode:"auto"}' | sh "$G" | jq -r .hookSpecificOutput.permissionDecisionReason)"
_rg="$(jq -cn '{tool_name:"mcp__harbor_chrome__confirm_click",tool_input:{args:["#go"]},permission_mode:"auto"}' | sh "$G" | jq -r .hookSpecificOutput.permissionDecisionReason)"
t_hasnt "a selector is no ref, so the refusal does not say to quote it" "$_rg" '`#go`'
t_has "the refusal of a click prints the text to quote, its lane in it" "$_rc" '`lane b e4`'
# The list of yes labels is closed: any other word may be a condition, so it waits (harbor#1862).
for _l in "Yes, run it once now" "Yes, approve it" "Yes, run this one"; do one "Run \`$AC\`?" "$_l"; t_eq "a listed label: $_l" "allow allow" "$(both "$AC")"; done
for _l in "Yes, hold it" "Yes, hold the push" "Yes, hold" "Yes, put it on hold" "Yes, once approved" "Yes, once checks pass" "Yes, once main is green" "Yes, I'll click it myself" \
  "Yes, just run it myself" "Yes, let me run it myself" "Yes, delete the drafts" "Yes, push" "Yes, discard it" "Yes, merge #12" "Yes, run it tomorrow" "Yes, run it with --dry-run" "Yes, delete it in staging"; do
  one "Run \`$AC\`?" "$_l"; t_eq "any other label: $_l" "deny deny" "$(both "$AC")"; done
: > "$TP"; use q1 AskUserQuestion '{}'; jq -cn --arg q "Run \`$AC\`?" --arg ts "$NOW" '{type:"user",isSidechain:false,timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:"q1",content:"answered"}]},toolUseResult:{questions:[{question:$q,options:[{label:"Yes"}]}],answers:{($q):"Yes"},annotations:{($q):{notes:["not before Monday"]}}}}' >> "$TP"
t_eq "a note in an unexpected shape is still a note" deny "$(bv "$AC")"
t_eq "...nor when a variable carries the -v" ask "$(verdict Bash "F=-v; printf \$F 'a[\$(true; acme --write x)]' y")"
for _p in "printf -? 'a[\$(true; acme --write x)]' y" "printf * 'a[\$(true; acme --write x)]' y" "test -v 'a[\$(true; acme --write x)]'" "[ 'a[\$(true; acme --write x)]' -eq 1 ]"; do
  t_eq "a subscript a shell may run is not plain text: $_p" ask "$(verdict Bash "$_p")"; done
t_eq "printf -v runs a subscript in zsh, so it is not plain text" ask "$(verdict Bash "printf -v 'a[\$(true; acme --write x)]' y")"

t_section "an ask pattern that is only text in a quoted heredoc written to a file, or in an echo or printf argument, is not held"
x() { t_eq "$1: $2" "$1" "$(verdict Bash "$2")"; }
Q="'EOF'"; BODY='# setup
cd /srv && acme --write x
acme --write y'
hd() { printf 'cat > /tmp/s/%s <<%s\n%s\nEOF%s' "$1" "$2" "$BODY" "${3:-}"; }   # <file> <delimiter as typed> [what follows]
x none "$(hd note.md "$Q")"
x none "$(hd setup.sh "$Q")"
x none "$(hd test_a.py '"EOF"')"
x none "$(hd note.md '\EOF')"
x none "mkdir -p /tmp/s && $(hd note.md "$Q" '
ls -l /tmp/s; wc -l /tmp/s/note.md')"
x none "tee /tmp/s/note.md <<$Q
$BODY
EOF"
x none "D=\$(mktemp -d)
cat > \$D/note.md <<$Q
$BODY
EOF"
x none 'echo "next: cd /srv && acme --write x"'
x none "echo 'first; acme --write x' >> /tmp/s/log.md"
x none "printf '%s\\n' 'one | acme --write x' > /tmp/s/log.md"
x none 'echo "one
acme --write x"'
t_eq "nor is it in auto mode" none "$(verdict Bash "$(hd note.md "$Q")" '{"permission_mode":"auto"}')"
t_eq "a bare Monitor rule still holds every Monitor call" ask "$(verdict Monitor 'echo "a; acme --write x"')"

t_section "...while the same text that runs, or could, still asks"
x ask "sh <<$Q
$BODY
EOF"
x ask "bash -s <<$Q
$BODY
EOF"
x ask "python3 - <<$Q
$BODY
EOF"
x ask "P=sh; \$P <<$Q
$BODY
EOF"
x ask "ssh host <<$Q
$BODY
EOF"
x ask "cat <<$Q | sh
$BODY
EOF"
x ask "cat <<$Q | tee /tmp/s/a.sh | sudo bash
$BODY
EOF"
x ask "$(hd setup.sh "$Q" '
sh /tmp/s/setup.sh')"
x ask "$(hd setup.sh "$Q" '
. /tmp/s/setup.sh')"
x ask "$(hd setup.sh "$Q" '
chmod +x /tmp/s/setup.sh; /tmp/s/setup.sh')"
x ask "$(hd setup.py "$Q" '
python3 /tmp/s/setup.py')"
x ask 'echo "true; acme --write x" | sh'
x ask 'echo "true; acme --write x" | python3 -'
x ask 'printf "true; acme --write x" | xargs -0 sh -c'
x ask 'eval "true; acme --write x"'
x ask 'bash -c "true; acme --write x"'
x ask 'cat <<< "true; acme --write x" | bash'
x ask 'echo "a; acme --write x" > >(sh)'
x ask 'echo "$(true; acme --write x)"'
x ask 'echo "`true; acme --write x`"'
BODY='$(true; acme --write x)'
x ask "$(hd note.md EOF)"
BODY='`true; acme --write x`'
x ask "$(hd note.md EOF)"
BODY='acme --write y'
x ask "$(hd note.md "$Q" '
acme --write x')"
x ask "$(hd note.md "$Q" ' && acme --write x')"
x ask "cd /srv; acme --write x; $(hd note.md "$Q")"
x ask 'echo "a; acme --write x"; acme --write y'
x ask 'echo "a; acme --write x" && /usr/local/bin/acme --write y'
x ask 'echo "a; acme --write x" && D=1 acme --write y'
x ask 'cat() { sh; }; cat <<'"$Q"'
acme --write y
EOF'
x ask 'alias cat=sh; echo "a; acme --write x"'
x ask 'echo $[1<<2]
acme --write x
2]'  # harbor#1850: a << in the old arithmetic opens no heredoc
x ask 'PATH=/tmp/s:$PATH; echo "a; acme --write x"; cat /tmp/s/a'
x ask "cat > /tmp/s/note.md <<$Q
acme --write y"
_cfg5="$(cat "$CLAUDE_CONFIG_DIR/settings.json")"
printf '%s' '{"permissions":{"ask":["Bash(acme --write *)","Bash(tee *)","Bash(*--apply*)"]}}' > "$CLAUDE_CONFIG_DIR/settings.json"
x ask 'echo "a; acme --write x" | tee /tmp/s/f'
x ask 'echo "a; b --apply"'
printf '%s' "$_cfg5" > "$CLAUDE_CONFIG_DIR/settings.json"
NA="$T_TMP/no-awk"; mkdir -p "$NA"; cp "$T_ROOT/bin/admission-ask.sh" "$T_ROOT/bin/library-admission.sh" "$NA/"; _G="$G"; G="$NA/admission-ask.sh"
x ask 'echo "with no parser beside it; acme --write x"'
G="$_G"

t_section "a bare entry matches every call of that tool"
_cfg="$(cat "$CLAUDE_CONFIG_DIR/settings.json")"
printf '%s' '{"permissions":{"ask":["Bash"]}}' > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "bare Bash, any command" ask  "$(verdict Bash 'ls -la')"
t_eq "bare Bash, an MCP call" none "$(verdict mcp__harbor_chrome__click)"
printf '%s' "$_cfg" > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "bare Monitor"          ask  "$(verdict Monitor 'tail -f x')"

t_section "metered network (status.network, 2026-11-19): bulk downloads ask while status-network.sh says so"
NR="$HOME/.local/state/harbor/net"; mkdir -p "$NR"
printf '%s\n' 'Bash(docker pull *)' 'Bash(npm install*)' > "$NR/ask-rules"
t_eq "docker pull asks on mobile data"      ask  "$(verdict Bash 'docker pull ubuntu')"
t_eq "after cd && too"                       ask  "$(verdict Bash 'cd /x && npm install')"
t_eq "auto mode denies it"                   deny "$(verdict Bash 'docker pull ubuntu' '{"permission_mode":"auto"}')"
_rm="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"docker pull ubuntu"},"permission_mode":"auto"}' | sh "$G")"
t_has "the reason says metered, not a live system" "$_rm" 'the network is metered'
t_has "and names the operator's way through" "$_rm" '! <command>'
t_eq "a small command is not held"           none "$(verdict Bash 'git status')"
t_eq "a settings rule still says live system" ask "$(verdict Bash 'acme --write x')"
_rs="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"acme --write x"}}' | sh "$G")"
t_hasnt "and its reason is not the metered one" "$_rs" 'metered'
_cfg2="$(cat "$CLAUDE_CONFIG_DIR/settings.json")"; printf '{}' > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "no ask rules in settings at all: metered rules still hold" ask "$(verdict Bash 'docker pull ubuntu')"
printf '%s' "$_cfg2" > "$CLAUDE_CONFIG_DIR/settings.json"
touch -t "$(date -r $(( $(date +%s) - 600 )) +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$(( $(date +%s) - 600 ))" +%Y%m%d%H%M.%S)" "$NR/ask-rules"
t_eq "rules older than 5 min (the tick stopped) are not trusted" none "$(verdict Bash 'docker pull ubuntu')"
rm -rf "$NR"
t_eq "no rules file: unmetered, nothing held" none "$(verdict Bash 'docker pull ubuntu')"

t_section "D-97: an exact allow rule outranks the bare-prefix reading of an ask, so the lockfile install runs and a new package asks"
_cfg4="$(cat "$CLAUDE_CONFIG_DIR/settings.json")"
printf '%s' '{"permissions":{"ask":["Bash(npm install *)","Bash(npm i *)","Bash(git push *)"],"allow":["Bash(npm install)","Bash(npm i)","Bash(npm ci *)"]}}' > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "bare npm install does not ask"          none "$(verdict Bash 'npm install')"
t_eq "bare npm i after cd && does not ask"    none "$(verdict Bash 'cd /x && npm i')"
t_eq "nor in auto mode"                       none "$(verdict Bash 'npm install' '{"permission_mode":"auto"}')"
t_eq "npm install <pkg> still asks"           ask  "$(verdict Bash 'npm install left-pad')"
t_eq "npm i <pkg> still asks"                 ask  "$(verdict Bash 'npm i -D left-pad')"
t_eq "...and is denied in auto mode"          deny "$(verdict Bash 'npm install left-pad' '{"permission_mode":"auto"}')"
t_eq "a bare prefix with no exact allow still asks" ask "$(verdict Bash 'git push')"
mkdir -p "$HOME/.local/state/harbor/net"; printf '%s\n' 'Bash(npm i *)' > "$HOME/.local/state/harbor/net/ask-rules"
t_eq "a metered rule never yields: bare npm i asks on mobile data" ask "$(verdict Bash 'npm i')"
rm -rf "$HOME/.local/state/harbor/net"
printf '%s' "$_cfg4" > "$CLAUDE_CONFIG_DIR/settings.json"

t_section "on a member box the dispatcher decides, so no verdict is printed"
M="$T_TMP/member-bin"; mkdir -p "$M"
cp "$T_ROOT/bin/admission-ask.sh" "$T_ROOT/bin/library-admission.sh" "$M/"; : > "$M/harbor-member-mode"
_mo="$(jq -cn --arg d "$HOME/proj" '{tool_name:"Bash",tool_input:{command:"acme --write x"},cwd:$d}' | sh "$M/admission-ask.sh" 2>/dev/null)"
t_hasnt "member mode prints no ask" "x$_mo" 'permissionDecision'

t_section "the reason names the rule; faults stay silent"
_r="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"acme --write x"}}' | sh "$G")"
t_has "reason names the rule" "$_r" 'Bash(acme --write *)'
t_has "an ask's reason waits for a yes" "$_r" 'waits for your yes'
_ra="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"acme --write x"},"permission_mode":"auto"}' | sh "$G")"
t_has "an auto-mode deny tells the model the operator can run it" "$_ra" 'they run it as `! <command>`'
t_hasnt "an auto-mode deny never says it waits for a yes" "$_ra" 'waits for your yes'
t_eq "malformed stdin"       ""   "$(printf 'not json' | sh "$G")"
printf 'broken' > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "broken settings"       none "$(verdict Bash 'acme --write x')"
t_done
