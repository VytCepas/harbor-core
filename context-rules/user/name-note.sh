#!/usr/bin/env sh
# 98-name-note (harbor#978): a Write, or a Bash file write (harbor#1934), that creates a file whose name breaks the naming standard draws a
# note naming the finding and the surface's grammar. It prints a note, never a decision: the
# HARBOR-DECISION sentinel appears nowhere below, so this cannot block a call.
#
# FAIL-OPEN, like every run: script. No jq, no git, a path that already exists, a repo with no
# bin/lint-name.sh and standards/naming/, or a lint that errors prints nothing and exits 0.
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init

judge() { # <absolute path> -> REL and FIND, what the standard says about the name; 1 when there is nothing to say
  F="$1"; FIND=''
  # The nearest folder that exists, and the new tail below it; paths are compared physically, as git prints them.
  D="${F%/*}"; TAIL="${F##*/}"
  while [ -n "$D" ] && [ ! -d "$D" ]; do TAIL="${D##*/}/$TAIL"; D="${D%/*}"; done
  [ -n "$D" ] || return 1
  DP="$(CDPATH= cd -- "$D" 2>/dev/null && pwd -P)" || return 1
  # No standard above it, no git to ask: most writes are in no repo that carries one.
  _u="$DP"; while [ ! -f "$_u/standards/naming/surfaces.tsv" ]; do case "$_u" in ?*/*) _u="${_u%/*}" ;; *) return 1 ;; esac; done
  R="$(git -C "$DP" rev-parse --show-toplevel 2>/dev/null)" || return 1
  [ -f "$R/bin/lint-name.sh" ] && [ -f "$R/standards/naming/surfaces.tsv" ] || return 1
  case "$DP" in "$R") REL="$TAIL" ;; "$R"/*) REL="${DP#"$R"/}/$TAIL" ;; *) return 1 ;; esac

  # exit 1 is a block-mode finding, which is exactly what the note is for; 2 and above judged nothing.
  _left=$((_left - 1)); _rc=0; OUT="$(sh "$R/bin/lint-name.sh" --root "$R" --check path "$REL" 2>&1 </dev/null)" || _rc=$?
  [ "$_rc" -le 1 ] || return 1
  # `WARN|FAIL: [name.x] <subject> — <message>`; a subject already on disk is a choice made before this write.
  FIND="$(printf '%s\n' "$OUT" | sed -n -E 's/^[[:space:]]*(WARN|FAIL): (\[[^]]*\] )(.*)$/\2\3/p' | while IFS= read -r _l; do
    _s="${_l#*] }"; _s="${_s%% — *}"
    [ -e "$R/$_s" ] || printf '%s\n' "$_l"
  done)"
  [ -n "$FIND" ]
}

_left=4   # names judged in one call: each costs a run of the lint, and the hook has 10 s for every pack
if [ "${HL_TOOL:-}" = Bash ]; then
  while IFS="$(printf '\t')" read -r _n _p; do
    [ -n "$_p" ] && [ ! -e "$_p" ] || continue
    if judge "$_p" && hl_once name-note "$_p"; then break; fi
    FIND=''; [ "$_left" -gt 0 ] || break
  done <<PATHS
$(hl_writes '')
PATHS
else
  hl_more; F="${HL_FP:-}"
  [ -n "$F" ] || exit 0
  case "$F" in /*) ;; *) F="${CLAUDE_PROJECT_DIR:-$PWD}/$F" ;; esac
  [ ! -e "$F" ] || exit 0
  judge "$F" || exit 0
fi
[ -n "${FIND:-}" ] || exit 0
printf '%s\n' "Name check (harbor#978, advisory, the call was not blocked). \`$REL\` is a new name, and the naming standard (standards/naming/) says: $(printf '%s' "$FIND" | awk 'NR > 1 { printf "; " } { printf "%s", $0 }'). Choose the name before the file exists: a rename later has to move every reference with it."
