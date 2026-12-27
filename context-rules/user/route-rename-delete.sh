#!/usr/bin/env sh
# route-rename-delete: the first git mv / git rm names the reference search for this tree.
# owners: verb:refs
# Off switch: delete this pack and reinstall the rules (control row context.route-rename-delete).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
# Prints "<dir>|<path>": the -C directory (last wins) and the first operand.
PD="$(hl_segs | awk -F'\t' '$1 == "git" { n = split($2, a, " "); i = 1; dir = ""
    while (i <= n && a[i] ~ /^-/) { if (a[i] == "-C") { dir = a[i+1]; i++ } else if (a[i] == "-c") i++; i++ }
    if (a[i] != "mv" && a[i] != "rm") next
    for (j = i + 1; j <= n; j++) if (a[j] == "--cached") next
    for (j = i + 1; j <= n; j++) if (a[j] !~ /^-/) { print dir "|" a[j]; exit } }')"
[ -n "$PD" ] || exit 0
P="${PD#*|}"; CD="${PD%%|*}"
# A quoted or escaped command may hold a path with a space the parser has split: then no path is named at all.
case "$HL_CMD" in *\'*|*\"*|*\\*) P='' ;; esac
case "$P" in *[!A-Za-z0-9._/@+=,-]*) P='' ;; esac

# Which tree: walk up from the -C directory (relative to the cwd) or the cwd, reading files only (no git run on a tree the agent can write).
d="${HL_CWD:-$PWD}"
case "$CD" in '') ;; /*) d="$CD" ;; *) d="$d/$CD" ;; esac
ROOT=''
while [ -n "$d" ] && [ "$d" != / ]; do
  if [ -e "$d/.git" ]; then ROOT="$d"; break; fi
  d="${d%/*}"
done
[ -n "$ROOT" ] || exit 0
if [ -n "$P" ]; then WHAT="$P"; ARG="$P"; NAME="${P##*/}"; else WHAT='this path'; ARG='<path>'; NAME='<name>'; fi
CMD=''
if [ -f "$ROOT/bin/doc-graph-generate.sh" ]; then
  H="$(hl_tool harbor bin/harbor)" && CMD="$H refs $ARG"
fi
[ -n "$CMD" ] || CMD="git grep -n -- '$NAME'"

hl_route route-rename-delete "Before renaming or deleting $WHAT, find what cites it: \`$CMD\`, and update or list each hit in your report. Already searched? Say so and run yours."
