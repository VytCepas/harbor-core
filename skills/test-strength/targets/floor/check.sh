#!/usr/bin/env sh
# check.sh (harbor#1852) — the floor target's checker: does a guard still answer the table rows that pin its mutated regions?
#
#   sh check.sh <admission-bash.sh> <scratch dir> [rows.tsv]
#
# Fires the guard on each row rows.tsv names, read from the suites' own tables, through the suites' own row runner
# (tests/lib/row.sh), and stops at the first wrong verdict. Nothing in a payload runs: the guard reads it on stdin.
# Exit 0 every verdict right, 1 one wrong, 4 could not look (a row that is gone, no jq, a row that timed out).
set -u
case "${1:-}" in -h|--help) sed -n 2,8p "$0"; exit 0 ;; esac
[ $# -ge 2 ] || { printf 'floor check: usage: check.sh <guard> <scratch dir> [rows.tsv]\n' >&2; exit 4; }
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"; ROOT="$(CDPATH= cd -- "$HERE/../../../.." && pwd)"
G="$1"; D="$2"; ROWS="${3:-$HERE/rows.tsv}"
case "$G" in /*) ;; *) G="$PWD/$G" ;; esac; case "$D" in /*) ;; *) D="$PWD/$D" ;; esac   # it runs from the repo root below
cant() { printf 'floor check: could not look: %s\n' "$1"; exit 4; }
command -v jq >/dev/null 2>&1 || cant 'jq is not installed'
[ -f "$G" ] || cant "no guard at $G"
[ -s "$ROWS" ] || cant "no rows at $ROWS"

# The rows are cut from the tables once per scratch dir: a proof calls this once per mutant.
if [ ! -f "$D/rows/done" ]; then
  mkdir -p "$D/rows" "$D/out" "$D/home" "$D/cfg" "$D/tmp" || cant "cannot write $D"
  _s="$ROOT/tests/guards"
  jq -c -n --arg g bash -f "$ROOT/tests/lib/shared.jq" --slurpfile reg "$_s/guards.jsonl" --slurpfile shapes "$_s/shapes.jsonl" \
    --slurpfile benign "$_s/benign.jsonl" --slurpfile ex "$_s/exemptions.jsonl" > "$D/shared.jsonl" || cant 'the shared rows did not build'
  _n=100
  while IFS='	' read -r _t _id _why || [ -n "$_t" ]; do
    case "$_t" in ''|'#'*) continue ;; esac
    _f="$ROOT/tests/admission/bash/$_t.jsonl"; [ "$_t" != shared ] || _f="$D/shared.jsonl"
    _n=$((_n + 1))
    jq -c --arg id "$_id" 'select(.id == $id)' "$_f" > "$D/rows/$_n" 2>/dev/null || cant "$_t.jsonl did not parse"
    [ "$(wc -l < "$D/rows/$_n" | tr -d ' ')" = 1 ] || cant "row $_id is not in $_t.jsonl exactly once"
  done < "$ROWS"
  [ "$_n" -gt 100 ] || cant "$ROWS names no row"
  printf '%s\n' "$_n" > "$D/rows/done" || cant "cannot write $D"   # the last row number: a row missing later is seen
fi

unset HARBOR_ADMISSION_DISABLE HARBOR_ADMISSION_SHADOW CLAUDE_PROJECT_DIR T_TWIN
HOME="$D/home"; CLAUDE_CONFIG_DIR="$D/cfg"; TMPDIR="$D/tmp"; export HOME CLAUDE_CONFIG_DIR TMPDIR
cd "$ROOT" || cant "cannot enter $ROOT"
IFS= read -r _last < "$D/rows/done" || _last=''
case "$_last" in ''|*[!0-9]*) cant "$D/rows/done names no last row" ;; esac
[ "$_last" -gt 100 ] || cant "$D/rows holds no row"
_i=100
while [ "$_i" -lt "$_last" ]; do
  _i=$((_i + 1)); _r="$D/rows/$_i"; [ -s "$_r" ] || cant "row file $_i of $_last is gone"
  _o="$D/out/${_r##*/}"; rm -f "$_o"
  sh "$ROOT/tests/lib/row.sh" "$G" "$_r" "$_o" "$D/tmp" 2>/dev/null
  _got=''; [ ! -f "$_o" ] || IFS= read -r _got < "$_o" || :
  _want="$(jq -r '.want // empty' "$_r")"; [ -n "$_want" ] || cant "row file $_i wants no verdict"
  case "$_got" in "$_want") continue ;; ''|timeout) cant "row $(jq -r .id "$_r"): ${_got:-no verdict}" ;; esac
  printf 'floor check: row %s wants %s, got %s\n' "$(jq -r .id "$_r")" "$_want" "$_got"
  exit 1
done
exit 0
