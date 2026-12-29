#!/usr/bin/env sh
# The agent-cap rule through the real engine (harbor#1685 P7): this session's 7th live subagent is denied,
# the 6th is not, a stopped agent or another session's does not count, and a start older than 2 hours
# (a lost stop) stops counting. A throwaway config dir carries the pack, the engine and the floor lib.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; REPO="$T/repo"; EV="$T/events"
mkdir -p "$CFG/context-rules/user" "$CFG/bin" "$REPO" "$EV"
cp "$T_ROOT/context-rules/user/agent-cap.md" "$T_ROOT/context-rules/user/agent-cap.sh" "$CFG/context-rules/user/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
OBS="$CFG/MEMORY/OBSERVABILITY/testhost"; mkdir -p "$OBS"; printf 'testhost\n' > "$CFG/.helm-obs-host"
: > "$OBS/guard-decisions.jsonl"; chmod 500 "$OBS"
trap 'chmod -R u+w "$T_TMP" 2>/dev/null; rm -rf "$T_TMP"' EXIT

NOW=1764936000                      # 2025-12-05T12:00:00Z
DAY="$(date -u -r "$NOW" +%Y-%m-%d 2>/dev/null || date -u -d "@$NOW" +%Y-%m-%d)"
F="$EV/$DAY.jsonl"
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
ev() { # <start|stop> <agent id> <session> [seconds ago]
  jq -nc --arg src "hook.subagent-$1" --arg a "$2" --arg s "$3" --arg ts "$(iso $((NOW - ${4:-60})))" \
    '{ts:$ts, src:$src, kind:"agent", subject:$a, data:{session_id:$s}}' >> "$F"
}
starts() { _i=1; while [ "$_i" -le "$1" ]; do ev start "a$_i" S; _i=$((_i + 1)); done; }
call() { # → engine stdout in $OUT
  jq -nc '{hook_event_name:"PreToolUse",tool_name:"Agent",session_id:"S",tool_input:{description:"d",prompt:"p",subagent_type:"Explore",model:"haiku"}}' > "$T/in.json"
  OUT="$(CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" HARBOR_EVENT_DIR="$EV" HARBOR_TEST_NOW="$NOW" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
}
decision() { [ -n "$OUT" ] || { echo none; return 0; }; printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null; }
reason() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null; }

t_section "six live subagents: the seventh call is denied"
: > "$F"; starts 6; call
t_eq "6 live in this session: deny" deny "$(decision)"
t_has "the reason names a live agent" "$(reason)" "a6"
t_has "...and the cap" "$(reason)" "cap 6"

t_section "controls: what does not count"
: > "$F"; starts 5; call
t_eq "5 live: the call passes" none "$(decision)"
: > "$F"; starts 6; ev stop a3 S; call
t_eq "6 started, 1 stopped: passes" none "$(decision)"
: > "$F"; starts 5; ev start x1 OTHER; ev start x2 OTHER; call
t_eq "another session's agents do not count" none "$(decision)"
: > "$F"; starts 5; ev start old S 7300; call
t_eq "a start older than 2 hours (a lost stop) does not count" none "$(decision)"
began() { jq -nc --arg s "$1" --arg ts "$(iso $((NOW - $2)))" '{ts:$ts, src:"hook.session-start", kind:"session", subject:$s, data:{}}' >> "$F"; }
: > "$F"; starts 6; began S 30; call
t_eq "a restart after 6 starts: they died with the old process, so the call passes" none "$(decision)"
: > "$F"; began S 90; starts 6; call
t_eq "6 started after the restart: deny" deny "$(decision)"
: > "$F"; starts 6; began S-OTHER 30; call
t_eq "another session's restart changes nothing: deny" deny "$(decision)"
: > "$F"; call
t_eq "no events: passes" none "$(decision)"
rm -f "$F"; call
t_eq "no event file: fails open" none "$(decision)"
t_red context.agent-cap   # the deny arm went red when the cap or the stop handling was broken (harbor#1685)
t_done
