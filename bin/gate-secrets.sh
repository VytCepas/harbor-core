#!/usr/bin/env sh
# gate-secrets.sh (harbor#1895) — one way to run gitleaks over a git history: redacted, with a JSON report, on either
# dialect (8.19+ says `git`, 8.18 says `detect`). gate-push.sh and deploy-push.sh call it.
#
#   sh gate-secrets.sh history <repo or git dir> <config> <report.json> [gitleaks flags…]
#         exit 0 clean, else a finding or a failed scan (tell them apart with hits). The config given decides,
#         never an inherited GITLEAKS_CONFIG
#   sh gate-secrets.sh hits <report.json>    the findings as commit:file:rule:line, never the value
#   sh gate-secrets.sh says <output file>    the last line a failed scan printed, without its colours
set -eu

case "$0" in */*) SRC="${0%/*}" ;; *) SRC=. ;; esac
. "$SRC/library-log.sh"
log_init gate-secrets
usage() { awk 'NR < 2 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$0"; }
die() { log_fail "$1"; log_fix "sh bin/gate-secrets.sh --help"; log_end || :; exit 2; }

case "${1:-}" in
  -h|--help) usage ;;
  history)
    [ $# -ge 4 ] || die "history wants a repository, a config and a report path"
    _d="$2"; _c="$3"; _r="$4"; shift 4
    unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
    set -- --no-banner --redact --exit-code 1 --report-format json --report-path "$_r" --config "$_c" "$@"
    if gitleaks git --help >/dev/null 2>&1; then exec gitleaks git "$@" "$_d"; else exec gitleaks detect "$@" --source "$_d"; fi ;;
  hits) sed -n 's/^ *"Fingerprint": "\(.*\)",\{0,1\}$/\1/p' "${2:-}" 2>/dev/null || : ;;
  says) tr -d '\033' < "${2:-}" | sed 's/\[[0-9;]*m//g' | tail -n 1 ;;
  *) die "unknown verb: ${1:-none}" ;;
esac
