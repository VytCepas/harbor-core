#!/usr/bin/env sh
# subagent-contract.sh (harbor#1876) — prints the pack's own text, then the scratch directory made for this subagent.
# A script because each agent needs its own path. The text stays in the .md, and is printed first: no fault below can cost it.
#
# WHERE. The harness's temp root, <CLAUDE_CODE_TMPDIR or /tmp>/claude-<uid>, before $TMPDIR: a hook runs outside the sandbox, so its
# $TMPDIR is the login one, which a sandboxed agent cannot write.
# WHO CLEANS UP. Not Harbor: macOS removes what nothing touched for 3 days (tmp_cleaner for /tmp, dirhelper for the login $TMPDIR).
# Linux leaves it to systemd-tmpfiles or a reboot, where the host has them.
set -u
# Only a type known to load CLAUDE.md gets the part above the marker (harbor#1706). Every other type gets the whole text: Explore,
# Plan and web-fetch load none, a definition may say `omitClaudeMd: true`, and an unread type is unknown.
_t="$(jq -r '.agent_type // ""' 2>/dev/null)" || _t=''
case "$_t" in general-purpose|claude|claude-code-guide|statusline-setup|fork|workflow-subagent) _long=0 ;; *) _long=1 ;; esac
awk -v long="$_long" '/^---[[:space:]]*$/ { n++; next } n < 2 { next } /^<!-- no-claude-md/ { if (!long) exit; next } { print }' "${0%.sh}.md"
RULE='scratch files go only there, and no scratch outside it is ever removed.'
# On a shared host another user can create the predictable name first, so it counts only as our own real directory.
_u="$(id -u)"
_h="$(find "${CLAUDE_CODE_TMPDIR:-/tmp}/claude-$_u" -prune -type d -user "$_u" 2>/dev/null)"
for _r in "$_h" "${TMPDIR:-/tmp}"; do
  [ -d "$_r" ] || continue
  _d="$(mktemp -d "${_r%/}/agent.XXXXXX" 2>/dev/null)" || continue
  printf 'Your scratch directory is %s: %s\n' "$_d" "$RULE"
  exit 0
done
printf 'Make your scratch directory with `mktemp -d "$TMPDIR/agent.XXXXXX"`: %s\n' "$RULE"
