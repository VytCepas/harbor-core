#!/usr/bin/env sh
# The agent-brief inform pack through the real engine (harbor#953): a brief missing its outcome draws a
# note that names it, a complete brief draws none, the pack never denies, and a fired rule reaches the
# decision log. A throwaway config dir carries the pack, its model helper, the engine and the floor lib.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; REPO="$T/repo"
mkdir -p "$CFG/context-rules/user" "$CFG/bin" "$REPO"
cp "$T_ROOT/context-rules/user/agent-brief.md" "$T_ROOT/context-rules/user/agent-brief.sh" "$T_ROOT/context-rules/user/agent-model.sh" "$CFG/context-rules/user/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
# A decision log the floor writer will accept: a host token, a sink file, and a host dir that is not writable.
OBS="$CFG/MEMORY/OBSERVABILITY/testhost"; mkdir -p "$OBS"; printf 'testhost\n' > "$CFG/.helm-obs-host"
: > "$OBS/guard-decisions.jsonl"; chmod 500 "$OBS"
trap 'chmod -R u+w "$T_TMP" 2>/dev/null; rm -rf "$T_TMP"' EXIT

FULL='Goal: list the stale branches. Done when every branch older than 30 days is named. Constraint: read-only, never delete anything. Write the table to ~/Deliverables/branches.md.'
CALLN=0
call() { # <prompt> [model] [subagent_type] [effort] → engine stdout in $OUT, rc in $RC; one session per call, the pack is once: context (once-context.test.sh holds that)
  CALLN=$((CALLN + 1))
  jq -nc --arg p "$1" --arg m "${2-sonnet}" --arg t "${3-general-purpose}" --arg e "${4-}" --arg s "s$CALLN" \
    '{hook_event_name:"PreToolUse",tool_name:"Agent",session_id:$s,
      tool_input:({description:"d",prompt:$p,subagent_type:$t} + (if $m == "" then {} else {model:$m} end)
                  + (if $e == "" then {} else {effort:$e} end))}' > "$T/in.json"
  OUT="$(CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"; RC=$?
}
note() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }

t_section "a brief missing a section draws a note that names it"
call 'Look at the branches and tell me about them.'
t_has "a thin brief draws the note" "$(note)" 'Agent brief check'
t_has "it names the missing outcome" "$(note)" 'done/outcome'
t_has "it names the missing constraints" "$(note)" 'constraints'
t_has "it names the missing output location" "$(note)" 'output location'
call 'Done when every branch older than 30 days is named. Constraint: read-only. Write it to ~/Deliverables/b.md.'
t_eq "a brief with all three: silent" "" "$(note)"
call 'Constraint: read-only, never delete. Write the table to ~/Deliverables/b.md. List the stale branches.'
t_has "outcome missing alone is named" "$(note)" 'done/outcome'
t_hasnt "and only it" "$(note)" 'constraints ('
call 'Done when every branch is named. List the stale branches. Write it to ~/Deliverables/b.md.'
t_has "constraints missing alone is named" "$(note)" 'constraints'
call 'Done when every branch is named. Stay within read-only.'
t_has "output location missing alone is named" "$(note)" 'output location'

t_section "the model field"
call "$FULL" ''
t_has "no model: the note names it" "$(note)" 'a model'
call "$FULL" 'haiku'
t_eq "a complete brief with a model: silent" "" "$(note)"
call 'look around' '' fork
t_eq "a fork is exempt, as it is for the tier rule" "" "$(note)"

t_section "haiku asked to change code names its effort (harbor#818)"
CODE='Goal: fix the failing parser test. Done when tests/x-test.sh passes. Constraint: only touch bin/x.sh. Report back the diff.'
call "$CODE" haiku
t_has "haiku, a code change, no effort: the note names it" "$(note)" 'an effort'
t_hasnt "and nothing else" "$(note)" 'constraints ('
call "$CODE" haiku general-purpose high
t_eq "the same brief with effort high: silent" "" "$(note)"
call "$FULL" haiku
t_eq "haiku on read-only work with no effort: silent" "" "$(note)"
call "$CODE" sonnet
t_eq "sonnet on the same code change: silent" "" "$(note)"
call 'Goal: add a regression test for the --days window. Done when the suite passes. Only touch the test. Report back.' haiku
t_has "writing a test counts as changing code" "$(note)" 'an effort'

t_section "scratch sent to the shared temp root (harbor#1876)"
OK='Goal: list the stale branches. Done when each is named. Constraint: read-only. Report back a table.'
SCR='an own scratch directory'
while IFS= read -r _b; do
  [ -n "$_b" ] || continue
  call "$OK $_b"; t_has "named: $_b" "$(note)" "$SCR"
done <<'BRIEFS'
Scratch files only under $TMPDIR.
Scratch files only under `$TMPDIR`, never in the repo.
Do not edit the repo, scratch only in "${TMPDIR}".
Scratch: /tmp
Your scratch directory is $TMPDIR.
Put temporary files in /tmp and delete them after.
Keep all scratch work under $TMPDIR/.
Use /tmp for scratch.
Temp files go to /private/tmp.
Scratch goes in /tmp/claude-501, nothing else does.
Do not write anything outside $TMPDIR.
Write only under $TMPDIR.
Read-only: change nothing, write no files outside $TMPDIR.
BRIEFS
call "$OK Scratch files only under \$TMPDIR."
t_has "the note points at the directory every agent is already given" "$(note)" 'the directory each agent is already given'
t_hasnt "and advises no new one under the shared root (harbor#1706)" "$(note)" 'mktemp'
t_hasnt "and names nothing else" "$(note)" 'constraints ('
t_eq "and is no denial" "" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""')"
while IFS= read -r _b; do
  [ -n "$_b" ] || continue
  call "$OK $_b"; t_eq "silent: $_b" "" "$(note)"
done <<'BRIEFS'
Scratch: work only in a directory you made with `mktemp -d "$TMPDIR/a12.XXXXXX"`; $TMPDIR is shared.
Scratch goes under $TMPDIR, in the directory you made with mktemp -d "$TMPDIR/a12.XXXXXX".
Scratch files only under /private/tmp/claude-501/-Users-x-port/0a1b/scratchpad.
Read /tmp/fleet.json first.
Read the log in /tmp, then name the failing step.
Find which suite leaves temporary files in /tmp and fix it.
Explain why the scratch files under $TMPDIR were deleted on Tuesday.
The installer writes temp files to /tmp; make it use its own directory.
Never put scratch files in /tmp.
Keep scratch in the worktree, never in $TMPDIR.
Scratch must not go in /tmp.
Check that $TMPDIR is quoted in every script that makes a temporary file.
Compare /tmp/a.txt with /tmp/b.txt.
Replace the hardcoded /tmp in bin/x.sh with ${TMPDIR:-/tmp}.
The hook fails on mktemp. Make temp files go under `${TMPDIR:-/tmp}` and prove it.
The template goes in /tmp today; move it to the state directory.
The scratch directory is /tmp today; move it to the state directory.
Your scratch directory is $TMPDIR/a12.Xy3.
Audit how the scripts clean temporary directories in /tmp after a crash.
BRIEFS

t_section "it informs and never denies"
call 'Look at the branches.' ''
t_eq "a worst-case brief carries no permissionDecision" "" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""')"
t_eq "exit 0" 0 "$RC"
t_eq "the script never prints a deny sentinel" 0 "$(grep 'printf' "$T_ROOT/context-rules/user/agent-brief.sh" | grep -c 'HARBOR-DECISION')"
t_eq "garbage payload: silent exit 0" 0 "$(printf 'not json' | CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$CFG/bin/injection-rule.sh" >/dev/null 2>&1; echo $?)"

t_section "the decision log"
chmod u+w "$OBS"; : > "$OBS/guard-decisions.jsonl"; chmod 500 "$OBS"
call "$FULL"
t_eq "a silent call writes no record" 0 "$(wc -l < "$OBS/guard-decisions.jsonl" | tr -d ' ')"
call 'Look at the branches and tell me about them.'
_rec="$(tail -n 1 "$OBS/guard-decisions.jsonl")"
t_eq "a fired note writes one record" 1 "$(wc -l < "$OBS/guard-decisions.jsonl" | tr -d ' ')"
t_eq "the record names the rule" agent-brief "$(printf '%s' "$_rec" | jq -r '.r')"
t_eq "the record is the inject guard's advise" "inject advise" "$(printf '%s' "$_rec" | jq -r '[.g,.d]|join(" ")')"
t_eq "the record carries the tool" Agent "$(printf '%s' "$_rec" | jq -r '.t')"

t_section "with skill-on-first-use on the same Agent call: the gaps in one sentence (harbor#1706)"
cp "$T_ROOT/context-rules/user/skill-on-first-use.md" "$T_ROOT/context-rules/user/skill-first-use.sh" "$CFG/context-rules/user/"
cp "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/"
mkdir -p "$CFG/skills/agent-routing"; cp "$T_ROOT/skills/agent-routing/SKILL.md" "$CFG/skills/agent-routing/SKILL.md"
printf '{"type":"user","message":"nothing relevant"}\n' > "$T/empty.jsonl"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Skill","input":{"skill": "agent-routing"}}]}}\n' > "$T/read.jsonl"
both() { # <session> <transcript> <prompt> → engine stdout in $OUT
  OUT="$(jq -nc --arg s "$1" --arg p "$3" --arg t "$2" '{hook_event_name:"PreToolUse",tool_name:"Agent",session_id:$s,transcript_path:$t,
      tool_input:{description:"d",prompt:$p,subagent_type:"general-purpose",model:"sonnet"}}' \
    | CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$CFG/bin/injection-rule.sh" 2>/dev/null)"
}
both j1 "$T/empty.jsonl" 'Look at the branches and tell me about them.'
t_has "the skill note is there" "$(note)" '[context:skill-on-first-use]'
t_has "the gaps ride in it" "$(note)" 'Agent brief does not state: a done/outcome statement'
t_has "under their own id and class (harbor#957)" "$(note)" '[context:agent-brief] [finding] Agent brief does not state: a done/outcome statement'
t_hasnt "and without the long explanation" "$(note)" 'Agent brief check'
both j2 "$T/read.jsonl" 'Look at the branches and tell me about them.'
t_has "the skill read: the brief note is its own, in full" "$(note)" '[context:agent-brief] [finding] Agent brief check'
t_hasnt "and alone" "$(note)" 'skill-on-first-use'
both j3 "$T/empty.jsonl" "$FULL"
t_has "a complete brief: the skill note" "$(note)" '[context:skill-on-first-use]'
t_hasnt "and nothing about the brief" "$(note)" 'Agent brief'
t_done
