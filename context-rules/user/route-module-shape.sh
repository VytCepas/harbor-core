#!/usr/bin/env sh
# route-module-shape.sh (harbor#1833) — a write to a source file that is already large names the split judgment.
# owners: tool:lint-module-shape.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-module-shape).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
case "${HL_TOOL:-}" in Write|Edit|MultiEdit) ;; *) exit 0 ;; esac
hl_more
F="${HL_FP:-}"
[ -n "$F" ] && [ -f "$F" ] || exit 0
case "/$F" in */tests/*|*/test/*|*/__tests__/*|*/fixtures/*|*/node_modules/*|*/.venv/*|*/vendor/*) exit 0 ;; esac
case "${F##*/}" in test_*|*_test.*|*.test.*|*.spec.*|conftest.py) exit 0 ;; esac
case "${F##*/}" in *.py|*.js|*.mjs|*.ts|*.tsx|*.sh|*.bash) ;; *) exit 0 ;; esac
LINES="$(wc -l < "$F" 2>/dev/null | tr -d ' ')"
[ "${LINES:-0}" -ge "400" ] || exit 0
L="$(hl_tool lint-module-shape bin/lint-module-shape.sh)" || exit 0

hl_route route-module-shape "${F##*/} is already $LINES lines. Before this change grows it, judge the seam: \`$L --seam ${F##*/}\`. Split only along a boundary whose parts each have two or more outside callers; otherwise extend the file and leave it whole. Whether a module already owns this job: \`harbor find <term>\`."
