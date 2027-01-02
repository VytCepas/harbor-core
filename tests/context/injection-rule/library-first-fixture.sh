# library-first-fixture.sh - sourced by library-first.test.sh and library-first-bash.test.sh, never run alone: the engine and the pack on a
# throwaway box, the calls both suites send, and the three hand-rolled texts they write.
# shellcheck shell=sh disable=SC2034 # the suites that source this read its variables
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"
P="$U/library-first.sh"; ROWS="$U/library-first.tsv"
mkdir -p "$BOX" "$CFG/bin"
cp "$U/library-first.md" "$U/library-first.sh" "$U/library-first.tsv" "$U/route-lib.sh" "$U/bash-writes.awk" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
R="$T/repo"; mkdir -p "$R/tests" "$R/src"; git -C "$R" init -q . 2>/dev/null

ctl() { printf 'context.library-first\t%s\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tlibrary-first\tx\n' "$1" > "$T/controls.tsv"
        HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS; }
N=0
call() { # <tool> <path under the repo> <new> [old] — a fresh session each call, so once: match never hides a case
  N=$((N + 1))
  jq -nc --arg t "$1" --arg f "$R/$2" --arg c "$3" --arg o "${4:-}" --arg s "${SID:-t$N}" \
    'if $t == "Edit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,old_string:$o,new_string:$c}}
     elif $t == "MultiEdit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,
       tool_input:{file_path:$f,edits:[{old_string:"a",new_string:"x = 1"},{old_string:$o,new_string:$c}]}}
     else {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,content:$c}} end' > "$T/in.json"
  OUT="$(CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
}
note()     { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
decision() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null; }
reason()   { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null; }
# Every fire case also records the row it hit, so a tsv row with no fire case here is red below.
fires()  { call "$@"; t_has "fires: $1 $2" "$(note)" '[context:library-first]'
           printf '%s' "$3" | sh "$P" --judge "$R/$2" | awk -F'\t' -v l="$(lang "$2")" '{ print $1 "\t" l }' >> "$T/covered"; }
silent() { call "$@"; t_eq "silent: $1 $2" "" "$(note)$(decision)"; }
lang() { case "$1" in *.py) echo py ;; *.sh) echo sh ;; *) echo js ;; esac; }

RETRY='import time


def call_with_retry(fn, attempts=3, base_delay=0.1):
    last = None
    for attempt in range(attempts):
        try:
            return fn()
        except Exception as exc:
            last = exc
            time.sleep(base_delay * 2 ** attempt)
    raise last'
DATES='from datetime import datetime

FORMATS = ["%Y-%m-%d", "%B %d, %Y", "%d %b %Y %H:%M"]


def parse_timestamp(text):
    for fmt in FORMATS:
        try:
            return datetime.strptime(text.strip(), fmt)
        except ValueError:
            continue
    raise ValueError(text)'
VALID='def load_settings(raw):
    if not isinstance(raw.get("host"), str) or not raw["host"]:
        raise ValueError("host")
    if not isinstance(raw.get("port"), int) or not 1 <= raw["port"] <= 65535:
        raise ValueError("port")
    if "debug" in raw and not isinstance(raw["debug"], bool):
        raise ValueError("debug")
    return raw'

bcall() { # <command> [cwd]: a fresh session unless SID is set
  N=$((N + 1)); jq -nc --arg c "$1" --arg d "${2:-$R}" --arg s "${SID:-b$N}" \
    '{session_id:$s,transcript_path:"/h/.claude/projects/-w/0f3d.jsonl",cwd:$d,permission_mode:"default",hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}' > "$T/in.json"   # as a real session sends it
  OUT="$(CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
}
