#!/usr/bin/env sh
# reply-handover (harbor#1809) — Stop hook, registered in docs/reference/checks.md as `session.reply-handover`. BLOCKS a turn whose
# final reply hands the operator a command to run that the agent can run itself, or one that is the wrong route.
# The rule it enforces is the constitution's "do every step you are allowed to; hand the operator only what is refused
# to you": a hand-over in a fenced block (or a `!` line) passes only when the agent met a refusal of that kind in this session.
#
#   WRONG ROUTE, blocked unless the route itself failed in this session:  gh pr merge, gh pr review --approve (the App is a
#                                 bypass actor: gate-merge.sh lands it); always: a bare gcloud auth login (gcx login <role>)
#   RUNNABLE, blocked unless the turn ran it or the session saw its kind fail:  gh, git push|commit, gcx <role>, harbor <verb>
#   THE OPERATOR'S, never blocked:  harbor deploy and every verb that runs it, with --apply (refused inside a session by design),
#                                 a stored secret read or added, a gcloud delete, destroy or IAM change (the cloud guard holds it for
#                                 a person), gcx login <role> and gcx <role> gcloud auth login (a browser sign-in)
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

# unread — not judged is not clean (harbor#1932): one guard-ledger record says so (session / reply-handover-unread), through the
# floor's writer, which follows $0: a checkout copy is blind, never misfiled. The operator is not bothered.
unread() {
  _lcfg="${0%/*}"; _lcfg="${_lcfg%/*}"
  [ -f "$_lcfg/bin/library-admission.sh" ] || exit 0
  # shellcheck disable=SC2034 # FLOOR_IN: read by floor_log_decision for the session key
  ( FLOOR_IN="$PAYLOAD"; . "$_lcfg/bin/library-admission.sh" >/dev/null 2>&1 && floor_log_decision session advise reply-handover-unread.meta ) >/dev/null 2>&1 || :
  exit 0
}

# One line per record: P a prompt the operator typed, C <id> <command> a Bash call, E <id> a call that ended in an error,
# T the text of an assistant record, - anything else (line ends: \036 in a command, \037 in a text). Line by line, so a broken or half-written line costs
# itself only. split|join, not gsub: gsub is quadratic in this jq (a 200 KB command took 34 s).
events() { "$JQ" -Rr '
  def isprompt: .type=="user" and ((.message.content|type)=="string"
    or ([.message.content[]? | select(.type=="tool_result")] | length) == 0);
  fromjson? // empty | objects
  | if isprompt then "P"
    elif .type=="assistant" then
      (.message.content[]? | select(.type=="tool_use" and .name=="Bash")
        | "C\t\(.id // "-")\t" + ((.input.command // "") | split("\n") | join("\u001e"))),
      ([.message.content[]? | select(.type=="text") | .text] | select(length>0)
        | "T\t-\t" + (join("\n") | split("\n") | join("\u001f")))
    elif .type=="user" then (.message.content[]? | select(.type=="tool_result" and .is_error==true) | "E\t\(.tool_use_id // "-")")
    else "-" end' "$TX" 2>/dev/null; }

# THE TURN is everything after the last P. Judged: commands in fenced blocks and `!` lines of the turn's last text, split on
# && ; | so a chain is judged command by command. A leading `$ `, `! ` and `cd <dir>` are dropped. The session's failures count,
# not this turn's alone: 109 of 134 hand-overs of 21 to 27 December came after one. One finding per line: kind<TAB>command<TAB>route.
FOUND="$(events | awk '
  function tried(c,   i) {
    for (i = 1; i <= n; i++) if (index(RAN[i], c) > 0) return 1
    return 0 }
  function bare(s) {   # from the program on: no assignment, shell or directory before it
    while (match(s, /^[ \t(]*([A-Za-z_][A-Za-z0-9_]*=[^ ]*|env|exec|time|sudo|sh|bash|zsh)[ \t]+/)) s = substr(s, RLENGTH + 1)
    sub(/^[ \t(]+/, "", s); if (match(s, /^[^ ]*\//)) s = substr(s, RLENGTH + 1)
    return s " " }
  function writes(s) { return (s " ") ~ / (-X|--method)[ =]?(POST|PUT|PATCH|DELETE) | (-f|-F|--field|--raw-field|--input)[ =]/ }
  function samekind(s, c,   w, k) {   # the same program and verb, or the Harbor route to it; for a merge the route alone
    if (c ~ /^gh pr merge/ || (c ~ /^gh pr review/ && c ~ /--approve/)) return s ~ /^(gate-merge|merge-stack)(\.sh)? /
    if (c ~ /^git push/) return s ~ /^git( -[Cc] [^ ]+)* push / || s ~ /^(gate-push|push[-_]branch)(\.sh)? /
    if (c ~ /^git commit/) return s ~ /^git( -[Cc] [^ ]+)* commit /
    if (c ~ /^gh api /) return s ~ /^gh api / && writes(s) == writes(c)
    k = split(c, w, /[ \t]+/)
    return index(s, w[1] " " w[2] (k < 3 ? "" : " " w[3]) (k > 3 && w[1] == "gcx" ? " " w[4] : "") " ") == 1 }
  function names(s, what,   i, a, z) {   # as a whole word: o/app is not o/app-two
    while (i = index(s, what)) {
      a = i > 1 ? substr(s, i - 1, 1) : " "; z = substr(s, i += length(what), 1)
      if (a !~ /[a-z0-9._-]/ && z !~ /[a-z0-9._-]/) return 1
      s = substr(s, i) }
    return 0 }
  function failed(c,   i, j, m, P, what) {   # of the repo it names; a PR given by its number alone, of that number
    if (match(c, /(-R|--repo)[ =][^ ]+/)) { what = tolower(substr(c, RSTART, RLENGTH)); sub(/^(-r|--repo)[ =]/, "", what) }
    else if (c ~ /^gh pr [a-z]+ [0-9]+/) { what = c; sub(/^gh pr [a-z]+ /, "", what); sub(/ .*/, "", what) }
    for (i = 1; i <= b; i++) if (what == "" || names(tolower(BAD[i]), what)) {
      m = split(BAD[i], P, /&&|\|\|?|;|\036/); for (j = 1; j <= m; j++) if (samekind(bare(P[j]), c)) return 1 }
    return 0 }
  function operators(c) {   # refused to a session by design, a secret, a cloud act that destroys or opens access, a sign-in
    return c ~ /^harbor deploy/ || c ~ /^harbor (install|uninstall|skills|inject|constitution) (.* )?--apply/ || c ~ /^harbor access (add|rotate) / \
      || c ~ /^gcx login / || c ~ /^gcx [^ ]+ gcloud auth (application-default )?login/ \
      || c ~ /^gcx [^ ]+ gcloud secrets versions (access|add)/ || c ~ /^gcx [^ ]+ gcloud (.* )?(delete|destroy|[a-z-]*iam-policy(-binding)?)( |$)/ }
  function judge(c) {
    sub(/^[ \t]+/, "", c); sub(/[ \t]+$/, "", c); sub(/^\$ /, "", c); sub(/^![ ]?/, "", c)
    if (c ~ /^(CLOUDSDK_CONFIG=[^ ]+ )?gcloud auth (application-default )?login/) { print "wrong\t" c "\ta role signs in with: gcx login <role> (the bin/gcloud shim refuses a bare login)"; return }
    if (c !~ /^(gh|gcx) / && c !~ /^git (push|commit)( |$)/ && c !~ /^harbor [a-z]/) return
    if (operators(c) || failed(c)) return
    if (c ~ /^gh pr merge( |$)/) { print "wrong\t" c "\trun <config dir>/bin/gate-merge.sh <owner/repo> <pr> yourself, alone, as the whole command, with the sandbox off, once the PR is green: a merge needs no operator unless it answers that it queued the PR for an approval (the App bypasses the review rule, the operator does not)"; return }
    if (c ~ /^gh pr review/ && c ~ /--approve/) { print "wrong\t" c "\tno approval is needed: gate-merge.sh lands the PR on the agent review (the App is a bypass actor on the review ruleset)"; return }
    if (!tried(c)) print "runnable\t" c "\tnothing of this kind failed in this session: run it yourself; hand it over only after it is refused, with the refusal shown" }
  { seen = 1; tag = substr($0, 1, 1); rest = substr($0, 3) }
  tag == "P" { n = 0; reply = ""; next }
  tag == "C" { i = index(rest, "\t"); CMD[substr(rest, 1, i - 1)] = RAN[++n] = substr(rest, i + 1); next }
  tag == "E" { if (rest in CMD) BAD[++b] = CMD[rest]; next }
  tag == "T" { reply = substr(rest, 3); next }
  END {
    if (!seen) { print "unread"; exit }
    k = split(reply, L, "\037")
    for (i = 1; i <= k; i++) {
      if (L[i] ~ /^[ \t]*```/) { fence = !fence; continue }
      if (fence || L[i] ~ /^[ \t]*![^=]/) { m = split(L[i], P, /[ \t]*(&&|;|\|\|)[ \t]*/); for (j = 1; j <= m; j++) judge(P[j]) }
    } }')" || unread
[ "$FOUND" != unread ] || unread
[ -n "$FOUND" ] || exit 0

REASON="[check:session.reply-handover] block: this reply hands the operator commands the agent should run or route itself.
$(printf '%s\n' "$FOUND" | awk -F'\t' '{ printf "- %s: `%s` → %s\n", $1, $2, $3 }' | head -n 12)
Run what you can now, then reply with the result. Only a command that was refused to you, with the refusal quoted, goes to the operator.
Disable: touch $CFG/reply-handover.off"
printf '%s' "$REASON" | "$JQ" -Rsc '{decision: "block", reason: .}' 2>/dev/null || true
exit 0
