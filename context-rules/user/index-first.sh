#!/usr/bin/env sh
# index-first: name the moment index at the first tool call, once, while the session has not read it.
# owners: -
# Off switch: delete this pack and reinstall the rules (control row context.index-first).
set -u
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
# bat of it), never a mention: `echo see INDEX.md` and 'rm INDEX.md' read nothing.
# A silent answer leaves the session key unspent and the engine asks again on every call, so a read spends this pack's `once:` key in the
# session's ledger itself (harbor#1805). The write cannot fail loudly: no ledger is fine.
mark() { [ -z "${HARBOR_CONTEXT_LEDGER:-}" ] || ( printf 'index-first\n' >> "$HARBOR_CONTEXT_LEDGER" ) 2>/dev/null || :; }
# Only the named index counts: a path ending <its folder>/INDEX.md (harbor#1906). Accepted loss: `cd` into it, then `cat INDEX.md`, notes once more.
_d="${IDX%/*}"; _d="${_d##*/}"; _ix="$(printf '%s' "$_d" | sed 's/[][\.*^$+?(){}|]/\\&/g')/INDEX\\.md"
if [ "$HL_TOOL" = Read ]; then case "/$HL_FP" in */"$_d/INDEX.md") mark; exit 0 ;; esac; fi
if [ "$HL_TOOL" = Bash ] && hl_segs | _IX="$_ix" awk -F'\t' '
    $1 ~ /^(cat|head|tail|less|more|bat|grep|rg|nl)$/ || ($1 == "sed" && $2 ~ /(^| )-n( |$)/) { n = split($2, a, " "); for (i = 1; i <= n; i++) if (("/" a[i]) ~ ("/" ENVIRON["_IX"] "$")) f = 1 }
    END { exit !f }'; then mark; exit 0; fi
if [ -n "$HL_TP" ] && [ -f "$HL_TP" ] && grep -Eq '"name": *"Read"[^}]*"file_path": *"([^"]*/)?'"$_ix"'"|"command": *"(([^"\\]|\\.)*([ ;&|"]|\\n))?(cat|head|tail|less|more|bat|grep|rg|sed -n[^"]*) ([^"]*[ /])?'"$_ix" "$HL_TP" 2>/dev/null; then
  mark; exit 0
fi

SHOW="$(printf '%s' "$IDX" | sed "s#^$HOME#~#")"
hl_route index-first "Read the moment index first: $SHOW. Each row names the one command for a moment (test, wait, push, PR, fetch, credential, mail, delete) and says what to do when it does not resolve here."
