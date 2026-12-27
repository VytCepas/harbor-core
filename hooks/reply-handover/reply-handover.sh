#!/usr/bin/env sh
# reply-handover (harbor#1809) — Stop hook, registered in docs/reference/checks.md as `session.reply-handover`. BLOCKS a turn whose
# final reply hands the operator a command to run that the agent can run itself, or one that is the wrong route.
# The rule it enforces is the constitution's "do every step you are allowed to; hand the operator only what is refused
# to you": a hand-over in a fenced block (or a `!` line) passes only when the turn tried that command and it failed.
#
#   WRONG ROUTE, always blocked:  gh pr merge, gh pr review --approve (the App is a bypass actor: gate-merge.sh lands it),
#                                 gcloud auth login / application-default login (a role signs in with gcx login <role>)
#   RUNNABLE, blocked unless the turn ran it:  gh, git push|commit, gcx <role>, harbor <verb>
#   THE OPERATOR'S, never blocked:  harbor deploy --apply (refuses inside a session by design), gcx login <role> (a
#                                 browser sign-in)
#
# One block per turn: stop_hook_active is the loop guard, so after the block the agent either runs the command or, when
# it is refused, hands it over again with the refusal shown, and the second Stop passes. Verdict is decision:block.
# OFF SWITCH, surviving a reinstall: REPLY_HANDOVER=off, or the sentinel $CFG/reply-handover.off.
set -u

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
case "${REPLY_HANDOVER:-on}" in off|OFF|0|no|false) exit 0 ;; esac
[ -e "$CFG/reply-handover.off" ] && exit 0

JQ=/usr/bin/jq
[ -x "$JQ" ] || JQ="$(command -v jq 2>/dev/null || printf '')"
[ -n "$JQ" ] || exit 0

PAYLOAD="$(cat 2>/dev/null)" || exit 0
[ -n "$PAYLOAD" ] || exit 0
[ "$(printf '%s' "$PAYLOAD" | "$JQ" -r '.stop_hook_active // false' 2>/dev/null)" = "true" ] && exit 0
TX="$(printf '%s' "$PAYLOAD" | "$JQ" -r '.transcript_path // ""' 2>/dev/null)"
[ -n "$TX" ] && [ -f "$TX" ] && [ -r "$TX" ] || exit 0

# THE TURN is everything after the last real user prompt. RAN = every Bash command of the turn, one per line;
# REPLY = the text of the last assistant record that carries text.
OUT="$("$JQ" -rs '
  def isprompt: .type=="user" and ((.message.content|type)=="string"
    or ([.message.content[]? | select(.type=="tool_result")] | length) == 0);
  (. as $a | [range(0; $a|length) | select($a[.] | isprompt)] | last // -1) as $p
  | .[($p+1):] as $turn
  | ([$turn[] | select(.type=="assistant") | .message.content[]? | select(.type=="tool_use" and .name=="Bash")
      | (.input.command // "") | gsub("\n"; " ")] | join("\n")) as $ran
  | ([$turn[] | select(.type=="assistant")
      | [.message.content[]? | select(.type=="text") | .text] | select(length>0) | join("\n")] | last // "") as $r
  | "\($ran | @base64)\t\($r | @base64)"' "$TX" 2>/dev/null)" || exit 0
[ -n "$OUT" ] || exit 0
_b64d() { base64 -D 2>/dev/null || base64 -d 2>/dev/null; }
RAN="$(printf '%s' "$OUT" | cut -f1 | _b64d)"
REPLY="$(printf '%s' "$OUT" | cut -f2 | _b64d)"
[ -n "$REPLY" ] || exit 0

# Commands in fenced blocks and `!` lines, split on && ; | so a chain is judged command by command. A leading `$ `,
# `! ` and `cd <dir>` are dropped. One finding per line: kind<TAB>command<TAB>route.
FOUND="$(printf '%s\n' "$REPLY" | awk -v ran="$RAN" '
  BEGIN { n = split(ran, R, "\n") }
  function tried(c,   i) {
    for (i = 1; i <= n; i++) if (index(R[i], c) > 0) return 1
    return 0 }
  function judge(c,   r) {
    sub(/^[ \t]+/, "", c); sub(/[ \t]+$/, "", c); sub(/^\$ /, "", c); sub(/^![ ]?/, "", c)
    if (c == "" || c ~ /^#/ || c ~ /^cd /) return
    if (c ~ /^gh pr merge( |$)/) { print "wrong\t" c "\trun <config dir>/bin/gate-merge.sh <owner/repo> <pr> yourself, alone, sandbox off (in Harbor or Flow after an AskUserQuestion Yes): the App bypasses the review rule, the operator does not"; return }
    if (c ~ /^gh pr review/ && c ~ /--approve/) { print "wrong\t" c "\tno approval is needed: gate-merge.sh lands the PR on the agent review (the App is a bypass actor on the review ruleset)"; return }
    if (c ~ /^(CLOUDSDK_CONFIG=[^ ]+ )?gcloud auth (application-default )?login/) { print "wrong\t" c "\ta role signs in with: gcx login <role> (the bin/gcloud shim refuses a bare login)"; return }
    if (c ~ /^harbor deploy/ || c ~ /^gcx login /) return
    if (c ~ /^(gh|gcx) / || c ~ /^git (push|commit)( |$)/ || c ~ /^harbor [a-z]/) {
      if (!tried(c)) print "runnable\t" c "\tthis turn never ran it: run it yourself; hand it over only after it is refused, with the refusal shown" }
  }
  /^[ \t]*```/ { fence = !fence; next }
  fence || /^[ \t]*![^=]/ {
    line = $0; m = split(line, P, /[ \t]*(&&|;|\|\|)[ \t]*/)
    for (j = 1; j <= m; j++) judge(P[j])
  }')"
[ -n "$FOUND" ] || exit 0

REASON="[check:session.reply-handover] block: this reply hands the operator commands the agent should run or route itself.
$(printf '%s\n' "$FOUND" | awk -F'\t' '{ printf "- %s: `%s` → %s\n", $1, $2, $3 }' | head -n 12)
Run what you can now, then reply with the result. Only a command that was refused to you, with the refusal quoted, goes to the operator.
Disable: touch $CFG/reply-handover.off"
printf '%s' "$REASON" | "$JQ" -Rsc '{decision: "block", reason: .}' 2>/dev/null || true
exit 0
