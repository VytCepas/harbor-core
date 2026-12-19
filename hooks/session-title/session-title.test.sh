#!/usr/bin/env sh
# session-title.sh (harbor#1257): applies the model-written title via sessionTitle, keyed by session id,
# refuses over 50 characters, never overwrites the operator's /rename, fails open. Fixtures are written here.
. "$(dirname "$0")/../../tests/lib/core.sh"; t_init
TOOL="$T_ROOT/hooks/session-title/session-title.sh"
T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; CFG="$T/cfg"; mkdir -p "$CFG/session-titles"
title() { printf '%s\n' "$2" > "$CFG/session-titles/$1.txt"; }
# run <payload-json> — the hook the way the harness runs it; stdout in $OUT, exit in $RC.
run() { printf '%s' "$1" | CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" > "$T/out" 2> "$T/err"; RC=$?; OUT="$(cat "$T/out")"; }
ups() { printf '{"session_id":"%s","hook_event_name":"UserPromptSubmit","session_title":"%s"}' "$1" "${2-}"; }
ss()  { printf '{"session_id":"%s","hook_event_name":"SessionStart","source":"%s","session_title":"%s"}' "$1" "$2" "${3-}"; }
want() { jq -nc --arg e "$1" --arg t "$2" '{hookSpecificOutput: {hookEventName: $e, sessionTitle: $t}}'; }

t_section "a title the model wrote is emitted on both events"
title s1 'harbor: session title hook'
run "$(ups s1)";                t_eq "UserPromptSubmit emits it" "$(want UserPromptSubmit 'harbor: session title hook')" "$OUT"; t_eq "...exit 0" 0 "$RC"
for src in startup resume fork; do
  run "$(ss s1 $src)";          t_eq "SessionStart $src emits it" "$(want SessionStart 'harbor: session title hook')" "$OUT"
done
run "$(ss s1 compact)";         t_eq "SessionStart compact stays silent" "" "$OUT"
run "$(ss s1 clear)";           t_eq "SessionStart clear stays silent" "" "$OUT"
run '{"session_id":"s1","hook_event_name":"Stop"}'; t_eq "Stop (no sessionTitle arm) stays silent" "" "$OUT"

t_section "the file is keyed by session id"
title s2 'other: second session'
run "$(ups s2)";                t_eq "s2 gets s2's title" "$(want UserPromptSubmit 'other: second session')" "$OUT"
run "$(ups s3)";                t_eq "s3 has no file: nothing" "" "$OUT"
run "$(ups ../s1)";             t_eq "a path-shaped session id reads no file" "" "$OUT"

t_section "an operator-set title is never overwritten"
run "$(ups s1 'my own name')";  t_eq "a different session_title: nothing" "" "$OUT"; t_eq "...exit 0" 0 "$RC"
run "$(ss s1 resume 'my own name')"; t_eq "...also on SessionStart" "" "$OUT"
run "$(ups s1 'harbor: session title hook')"; t_eq "an identical session_title may be re-emitted" "$(want UserPromptSubmit 'harbor: session title hook')" "$OUT"

t_section "a title this hook applied can be replaced; the operator's still cannot"
title r1 'harbor: first topic'
run "$(ups r1)";                t_eq "the first title is applied" "$(want UserPromptSubmit 'harbor: first topic')" "$OUT"
t_eq "...and remembered as ours" 'harbor: first topic' "$(cat "$CFG/session-titles/r1.applied")"
title r1 'azimuth: second topic'
run "$(ups r1 'harbor: first topic')"; t_eq "a new title replaces the one this hook applied" "$(want UserPromptSubmit 'azimuth: second topic')" "$OUT"
t_eq "...and the new one is remembered" 'azimuth: second topic' "$(cat "$CFG/session-titles/r1.applied")"
run "$(ss r1 resume 'azimuth: second topic')"; t_eq "...and re-emitted on resume" "$(want SessionStart 'azimuth: second topic')" "$OUT"
run "$(ups r1 'my own name')";  t_eq "an operator /rename after ours still wins" "" "$OUT"
title r2 'harbor: never applied'
run "$(ups r2 'some older title')"; t_eq "no record of ours: a different title is the operator's" "" "$OUT"
t_eq "...and nothing is remembered" "no" "$([ -f "$CFG/session-titles/r2.applied" ] && echo yes || echo no)"

t_section "length is enforced by the hook"
title s4 '12345678901234567890123456789012345678901234567890'
run "$(ups s4)";                t_eq "exactly 50 characters is accepted" "$(want UserPromptSubmit '12345678901234567890123456789012345678901234567890')" "$OUT"
title s5 '123456789012345678901234567890123456789012345678901'
run "$(ups s5)";                t_hasnt "51 characters: no sessionTitle" "$OUT" 'sessionTitle'; t_has "...a message naming the limit" "$OUT" 'limit is 50'; t_eq "...exit 0" 0 "$RC"
title s6 'ééééééééééééééééééééééééééééééééééééééééééééééééé'
run "$(ups s6)";                t_has "50 multibyte characters count as 50, not as bytes" "$OUT" 'sessionTitle'

t_section "empty, missing and malformed input fail open"
: > "$CFG/session-titles/s7.txt"; run "$(ups s7)"; t_eq "an empty file: nothing" "" "$OUT"; t_eq "...exit 0" 0 "$RC"
printf '   \n' > "$CFG/session-titles/s8.txt"; run "$(ups s8)"; t_eq "a blank file: nothing" "" "$OUT"
run 'not json';                 t_eq "garbage payload: nothing" "" "$OUT"; t_eq "...exit 0" 0 "$RC"
run '';                         t_eq "empty payload: nothing" "" "$OUT"; t_eq "...exit 0" 0 "$RC"
title s9 'a "quoted" title \ here'; run "$(ups s9)"; t_eq "quotes and backslashes survive as valid JSON" 'a "quoted" title \ here' "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.sessionTitle')"

t_section "the path is one the floor lets the model Write"
GS="$T_ROOT/bin/admission-self-edit.sh"
gp="$(jq -nc --arg p "$CFG/session-titles/s1.txt" '{tool_name:"Write",tool_input:{file_path:$p,content:"x"}}')"
t_exit "guard-selfedit allows a Write to the title file" 0 sh -c "printf '%s' '$gp' | CLAUDE_CONFIG_DIR='$CFG' sh '$GS' >/dev/null 2>&1"
gb="$(jq -nc --arg p "$CFG/settings.json" '{tool_name:"Write",tool_input:{file_path:$p,content:"x"}}')"
t_exit "...and still blocks settings.json (the probe can fail)" 2 sh -c "printf '%s' '$gb' | CLAUDE_CONFIG_DIR='$CFG' sh '$GS' >/dev/null 2>&1"
t_section "the note that asks for a title: late, attended only, and the limit is the hook's (SPEC item 13)"
NOTE="$T_ROOT/context-rules/user/session-title-missing.sh"; mkdir -p "$CFG/state/inject"
ask() { # <session> [extra env...] -> the note, for one call
  _s="$1"; shift
  printf '{"session_id":"%s"}' "$_s" | env CLAUDE_CONFIG_DIR="$CFG" CLAUDE_CODE_ENTRYPOINT=cli "$@" sh "$NOTE"
}
_o=''; _i=0; while [ "$_i" -lt 19 ]; do _o="$(ask n1)$_o"; _i=$((_i+1)); done
t_eq "19 calls: silent, the first call never asks" "" "$_o"
t_has "the 20th call asks" "$(ask n1)" 'no title'
t_has "the limit it states is the hook's TITLE_MAX ($(sed -n 's/^TITLE_MAX=\([0-9]*\).*/\1/p' "$TOOL"))" "$(ask n1)" "at most $(sed -n 's/^TITLE_MAX=\([0-9]*\).*/\1/p' "$TOOL") characters"
_i=0; while [ "$_i" -lt 25 ]; do ask n2 HARBOR_CONTEXT_NO_HUMAN=1 >> "$T/nh.out"; _i=$((_i+1)); done
t_eq "where nobody can answer: silent however late" "" "$(cat "$T/nh.out")"
_i=0; while [ "$_i" -lt 25 ]; do ask n3 CLAUDE_CODE_ENTRYPOINT=sdk-cli >> "$T/sdk.out"; _i=$((_i+1)); done
t_eq "a headless entrypoint: silent" "" "$(cat "$T/sdk.out")"
_i=0; while [ "$_i" -lt 25 ]; do printf '{"session_id":"n4","agent_id":"a1"}' | CLAUDE_CONFIG_DIR="$CFG" sh "$NOTE" >> "$T/ag.out"; _i=$((_i+1)); done
t_eq "inside a subagent: silent" "" "$(cat "$T/ag.out")"
title n5 'harbor: has one'; _i=0; while [ "$_i" -lt 25 ]; do ask n5 >> "$T/has.out"; _i=$((_i+1)); done
t_eq "a session with a title file is never asked" "" "$(cat "$T/has.out")"

t_red check.session-title   # the falsifier controls.tsv names for it (harbor#1809)
t_done
