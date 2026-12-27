#!/usr/bin/env sh
# session-subagent-check.sh, the advisory SubagentStop hook: a final report whose hash equals this agent's
# previous stop draws the duplicate note; a background task still running that this agent started draws
# the orphan note; everything else is silent; every path exits 0 and the notes never block (harbor#445 item E). The done gate
# (harbor#1833, D-104): a code edit with nothing run after it and a report with no evidence draws its note in warn mode and one
# decision:block in block mode. Red proof 2026-12-20: the block arm forced to warn (2 red), the predicate call dropped (3 red).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/hooks/session-subagent-check/session-subagent-check.sh"
T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; CFG="$T/cfg"; ST="$T/state"
printf 'Command running in background with ID: bg-77\nmentions bg-88 in passing\n' > "$T/agent-a.jsonl"
printf '{"agentId":"ag10","x":1}\n{"agentId":"ag10","y":2}\n' > "$T/agent-self.jsonl"
: > "$T/agent-empty.jsonl"
run() { # <agent_id> <message> <background_tasks-json> [transcript] [stop_hook_active]
  jq -nc --arg id "$1" --arg m "$2" --argjson b "$3" --arg tp "$T/${4:-agent-a}.jsonl" --argjson a "${5:-false}" \
    '{session_id:"s",hook_event_name:"SubagentStop",stop_hook_active:$a,agent_id:$id,agent_type:"general-purpose",
      agent_transcript_path:$tp,last_assistant_message:$m,background_tasks:$b}' > "$T/p.json"
  CLAUDE_CONFIG_DIR="$CFG" HARBOR_SESSION_STATE_DIR="$ST" sh "$TOOL" > "$T/out" 2> "$T/err" < "$T/p.json"; RC=$?; }
msg() { cat "$T/out"; }
NONE='[]'
RUN77='[{"id":"bg-77","type":"shell","status":"running","command":"sleep 99"}]'
DONE77='[{"id":"bg-77","type":"shell","status":"completed"}]'
RUN88='[{"id":"bg-88","type":"shell","status":"running","command":"sleep 99"}]'

t_section "duplicate final report"
run ag1 'Report A' "$NONE";  t_eq "first stop: silent" "" "$(msg)"
run ag1 'Report A' "$NONE";  t_has "same hash as the previous stop: note" "$(msg)" 'duplicate'
t_has "the note names its id" "$(msg)" '[check:session.subagent-stop]'
t_has "the note carries the disable command" "$(msg)" 'subagent-stop.off'
run ag1 'Report B' "$NONE";  t_eq "a different report: silent" "" "$(msg)"
run ag2 'Report A' "$NONE";  t_eq "the same text from ANOTHER agent: silent" "" "$(msg)"

t_section "background tasks this agent started"
run ag3 'r1' "$RUN77";       t_has "running and started by this agent: note" "$(msg)" 'bg-77'
run ag4 'r2' "$DONE77";      t_eq "finished: silent" "" "$(msg)"
run ag5 'r3' "$RUN88";       t_eq "running but NOT in this agent's transcript: silent" "" "$(msg)"
run ag6 'r4' "$RUN77" agent-empty; t_eq "empty transcript, cannot attribute: silent" "" "$(msg)"

PEND77='[{"id":"bg-77","type":"shell","status":"pending","command":"sleep 99"}]'
SELF='[{"id":"ag10","type":"subagent","status":"running"}]'
run ag11 'p' "$PEND77";      t_has "pending counts like running" "$(msg)" 'bg-77'
run ag10 's' "$SELF" agent-self; t_eq "the agent's own task id, on every transcript line: silent" "" "$(msg)"
run ag12 's' "$RUN88";       t_eq "an id merely mentioned, no launch receipt: silent" "" "$(msg)"

t_section "state files are aged out"
mkdir -p "$ST/agent-stop"; : > "$ST/agent-stop/oldagent"; touch -t 202001010000 "$ST/agent-stop/oldagent"
run ag13 'fresh' "$NONE";    t_eq "a state file older than 7 days is removed" "" "$(find "$ST/agent-stop" -name oldagent)"
t_eq "a fresh one stays" 1 "$(find "$ST/agent-stop" -name ag13 | wc -l | tr -d ' ')"
# Both edges of the 7-day window (find -mtime +7: whole 24 h periods > 7), so +6, +8, +0 or +2000 goes red.
# Ages are counted in seconds: `date -v-8d` steps calendar days, 191 h across a DST start, which +7 does not match.
ago() { _s=$(( $(date +%s) - $1 )); date -r "$_s" +%Y%m%d%H%M 2>/dev/null || date -d "@$_s" +%Y%m%d%H%M; }  # <secs> → touch -t
: > "$ST/agent-stop/past8d"; touch -t "$(ago $((8*86400 + 3600)))" "$ST/agent-stop/past8d"
: > "$ST/agent-stop/past7d"; touch -t "$(ago $((7*86400 + 3600)))" "$ST/agent-stop/past7d"
run ag14 'edge' "$NONE"
t_eq "a state file 8 days and 1 hour old is removed" "" "$(find "$ST/agent-stop" -name past8d)"
t_eq "a state file 7 days and 1 hour old stays" 1 "$(find "$ST/agent-stop" -name past7d | wc -l | tr -d ' ')"

t_section "never blocks: exit 0, one systemMessage, nothing on stderr"
run ag7 'x' "$RUN77"
t_eq "output is one systemMessage" 0 "$(jq -e 'keys==["systemMessage"]' "$T/out" >/dev/null 2>&1; echo $?)"
t_eq "no decision" "" "$(jq -r '.decision // empty' "$T/out")"
t_eq "nothing on stderr" "" "$(cat "$T/err")"
t_eq "exit 0" 0 "$RC"
run ag8 'x' "$RUN77" agent-a true; t_eq "stop_hook_active stands it down" "" "$(msg)"
printf 'not json' > "$T/p3.json"
t_exit "garbage payload" 0 env CLAUDE_CONFIG_DIR="$CFG" HARBOR_SESSION_STATE_DIR="$ST" sh "$TOOL" < "$T/p3.json"
printf '{"agent_id":"../../etc","last_assistant_message":"x"}' > "$T/p4.json"
t_exit "unsafe agent_id" 0 env CLAUDE_CONFIG_DIR="$CFG" HARBOR_SESSION_STATE_DIR="$ST" sh "$TOOL" < "$T/p4.json"
t_eq "unsafe agent_id writes nothing outside the state dir" "" "$(find "$T" -name 'etc*' 2>/dev/null)"

t_section "the subagent done gate (harbor#1833)"
PR='{"type":"user","message":{"role":"user","content":"fix it"}}'
RS='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}'
ED='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"x","name":"Edit","input":{"file_path":"/w/bin/x.sh"}}]}}'
BA='{"type":"assistant","message":{"role":"assistant","content":[{"type":"tool_use","id":"y","name":"Bash","input":{"command":"sh tests/x.test.sh"}}]}}'
SAY='{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done: fixed x in the parser."}]}}'
printf '%s\n' "$PR" "$ED" "$RS" "$SAY" > "$T/dg-bare.jsonl"
printf '%s\n' "$PR" "$ED" "$RS" "$BA" "$RS" "$SAY" > "$T/dg-ran.jsonl"
dgrun() { # <agent> <transcript> <mode>
  jq -nc --arg id "$1" --arg tp "$T/$2.jsonl" '{session_id:"s",hook_event_name:"SubagentStop",stop_hook_active:false,agent_id:$id,
    agent_transcript_path:$tp,last_assistant_message:"Done: fixed x in the parser.",background_tasks:[]}' > "$T/p.json"
  env HARBOR_SESSION_SUBAGENT_DONE_GATE="$3" CLAUDE_CONFIG_DIR="$CFG" HARBOR_SESSION_STATE_DIR="$ST" sh "$TOOL" > "$T/out" 2> "$T/err" < "$T/p.json"; RC=$?; }
dgrun dg1 dg-bare warn; t_has "warn: an unchecked edit and a bare report draw the note" "$(msg)" '[check:session.subagent-done-gate]'
t_eq "...holding nothing" "" "$(jq -r '.decision // empty' "$T/out")"
dgrun dg2 dg-bare block; t_eq "block: the agent is kept working" block "$(jq -r '.decision // empty' "$T/out")"
t_has "...told which check to run" "$(jq -r '.reason // empty' "$T/out")" 'Run the check that proves it'
t_eq "...exit 0" 0 "$RC"
dgrun dg3 dg-ran block; t_eq "a check after the edit: silent" "" "$(msg)"
dgrun dg4 dg-bare off; t_eq "HARBOR_SESSION_SUBAGENT_DONE_GATE=off: silent" "" "$(msg)"
mkdir -p "$T/cfg-dg"; : > "$T/cfg-dg/subagent-done-gate.off"
jq -nc --arg tp "$T/dg-bare.jsonl" '{session_id:"s",agent_id:"dg5",agent_transcript_path:$tp,last_assistant_message:"x"}' > "$T/p.json"
env HARBOR_SESSION_SUBAGENT_DONE_GATE=block CLAUDE_CONFIG_DIR="$T/cfg-dg" HARBOR_SESSION_STATE_DIR="$ST" sh "$TOOL" > "$T/out" < "$T/p.json"
t_eq "the sentinel beats block mode" "" "$(msg)"
LCFG="$T/live"; mkdir -p "$LCFG/hooks" "$LCFG/bin" "$LCFG/MEMORY/OBSERVABILITY/h1"; printf 'h1\n' > "$LCFG/.helm-obs-host"
cp "$TOOL" "$T_ROOT/hooks/reply-shape/reply-shape.sh" "$LCFG/hooks/"; cp "$T_ROOT/bin/library-admission.sh" "$LCFG/bin/"
LEDGER="$LCFG/MEMORY/OBSERVABILITY/h1/guard-decisions.jsonl"; : > "$LEDGER"; chmod 500 "$LCFG/MEMORY/OBSERVABILITY/h1"
printf 'not a transcript\n' > "$T/dg-garbage.jsonl"; TOOL="$LCFG/hooks/session-subagent-check.sh"
dgrun dg6 dg-ran block; t_eq "a judged report leaves no such record" 0 "$(grep -c 'done-gate-unread' "$LEDGER")"
dgrun dg7 dg-garbage block; t_eq "a transcript with nothing readable is recorded as not judged (harbor#1932)" 1 "$(grep -c 'subagent-done-gate-unread' "$LEDGER")"
t_eq "...and the agent is not held" "" "$(msg)"
t_red check.subagent-done-gate

t_section "off switches"
run ag9 'D' "$NONE"; run ag9 'D' "$NONE"
t_eq "env off" "" "$( SUBAGENT_STOP_CHECK=off; export SUBAGENT_STOP_CHECK; run ag9 'D' "$NONE"; msg )"
mkdir -p "$CFG"; : > "$CFG/subagent-stop.off"
run ag9 'D' "$NONE"; t_eq "sentinel off" "" "$(msg)"
t_red check.subagent-stop   # the falsifier this suite names for them (harbor#1422)
t_done
