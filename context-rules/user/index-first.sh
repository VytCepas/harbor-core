#!/usr/bin/env sh
# index-first: name the moment index at the first tool call, once, while the session has not read it.
# owners: -
# Off switch: delete this pack and reinstall the rules (control row context.index-first).
set -u
# A silent answer leaves the session key unspent, so the engine asks again on every call: once the index is known read, a marker
# beside the session's ledger (HARBOR_CONTEXT_LEDGER) ends the asking before any process is forked.
M="${HARBOR_CONTEXT_LEDGER:+$HARBOR_CONTEXT_LEDGER.index-read}"
[ -n "$M" ] && [ -e "$M" ] && exit 0
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
hl_more

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
IDX=''
for d in "${HL_CWD:-$PWD}" "${CLAUDE_PROJECT_DIR:-}"; do
  while [ -n "$d" ] && [ "$d" != / ] && [ "$d" != "$HOME" ]; do
    if [ -f "$d/docs/agent/INDEX.md" ]; then IDX="$d/docs/agent/INDEX.md"; break 2; fi
    d="${d%/*}"
  done
done
[ -n "$IDX" ] || { [ -f "$CFG/INDEX.md" ] && IDX="$CFG/INDEX.md"; }
[ -n "$IDX" ] || exit 0

# This call reads it, or an earlier one did: silent, key unspent. Only a READER counts (the Read tool; cat, head, tail, sed -n, grep, less,
# bat of it), never a mention: `echo see INDEX.md` and 'rm INDEX.md' read nothing. The marker write cannot fail loudly: a missing ledger dir is fine.
mark() { [ -z "$M" ] || ( : > "$M" ) 2>/dev/null || :; }
if [ "$HL_TOOL" = Read ]; then case "$HL_FP" in *INDEX.md) mark; exit 0 ;; esac; fi
if [ "$HL_TOOL" = Bash ] && hl_segs | awk -F'\t' '
    $1 ~ /^(cat|head|tail|less|more|bat|grep|rg|nl)$/ || ($1 == "sed" && $2 ~ /(^| )-n( |$)/) { n = split($2, a, " "); for (i = 1; i <= n; i++) if (a[i] ~ /INDEX\.md$/) f = 1 }
    END { exit !f }'; then mark; exit 0; fi
if [ -n "$HL_TP" ] && [ -f "$HL_TP" ] && grep -Eq '"name": *"Read"[^}]*"file_path": *"[^"]*INDEX\.md"|"command": *"([^"\\]|\\.)*(^|[ ;&|"])(cat|head|tail|less|more|bat|grep|rg|sed -n[^"]*) [^"]*INDEX\.md' "$HL_TP" 2>/dev/null; then
  mark; exit 0
fi

SHOW="$(printf '%s' "$IDX" | sed "s#^$HOME#~#")"
hl_route index-first "Read the moment index first: $SHOW. Each row names the one command for a moment (test, wait, push, PR, fetch, credential, mail, delete) and says what to do when it does not resolve here."
