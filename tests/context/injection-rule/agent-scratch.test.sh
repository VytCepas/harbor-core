#!/usr/bin/env sh
# agent-scratch.test.sh (harbor#1876) — every subagent is told its own scratch directory, and it exists, through the real engine and the shipped pack.
# A directory that cannot be made costs the path, never the contract: the note still arrives, with the mktemp form.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; REPO="$T/repo"; BASE="$T/base"; ROOT="$BASE/claude-$(id -u)"
mkdir -p "$CFG/context-rules/user" "$REPO" "$ROOT"
cp "$T_ROOT"/context-rules/user/subagent-contract.* "$CFG/context-rules/user/"
start() { # <CLAUDE_CODE_TMPDIR> <TMPDIR> → the note in $NOTE, the directory it names in $DIR
  NOTE="$(printf '{"hook_event_name":"SubagentStart","session_id":"as1","agent_id":"a1","agent_type":"general-purpose"}' \
    | CLAUDE_CODE_TMPDIR="$1" TMPDIR="$2" CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$T_ROOT/hooks/injection-rule/injection-rule.sh" 2>/dev/null \
    | jq -r '.hookSpecificOutput.additionalContext // ""')"
  DIR="$(printf '%s' "$NOTE" | sed -n 's/.*Your scratch directory is \([^ ]*\): .*/\1/p')"
}
made() { [ -n "$1" ] && [ -d "$1" ] && [ -w "$1" ] && echo yes || echo no; }

t_section "each subagent gets its own directory"
start "$BASE" "$T/tmp"; D1="$DIR"
t_eq "the note names a directory that exists and is writable" yes "$(made "$D1")"
t_eq "it is a direct child of the harness's temp root, which the agent's sandbox can write" "$ROOT" "${D1%/*}"
t_eq "nobody else can read it" drwx------ "$(ls -ld "$D1" 2>/dev/null | cut -c1-10)"
t_has "scratch goes only there, and nothing else is removed" "$NOTE" 'scratch files go only there, and no scratch outside it is ever removed'
t_has "the contract is still in the note" "$NOTE" 'hand-back call where one exists'
t_has "to its last rule" "$NOTE" 'unless the brief allows it.'
start "$BASE" "$T/tmp"
t_eq "the next subagent of the session gets one too" yes "$(made "$DIR")"
t_eq "and it is another" different "$([ "$DIR" != "$D1" ] && echo different || echo same)"

t_section "no harness temp root: the system one"
start "$T/none" "$T/tmp/"
t_eq "a directory under TMPDIR, no doubled slash" "$T/tmp" "${DIR%/*}"
t_eq "and it exists" yes "$(made "$DIR")"

t_section "a temp root that is a link is not trusted"
mkdir -p "$T/sl" "$T/evil"; ln -s "$T/evil" "$T/sl/claude-$(id -u)"
start "$T/sl" "$T/tmp"
t_eq "the directory is made under TMPDIR" "$T/tmp" "${DIR%/*}"
t_eq "nothing is made behind the link" "" "$(ls -A "$T/evil")"

t_section "no directory can be made: the note still arrives"
start "$T/none" "$T/none"
t_has "the contract arrives" "$NOTE" 'hand-back call where one exists'
t_has "with the mktemp form in place of a path" "$NOTE" 'mktemp -d "$TMPDIR/agent.XXXXXX"'
t_has "and the same rule" "$NOTE" 'scratch files go only there'
t_eq "it names no directory" "" "$DIR"
mkdir -p "$T/ro/claude-$(id -u)"; chmod 500 "$T/ro/claude-$(id -u)"
start "$T/ro" "$T/none"; chmod 700 "$T/ro/claude-$(id -u)"
[ "$(id -u)" = 0 ] || t_has "a root it may not write: the form too" "$NOTE" 'mktemp -d "$TMPDIR/agent.XXXXXX"'

t_section "what it costs"
start "$BASE" "$T/tmp"
_body="$(awk '/^---$/ { n++; next } n < 2 { next } /^<!-- no-claude-md/ { exit } { print }' "$T_ROOT/context-rules/user/subagent-contract.md" | tr '\n' ' ' | tr -s ' ')"
_line="${NOTE##*unless the brief allows it. }"
t_eq "the added sentence, its path aside, is under 200 bytes" 1 "$([ $((${#_line} - ${#DIR})) -lt 200 ] && echo 1 || echo 0)"
t_has "the pack's text is the static part, unchanged" "$NOTE" "$(printf '%s' "$_body" | sed 's/^ //; s/ $//')"
t_done
