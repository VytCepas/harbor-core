#!/usr/bin/env sh
# auto-mode.test.sh (harbor#1980) — admission-destroy.sh asks only where a person watches the prompt.
# In auto mode a hook's question waits for a person with no time limit, so the guard refuses at once and names a way that needs nobody.
# The operator's AskUserQuestion yes quoting the exact command lets that call run once, as in admission-cloud.sh (harbor/D-102).
set -u
. "$(dirname "$0")/../../lib/core.sh"
t_init

G="$T_ROOT/bin/admission-destroy.sh"
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
# run <command> <permission_mode> [transcript]: sets OUT; v prints the decision, `none` where the guard has nothing to say.
run() {
  OUT="$(jq -cn --arg c "$1" --arg m "$2" --arg t "${3:-}" '{tool_name:"Bash",tool_input:{command:$c},permission_mode:$m,transcript_path:$t,cwd:"/"}' | sh "$G" 2>/dev/null)"
}
v() {
  run "$@"
  if [ -z "$OUT" ]; then echo none; else printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null; fi
}
# yes_tp <file> <command> [answer] [later line]: a transcript in which the operator answered a question that quotes <command>.
yes_tp() {
  { jq -cn --arg q "Run \`$2\`?" '{type:"assistant",message:{content:[{type:"tool_use",id:"q1",name:"AskUserQuestion",input:{questions:[{question:$q}]}}]}}'
    jq -cn --arg q "Run \`$2\`?" --arg a "${3:-Yes}" --arg ts "$NOW" '{type:"user",timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:"q1",content:"ok"}]},toolUseResult:{questions:[{question:$q,options:[{label:$a},{label:"No"}]}],answers:{($q):$a}}}'
    [ -z "${4:-}" ] || printf '%s\n' "$4"; } > "$1"
}

RESET='git reset --hard'
FOLDER='git worktree remove --force ../finished'

t_section "a person at the prompt is asked, as before"
for _c in "$RESET" "$FOLDER" 'git clean -fdx' 'git stash drop' 'git reflog expire --expire=now --all'; do
  t_eq "default mode asks: $_c" ask "$(v "$_c" default)"
done

t_section "auto mode never waits: each one is refused at once and names what to do instead"
while IFS='|' read -r _c _way; do
  t_eq "auto mode refuses: $_c" deny "$(v "$_c" auto)"
  run "$_c" auto
  t_has "...and names the way: $_way" "$OUT" "$_way"
done <<'EOF'
git reset --hard|git stash push -m
git worktree remove --force ../finished|worktree.sh retire
git clean -fdx|git clean -n
git stash drop|leave the stash
git reflog expire --expire=now --all|leave the reflog
mv image.raw /dev/disk9|belongs to the operator
EOF
t_eq "the identical retry is refused too (DE-44)" deny "$(v "$RESET" auto)"
run "$RESET" auto
t_has "the refusal carries its rule id" "$OUT" 'destroy:git-reset-hard'
t_hasnt "...and does not send the reader to the prompt first" "$OUT" 'Do not reroute it'
t_eq "a command that throws nothing away stays silent" none "$(v 'git reset --soft HEAD~1' auto)"
t_eq "...and so does the way it names" none "$(v 'git reset --keep HEAD~1' auto)"

t_section "every rule this guard asks about has its way in the one table (floor_route)"
RULES="$(sed -n 's/^    \([a-z|-]*\)) _fb=warn ;;$/\1/p' "$G" | tr '|' '\n')"
t_eq "the rules were read from the guard" 6 "$(printf '%s\n' "$RULES" | grep -c .)"
for _r in $RULES; do
  t_eq "a way for $_r" yes "$(DIR="$T_ROOT/bin"; . "$T_ROOT/bin/library-admission.sh"; [ -n "$(floor_route destroy "$_r")" ] && echo yes || echo no)"
done

t_section "the guard never sends anybody down a way that cannot work"
run 'git reset --hard `git rev-parse HEAD`' auto
t_hasnt "a command that holds a backtick cannot be quoted between backticks, so no question is proposed" "$OUT" AskUserQuestion
t_has "...it is handed over instead" "$OUT" "hand the operator the exact command"
mkdir -p "$T_TMP/gap"; cp "$T_ROOT"/bin/admission-destroy.sh "$T_ROOT"/bin/library-*.sh "$T_ROOT"/bin/*.awk "$T_TMP/gap/"
sed '/^    destroy:git-stash-drop)/d' "$T_ROOT/bin/library-admission.sh" > "$T_TMP/gap/library-admission.sh"; _g="$G"; G="$T_TMP/gap/admission-destroy.sh"
run 'git stash drop' auto; G="$_g"
t_has "a rule whose way is missing from the table still gets an answer" "$OUT" "Do instead: hand the operator the exact command"

t_section "auto mode: the operator's yes to exactly that command lets it run once"
yes_tp "$T_TMP/yes.jsonl" "$RESET"
t_eq "a fresh yes: through" none "$(v "$RESET" auto "$T_TMP/yes.jsonl")"
t_eq "a yes to another command: refused" deny "$(v "$FOLDER" auto "$T_TMP/yes.jsonl")"
yes_tp "$T_TMP/no.jsonl" "$RESET" No
t_eq "a no: refused" deny "$(v "$RESET" auto "$T_TMP/no.jsonl")"
yes_tp "$T_TMP/spent.jsonl" "$RESET" Yes "$(jq -cn --arg c "$RESET" '{type:"assistant",message:{content:[{type:"tool_use",id:"b1",name:"Bash",input:{command:$c}}]}}')
$(jq -cn '{type:"user",message:{content:[{type:"tool_result",tool_use_id:"b1",content:"done"}]}}')"
t_eq "after that run: refused again" deny "$(v "$RESET" auto "$T_TMP/spent.jsonl")"

t_section "what was refused before is refused as before"
t_eq "a disk wipe, auto mode" deny "$(v 'diskutil eraseDisk APFS X disk9' auto)"
yes_tp "$T_TMP/disk.jsonl" 'diskutil eraseDisk APFS X disk9'
t_eq "a disk wipe takes no yes" deny "$(v 'diskutil eraseDisk APFS X disk9' auto "$T_TMP/disk.jsonl")"
t_eq "a run with nobody at all" deny "$(v "$RESET" bypassPermissions)"
run "$RESET" bypassPermissions
t_has "...is told that nobody can answer" "$OUT" 'Nobody can answer a prompt in this run'
t_done
