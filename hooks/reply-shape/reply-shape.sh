#!/usr/bin/env sh
# reply-shape (harbor#952, #949 D-23; the done gate harbor#1833, D-104) — Stop hook. Registered in docs/reference/checks.md as
# `session.reply-shape` (the length note) and `session.done-gate` (the evidence verdict).
#
# THE DONE GATE (check.done-gate). A turn that changed code and stops with nothing to believe: the turn's last Write, Edit,
# MultiEdit or NotebookEdit to a code file (not a doc, not scratch, not memory) has no Bash, Agent or Task call after it, and
# the final reply cites no command output, test result or diff and does not say the work is pending or unverified. In block
# mode it sends Claude back once (`decision:block`, the reason names the check to run); in warn mode it tells the operator.
# Each verdict is one guard-ledger record (session / done-gate), which is what a promotion to block is judged on.
# WHY THIS NARROW. The predicate this hook shipped with (any write, reply cites no evidence) flagged 1136 of 1412 writing turns
# over 7 days of real sessions; a sample of 30 of those held 2 that a check would have helped (handoff notes, git bookkeeping,
# background waits, read-only commands misread as writes). This one, replayed over 30 days (1312 code-edit turns, main and
# subagent), flagged 12: 3 were compaction or cut-off boundaries, not stops; of the 9 real stops 8 were false. The
# three-words-or-fewer and "haven't run" exemptions came from those 8, so the in-sample rate after them (1 false of 2) is
# optimistic. Both are over the 10% line F9 set, which is why it is born warn
# (docs/decisions/0104-done-gate.md). Falsifier: a flagged turn whose reply quotes a real result, or an unchecked edit missed.
# LOOP BOUND. stop_hook_active stands the whole hook down, so it blocks at most once per turn and never spends the harness's
# continuation cap (CLAUDE_CODE_STOP_HOOK_BLOCK_CAP) on itself.
# MODE: HARBOR_SESSION_DONE_GATE=off|warn|block, default warn: a control is born warn and block is a person's PR after 4 weeks of fires
# with none accepted as false (standards/naming/controls.tsv header). The sentinel $CFG/done-gate.off is off too.
#
# THE LENGTH NOTE (check.reply-shape): a reply far longer than an answer-first reply runs. 300 WORDS, from the 154 final replies
# in the E10 and E5 records, in git history at 3d439981 (claude -p; p50 55, p90 85, p95 107, max 141 words, measured 2026-10-04);
# NOT measured on real operator sessions, so the note is a question, not a verdict. Override: REPLY_SHAPE_MAX_WORDS.
# "LEADS WITH THE ANSWER" IS NOT CHECKED: no mechanical test decides it, and a heuristic would be a false positive (No.2.11).
# OFF: REPLY_SHAPE=off or $CFG/reply-shape.off silences the whole hook, both checks.
#
#   reply-shape.sh < Stop payload                    the hook
#   reply-shape.sh --done-verdict <transcript>       the done verdict alone, for session-subagent-check.sh: prints one line
#                                                    `flag<TAB><file>` when the predicate holds, nothing otherwise; exit 0
# EXIT 0 ON EVERY PATH: a block is the JSON decision, never an exit code.
set -u

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
JQ=/usr/bin/jq
[ -x "$JQ" ] || JQ="$(command -v jq 2>/dev/null || printf '')"

# turn_facts <transcript> — ONE jq pass (a 135 MB transcript slurps in ~7 s; two passes doubled the hook): one line
# `<reply words><TAB>flag|-<TAB><last edited file>`. The done predicate's one implementation, for Stop and SubagentStop alike.
# THE TURN is everything after the last real user prompt (a user record that is not a tool_result); a subagent transcript is
# one turn. EVIDENCE = a fenced block, a diff, a pass/fail count, an exit code; "tests pass" with no output does not count.
turn_facts() {
  [ -n "$JQ" ] && [ -f "$1" ] && [ -r "$1" ] || return 0
  "$JQ" -rs '
    def isprompt: .type=="user" and ((.message.content|type)=="string"
      or ([.message.content[]? | select(.type=="tool_result")] | length) == 0);
    def codewrite: (.name=="Write" or .name=="Edit" or .name=="MultiEdit" or .name=="NotebookEdit")
      and ((.input.file_path // .input.notebook_path // "") as $p | $p != ""
        and ($p | test("\\.(md|markdown|txt|rst|log|csv|html?)$"; "i") | not)
        and ($p | test("^(/private)?/tmp/|/scratchpad/|/var/folders/|/memory/|/\\.claude/(plans|projects|session-titles)/") | not));
    def evidence: test("```|(^|\n)@@ |(^|\n)diff --git|(^|\n)[+-]{3} [ab/]|[0-9]+ (passed|failed|files? changed|insertions?)|exit( code| status)? ?[:=]? ?[0-9]|\\brc ?= ?[0-9]");
    def pending: test("(?i)not (yet )?(been )?(verified|tested|run|checked|confirmed)|ha(ve|s)(n.?t| not) (yet )?(run|tested|verified|checked)|unverified|untested|wait(ing)? (on|for)|still running|in the background|pending|I.?ll (check|report|tell|merge|confirm|run|push|look)|once (it|they|CI|the)|not (yet )?(pushed|committed|live|merged)|\\?\\s*$");
    (. as $a | [range(0; $a|length) | select($a[.] | isprompt)] | last // -1) as $p
    | .[($p+1):] as $turn
    | [$turn[] | select(.type=="assistant") | .message.content[]? | select(.type=="tool_use")] as $tu
    | ([$tu | to_entries[] | select(.value | codewrite) | .key] | last) as $lw
    | ([$turn[] | select(.type=="assistant") | [.message.content[]? | select(.type=="text") | .text]
        | select(length>0) | join("\n")] | last // "") as $r
    | ($r | split(" ") | map(select(length>0)) | length) as $words
    | (if $lw == null then "-"
      elif ([$tu[($lw+1):][] | select(.name=="Bash" or .name=="Agent" or .name=="Task")] | length) > 0 then "-"
      elif ($r | startswith("API Error")) or $words <= 3 then "-"
      elif ($r | evidence) or ($r | pending) then "-"
      else "flag" end) as $v
    | "\($words)\t\($v)\t\(if $v == "flag" then ($tu[$lw].input.file_path // $tu[$lw].input.notebook_path | split("/") | last) else "-" end)"' "$1" 2>/dev/null || true
}

if [ "${1:-}" = --done-verdict ]; then
  [ -n "${2:-}" ] && turn_facts "$2" | awk -F'\t' '$2 == "flag" { print "flag\t" $3 }'
  exit 0
fi

case "${REPLY_SHAPE:-on}" in off|OFF|0|no|false) exit 0 ;; esac
[ -e "$CFG/reply-shape.off" ] && exit 0
[ -n "$JQ" ] || exit 0

PAYLOAD="$(cat 2>/dev/null)" || exit 0
[ -n "$PAYLOAD" ] || exit 0
[ "$(printf '%s' "$PAYLOAD" | "$JQ" -r '.stop_hook_active // false' 2>/dev/null)" = "true" ] && exit 0
TX="$(printf '%s' "$PAYLOAD" | "$JQ" -r '.transcript_path // ""' 2>/dev/null)"
[ -n "$TX" ] && [ -f "$TX" ] && [ -r "$TX" ] || exit 0

MAX_WORDS="${REPLY_SHAPE_MAX_WORDS:-300}"
case "$MAX_WORDS" in ''|*[!0-9]*) MAX_WORDS=300 ;; esac
DG_MODE="${HARBOR_SESSION_DONE_GATE:-warn}"
case "$DG_MODE" in off|warn|block) ;; *) DG_MODE=warn ;; esac
[ -e "$CFG/done-gate.off" ] && DG_MODE=off

FACTS="$(turn_facts "$TX")"
WORDS="$(printf '%s' "$FACTS" | cut -f1)"
case "$WORDS" in ''|*[!0-9]*) exit 0 ;; esac
DG=""
[ "$DG_MODE" = off ] || [ "$(printf '%s' "$FACTS" | cut -f2)" != flag ] || DG="flag	$(printf '%s' "$FACTS" | cut -f3)"

# One ledger record per verdict, through the floor's writer (it follows $0, so a checkout copy is blind, never misfiled).
dg_log() { # <verdict>
  _lcfg="${0%/*}"; _lcfg="${_lcfg%/*}"
  [ -f "$_lcfg/bin/library-admission.sh" ] || return 0
  # shellcheck disable=SC2034 # FLOOR_IN: read by floor_log_decision for the session key
  ( FLOOR_IN="$PAYLOAD"; . "$_lcfg/bin/library-admission.sh" >/dev/null 2>&1 && floor_log_decision session "$1" done-gate.meta ) >/dev/null 2>&1 || :
}

REASON=""
if [ -n "$DG" ]; then
  _file="$(printf '%s' "$DG" | cut -f2 | tr -cd 'A-Za-z0-9._-' | cut -c1-80)"
  REASON="[check:session.done-gate] This turn changed code (last edit: ${_file:-a file}) and nothing ran after that edit, and the reply cites no command output, test result or diff. Run the check that proves the change (its suite, the command, a diff) and quote the result beside the claim, or say plainly that it is unverified and why."
fi

MSG=""
if [ "$WORDS" -gt "$MAX_WORDS" ]; then
  MSG="[check:session.reply-shape] warn (advisory, never blocks)
The reply is $WORDS words (advisory threshold $MAX_WORDS). Answer first; keep the rest in reserve.
Not checked: whether line one answers the question. That stays review-only.
Disable: touch $CFG/reply-shape.off"
fi

if [ -n "$REASON" ] && [ "$DG_MODE" = block ]; then
  dg_log gate
  "$JQ" -cn --arg r "$REASON" --arg m "$MSG" \
    'if $m == "" then {decision:"block", reason:$r} else {decision:"block", reason:$r, systemMessage:$m} end' 2>/dev/null || true
  exit 0
fi
if [ -n "$REASON" ]; then
  dg_log advise
  MSG="$REASON
warn: the done gate tells you and holds nothing (HARBOR_SESSION_DONE_GATE=block sends Claude back). Disable: touch $CFG/done-gate.off${MSG:+

$MSG}"
fi
[ -n "$MSG" ] || exit 0
printf '%s' "$MSG" | "$JQ" -Rs '{systemMessage: .}' 2>/dev/null || true
exit 0
