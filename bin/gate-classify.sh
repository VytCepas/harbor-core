#!/usr/bin/env sh
# gate-classify.sh (harbor#1018) — which of these paths may only the operator merge or deploy (ship contract §2)?
#
#   sh gate-classify.sh <repo-root> [path…]     the paths, or one per line on stdin
#   sh gate-classify.sh --tier [--ref REF] <repo-root> [path…]   the review tier of the paths (D-107): `TIER TAB operator|product|docs TAB
#                                               lenses TAB risk`, from .agents/review-tiers.tsv (read at REF when given); exit 0, or 2
#
# Prints `PROTECTED TAB path TAB class` for each protected path and nothing for the rest. Exit 0 none is
# protected, 1 at least one is, 2 usage or a manifest naming an absent register. The register is the one
# <repo-root>/.agents/ship.config names (default .agents/protected-paths.tsv); the register itself, the manifest and
# .github/ are protected in every repo whatever it says. Judge both paths of a rename. Read-only.
set -eu
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2   # stdout is the verdict
. "$HERE/library-log.sh"
. "$HERE/library-gate.sh"
log_init gate-classify
TIER=0; TREF=""
[ "${1:-}" != --tier ] || { TIER=1; shift; }
[ "$TIER" = 0 ] || [ "${1:-}" != --ref ] || {
  TREF="${2:-}"; [ -n "$TREF" ] || { log_fail "--ref needs a ref: an empty one would read the head's own register"; log_fix "sh $0 --tier --ref origin/main <repo-root>"; log_end || :; exit 2; }
  shift 2; }
case "${1:-}" in
  -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  '') log_fail "a repo root is required"; log_fix "sh $0 <repo-root> [path…]"; log_end || :; exit 2 ;;
esac
[ -d "$1" ] || { log_fail "no directory: $1"; log_fix "sh $0 <repo-root> [path…]"; log_end || :; exit 2; }
ROOT="$1"; shift
GATE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/gate-classify.XXXXXX")"; trap 'rm -rf "$GATE_TMP"' EXIT
rc=0
if [ "$TIER" = 1 ]; then
  if [ $# -gt 0 ]; then printf '%s\n' "$@" | gate_review_tier "$ROOT" "$TREF" || rc=$?
  else gate_review_tier "$ROOT" "$TREF" || rc=$?; fi
  exit "$rc"
fi
if [ $# -gt 0 ]; then printf '%s\n' "$@" | gate_classify "$ROOT" || rc=$?
else gate_classify "$ROOT" || rc=$?; fi
exit "$rc"
