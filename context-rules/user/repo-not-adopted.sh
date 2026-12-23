#!/usr/bin/env sh
# repo-not-adopted.sh (harbor#1278) - at session start, each repo under PORT_ROOT harbor does not govern, with its adopt command.
# The list is bin/scope-repo-sources.sh --not-adopted's; this only words it. Silent on an empty list and on any failure.
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_operator_here || exit 0   # the note asks the operator to act: silent where nobody attends, and outside the workspace (harbor#1801)
# Run from a checkout the scripts are beside this file; installed, they are in the harbor checkout.
_B="$_H/../../bin"
[ -f "$_B/scope-repo-sources.sh" ] && [ -f "$_H/../../contracts/roots.tsv" ] || _B="${HARBOR_SCOPE_REPO:-${PORT_ROOT:-$HOME/port}/harbor}/bin"
[ -f "$_B/scope-repo-sources.sh" ] || exit 0
LIST="$(sh "$_B/scope-repo-sources.sh" --not-adopted 2>/dev/null)" || exit 0
[ -n "$LIST" ] || exit 0
PR="$(sh "$_B/scope-roots.sh" --port-root 2>/dev/null)" || PR=''
case "$PR" in "$HOME"/*) PR="~/${PR#"$HOME"/}" ;; '') PR='the workspace root' ;; esac
KINDS="$(awk -F'\t' '/^#/ || $0 == "" { next } !h { h = 1; next } { print $1 }' "$_B/../standards/naming/repo-kinds.tsv" 2>/dev/null | sort -u | tr '\n' ' ')"
# Names only, one adopt template (harbor#1278): a command per repo cost ~1.3 KB every session and said what one template says.
# Where each repo is known: `harbor repo list`.
printf '%s\n' "$LIST" | awk -F'\t' -v pr="$PR" -v kinds="${KINDS% }" '
  NF < 3 { next }
  $3 == "unregistered" { u = u (u == "" ? "" : ", ") $1; n++ }
  $3 == "ungoverned"   { g = g (g == "" ? "" : ", ") $1 " (" $2 ")"; n++ }
  END { if (!n) exit
    printf "%d repo(s) under %s are not governed by harbor (advisory, harbor#1278).", n, pr
    if (u != "") printf " No registry row: %s.", u
    if (g != "") printf " Registered, governed=no: %s (adopt keeps that row: its governed cell stays no until the operator sets it).", g
    printf " `harbor repo adopt <repo> --kind <repo-kind>` scaffolds, registers and audits one (kinds: %s); it writes into the repo, so name these to the operator and leave the run to them. Where each is known: `harbor repo list`.\n", kinds }'
exit 0
