#!/usr/bin/env sh
# reply-shape.sh, the Stop hook (harbor#952; the done gate harbor#1833, D-104): a turn whose last code edit has nothing run after
# it and whose reply cites no evidence draws the done verdict (warn: a note; block: one decision:block back to Claude); a doc or
# scratch edit, a check after the edit, evidence or a pending reply draws none; a long reply draws the length note; every path
# exits 0. Transcripts are fixtures. Red proofs (2026-12-20, each flipped by hand and watched red): the Bash-after test dropped
# (3 red), the evidence test dropped (1), the block arm forced to warn (3), stop_hook_active ignored (2).
. "$(dirname "$0")/../../tests/lib/core.sh"; t_init
TOOL="$T_ROOT/hooks/reply-shape/reply-shape.sh"
T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; CFG="$T/cfg"
PROMPT='{"type":"user","message":{"role":"user","content":"do the thing"}}'
RESULT='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}'
tool() { # <name> <input-json>
  printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"x","name":"%s","input":%s}]}}' "$1" "$2"; }
say() { jq -nc --arg t "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; }
fixture() { n="$1"; shift; printf '%s\n' "$@" > "$T/$n.jsonl"; }
run() { # <fixture> [stop_hook_active] [done-gate mode] — modes are passed, never assigned before the call (an assignment
  # before a function call persists in POSIX sh)
  printf '{"session_id":"s","transcript_path":"%s/%s.jsonl","stop_hook_active":%s}' "$T" "$1" "${2:-false}" > "$T/p.json"
  env HARBOR_SESSION_DONE_GATE="${3:-warn}" CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" > "$T/out" 2> "$T/err" < "$T/p.json"; RC=$?; }
msg() { cat "$T/out"; }
LONG="$(awk 'BEGIN{for(i=0;i<320;i++) printf "word "}')"
EDIT='{"file_path":"/a/parse.sh"}'

fixture edit_noev   "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser so tabs work.')"
fixture edit_ev     "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser. reply-shape: 12 passed, 0 failed')"
fixture edit_fence  "$PROMPT" "$(tool Write "$EDIT")" "$RESULT" "$(say 'Done.
```
exit 0
```')"
fixture edit_ran    "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(tool Bash '{"command":"sh tests/parse.test.sh"}')" "$RESULT" "$(say 'Fixed the parser so tabs work.')"
fixture edit_agent  "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(tool Agent '{"prompt":"verify"}')" "$RESULT" "$(say 'Fixed the parser so tabs work.')"
fixture ran_then_edit "$PROMPT" "$(tool Bash '{"command":"sh tests/parse.test.sh"}')" "$RESULT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser so tabs work.')"
fixture edit_doc    "$PROMPT" "$(tool Edit '{"file_path":"/a/notes.md"}')" "$RESULT" "$(say 'The notes are saved.')"
fixture edit_scratch "$PROMPT" "$(tool Write '{"file_path":"/private/tmp/claude-501/s/1/scratchpad/q.py"}')" "$RESULT" "$(say 'Drafted.')"
fixture edit_pending "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'The fix is written but not yet tested; the suite is next.')"
fixture edit_question "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Should the parser also accept tabs?')"
fixture bash_write  "$PROMPT" "$(tool Bash '{"command":"echo hi > out.txt"}')" "$RESULT" "$(say 'Wrote it.')"
fixture read_only   "$PROMPT" "$(tool Read "$EDIT")" "$RESULT" "$(say 'It parses args.')"
fixture long_reply  "$PROMPT" "$(say "$LONG")"
fixture old_write   "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser so tabs work.')" "$PROMPT" "$(say 'Yes, that is right.')"
fixture edit_short  "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'not yet')"
fixture edit_havent "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'I have written the parser fix and I haven'"'"'t run its suite yet.')"
fixture api_error   "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'API Error: Connection lost mid-response.')"

t_section "the done verdict: a code edit with nothing run after it and no evidence"
run edit_noev;   t_has "warn: the operator gets the note" "$(msg)" '[check:session.done-gate]'
t_has "...naming the last edited file" "$(msg)" 'parse.sh'
t_has "...and the disable command" "$(msg)" 'done-gate.off'
t_eq "warn holds nothing" "" "$(jq -r '.decision // empty' "$T/out")"
run edit_noev false block
t_eq "block: one decision:block back to Claude" block "$(jq -r '.decision // empty' "$T/out")"
t_has "...whose reason names the check to run" "$(jq -r '.reason // empty' "$T/out")" 'Run the check that proves the change'
t_has "...stamped with its id" "$(jq -r '.reason // empty' "$T/out")" '[check:session.done-gate]'
run edit_noev true block; t_eq "stop_hook_active: no second block in the same turn" "" "$(msg)"
run ran_then_edit; t_has "a check BEFORE the last edit does not cover it" "$(msg)" '[check:session.done-gate]'

t_section "nothing to send back: a check ran, evidence, a pending reply, or no code edit"
for _f in edit_ev edit_fence edit_ran edit_agent edit_doc edit_scratch edit_pending edit_question edit_short edit_havent bash_write read_only old_write api_error; do
  run "$_f" false block; t_eq "silent: $_f" "" "$(msg)"
done

t_section "a broken or half-written line in the transcript does not silence the check (harbor#1932)"
fixture broken "$PROMPT" '{"type":"assistant","message":{"role":"assi' "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser so tabs work.')"
run broken; t_has "a broken line in the middle: still judged" "$(msg)" '[check:session.done-gate]'
fixture torn "$PROMPT" "$(tool Edit "$EDIT")" "$RESULT" "$(say 'Fixed the parser so tabs work.')" '{"type":"system","subt'
run torn; t_has "a last line that is still being written: still judged" "$(msg)" '[check:session.done-gate]'
t_eq "--done-verdict reads past it too" "flag	parse.sh" "$(sh "$TOOL" --done-verdict "$T/broken.jsonl")"
fixture odd "$PROMPT" "$(tool Edit "$EDIT")" '{"type":"user","message":"hi"}' '{"type":"assistant","message":{"content":["x",7]}}' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":"x"},{"type":"text","text":9}]}}' "$(say 'Fixed the parser so tabs work.')"
t_eq "a record of another shape costs only itself" "flag	parse.sh" "$(sh "$TOOL" --done-verdict "$T/odd.jsonl")"
LCFG="$T/live"; mkdir -p "$LCFG/hooks" "$LCFG/bin" "$LCFG/MEMORY/OBSERVABILITY/h1"
cp "$TOOL" "$LCFG/hooks/reply-shape.sh"; cp "$T_ROOT/bin/library-admission.sh" "$LCFG/bin/"
printf 'h1\n' > "$LCFG/.helm-obs-host"; LEDGER="$LCFG/MEMORY/OBSERVABILITY/h1/guard-decisions.jsonl"; : > "$LEDGER"; chmod 500 "$LCFG/MEMORY/OBSERVABILITY/h1"
printf 'not a transcript\n' > "$T/garbage.jsonl"
printf '{"session_id":"s","transcript_path":"%s/garbage.jsonl","stop_hook_active":false}' "$T" | CLAUDE_CONFIG_DIR="$CFG" sh "$LCFG/hooks/reply-shape.sh" > "$T/out" 2>/dev/null
t_eq "a transcript with nothing readable: one record says that the check did not judge" 1 "$(grep -c 'reply-shape-unread' "$LEDGER")"

t_section "--done-verdict, the predicate session-subagent-check.sh shares"
t_eq "a flagged transcript prints flag and the file" "flag	parse.sh" "$(sh "$TOOL" --done-verdict "$T/edit_noev.jsonl")"
t_eq "a clean one prints nothing" "" "$(sh "$TOOL" --done-verdict "$T/edit_ran.jsonl")"
t_eq "one with nothing readable says so" unread "$(sh "$TOOL" --done-verdict "$T/garbage.jsonl")"
t_exit "a missing transcript exits 0" 0 sh "$TOOL" --done-verdict "$T/nope.jsonl"

t_section "length"
run long_reply;  t_has "320 words: the length note" "$(msg)" 'advisory threshold 300'
t_has "...which says answer-first is review-only" "$(msg)" 'review-only'
t_hasnt "length alone is not a done verdict" "$(msg)" 'session.done-gate'
export REPLY_SHAPE_MAX_WORDS=400; run long_reply; unset REPLY_SHAPE_MAX_WORDS; t_eq "the threshold is overridable" "" "$(msg)"

t_section "exit 0 on every path, nothing on stderr"
run edit_noev
t_eq "warn output is one systemMessage string" 0 "$(jq -e 'keys==["systemMessage"] and (.systemMessage|type=="string")' "$T/out" >/dev/null 2>&1; echo $?)"
t_eq "nothing on stderr" "" "$(cat "$T/err")"
for _f in edit_noev edit_ev long_reply read_only; do run "$_f"; t_eq "exit 0: $_f" 0 "$RC"; run "$_f" false block; t_eq "exit 0 in block mode: $_f" 0 "$RC"; done
run long_reply true; t_eq "stop_hook_active stands the length note down too" "" "$(msg)"
printf '{"transcript_path":"/nope.jsonl"}' > "$T/p2.json"
t_exit "a missing transcript" 0 env CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" < "$T/p2.json"
t_exit "malformed JSON" 0 sh -c "printf 'not json' | CLAUDE_CONFIG_DIR='$CFG' sh '$TOOL'"
t_exit "empty stdin" 0 env CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" < /dev/null
printf 'not json\n' > "$T/garbage.jsonl"; run garbage; t_eq "a garbage transcript exits 0" 0 "$RC"

t_section "the off switches"
run edit_noev false off; t_eq "HARBOR_SESSION_DONE_GATE=off silences the done verdict" "" "$(msg)"
_s="$T/cfg-dg"; mkdir -p "$_s"; : > "$_s/done-gate.off"
printf '{"transcript_path":"%s/edit_noev.jsonl"}' "$T" > "$T/p3.json"
env HARBOR_SESSION_DONE_GATE=block CLAUDE_CONFIG_DIR="$_s" sh "$TOOL" > "$T/out" < "$T/p3.json"; t_eq "the done-gate.off sentinel beats block mode" "" "$(msg)"
export REPLY_SHAPE=off; run edit_noev; unset REPLY_SHAPE; t_eq "REPLY_SHAPE=off silences the whole hook" "" "$(msg)"
_s="$T/cfg-off"; mkdir -p "$_s"; : > "$_s/reply-shape.off"
CLAUDE_CONFIG_DIR="$_s" sh "$TOOL" > "$T/out" < "$T/p3.json"; t_eq "the reply-shape.off sentinel silences it" "" "$(msg)"
t_red check.reply-shape   # the falsifiers controls.tsv names (harbor#1809, harbor#1833)
t_red check.done-gate
t_done
