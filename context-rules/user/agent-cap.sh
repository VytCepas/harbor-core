#!/usr/bin/env sh
# 96-agent-cap (harbor#1685 P7): deny an Agent call that would start this session's 7th live subagent.
#
# LIVE = a hook.subagent-start event for this session (data.session_id) whose subject (the agent id)
# has no hook.subagent-stop, and that started within the last 2 hours. The window bounds a lost
# stop: 3 of 749 starts from 1 to 5 Dec 2026 never got one, and without it each would count for ever.
# A start before the session's own last start does not count either: a restarted process took its agents with it.
# Agents that outlive a session start (a second window on one id, /branch and back) are under-counted: it fails open.
#
# FAIL-OPEN, like every run: script in this engine. No jq, no session id, no event file, or an
# unreadable one prints nothing and exits 0.
set -eu
command -v jq >/dev/null 2>&1 || exit 0
P="$(cat)"
[ -n "$P" ] || exit 0
SID="$(printf '%s' "$P" | jq -r '.session_id // "" | tostring' 2>/dev/null)" || exit 0
[ -n "$SID" ] || exit 0
CAP=6   # the box lags past 6 live subagents (memory: max-six-agents-per-session)
DIR="${HARBOR_EVENT_DIR:-$HOME/.local/state/harbor/events}"
NOW="${HARBOR_TEST_NOW:-$(date -u +%s)}"
case "$NOW" in ''|*[!0-9]*) exit 0 ;; esac
SINCE=$((NOW - 7200))
day() { date -u -r "$1" +%Y-%m-%d 2>/dev/null || date -u -d "@$1" +%Y-%m-%d 2>/dev/null; }   # BSD, then GNU
set --
for _d in "$(day $((NOW - 86400)))" "$(day "$NOW")"; do   # a 2-hour window can cross midnight UTC
  if [ -n "$_d" ] && [ -f "$DIR/$_d.jsonl" ]; then set -- "$@" "$DIR/$_d.jsonl"; fi
done
[ $# -gt 0 ] || exit 0
LIVE="$(grep -h -F -e "$SID" "$@" 2>/dev/null \
  | jq -r --arg s "$SID" 'select(((.data.session_id? // "") == $s and (.src == "hook.subagent-start" or .src == "hook.subagent-stop")) or (.src == "hook.session-start" and .subject == $s))
      | [.src, (.subject // ""), ((.ts // "") | fromdateiso8601? // 0)] | @tsv' 2>/dev/null \
  | awk -F '\t' -v since="$SINCE" '
      $1 == "hook.session-start" { split("", seen); n = 0 }
      $1 == "hook.subagent-start" && $3 >= since && $2 != "" { if (!($2 in seen)) { seen[$2] = 1; ids[++n] = $2 } }
      $1 == "hook.subagent-stop" { stopped[$2] = 1 }
      END { for (i = 1; i <= n; i++) if (!(ids[i] in stopped)) print ids[i] }')" || exit 0
N="$(printf '%s\n' "$LIVE" | grep -c . || :)"
[ "${N:-0}" -ge "$CAP" ] || exit 0
printf 'HARBOR-DECISION deny: This session already has %s live subagents (cap %s; more lags the box for every session, harbor#1685): %s. Wait for one to finish, or stop the least critical with TaskStop, then retry this call.\n' \
  "$N" "$CAP" "$(printf '%s' "$LIVE" | tr '\n' ' ' | sed 's/ $//')"
