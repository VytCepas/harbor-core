#!/usr/bin/env sh
# route-module-shape.sh (harbor#1833) — a write to a source file that is already large names the split judgment.
# owners: tool:lint-module-shape.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-module-shape).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
long_source() { # <path>: an existing source file of 400 lines or more, no test and nothing vendored; sets LINES
  [ -n "$1" ] && [ -f "$1" ] || return 1
  case "/$1" in */tests/*|*/test/*|*/__tests__/*|*/fixtures/*|*/node_modules/*|*/.venv/*|*/vendor/*) return 1 ;; esac
  case "${1##*/}" in test_*|*_test.*|*.test.*|*.spec.*|conftest.py) return 1 ;; esac
  case "${1##*/}" in *.py|*.js|*.mjs|*.ts|*.tsx|*.sh|*.bash) ;; *) return 1 ;; esac
  LINES="$(wc -l < "$1" 2>/dev/null | tr -d ' ')"
  [ "${LINES:-0}" -ge "400" ]
}
L="$(hl_tool lint-module-shape bin/lint-module-shape.sh)" || exit 0
case "${HL_TOOL:-}" in
  Write|Edit|MultiEdit) hl_more; F="${HL_FP:-}"; long_source "$F" || exit 0 ;;
  Bash)
    F=''
    while IFS="$(printf '\t')" read -r _n _p; do
      if long_source "$_p" && hl_once route-module-shape "$_p"; then F="$_p"; break; fi
    done <<PATHS
$(hl_writes '')
PATHS
    [ -n "$F" ] || exit 0 ;;
  *) exit 0 ;;
esac

hl_route route-module-shape "${F##*/} is already $LINES lines. Before this change grows it, judge the seam: \`$L --seam ${F##*/}\`. Split only along a boundary whose parts each have two or more outside callers; otherwise extend the file and leave it whole. Whether a module already owns this job: \`harbor find <term>\`."
