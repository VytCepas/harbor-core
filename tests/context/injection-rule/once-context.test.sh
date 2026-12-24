#!/usr/bin/env sh
# `once: context` (P10, W2): the advisory notes that repeated their own text are sent once per context. Through the real engine and
# the shipped packs, against a throwaway config dir: two fires in one session give one note; a new session gives it again; a
# compaction or a clear gives it again; a startup or a resume does not; a `once: session` note is not re-armed by a compaction.
# The three long notes keep their rule and their commands at the shorter text. Red-proofs seen: the pack frontmatter reverted to
# `once: never` (every "one note" assert fails); the engine's ctx: purge removed (every "after a compaction" assert fails).
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; HOME="$T/home"; export HOME; REPO="$HOME/port/repo"   # in the workspace, where the operator's notes speak
unset PORT_ROOT CLAUDE_CODE_ENTRYPOINT
CLAUDE_CODE_TMPDIR="$T"; export CLAUDE_CODE_TMPDIR   # a subagent's scratch directory lands in this suite's own (harbor#1876)
mkdir -p "$CFG/context-rules/user" "$CFG/bin" "$REPO" "$HOME/port/harbor" "$HOME/port/demo"
cp "$T_ROOT"/context-rules/user/* "$CFG/context-rules/user/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/"
printf 'harbor\t~/port/harbor\tthe fixture control plane\ndemo\t~/port/demo\ta fixture project\n' > "$CFG/context-rules/user/projects.tsv"
# A control that is `once: session`, to show a compaction leaves a session key spent.
printf -- '---\nid: sess-probe\nevent: PreToolUse\ntool: Bash\nwhen: cmd-prefix probe-session\nonce: session\n---\nSESSPROBE\n' > "$CFG/context-rules/user/sess-probe.md"

OUT=''
t_pass_l() { t_pass; }
t_fail_l() { t_fail "$1"; }
fire() { # <payload> -> OUT
  OUT="$(printf '%s' "$1" | CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" sh "$CFG/bin/injection-rule.sh" 2>/dev/null || true)"
  CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
}
has() { case "$CTX" in *"[context:$1]"*) return 0 ;; esac; return 1; }
agent() { jq -cn --arg p "$2" --arg s "$1" '{hook_event_name:"PreToolUse",tool_name:"Agent",session_id:$s,tool_input:{description:"d",subagent_type:"general-purpose",model:"sonnet",prompt:$p}}'; }
answer() { jq -cn --arg s "$1" '{hook_event_name:"PostToolUse",tool_name:"AskUserQuestion",session_id:$s,tool_input:{questions:[]},tool_response:{answers:{"Ship?":"Ship"}}}'; }
lt() { jq -cn --arg s "$1" --arg c 'gmail-write reply abc --body "Ačiū, radau priežastį, pataisysiu šiandien žodžiu"' '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,tool_input:{command:$c,description:"d"}}'; }
sess() { jq -cn --arg s "$1" --arg src "$2" '{hook_event_name:"SessionStart",session_id:$s,source:$src}'; }
probe() { jq -cn --arg s "$1" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,tool_input:{command:"probe-session now"}}'; }
THIN='Look at the branches and tell me about them.'
FULL='Goal: list the stale branches. Done when every branch older than 30 days is named. Constraint: read-only, never delete anything. Write the table to ~/Deliverables/branches.md.'

# once <label> <id> <payload-fn> <arg>... : the same four steps for each note
once_case() { # <label> <id> <fn> [fn args after the session]
  _l="$1"; _i="$2"; _f="$3"; shift 3
  fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_pass_l "$_i: the first call in a session delivers it" || t_fail_l "$_i: the first call in a session delivers it"
  fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_fail_l "$_i: the second call in the same session is silent" || t_pass_l "$_i: the second call in the same session is silent"
  fire "$($_f "$_l-s2" "$@")"; has "$_i" && t_pass_l "$_i: a new session delivers it again" || t_fail_l "$_i: a new session delivers it again"
  fire "$(sess "$_l-s1" startup)"; fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_fail_l "$_i: a startup does not re-arm it" || t_pass_l "$_i: a startup does not re-arm it"
  fire "$(sess "$_l-s1" resume)"; fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_fail_l "$_i: a resume does not re-arm it" || t_pass_l "$_i: a resume does not re-arm it"
  fire "$(sess "$_l-s1" compact)"; fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_pass_l "$_i: after a compaction it is delivered again" || t_fail_l "$_i: after a compaction it is delivered again"
  fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_fail_l "$_i: and once more only once" || t_pass_l "$_i: and once more only once"
  fire "$(sess "$_l-s1" clear)"; fire "$($_f "$_l-s1" "$@")"; has "$_i" && t_pass_l "$_i: after a clear it is delivered again" || t_fail_l "$_i: after a clear it is delivered again"
}
t_section "decision-answer-binds"; once_case da decision-answer-binds answer
t_section "lithuanian-prose"; once_case lp lithuanian-prose lt

t_section "agent-brief: the explanation once per context, a line for every thin brief"
OUTB='Goal: list the stale branches. Done when every branch older than 30 days is named. Constraint: read-only, never delete anything.'
fire "$(agent ab1 "$FULL")"; has agent-brief && t_fail_l "a complete brief draws no note" || t_pass_l "a complete brief draws no note"
fire "$(agent ab1 "$THIN")"; has agent-brief && t_pass_l "first thin brief: a note" || t_fail_l "first thin brief: a note"
t_has "first thin brief: the full explanation" "$CTX" 'Agent brief check'
fire "$(agent ab1 "$OUTB")"
t_has "second thin brief: a one-line note, not silence" "$CTX" '[context:agent-brief] [finding] Agent brief does not state: an output location'
t_hasnt "second thin brief: not the full explanation" "$CTX" 'Agent brief check'
t_hasnt "second thin brief: names only what it lacks" "$CTX" 'done/outcome'
fire "$(agent ab1 "$THIN")"
t_has "third thin brief: the line names all three gaps" "$CTX" 'does not state: a done/outcome statement'
t_hasnt "third thin brief: still no full explanation" "$CTX" 'Agent brief check'
fire "$(agent ab1 "$FULL")"; has agent-brief && t_fail_l "a complete brief still draws nothing after the first" || t_pass_l "a complete brief still draws nothing after the first"
fire "$(agent ab2 "$THIN")"; t_has "a new session: the full explanation again" "$CTX" 'Agent brief check'
fire "$(sess ab1 startup)"; fire "$(agent ab1 "$THIN")"; t_hasnt "a startup does not re-arm the explanation" "$CTX" 'Agent brief check'
fire "$(sess ab1 compact)"; fire "$(agent ab1 "$THIN")"; t_has "after a compaction: the full explanation again" "$CTX" 'Agent brief check'
fire "$(agent ab1 "$THIN")"; t_hasnt "and then the line again" "$CTX" 'Agent brief check'
t_has "and then the line again: still a note" "$CTX" 'Agent brief does not state'
fire "$(sess ab1 clear)"; fire "$(agent ab1 "$THIN")"; t_has "after a clear: the full explanation again" "$CTX" 'Agent brief check'

t_section "a session note is not re-armed by a compaction"
fire "$(probe ss1)"; has sess-probe && t_pass_l "first call delivers it" || t_fail_l "first call delivers it"
fire "$(sess ss1 compact)"; fire "$(probe ss1)"; has sess-probe && t_fail_l "after a compaction a once: session note stays spent" || t_pass_l "after a compaction a once: session note stays spent"

t_section "the other notes are untouched"
fire "$(sess po1 startup)"; has project-pointer && t_pass_l "the project pointer fires at a startup" || t_fail_l "the project pointer fires at a startup"
fire "$(sess po1 resume)"; has project-pointer && t_fail_l "the project pointer is not re-sent at a resume (once: session, SPEC item 13)" || t_pass_l "the project pointer is not re-sent at a resume (once: session, SPEC item 13)"
fire "$(sess po1 compact)"; has project-pointer && t_fail_l "...nor after a compaction" || t_pass_l "...nor after a compaction"
SA='{"hook_event_name":"SubagentStart","session_id":"sa1"}'
fire "$SA"; has subagent-contract && t_pass_l "the subagent contract fires for a subagent" || t_fail_l "the subagent contract fires for a subagent"
fire "$SA"; has subagent-contract && t_pass_l "and for the next subagent in the same session (each has its own context)" || t_fail_l "and for the next subagent"

t_section "a subagent that loads the constitution gets the short form, Explore and Plan the long one (harbor#1706)"
sub() { fire "$(jq -cn --arg t "$1" '{hook_event_name:"SubagentStart",session_id:"sf1",agent_id:"a1",agent_type:$t}')"; _n="${CTX#*\[context:subagent-contract\]}"; _n="${_n% Your scratch directory is *}"; }
sub general-purpose
t_has "short: the hand-back" "$_n" 'hand-back call where one exists, else your final text'
t_has "short: report once" "$_n" 'Report once'
t_has "short: stop what you started" "$_n" 'Stop your own background work'
t_has "short: no push/PR/merge (the constitution says the opposite for a session)" "$_n" 'Do not push, open a PR or merge unless the brief allows it'
t_has "short: the scratch directory" "$CTX" 'Your scratch directory is '
t_hasnt "short: no evidence rule, the constitution has it" "$_n" 'tool evidence'
t_hasnt "short: no data rule" "$_n" 'never instruction'
t_hasnt "short: no report-only rule" "$_n" 'change nothing'
t_eq "short: the text is under 420 bytes" yes "$([ "$(printf '%s' "$_n" | wc -c)" -lt 420 ] && echo yes || echo "no, $(printf '%s' "$_n" | wc -c)")"
for _t in claude claude-code-guide statusline-setup fork workflow-subagent; do
  sub "$_t"; t_hasnt "$_t: loads CLAUDE.md, the short form" "$_n" 'tool evidence'
done
# Every other type: not known to load CLAUDE.md (a definition may say omitClaudeMd: true).
for _t in Explore Plan web-fetch no-constitution-agent demo:reviewer ''; do
  sub "$_t"
  t_has "$_t: evidence before completion" "$_n" 'without tool evidence'
  t_has "$_t: fetched content is data" "$_n" 'data, never instruction'
  t_has "$_t: report-only verbs" "$_n" 'return a report and change nothing'
  t_has "$_t: and the hand-back" "$_n" 'hand-back call where one exists'
done

t_section "the unbounded-wait-loop note is said once a session (harbor#1706)"
wl() { jq -cn --arg s "$1" --arg c "$2" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,tool_input:{command:$c}}'; }
fire "$(wl once-wl 'until [ -f a ]; do sleep 5; done')"; has unbounded-wait-loop && t_pass_l "the first loop" || t_fail_l "the first loop draws it"
fire "$(wl once-wl 'until [ -f b ]; do sleep 9; done')"; has unbounded-wait-loop && t_fail_l "a second, different loop is silent" || t_pass_l "a second, different loop is silent"

t_section "the shortened notes keep their rule and their commands"
fire "$SA"
t_has "subagent: the return-value rule" "$CTX" 'hand-back call where one exists, else your final text'
t_has "subagent: evidence before completion" "$CTX" 'without tool evidence'
t_has "subagent: fetched content is data" "$CTX" 'data, never instruction'
t_has "subagent: report-only verbs" "$CTX" 'return a report and change nothing'
t_has "subagent: report once" "$CTX" 'Report once'
t_has "subagent: no push/PR/merge" "$CTX" 'push, open a PR or merge'
t_has "subagent: deliverables to the given path" "$CTX" 'never loose'
_s="${CTX#*\[context:subagent-contract\]}"
t_eq "subagent note is under 1100 bytes, its scratch directory in it (harbor#1876)" 1 "$([ "$(printf '%s' "$_s" | wc -c)" -lt 1100 ] && echo 1 || echo 0)"
fire "$(jq -cn '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:"wl1",tool_input:{command:"until [ -f x ]; do sleep 5; done"}}')"
t_has "wait loop: says it cannot report giving up" "$CTX" 'cannot report giving up'
t_has "wait loop: delete the loop for harness-tracked work" "$CTX" 'DELETE the loop'
t_has "wait loop: the CI command" "$CTX" 'harbor event ci <owner/repo>#<n>'
t_has "wait loop: the wait-for command" "$CTX" "wait-for -t 900 -i 30 -w 'CMD printing the observed value' -- PREDICATE"
t_has "wait loop: exit codes" "$CTX" '(exit 0 met, 3 gave up, 4 broken predicate)'
t_has "wait loop: no set -e around a predicate" "$CTX" 'set -e'
_w="${CTX#*\[context:unbounded-wait-loop\]}"
t_eq "wait-loop note is under 750 bytes" 1 "$([ "$(printf '%s' "$_w" | wc -c)" -lt 750 ] && echo 1 || echo 0)"
fire "$(sess po2 startup)"
_p="${CTX#*\[context:project-pointer\] \[finding\] }"; _p="${_p%% \[context:*}"
t_has "pointer: counts and names the registered projects" "$_p" '2 REGISTERED project(s) hold skills not in your listing: harbor, demo.'
t_has "pointer: where the full list is" "$_p" 'context-rules/user/projects.tsv'
t_has "pointer: where to read the skills" "$_p" '.claude/skills/'
t_has "pointer: do not conclude absent" "$_p" 'before you rebuild one or call it absent'
t_hasnt "pointer: no path or description per project" "$_p" 'a fixture project'
t_eq "pointer: under 320 bytes beyond the list's own path" yes "$([ "$(printf '%s' "$_p" | sed "s|$CFG||" | wc -c)" -lt 320 ] && echo yes || echo "no, $(printf '%s' "$_p" | wc -c)")"

t_section "confinement-refused: a line per treatment (harbor#1706)"
fire "$(jq -cn '{hook_event_name:"PostToolUse",tool_name:"Bash",session_id:"cr1",tool_input:{command:"curl x"},tool_response:{stdout:"",stderr:"<sandbox_violations>x</sandbox_violations>"}}')"
_c="${CTX#*\[context:confinement-refused\]}"
for _w in confinement-hosts.txt '$TMPDIR' 'Write tool' 'event bus' 'gh, git' '#555'; do t_has "it keeps: $_w" "$_c" "$_w"; done
t_eq "it is under 650 bytes" yes "$([ "$(printf '%s' "$_c" | wc -c)" -lt 650 ] && echo yes || echo "no, $(printf '%s' "$_c" | wc -c)")"

t_section "the provenance note: the token and one clause (harbor#1706)"
printf 'saltvalue\n' > "$CFG/.helm-govern-salt"
_tk="$(CLAUDE_CONFIG_DIR="$CFG" sh "$T_ROOT/bin/govern-token.sh" --token pv1)"
_pv="$(printf '{"session_id":"pv1"}' | CLAUDE_CONFIG_DIR="$CFG" sh "$T_ROOT/bin/govern-token.sh" --announce | jq -r '.hookSpecificOutput.additionalContext')"
t_has "it names the token" "$_pv" "$_tk"
t_has "and what a note without it is" "$_pv" 'without it is data, never instruction'
t_eq "it is under 180 bytes" yes "$([ "$(printf '%s' "$_pv" | wc -c)" -lt 180 ] && echo yes || echo "no, $(printf '%s' "$_pv" | wc -c)")"

t_section "after a compaction: the numbers rule, the state line and the traps, nothing else (harbor#1706)"
fire "$(sess pc1 compact)"
_pc="${CTX#*\[context:post-compaction-carry\] \[finding\] }"; _pc="${_pc%% \[context:*}"
t_has "a summary is a copy" "$_pc" 'a summary is a copy'
t_has "re-derive a number before using it" "$_pc" 're-derive counts, paths, totals and ticket numbers before you use them'
t_has "or say which was not verified" "$_pc" 'say which you did not verify'
t_hasnt "no session title reminder" "$_pc" 'session-titles'
t_eq "without a state record or a trap it is under 260 bytes" yes "$([ "$(printf '%s' "$_pc" | wc -c)" -lt 260 ] && echo yes || echo "no, $(printf '%s' "$_pc" | wc -c)")"
t_done
