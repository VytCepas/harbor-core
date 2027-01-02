#!/usr/bin/env sh
# guard-proof.sh (harbor#1833) — mutation proof of the guard files a change touches, bounded, one line per file.
#
#   sh guard-proof.sh --changed [--budget SECONDS]    the files bin/test-suite-select.sh --changed names
#   sh guard-proof.sh [--budget SECONDS] <path>...    the files given
#
# A guard file is one HARBOR_TEST_GUARD_PROOF_GLOBS matches (default: bin/admission-*.sh, bin/library-admission.sh, go/admission-bash/*). For
# each, prove.sh runs the target whose subject it is; a file with no target says so, never a quiet pass. A survivor is a finding unless
# targets/accepted-survivors.tsv names it (target, mutator, label or id, reason, text of the accepted line). Output: `[check:test.guard-proof] <VERDICT> <path> ...`.
# Off: set the mode cell of test.guard-proof in standards/naming/controls.tsv to shadow. Exit 1 on an unaccepted survivor, 4 on COULD-NOT-LOOK, only in mode block (controls.tsv, HARBOR_TEST_GUARD_PROOF_MODE overrides); warn prints and exits 0.
# TIME LIMIT (harbor#1852): --budget seconds of wall clock for the whole call (default 300, PROVE_BUDGET). Each line says why its proof
# stopped: finished, or out of time with what is left unproved, which is COULD-NOT-LOOK. A deeper sweep: `sh skills/test-strength/bin/prove.sh --all`.
set -eu -f   # -f: a glob in HARBOR_TEST_GUARD_PROOF_GLOBS is a case pattern, never a pathname expansion
HERE="$(CDPATH= cd -- "$(dirname "$0")" && pwd)"; ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$HERE/../../.." && pwd)}"
ID=test.guard-proof
GLOBS="${HARBOR_TEST_GUARD_PROOF_GLOBS:-bin/admission-*.sh bin/library-admission.sh go/admission-bash/*}"
ACC="${HARBOR_TEST_GUARD_PROOF_ACCEPTED:-$ROOT/skills/test-strength/targets/accepted-survivors.tsv}"
BUDGET="${PROVE_BUDGET:-300}"; CHANGED=0; PATHS=""
while [ $# -gt 0 ]; do
  case "$1" in
    --changed) CHANGED=1; shift ;;
    --budget) [ $# -ge 2 ] || { printf 'guard-proof: --budget needs seconds\n' >&2; exit 2; }; BUDGET="$2"; shift 2 ;;
    -h|--help) sed -n 2,13p "$0"; exit 0 ;;
    -*) printf 'guard-proof: unknown option %s\n' "$1" >&2; exit 2 ;;
    *) PATHS="$PATHS
$1"; shift ;;
  esac
done
case "$BUDGET" in ''|*[!0-9]*) printf 'guard-proof: the limit wants whole seconds, got %s\n' "$BUDGET" >&2; exit 2 ;; esac
T0="$(date +%s)"
MODE="${HARBOR_TEST_GUARD_PROOF_MODE:-$(awk -F'\t' -v id="$ID" '$1 == id { print $2; exit }' "$ROOT/standards/naming/controls.tsv" 2>/dev/null || :)}"
case "$MODE" in block) : ;; shadow) exit 0 ;; *) MODE=warn ;; esac   # shadow is the off switch: nothing runs
SEV=WARN; [ "$MODE" = block ] && SEV=FAIL
if [ "$CHANGED" = 1 ]; then   # a changeset that cannot be listed is COULD-NOT-LOOK, never "no guard file changed"
  _sel="$(sh "$ROOT/bin/test-suite-select.sh" --changed 2>/dev/null)" || {
    printf '[check:%s] %s COULD-NOT-LOOK: bin/test-suite-select.sh --changed failed, so the changed files are unknown\n' "$ID" "$SEV"
    [ "$MODE" = block ] && exit 4; exit 0; }
  PATHS="$PATHS
$_sel"
fi
W="${TMPDIR:-/tmp}/guard-proof.$$"; mkdir -p "$W"; trap 'rm -rf "$W"' EXIT INT TERM

_guard() { for _g in $GLOBS; do case "$1" in $_g) return 0 ;; esac; done; return 1; }
_accepted() { # <target> <id> <mutator> <mutated line> — a row naming the target and the label (NARROW-1 → NARROW), the id or the mutator.
  # Ids count sites in file order, so an edit above can move one: a row's 4th column must still be on the mutated line.
  [ -f "$ACC" ] || return 1
  _line="$4" awk -F'\t' -v t="$1" -v i="$2" -v m="$3" -v l="${2%-*}" '$1 !~ /^#/ && $1 == t && ($2 == i || $2 == l || $2 == m) \
    && ($4 == "" || index(ENVIRON["_line"], $4)) { f = 1 } END { exit !f }' "$ACC"
}

N=0; BAD=0; CNL=0
for P in $PATHS; do
  [ -n "$P" ] || continue
  _guard "$P" || continue
  N=$((N + 1))
  _rem=$((BUDGET - $(date +%s) + T0)); [ "$_rem" -gt 0 ] || _rem=0   # what is left of the limit; at 0 prove.sh names it all unproved
  RC=0; PROVE_BUDGET="$_rem" sh "$HERE/prove.sh" --bounded "$P" > "$W/out" 2>&1 || RC=$?
  if grep -q "matches nothing" "$W/out"; then
    printf '[check:%s] NOTE %s: no target proves this file (skills/test-strength/targets/); nothing proved\n' "$ID" "$P"; continue
  fi
  T="$(sed -n 's/^prove: \([^ ]*\)  kind=.*/\1/p' "$W/out" | head -1)"; : "${T:=?}"
  V="$(sed -n 's/^  VERDICT  *\([A-Z-]*\).*/\1/p' "$W/out" | head -1)"; : "${V:=COULD-NOT-LOOK}"   # a refusal before the report has no VERDICT line
  WHY="$(sed -n 's/^  STOPPED  *//p' "$W/out" | head -1)"; : "${WHY:=$(sed -n 's/^  REASON  *//p' "$W/out" | head -1)}"
  S=0; A=0; U=""
  while read -r _k _i _m _w _n _rest; do
    [ "$_k" = SURVIVOR ] || continue
    S=$((S + 1)); _src=""
    case "$_w:$_n" in line:*[!0-9]*|line:) ;; line:*) _src="$(sed -n "${_n}p" "$ROOT/$P" 2>/dev/null)" ;; esac
    if _accepted "$T" "$_i" "$_m" "$_src"; then A=$((A + 1)); else U="$U $_i($_m)"; fi
  done < "$W/out"
  case "$V" in PROVEN|SURVIVORS) ;; CONTROL-RED) WHY="a control is red, so no mutant ran"; V=COULD-NOT-LOOK ;; *) V=COULD-NOT-LOOK ;; esac
  if [ "$V" = COULD-NOT-LOOK ] || [ "$RC" -ge 4 ]; then
    CNL=$((CNL + 1)); printf '[check:%s] %s COULD-NOT-LOOK %s: target %s, %s%s (exit %s); not a pass\n' "$ID" "$SEV" "$P" "$T" \
      "${WHY:-did not run to a verdict}" "${U:+; unaccepted so far:$U}" "$RC"; continue
  fi
  if [ -n "$U" ]; then
    BAD=$((BAD + 1)); printf '[check:%s] %s %s: target %s, %s; %d survivor(s), %d accepted, unaccepted:%s — tighten the checker, or accept with a reason in targets/accepted-survivors.tsv\n' "$ID" "$SEV" "$P" "$T" "${WHY:-finished}" "$S" "$A" "$U"
  else
    printf '[check:%s] OK %s: target %s, %s; %d survivor(s), %d accepted\n' "$ID" "$P" "$T" "${WHY:-finished}" "$S" "$A"
  fi
done
[ "$N" -gt 0 ] || printf '[check:%s] OK no guard file changed; nothing to prove\n' "$ID"
[ "$MODE" = block ] || exit 0
[ "$CNL" -gt 0 ] && exit 4
[ "$BAD" -gt 0 ] && exit 1
exit 0
