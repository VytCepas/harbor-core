#!/usr/bin/env sh
# session-subagent-check (harbor#445 item E; the subagent done gate harbor#1833, D-104) — SubagentStop hook. Registered in
# docs/reference/checks.md as `session.subagent-stop` (the two notes) and `session.subagent-done-gate` (the done verdict).
# Two notes warn and never block, when a subagent (1) stops with the same final report as its previous stop, or
# (2) stops while a background task it started is still running.
# THE DONE GATE (check.subagent-done-gate): a subagent whose last code edit has nothing run after it and whose final report
# cites no evidence and does not say it is unverified. The predicate is reply-shape.sh's (`--done-verdict`), one implementation
# for Stop and SubagentStop. Block mode keeps the subagent running with the reason (`decision:block`), so a lead never receives
# that report as done; warn tells the operator. Each verdict is one guard-ledger record (session / subagent-done-gate).
# Measured over 30 days of real subagent transcripts before choosing the mode: docs/decisions/0104-done-gate.md.
# MODE: HARBOR_SESSION_SUBAGENT_DONE_GATE=off|warn|block, default warn (a control is born warn, controls.tsv header); the sentinel
# $CFG/subagent-done-gate.off is off too. stop_hook_active stands the whole hook down: one block per stop at most.
#
# WHAT THE PAYLOAD CARRIES (docs: code.claude.com/docs/en/hooks, SubagentStop): agent_id, agent_type,
# agent_transcript_path, last_assistant_message, stop_hook_active, background_tasks. background_tasks is
# scoped to the PARENT SESSION, not the subagent, so "started by this agent" is decided by finding the
# task id in this agent's own transcript. No transcript, or an id that is absent from it: silent, because
# a warning about another agent's task is a false positive (No.2 clause 11).
#
# CHANNEL: the two notes go to the operator (systemMessage): SubagentStop has no non-blocking arm that reaches the parent
# model (additionalContext and decision:block both keep the subagent running). Keeping it running is exactly what the done
# gate's block mode wants, so only it uses decision:block.
# EXIT 0 ON EVERY PATH. OFF: SUBAGENT_STOP_CHECK=off, or the sentinel $CFG/subagent-stop.off (the whole hook).
set -u

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "${1:-}" in --help|-h) echo "usage: session-subagent-check.sh < SubagentStop payload  (advisory hook; see docs/reference/checks.md subagent-stop)"; exit 0 ;; esac
case "${SUBAGENT_STOP_CHECK:-on}" in off|OFF|0|no|false) exit 0 ;; esac
[ -e "$CFG/subagent-stop.off" ] && exit 0

JQ=/usr/bin/jq
[ -x "$JQ" ] || JQ="$(command -v jq 2>/dev/null || printf '')"
[ -n "$JQ" ] || exit 0

PAYLOAD="$(cat 2>/dev/null)" || exit 0
[ -n "$PAYLOAD" ] || exit 0
f() { printf '%s' "$PAYLOAD" | "$JQ" -r "$1" 2>/dev/null; }
[ "$(f '.stop_hook_active // false')" = "true" ] && exit 0
AID="$(f '.agent_id // ""')" || exit 0
case "$AID" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
TX="$(f '.agent_transcript_path // ""')"

MSG=""
# (1) duplicate report: this agent's previous stop left a hash behind.
ST="${HARBOR_SESSION_STATE_DIR:-$HOME/.local/state/harbor}/agent-stop"
H="$(f '.last_assistant_message // ""' | cksum | cut -d' ' -f1,2 | tr ' ' '-')"
if [ -n "$H" ] && [ "$(f '(.last_assistant_message // "") | length')" -gt 0 ] 2>/dev/null; then
  if [ -r "$ST/$AID" ] && [ "$(cat "$ST/$AID" 2>/dev/null)" = "$H" ]; then
    MSG="A duplicate final report: this agent's last stop carried the same text. Report once; a repeat adds nothing."
  fi
  mkdir -p "$ST" 2>/dev/null && printf '%s' "$H" > "$ST/$AID" 2>/dev/null
  # one file per agent: age them out after 7 days
  for _old in $(find "$ST" -type f -mtime +7 2>/dev/null); do rm -f -- "$_old"; done
fi

# (2) running or pending background tasks whose launch receipt ("with ID: <id>") is in this agent's own transcript.
if [ -n "$TX" ] && [ -f "$TX" ] && [ -r "$TX" ]; then
  RUNNING=""
  for id in $(f '[.background_tasks[]? | select(.status=="running" or .status=="pending") | .id] | .[]'); do
    case "$id" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
    [ "$id" = "$AID" ] && continue   # a background agent's own task id is its agent id, on every line of its transcript
    grep -qF -- "with ID: $id" "$TX" 2>/dev/null && RUNNING="$RUNNING $id"
  done
  if [ -n "$RUNNING" ]; then
    MSG="${MSG:+$MSG
}Background work this agent started is still running:$RUNNING. Stop it before reporting."
  fi
fi

# (3) the done gate: the predicate lives in reply-shape.sh, installed beside this file (a checkout keeps it one dir over).
DG_MODE="${HARBOR_SESSION_SUBAGENT_DONE_GATE:-warn}"
case "$DG_MODE" in off|warn|block) ;; *) DG_MODE=warn ;; esac
[ -e "$CFG/subagent-done-gate.off" ] && DG_MODE=off
REASON=""
if [ "$DG_MODE" != off ] && [ -n "$TX" ] && [ -f "$TX" ]; then
  _rs="${0%/*}/reply-shape.sh"; [ -f "$_rs" ] || _rs="${0%/*}/../reply-shape/reply-shape.sh"
  DG=""; [ -f "$_rs" ] && DG="$(sh "$_rs" --done-verdict "$TX" 2>/dev/null)"
  _lcfg="${0%/*}"; _lcfg="${_lcfg%/*}"; _lv=""; _id=subagent-done-gate.meta
  case "$DG" in
    unread) _lv=advise; _id=subagent-done-gate-unread.meta ;;   # not judged is not clean: the ledger says so, nobody is bothered
    flag*)
    _file="$(printf '%s' "$DG" | cut -f2 | tr -cd 'A-Za-z0-9._-' | cut -c1-80)"
    REASON="[check:session.subagent-done-gate] Your last code edit (${_file:-a file}) has nothing run after it, and your report cites no command output, test result or diff. Run the check that proves it (the suite, the command, a diff) and put the result in the report, or say plainly in the report that it is unverified and why."
    _lv=advise; [ "$DG_MODE" = block ] && _lv=gate ;;
  esac
  # shellcheck disable=SC2034 # FLOOR_IN: read by floor_log_decision for the session key
  [ -n "$_lv" ] && [ -f "$_lcfg/bin/library-admission.sh" ] && ( FLOOR_IN="$PAYLOAD"; . "$_lcfg/bin/library-admission.sh" >/dev/null 2>&1 \
    && floor_log_decision session "$_lv" "$_id" ) >/dev/null 2>&1
fi

if [ -n "$MSG" ]; then
  MSG="[check:session.subagent-stop] warn (advisory, never blocks) agent $AID
$MSG
Disable: touch $CFG/subagent-stop.off"
fi
if [ -n "$REASON" ] && [ "$DG_MODE" = block ]; then
  "$JQ" -cn --arg r "$REASON" --arg m "$MSG" \
    'if $m == "" then {decision:"block", reason:$r} else {decision:"block", reason:$r, systemMessage:$m} end' 2>/dev/null || true
  exit 0
fi
[ -z "$REASON" ] || MSG="$REASON agent $AID
warn: tells you and holds nothing (HARBOR_SESSION_SUBAGENT_DONE_GATE=block keeps the agent working). Disable: touch $CFG/subagent-done-gate.off${MSG:+

$MSG}"
[ -n "$MSG" ] || exit 0
printf '%s' "$MSG" | "$JQ" -Rs '{systemMessage: .}' 2>/dev/null || true
exit 0
