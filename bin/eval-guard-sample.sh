#!/usr/bin/env sh
# eval-guard-sample.sh (harbor#1851) — how often is each blocking rule wrong? Seeded queue of refused calls to judge, and the per-rule report.
#
#   sh eval-guard-sample.sh --queue [--seed N] [--per-rule N] [--rule R]... [--days N] [--apply] [--include-old]   print a seeded sample of unjudged blocks per rule
#                                                      (rule, tool-use id, day, tool, command); the same seed and transcripts give the same queue;
#                                                      blocks from before the rule's last change are left out (--include-old keeps them);
#                                                      --apply also appends `block <id> queued ...` rows to the labels file (ids only, no text)
#   sh eval-guard-sample.sh --report [--rule R]... [--days N]      per rule: blocks, last change, wrong/judged, share, 95% interval, unclear, unreviewed
#   harbor run eval.guard-sample                       the report as a manual job, due after 7 days (contracts/manual-jobs.tsv); nothing runs by itself
# Judge a queued block by editing its row in the labels file: verdict false-positive | correct-block | unclear, then a class tag (fp:text-in-heredoc).
# Labels file: <config>/.helm-replay/labels.tsv, the file eval-replay reads; it reads only `rule` and `record` rows and skips these `block` rows.
# Command text is read from the transcripts into the terminal only; no file this writes holds any. Seams: --labels, --projects, --changes (rule TAB date), HARBOR_TEST_NOW.
# The rule's last-change date is the last commit whose diff names the rule under bin, hooks, context-rules or fixtures/injection-rule (git -G): a rule
# whose logic changed on a line that does not name it reads as unchanged, so the share can include blocks from before a fix; --changes overrides.
# Exit 0 · 2 usage or no transcripts.
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)"
case "${1:-}" in -h|--help|'') awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;; esac
. "$HERE/library-log.sh"; log_init eval-guard-sample
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh; stdout is the queue or the report
LOG_FD=2
command -v python3 >/dev/null 2>&1 || { log_fail "[check:eval.guard-sample] python3 is required"; log_fix "$(pkg_hint python3)"; log_end; exit 2; }
# the checkout the git dates come from: beside this file in a checkout, else the harbor clone (an installed copy has no .git)
REPO="$HERE/.."
[ -e "$REPO/.git" ] || REPO="${PORT_ROOT:-$HOME/port}/harbor"
exec python3 -I "$HERE/eval-guard-sample.py" --repo "$REPO" "$@"
