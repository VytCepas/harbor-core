#!/usr/bin/env sh
# admission-ask.sh on the file tools (D-98): an `Edit(<path>)` ask rule holds an edit of that file, however the path is spelled, and in auto
# mode a "Yes" to a question quoting the file's full path in backticks opens that one file for 30 minutes.
set -u
. "$(dirname "$0")/../../lib/core.sh"
t_init

G="$T_ROOT/bin/admission-ask.sh"
HOME="$(CDPATH= cd -P -- "$HOME" && pwd -P)"; export HOME   # physical, so an expected path is what the guard prints
R="$HOME/proj"; WF="$R/.github/workflows"; mkdir -p "$WF" "$R/src" "$R/.claude"
WR='Edit(//**/.github/workflows/**)'
rules() { for _r in "$@"; do printf '%s\n' "$_r"; done | jq -Rsc '{permissions:{ask:(split("\n") | map(select(. != "")))}}' > "$CLAUDE_CONFIG_DIR/settings.json"; }
pay() { # <tool> <path> [extra json]
  jq -cn --arg t "$1" --arg p "$2" --arg d "$R" --argjson x "${3:-null}" \
    '{tool_name:$t,tool_input:(if $t == "NotebookEdit" then {notebook_path:$p} else {file_path:$p,new_string:"x"} end),cwd:$d} + ($x // {})'; }
v() { # <tool> <path> [extra json] — the decision, "none" for a clean silence, "rc=N" for another exit
  pay "$@" > "$T_TMP/pay.json"; _o="$(sh "$G" < "$T_TMP/pay.json" 2>"$T_TMP/err")"; _rc=$?
  [ "$_rc" = 0 ] || { printf 'rc=%s' "$_rc"; return 0; }
  [ -n "$_o" ] || { printf none; return 0; }
  printf '%s' "$_o" | jq -r '.hookSpecificOutput.permissionDecision // "odd"'
}
rules "$WR"

t_section "every file tool is held, in the mode the session is in"
t_eq "the fixture's workflows folder exists (Claude's sandbox can refuse it: run this suite outside)" yes "$([ -d "$WF" ] && echo yes)"
for _t in Edit Write MultiEdit NotebookEdit; do t_eq "$_t of a workflow file asks" ask "$(v "$_t" "$WF/ci.yml")"; done
t_eq "a read of it does not"               none "$(v Read "$WF/ci.yml")"
t_eq "acceptEdits asks"                    ask  "$(v Edit "$WF/ci.yml" '{"permission_mode":"acceptEdits"}')"
t_eq "auto mode denies"                    deny "$(v Edit "$WF/ci.yml" '{"permission_mode":"auto"}')"
t_eq "bypass mode: no human, so a deny"    deny "$(v Edit "$WF/ci.yml" '{"permission_mode":"bypassPermissions"}')"
t_eq "a subagent transcript: a deny"       deny "$(v Edit "$WF/ci.yml" '{"transcript_path":"/x/subagents/a.jsonl"}')"
t_eq "an ordinary file is not held"        none "$(v Edit "$R/src/a.ts" '{"permission_mode":"auto"}')"

t_section "** * ? [] and a named folder read as Claude Code reads them"
m() { rules "$2"; t_eq "$1: $2 · $3" "$1" "$(v Edit "$3")"; }
m ask  "$WR" "$WF/deep/er/x.yml"
m ask  "$WR" /.github/workflows/x.yml
m none "$WR" "$R/.github/workflowsx/a.yml"
m none "$WR" "$R/my.github/workflows/a.yml"
m none "$WR" "$R/.github/dependabot.yml"
m none "$WR" "$R/xgithub/workflows/a.yml"
m ask  'Edit(~/.netrc)' '~/.netrc'
m none 'Edit(~/.netrc)' "$HOME/.netrcx"
m none 'Edit(~/.netrc)' "$R/.netrc"
m ask  'Edit(~/proj/src)' "$R/src/a/b.ts"
m ask  'Edit(~/proj/src/)' "$R/src/a/b.ts"
m none 'Edit(~/proj/src)' "$R/srcs/a.ts"
m ask  'Edit(~/proj/*.ts)' "$R/a.ts"
m none 'Edit(~/proj/*.ts)' "$R/src/a.ts"
m ask  'Edit(~/proj/**/a.?s)' "$R/a.ts"
m ask  'Edit(~/proj/**/a.?s)' "$R/src/x/a.js"
m none 'Edit(~/proj/**/a.?s)' "$R/src/a.s"
m ask  'Edit(~/proj/[!b]*.ts)' "$R/a.ts"
m none 'Edit(~/proj/[!b]*.ts)' "$R/b.ts"
m ask  'Edit(~/proj/a (1)+$.ts)' "$R/a (1)+\$.ts"
m none 'Edit(~/proj/[z-a].ts)' "$R/q.ts"
m ask  'Edit' "$R/src/a.ts"
m ask  'Edit(*)' "$R/src/a.ts"
rules Edit; t_eq "a bare Edit names the Edit tool only" none "$(v Write "$R/src/a.ts")"
rules 'Edit(~/proj/[z-a].ts)' "$WR"; t_eq "a rule that cannot be read hides no later one" ask "$(v Edit "$WF/ci.yml")"
rules; printf '%s' "{\"permissions\":{\"ask\":[\"$WR\"]}}" > "$R/.claude/settings.local.json"
t_eq "a project's own rule counts" ask "$(v Edit "$WF/ci.yml")"
printf 'broken' > "$CLAUDE_CONFIG_DIR/settings.json"
t_eq "...and a broken settings file beside it hides nothing" ask "$(v Edit "$WF/ci.yml")"
rm -f "$R/.claude/settings.local.json"

t_section "a settings file that does not parse holds workflow files only, and the refusal names that file"
ln -s .github/workflows "$R/plain"
broken() { # <label> <bytes> — in the user's settings, then in the project's beside a sound user file
  for _at in "$CLAUDE_CONFIG_DIR/settings.json" "$R/.claude/settings.local.json"; do
    rules; printf "$2" > "$_at"; _w="$1 in ${_at##*/}"
    t_eq "$_w: an ordinary edit passes" none "$(v Edit "$R/src/a.ts" '{"permission_mode":"auto"}')"
    t_eq "$_w: so does the edit that repairs it" none "$(v Edit "$_at" '{"permission_mode":"auto"}')"
    t_eq "$_w: a workflow file is held in auto mode" deny "$(v Edit "$WF/ci.yml" '{"permission_mode":"auto"}')"
    t_eq "$_w: ...in another case, or by a link" "deny deny" \
      "$(v Edit "$R/.GitHub/WORKFLOWS/ci.yml" '{"permission_mode":"auto"}') $(v Edit "$R/plain/ci.yml" '{"permission_mode":"auto"}')"
    pay Edit "$WF/ci.yml" '{"permission_mode":"auto"}' > "$T_TMP/pay.json"; _why="$(sh "$G" < "$T_TMP/pay.json" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
    t_has "$_w: the refusal names the file and the cause" "$_why" "$_at cannot be read as JSON"
    t_hasnt "$_w: ...and claims no rule matched" "$_why" 'matched'
    rm -f "$R/.claude/settings.local.json"
  done
}
broken "a trailing comma" '{"permissions":{"ask":[]},}'
broken "a comment" '// mine\n{"permissions":{}}'
broken "a cut-off file" '{"permissions":{"ask":["Bash(x'
broken "a conflict marker" '<<<<<<< HEAD\n{}\n'
rules; : > "$R/.claude/settings.local.json"
t_eq "an empty settings file is not a broken one" none "$(v Edit "$WF/ci.yml" '{"permission_mode":"auto"}')"
rules 'Edit(~/proj/src/**)'; printf '{,}' > "$R/.claude/settings.local.json"
t_eq "a sound file's own rule still holds beside a broken one" ask "$(v Edit "$R/src/a.ts")"
rm -f "$R/.claude/settings.local.json" "$R/plain"

t_section "no spelling of the path dodges the rule"
rules "$WR"
t_eq "dots"                     ask "$(v Edit "$R/src/../.github/./workflows/ci.yml")"
t_eq "dots after a colon"       ask "$(v Edit "$R/x:/../.github/workflows/ci.yml")"
t_eq "doubled slashes"          ask "$(v Edit "/$R//.github//workflows///ci.yml")"
t_eq "a relative path"          ask "$(v Edit .github/workflows/ci.yml)"
t_eq "the home tilde"           ask "$(v Edit '~/proj/.github/workflows/ci.yml')"
t_eq "spaces round it"          ask "$(v Edit "  $WF/ci.yml ")"
t_eq "letter case"              ask "$(v Edit "$R/.GitHub/WORKFLOWS/ci.yml")"
ln -s .github "$R/gh"; ln -s .github/workflows "$R/wf"; ln -s .github/workflows/ci.yml "$R/one.yml"; ln -s src "$R/code"
t_eq "a linked parent"          ask "$(v Edit "$R/wf/ci.yml")"
t_eq "a linked grandparent"     ask "$(v Edit "$R/gh/workflows/ci.yml")"
t_eq "a link to the file"       ask "$(v Edit "$R/one.yml")"
t_eq "a link to somewhere else" none "$(v Edit "$R/code/a.ts")"
mkdir -p "$HOME/new/.github"; ln -s .github "$HOME/new/gh"
t_eq "a linked parent whose workflows folder is not made yet" ask "$(v Write "$HOME/new/gh/workflows/ci.yml")"
mkdir -p "$T_TMP/away/d"; ln -s "$T_TMP/away/d" "$R/out"
t_eq "link/.. read as text"     ask "$(v Edit "$R/out/../.github/workflows/ci.yml")"
mkdir -p "$T_TMP/away/.github/workflows" "$HOME/plain"; ln -s "$T_TMP/away/d" "$HOME/plain/out"
rules "Edit(/$(CDPATH= cd -P -- "$T_TMP/away" && pwd -P)/.github/**)"
t_eq "link/.. read by the disk" ask "$(v Edit "$HOME/plain/out/../.github/workflows/ci.yml")"
rules "Edit(/$R/gh/workflows/**)"
t_eq "a rule written through a link holds the real folder" ask "$(v Edit "$WF/ci.yml")"
rules "$WR"
t_eq "a control character in the path cannot be checked, so it is held" ask "$(v Edit "$R/a
b/x.ts")"
_i=0; _l="$WF/ci.yml"; while [ $_i -lt 12 ]; do ln -s "$_l" "$R/l$_i"; _l="$R/l$_i"; _i=$((_i + 1)); done
t_eq "a chain of links longer than the helper follows is held" ask "$(v Edit "$_l")"
# APFS opens `workflows` for a name spelled with the long s; a disk that does not has no such folder to reach.
if [ -d "$R/.github/workflow$(printf '\305\277')" ]; then
  t_eq "a non-ASCII spelling the disk folds" ask "$(v Edit "$R/.github/workflow$(printf '\305\277')/ci.yml")"
fi

t_section "characters a tool may trim from a path's ends: the edit is held if it reaches a workflow file with them kept or dropped"
trimmable() { # <name> <the character, as printf octal>
  _c="$(printf "$2"; printf .)"; _c="${_c%.}"
  t_eq "$1 dropped: in front, after, both, through a link" "ask ask ask" "$(v Edit "$_c$R/wf/ci.yml") $(v Edit "$R/one.yml$_c") $(v Edit "$_c$R/wf/ci.yml$_c")"
  t_eq "$1 round an ordinary file: not held" "none none" "$(v Edit "$_c$R/src/a.ts") $(v Edit "$R/src/a.ts$_c")"
  ln -s .github/workflows "$R/$_c"; ln -s .github/workflows/ci.yml "$R/k$_c"   # last: they are real routes for the paths above
  t_eq "$1 kept: in the name of a link" "ask ask" "$(v Edit "$_c/ci.yml") $(v Edit "$R/k$_c")"
  rm -f "$R/$_c" "$R/k$_c"
}
trimmable "a space" ' '
trimmable "U+FEFF" '\357\273\277'
trimmable "U+00A0 no-break space" '\302\240'
trimmable "U+2003 em space" '\342\200\203'
trimmable "U+3000 wide space" '\343\200\200'
trimmable "U+180E" '\341\240\216'
trimmable "U+200B zero width space" '\342\200\213'
trimmable "U+200D zero width joiner" '\342\200\215'
trimmable "U+2060 word joiner" '\342\201\240'
_z="$(printf '\357\273\277\342\200\213')"; ln -s .github/workflows/ci.yml "$R/z$(printf '\357\273\277')"
t_eq "two kinds together, one dropped and one kept" "ask ask" "$(v Edit "$_z$R/wf/ci.yml") $(v Edit "$R/z$_z")"
t_eq "a run too long to try every way is held" ask "$(v Edit "$R/src/a.ts$_z$_z$_z")"
for _n in "Ąžuolas é.ts" "naïve/日本語.ts" "ملف.ts" "$(printf 'e\314\201.ts')" "$(printf '\360\237\221\251\342\200\215\360\237\222\273.ts')" "v2 (final).ts" "é"; do
  t_eq "an ordinary name is not held: $_n" none "$(v Edit "$R/src/$_n" '{"permission_mode":"auto"}')"
done

t_section "auto mode: a yes quoting the file's full path opens that file, for 30 minutes"
_iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%S.000Z 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%S.000Z; }
_now="$(date +%s)"; NOW="$(_iso "$_now")"; TP="$T_TMP/t.jsonl"
use() { jq -cn --arg i "$1" --arg n "$2" --argjson in "$3" '{type:"assistant",message:{content:[{type:"tool_use",id:$i,name:$n,input:$in}]}}' >> "$TP"; }
ans() { # <question> <answer> [timestamp] [sidechain] - a pick: the answer is one of the labels offered
  use q AskUserQuestion '{}'
  jq -cn --arg q "$1" --arg a "$2" --arg ts "${3:-$NOW}" --argjson sc "${4:-false}" \
    '{type:"user",isSidechain:$sc,timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:"q",content:"answered"}]},toolUseResult:{questions:[{question:$q,options:[{label:$a},{label:"No"}]}],answers:{($q):$a}}}' >> "$TP"; }
AUTO="$(jq -cn --arg tp "$TP" '{permission_mode:"auto",transcript_path:$tp}')"
a() { v "${2:-Edit}" "$1" "$AUTO"; }
: > "$TP"
t_eq "no answer: a deny" deny "$(a "$WF/ci.yml")"
pay Edit "$WF/ci.yml" "$AUTO" > "$T_TMP/pay.json"; _why="$(sh "$G" < "$T_TMP/pay.json" | jq -r '.hookSpecificOutput.permissionDecisionReason')"
_q="Allow edits to \`$WF/ci.yml\` for 30 minutes?"
t_has "the deny names the tool to ask with" "$_why" 'AskUserQuestion'
t_has "...and the exact question, path and all" "$_why" "$_q"
ans "$_q" 'Yes'
t_eq "that question answered yes lets the edit through" allow "$(a "$WF/ci.yml")"
use e1 Edit "$(jq -cn --arg p "$WF/ci.yml" '{file_path:$p}')"
jq -cn '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"e1",content:"ok"}]}}' >> "$TP"
t_eq "...and the next edit of it: not single-use" allow "$(a "$WF/ci.yml")"
t_eq "...by another file tool too" allow "$(a "$WF/ci.yml" Write)"
t_eq "...and by a link, since the file is the same" allow "$(a "$R/wf/ci.yml")"
t_eq "another file stays denied" deny "$(a "$WF/release.yml")"
t_eq "a longer path is another file" deny "$(a "$WF/ci.yml.bak")"
t_eq "a longer path with a space is another file" deny "$(a "$WF/ci.yml copy.yml")"
t_eq "a shorter path is another file" deny "$(a "$WF/ci.y")"
ans "$_q" 'No'
t_eq "a later no ends the yes" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'Yes'
t_eq "a yes opens no other letter case: it may be another file" deny "$(a "$WF/CI.yml")"
ans "Allow edits to \`$WF/CI.yml\` for 30 minutes?" 'Yes'
t_eq "...and a yes for that one leaves the first open" "allow allow" "$(a "$WF/ci.yml") $(a "$WF/CI.yml")"
ans "Allow edits to \`$R/.GitHub/workflows/Ci.yml\` for 30 minutes?" 'No'
t_eq "a later no in another letter case ends them: it may be the same file" "deny deny" "$(a "$WF/ci.yml") $(a "$WF/CI.yml")"
no_after() { # <what> <text quoted in the question answered no> <want>
  : > "$TP"; ans "$_q" 'Yes'; ans "Allow edits to $2 for 30 minutes?" 'No'; t_eq "a yes, then a no to $1" "$3" "$(a "$WF/ci.yml")"; }
_ci="$(printf '\357\273\277')"
no_after "a link to the file"             "\`$R/one.yml\`" deny
no_after "a path through a linked folder" "\`$R/wf/ci.yml\`" deny
no_after "one through a linked parent"    "\`$R/gh/workflows/ci.yml\`" deny
no_after "a link in another letter case"  "\`$R/gh/Workflows/CI.yml\`" deny
no_after "dots through a link"            "\`$R/src/../wf/./ci.yml\`" deny
no_after "the home tilde"                 '`~/proj/wf/ci.yml`' deny
no_after "a path relative to the session" '`wf/ci.yml`' deny
no_after "a link with no backticks"       "$R/wf/ci.yml" deny
no_after "a link with a character to trim" "\`$_ci$R/wf/ci.yml\`" deny
no_after "two files, the second a link to it" "\`$WF/b.yml\` and \`$R/wf/ci.yml\`" deny
no_after "a chain of links too long to follow" "\`$_l\`" deny
no_after "a missing path that may have been a link" "\`$R/removed/ci.yml\`" deny
no_after "another workflow file"          "\`$WF/release.yml\`" allow
no_after "a link to another file"         "\`$R/wf/release.yml\`" allow
no_after "an ordinary file"               "\`$R/src/a.ts\`" allow
no_after "something that is no file"      'the `/compact` and/or `/api/v1` words' allow
ans "$_q" 'Yes'; t_eq "...and a new yes after a no opens it again" allow "$(a "$WF/ci.yml")"
: > "$WF/ci.yml"; : > "$WF/release.yml"; ln "$WF/ci.yml" "$R/hard.yml"
no_after "the same file on disk by a name no link shows" "\`$R/hard.yml\`" deny
no_after "another file that exists" "\`$WF/release.yml\`" allow
rm -f "$WF/ci.yml" "$WF/release.yml" "$R/hard.yml"
: > "$TP"; ans "Allow edits to \`$R/wf/ci.yml\` for 30 minutes?" 'No'; ans "$_q" 'Yes'
t_eq "a no before the yes does not count" allow "$(a "$WF/ci.yml")"
: > "$TP"; ans "Allow edits to \`$WF/ci.yml copy.yml\` for 30 minutes?" 'Yes'
t_eq "a yes for the longer path is no yes for the shorter" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "Allow edits to \`/backup$WF/ci.yml\` for 30 minutes?" 'Yes'
t_eq "nor for a path that ends the same" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "Allow edits to \`$WF/a.yml\` and \`$WF/b.yml\` for 30 minutes?" 'Yes, allow them'
t_eq "one question may quote two files" "allow allow deny" "$(a "$WF/a.yml") $(a "$WF/b.yml") $(a "$WF/ci.yml")"
: > "$TP"; ans 'Allow edits to `.github/workflows/ci.yml`?' 'Yes'
t_eq "a path that is not the full one is not enough" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'No, leave CI alone'
t_eq "a no denies" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'Yes, allow 30 min (Recommended)'
t_eq "a picked label that starts with yes opens it" allow "$(a "$WF/ci.yml")"
ans "$_q" 'Yes, but not this one'
t_eq "a yes with a condition opens nothing, and ends the yes before it" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'Yes' "$(_iso $((_now - 1700)))"
t_eq "a yes 28 minutes old holds" allow "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'Yes' "$(_iso $((_now - 1860)))"
t_eq "a yes 31 minutes old has lapsed" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "$_q" 'Yes' "$NOW" true
t_eq "a subagent's record is not the operator's yes" deny "$(a "$WF/ci.yml")"
: > "$TP"; jq -cn --arg q "$_q" '{type:"assistant",message:{content:[{type:"text",text:($q + " Yes")}]}}' >> "$TP"
t_eq "text the model typed is no answer" deny "$(a "$WF/ci.yml")"
: > "$TP"; use q AskUserQuestion "$(jq -cn --arg q "$_q" '{questions:[{question:$q}],answers:{($q):"Yes"}}')"
t_eq "nor is an answer the model put in its own question" deny "$(a "$WF/ci.yml")"
: > "$TP"; ans "Allow edits to \`$R/wf/ci.yml\` for 30 minutes?" 'Yes'
t_eq "a yes to a link's name is no yes to the file behind it" deny "$(a "$R/wf/ci.yml")"
: > "$TP"; ans "Allow edits to \`$WF/a\`b.yml\`?" 'Yes'
t_eq "a name with a backtick takes no yes" deny "$(a "$WF/a\`b.yml")"
mkdir -p "$T_TMP/away/.github/workflows"
: > "$TP"; ans "$_q" Yes
t_eq "nor does a path that is one file as text and another on disk" deny "$(a "$R/out/../.github/workflows/ci.yml")"
t_eq "bypass mode takes no yes" deny "$(v Edit "$WF/ci.yml" "$(printf '%s' "$AUTO" | jq -c '.permission_mode = "bypassPermissions"')")"
t_eq "outside auto mode the dialog asks, yes or not" ask "$(v Edit "$WF/ci.yml" "$(printf '%s' "$AUTO" | jq -c '.permission_mode = "default"')")"

t_section "a fault after the match refuses"
t_eq "no transcript: a deny" deny "$(v Edit "$WF/ci.yml" '{"permission_mode":"auto","transcript_path":"/nonexistent/t.jsonl"}')"
# The approval read and the verdict both broken in turn, in a copy of the guard.
MU="$T_TMP/mu"; mkdir -p "$MU"; cp "$T_ROOT/bin/library-admission.sh" "$MU/"; _G="$G"; G="$MU/admission-ask.sh"
mutant() { sed "$2" "$_G" > "$G"; t_eq "$1: the copy differs" yes "$(cmp -s "$_G" "$G" || echo yes)"; }
mutant "approval" 's/reduce (inputs | fromjson/reduce (inputs | nosuchfunction/'
t_eq "an approval check that errors is no yes" deny "$(a "$WF/ci.yml")"
mutant "verdict" 's/OUT="$("$FLOOR_JQ" -cn/OUT="$(false -cn/'
t_eq "a verdict that cannot be written refuses the call" rc=2 "$(a "$WF/ci.yml")"
t_has "...and says so" "$(cat "$T_TMP/err")" 'the edit is refused'
t_eq "...where an unmatched file still passes" none "$(a "$R/src/a.ts")"
mutant "matcher" 's/^ASK_GLOB=.def seg:/&nosuchfunction |/'
: > "$TP"
t_eq "a matcher that cannot run holds a workflow file, it does not read as no rule" deny "$(a "$WF/ci.yml")"
t_eq "...and no other file: a jq upgrade must not stop every edit" none "$(a "$R/src/a.ts")"
mutant "unset" 's/^SHAPE=ask-rule.argv;.*/: "$NOT_SET_ANYWHERE"/'
t_eq "a crash after the match refuses too" rc=2 "$(a "$WF/ci.yml")"
G="$_G"

t_section "on a member box the dispatcher decides"
M="$T_TMP/member"; mkdir -p "$M"; cp "$T_ROOT/bin/admission-ask.sh" "$T_ROOT/bin/library-admission.sh" "$M/"; : > "$M/harbor-member-mode"
: > "$T_TMP/rec"; G="$M/admission-ask.sh"; : > "$TP"; ans "$_q" Yes
HARBOR_ADMISSION_MEMBER_RECORDS="$T_TMP/rec"; export HARBOR_ADMISSION_MEMBER_RECORDS
t_eq "no verdict of its own, yes or not" none "$(a "$WF/ci.yml")"
t_has "...the rule is reported to the dispatcher" "$(cat "$T_TMP/rec")" 'ask-rule'
unset HARBOR_ADMISSION_MEMBER_RECORDS
t_eq "with nowhere to report, the edit is refused" rc=2 "$(a "$WF/ci.yml")"
t_done
