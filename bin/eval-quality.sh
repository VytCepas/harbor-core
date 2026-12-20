#!/usr/bin/env sh
# eval-quality.sh (harbor#1809) — does Harbor's governance change the QUALITY of the code an agent writes?
#
#   sh bin/eval-quality.sh list
#   sh bin/eval-quality.sh run [--task ID]... [--arm bare|harbor|installed]... [--log-dir DIR]   real sessions: model usage
#   sh bin/eval-quality.sh report [--log-dir DIR] [--rows FILE]                          re-print saved results, no session; --rows: smell.py rows
#   sh bin/eval-quality.sh selftest                                                      prove every scorer, no model
#   sh bin/eval-quality.sh route routes|cases|report [--log-dir DIR]                      the moment-index routing bench, same project:
#   sh bin/eval-quality.sh route run [--only ID]... [--include-outward] [--limit N] [--model M] [--effort E]  does a real session take the index's route?
#                                                                                         `run` is model usage, with the operator's real settings; rows marked outward (real systems) run only when named by --only, or all by --include-outward
#
# Built on Inspect AI (the dev layer's quality project: tasks, solver, scorers; knobs in its quality.toml; the arm is
# `--arm`, a quality.toml value). Scorers use existing tools: pytest (hidden tests), mutmut (test strength), ruff and
# radon (standardization, maintainability), an import check (library reuse). Needs uv; the project's dependencies live
# in its own environment, never global. The report is on stdout, the log on stderr.
set -eu
HERE="$(CDPATH= cd -- "${0%/*}" 2>/dev/null && pwd)" || HERE=""
[ -n "$HERE" ] && [ -f "$HERE/library-log.sh" ] || { echo "eval-quality: library-log.sh is missing beside $0" >&2; exit 1; }
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$HERE/library-log.sh"
log_init eval-quality
die() { log_fail "$1"; log_fix "$2"; log_end || :; exit "${3:-2}"; } # <what> <fix> [code]

VERB="${1:-}"
case "$VERB" in ''|-h|--help) sed -n '3,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; list|run|report|selftest|route) shift ;; *) die "unknown verb $VERB" "sh $0 --help" ;; esac
PROJECT="${HERE%/bin}/evals/quality"
[ -d "$PROJECT" ] || die "the quality project is absent at $PROJECT" "it is dev-layer data: use a development checkout" 1
command -v uv >/dev/null 2>&1 || die "uv is not on PATH" "install uv (https://docs.astral.sh/uv/)" 1
rc=0
case "$VERB" in
  selftest) uv run --project "$PROJECT" pytest -q "$PROJECT/tests" "$@" >&2 || rc=$? ;;
  route) (cd "$PROJECT" && uv run python -m routing.run "$@") || rc=$? ;;
  *) (cd "$PROJECT" && uv run python -m quality.run "$VERB" "$@") || rc=$? ;;
esac
if [ "$rc" -eq 0 ]; then log_ok "$VERB finished"; else log_fail "$VERB exited $rc"; log_fix "sh $0 selftest, then read the output above"; fi
log_end || :
exit "$rc"
