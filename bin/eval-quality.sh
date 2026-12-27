#!/usr/bin/env sh
# eval-quality.sh (harbor#1809, #1853) — the agent bench: how well does a model work, by ability, and what does Harbor change?
#
#   sh bin/eval-quality.sh list                                       the map: every ability, its question, its tasks by level; Harbor's other measurements
#   sh bin/eval-quality.sh run [--category C]... [--level 1|2|3|4]... [--code] [--task ID]... [--arm A]... [--rounds N] [--parallel N] [--stop-at-usage 0.8] [--allow-model-mix] [--allow-version-mix] [--log-dir DIR]   real sessions: model usage
#                                                                     fills every task and arm up to N sessions; the same command resumes a run cut short
#   sh bin/eval-quality.sh compare [--log-dir DIR]                    whose code is better: a blind judge, two arms side by side, over saved logs: model usage
#   sh bin/eval-quality.sh judge [--log-dir DIR]                      grade what no test can decide, over saved logs: model usage, no session
#   sh bin/eval-quality.sh judge-check [--task ID]...                 does the judge tell each reference answer from its weak one? model usage
#   sh bin/eval-quality.sh report [--log-dir DIR] [--rows FILE] [--allow-model-mix]       every table from saved results, no session; --rows: smell.py rows
#   sh bin/eval-quality.sh rescore [--log-dir DIR] [--scorer NAME]... [--out FILE] [--allow-model-mix]        the report with the changed scorers re-run on saved sessions, no session
#   sh bin/eval-quality.sh smoke [--arm A]... [--task ID] [--log-dir DIR]         one short session per arm, then each arm's resolved model: before a long run
#   sh bin/eval-quality.sh leftovers                                  what older runs left on this machine: it only lists
#   sh bin/eval-quality.sh selftest                                   prove every scorer and task, no model
#   sh bin/eval-quality.sh route routes|cases|report [--log-dir DIR]  the moment-index routing bench, same project:
#   sh bin/eval-quality.sh route run [--only ID]... [--include-outward] [--limit N] [--model M] [--effort E]  does a real session take the index's route?
#                                                                     `run` is model usage, with the operator's real settings; rows marked outward (real systems) run only when named by --only, or all by --include-outward
#
# Built on Inspect AI (the dev layer's quality project: tasks, solver, scorers; knobs in its quality.toml; the arm is
# `--arm`, a quality.toml value). Scorers use existing tools: pytest (hidden tests), mutmut (test strength), ruff and
# radon (standardization, maintainability), an import check (library reuse); a judge (quality/judge.py) for what they cannot decide. Needs uv; the project's dependencies live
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
case "$VERB" in ''|-h|--help) sed -n '3,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; list|run|compare|judge|judge-check|report|rescore|smoke|leftovers|selftest|route) shift ;; *) die "unknown verb $VERB" "sh $0 --help" ;; esac
PROJECT="${HERE%/bin}/evals/quality"
[ -d "$PROJECT" ] || die "the quality project is absent at $PROJECT" "it is dev-layer data: use a development checkout" 1
command -v uv >/dev/null 2>&1 || die "uv is not on PATH" "install uv (https://docs.astral.sh/uv/)" 1
rc=0
case "$VERB" in
  selftest) uv run --project "$PROJECT" pytest -q "$PROJECT/tests" "$@" >&2 || rc=$? ;;
  route) (cd "$PROJECT" && uv run python -m routing.run "$@") || rc=$? ;;
  *) (cd "$PROJECT" && uv run python -m quality.run "$VERB" "$@") || rc=$? ;;
esac
if [ "$rc" -eq 0 ]; then log_ok "$VERB finished"; elif [ "$VERB" = run ] && [ "$rc" -eq 4 ]; then log_fail "run stopped: sessions kept failing (network, sign-in or service)"; log_fix "check that claude -p works, then run the same command again"
elif [ "$VERB" = run ] && { [ "$rc" -eq 5 ] || [ "$rc" -eq 130 ]; }; then log_fail "run incomplete: sessions are missing"; log_fix "run the same command again: it fills what is missing"
elif [ "$VERB" = run ] && [ "$rc" -eq 6 ]; then log_fail "run stopped: Claude Code, Harbor or Yard changed while it was on"; log_fix "take a new --log-dir, or name the version in [run] claude of quality.toml"
elif [ "$VERB" = run ] && [ "$rc" -eq 3 ]; then log_fail "run stopped early at a usage limit: sessions are missing"; log_fix "run the same command again once the window has reset"
else log_fail "$VERB exited $rc"; log_fix "sh $0 selftest, then read the output above"; fi
log_end || :
exit "$rc"
