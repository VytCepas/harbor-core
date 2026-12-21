#!/usr/bin/env sh
# hold-draft-discard: a draft this session did not create is the operator's text; discarding it is held on every try until the
# operator's AskUserQuestion yes to that exact command, one run per yes (harbor/D-102).
# owners: -
# Off switch: delete this pack and reinstall the rules (control row context.hold-draft-discard).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0

IDS="$(hl_segs | awk -F'\t' '$1 == "gmail-write" { n = split($2, a, " "); if (a[1] != "discard") next
  for (i = 2; i <= n; i++) if (a[i] !~ /^-/) print a[i] }')"
[ -n "$IDS" ] || exit 0
hl_more

THEIRS=''
for id in $IDS; do
  case "$id" in *[!A-Za-z0-9_-]*|'') THEIRS="$THEIRS $id"; continue ;; esac
  if [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ] && grep -Eq "Discard with: gmail-write discard $id([^A-Za-z0-9_-]|\$)" "$HL_TP" 2>/dev/null; then continue; fi
  THEIRS="$THEIRS $id"
done
[ -n "$THEIRS" ] || exit 0

if hl_no_human; then
  hl_route hold-draft-discard "hold-draft-discard: draft${THEIRS} was not created in this session, so it is the operator's text, and nobody can say so in this run. Leave it and name the id in your report. To change your own reply, draft a new one."
else
  hl_question_yes && exit 0
  hl_route hold-draft-discard "hold-draft-discard: draft${THEIRS} was not created in this session, so it is the operator's text. Ask the operator with AskUserQuestion, with exactly the whole command between backticks; a plain \"Yes\", or a picked option starting \"Yes\" with no condition (but, not, only, if), lets that exact call through once (30 min). Else leave it and name the id in your report; to change your own reply, draft a new one."
fi
