#!/usr/bin/env sh
# route-new-script: the first new script of a session names the catalog search.
# owners: tool:skill-catalog.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-new-script).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Write ] || exit 0
hl_more
F="${HL_FP:-}"
[ -n "$F" ] && [ ! -e "$F" ] || exit 0
# Scratch is a temp path outside any git work tree: a repo checked out under /tmp is still a repo.
case "$F" in "${TMPDIR:-/nonexistent}"*|/tmp/*|/private/tmp/*|*/scratchpad/*)
  d="${F%/*}"; G=''
  while [ -n "$d" ] && [ "$d" != / ]; do if [ -e "$d/.git" ]; then G=1; break; fi; d="${d%/*}"; done
  [ -n "$G" ] || exit 0 ;;
esac
B="${F##*/}"
case "$B" in *test*|*spec*) exit 0 ;; esac
case "$B" in
  *.sh|*.bash|*.py|*.js|*.mjs|*.ts|*.rb|*.pl) ;;
  *.*) exit 0 ;;
  *) case "$F" in */bin/*|*/scripts/*) ;; *) exit 0 ;; esac ;;
esac
CAT="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills/skill-catalog/SKILL.md"
[ -f "$CAT" ] || exit 0
hl_other name-note.sh && exit 0
SHOW="$(printf '%s' "$CAT" | sed "s#^$HOME#~#")"

hl_route route-new-script "Before a new script, look for an owner: \`grep -i '<the job>' $SHOW\`. Harbor already owns waits, CI waits, pushes, suites, PR lint, browser probes and vendor reads. Build only what it does not name, and say what you searched."
