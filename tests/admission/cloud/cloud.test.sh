#!/usr/bin/env sh
# admission-cloud.sh (harbor#193, #194): its rule table, its messages, and the shared shapes.
set -u
. "$(dirname "$0")/../../lib/core.sh"
. "$(dirname "$0")/../../lib/table.sh"
t_init

G="$T_ROOT/bin/admission-cloud.sh"
# The IDENTITY message reads the active account from gcloud; the stub answers $STUB_ACCOUNT.
printf '#!/bin/sh\n[ "$*" = "config get-value account" ] && printf "%%s\\n" "${STUB_ACCOUNT:-(unset)}"\nexit 0\n' > "$T_BIN/gcloud"
chmod +x "$T_BIN/gcloud"

t_table  "$G" "$T_ROOT/tests/guards/cloud.jsonl"
t_msgs   "$G" "$T_ROOT/tests/admission/cloud/message.jsonl"
t_shared "$G" cloud
# One id per rule (harbor#957): a row's rule is the ledger id guard-cloud writes, never the tier word
# (the rows said SOFT while the ledger said cloud-soft). `none` marks a row no rule may decide.
t_section "every rule a row names is an id the guard writes to its ledger"
_cl_ids="$(sed -n 's/.*_crule=\([a-z-]*\).*/\1/p' "$G" | sort -u)"
t_eq "the guard's ledger ids were read" yes "$([ -n "$_cl_ids" ] && echo yes || echo no)"
t_eq "no row names a rule the ledger never records" "" \
  "$(jq -r '.rule // empty' "$T_ROOT/tests/guards/cloud.jsonl" | sort -u | grep -vx none | grep -vxF "$_cl_ids")"

# harbor/D-102: in auto mode a data-destroying ask is a deny on every try until the operator's AskUserQuestion yes quoting
# the exact command; that yes lets one run through. Red-proof seen: the auto-mode block removed (the denies read ask).
t_section "auto mode: a prod database delete is denied until the operator's yes, one run per yes (harbor/D-102)"
DEL='gcloud sql instances delete prod-db --quiet'
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
cv() { # <command> <permission_mode> [transcript] -> the decision the guard prints
  _cvo="$(jq -cn --arg c "$1" --arg pm "$2" --arg tp "${3:-}" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:$pm,transcript_path:$tp,cwd:"/"}' \
    | sh "$G" 2>/dev/null)"
  if [ -z "$_cvo" ]; then echo none; else printf '%s' "$_cvo" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null; fi
}
yes_tp() { # <file> <question> [extra lines] [answer] -> a transcript with the operator's fresh Yes (or that answer, a picked label) to <question>
  { jq -cn --arg q "$2" '{type:"assistant",message:{content:[{type:"tool_use",id:"q1",name:"AskUserQuestion",input:{questions:[{question:$q}]}}]}}'
    jq -cn --arg q "$2" --arg a "${4:-Yes}" --arg ts "$NOW" '{type:"user",timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:"q1",content:"ok"}]},toolUseResult:{questions:[{question:$q,options:[{label:$a},{label:"No"}]}],answers:{($q):$a}}}'
    [ -z "${3:-}" ] || printf '%s\n' "$3"; } > "$1"
}
t_eq "interactive: still the operator's own dialog" ask "$(cv "$DEL" default)"
t_eq "auto, no yes: denied" deny "$(cv "$DEL" auto)"
t_eq "...and the identical retry (DE-44)" deny "$(cv "$DEL" auto)"
yes_tp "$T_TMP/yes.jsonl" "Run \`$DEL\`?"
t_eq "auto, a fresh yes quoting the command: through" none "$(cv "$DEL" auto "$T_TMP/yes.jsonl")"
yes_tp "$T_TMP/spent.jsonl" "Run \`$DEL\`?" "$(jq -cn --arg c "$DEL" '{type:"assistant",message:{content:[{type:"tool_use",id:"b1",name:"Bash",input:{command:$c}}]}}')
$(jq -cn '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"b1",content:"done"}]}}')"
t_eq "auto, after that run completed: denied again" deny "$(cv "$DEL" auto "$T_TMP/spent.jsonl")"
yes_tp "$T_TMP/other.jsonl" "Run \`gcloud sql instances delete prod-db-2 --quiet\`?"
t_eq "auto, a yes to another instance: denied" deny "$(cv "$DEL" auto "$T_TMP/other.jsonl")"
yes_tp "$T_TMP/label.jsonl" "Run \`$DEL\`?" "" 'Yes, run it once (Recommended)'
t_eq "auto, the recommended yes label picked: through" none "$(cv "$DEL" auto "$T_TMP/label.jsonl")"
yes_tp "$T_TMP/cond.jsonl" "Run \`$DEL\`?" "" 'Yes, but not this one'
t_eq "auto, a yes with a condition: denied" deny "$(cv "$DEL" auto "$T_TMP/cond.jsonl")"
t_has "the auto-mode deny names the AskUserQuestion route" "$(jq -cn --arg c "$DEL" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:"auto",cwd:"/"}' | sh "$G" 2>/dev/null)" 'AskUserQuestion'
# harbor#1980: the question before a sign-in held a session in auto mode as well. Red-proof seen: the guard before it, which kept the ask.
t_section "auto mode: a sign-in or an account switch is refused at once, never asked (harbor#1980)"
for _si in 'gcloud auth login' 'gcloud auth application-default login' 'gcloud auth revoke a@b.example' 'gcloud config set account a@b.example' 'gcloud config configurations activate other'; do
  t_eq "interactive, $_si: still the operator's own dialog" ask "$(cv "$_si" default)"
  t_eq "auto, $_si: refused" deny "$(cv "$_si" auto)"
done
SIGNIN='gcloud auth login a@b.example'
yes_tp "$T_TMP/signin.jsonl" "Run \`$SIGNIN\`?"
t_eq "auto, a fresh yes quoting the sign-in: through" none "$(cv "$SIGNIN" auto "$T_TMP/signin.jsonl")"
yes_tp "$T_TMP/other-account.jsonl" "Run \`gcloud auth login c@d.example\`?"
t_eq "auto, a yes to another account: refused" deny "$(cv "$SIGNIN" auto "$T_TMP/other-account.jsonl")"
_sm="$(jq -cn --arg c "$SIGNIN" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:"auto",cwd:"/"}' | sh "$G" 2>/dev/null)"
t_has "the refusal hands the command to the operator" "$_sm" 'hand the operator the exact command'
t_has "...and names the question that lets it run once" "$_sm" 'AskUserQuestion'
# No quote can carry a backtick, so a question about such a command never lets it run: the refusal says what to change first.
said() { jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:"auto",cwd:"/"}' | sh "$G" 2>/dev/null | jq -r '.hookSpecificOutput.permissionDecisionReason // ""'; }
for _bt in "$SIGNIN" "$DEL"; do
  t_has "a backtick in the command, $_bt: how to get a yes" "$(said "$_bt \`cat args\`")" 'which no quote can carry: write it with $( ) first'
  t_hasnt "CONTROL: without one, nothing is said about it" "$(said "$_bt")" 'no quote can carry'
done
t_done
