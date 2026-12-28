#!/usr/bin/env sh
# session-title-missing - asks for a session title when hooks/session-title has no file to apply, late, and only where someone can answer.
# Silent in a subagent (its calls carry agent_id), where no human can answer (the engine's HARBOR_CONTEXT_NO_HUMAN, which is floor_no_human;
# a headless CLAUDE_CODE_ENTRYPOINT=sdk-*, not verified to reach a hook process), with no session id, when the title file exists or the operator
# switched titles off. LATE: the note waits for this session's 20th matching call (a counter beside the once-ledger), so a short unattended run
# never sees it, and the topic is known when it comes. The length is read from the hook that enforces it (TITLE_MAX), never restated.
# FAIL-OPEN: any error prints nothing and exits 0.
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
# The engine has already read these two fields (HARBOR_CONTEXT_FIELDS=1); run by hand, the script reads its own input.
if [ "${HARBOR_CONTEXT_FIELDS:-}" = 1 ]; then
  SID="$HARBOR_CONTEXT_SID"; AID="$HARBOR_CONTEXT_AGENT"
else
  command -v jq >/dev/null 2>&1 || exit 0
  P="$(cat)"
  [ -n "$P" ] || exit 0
  SID="$(printf '%s' "$P" | jq -r '.session_id // empty | strings' 2>/dev/null)" || exit 0
  AID="$(printf '%s' "$P" | jq -r '.agent_id // empty | strings' 2>/dev/null)" || exit 0
fi
[ -z "$AID" ] || exit 0
case "$SID" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
[ "${HARBOR_CONTEXT_NO_HUMAN:-}" != 1 ] || exit 0
case "${CLAUDE_CODE_ENTRYPOINT:-}" in sdk-*) exit 0 ;; esac
CFG="${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}"
[ ! -e "$CFG/session-title.off" ] || exit 0
F="$CFG/session-titles/$SID.txt"
[ ! -s "$F" ] || exit 0

# One byte-line a call; the first AFTER of them are read without a fork. The file sits beside the once-ledger, so the engine's 7-day prune takes it too.
AFTER=20
CNT="$CFG/state/inject/$SID.seen.calls"
[ -d "$CFG/state/inject" ] || exit 0
printf '.\n' >> "$CNT" 2>/dev/null || exit 0
_n=0
while IFS= read -r _l; do _n=$((_n + 1)); [ "$_n" -lt "$AFTER" ] || break; done < "$CNT"
[ "$_n" -ge "$AFTER" ] || exit 0

MAX=50
for _h in "$CFG/bin/session-title.sh" "$_H/../../hooks/session-title/session-title.sh"; do
  [ -f "$_h" ] || continue
  _m="$(sed -n 's/^TITLE_MAX=\([0-9][0-9]*\).*/\1/p' "$_h" 2>/dev/null | head -n 1)"
  [ -z "$_m" ] || { MAX="$_m"; break; }
done
printf 'This session has no title. Use the Write tool to write one line `<area>: <what>` (at most %s characters, concrete nouns, no ticket numbers) to %s (a shell redirect into the config dir is refused, never the fallback). To retitle, Read the file first, then Write it: Write refuses an unread file. The session-title hook applies it on the next prompt. If nobody is at this session to read a title, skip it.\n' "$MAX" "$F"
exit 0
