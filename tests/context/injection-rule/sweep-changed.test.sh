#!/usr/bin/env sh
# The false-positive sweep on every run, over the changeset's files plus the allowlist (harbor#1706): a file that newly trips
# the detector fails the change that adds it. The full sweep (sweep.test.sh) runs only when the detector can change.
# The changeset is the selector's own, read BEFORE t_init clears the HARBOR_* knobs it reads (HARBOR_TEST_CHANGED, HARBOR_CI_BASE).
# Every uncertainty sweeps every tracked file: no changeset, a selector that runs everything (--why-all), or a listed path
# that is neither a file nor a deletion the merge base shows (a space-joined or git-quoted line read as one path).
_sc_root="$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)"
# core.quotePath=false: git writes a non-ASCII path as "\ooo", which no [ -f ] finds.
_sc_sel() { GIT_CONFIG_PARAMETERS="${GIT_CONFIG_PARAMETERS:+$GIT_CONFIG_PARAMETERS }'core.quotepath=false'" \
  HARBOR_SCOPE_ROOT="$_sc_root" sh "$_sc_root/bin/test-suite-select.sh" "$@"; }
_sc_chg="$(_sc_sel --changed 2>/dev/null)" || _sc_chg=''
_sc_why="$(_sc_sel --why-all 2>/dev/null)"; _sc_wrc=$?   # 1 = the selector judged the changeset; anything else is RUN
_sc_mb="$(git -C "$_sc_root" merge-base "${HARBOR_CI_BASE:-origin/main}" "${HARBOR_CI_HEAD:-HEAD}" 2>/dev/null)" || _sc_mb=''
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/context/injection-rule/fixture.sh"
. "$T_ROOT/tests/context/injection-rule/sweep.sh"
_sc_full=''
[ "$_sc_wrc" = 1 ] || _sc_full="the selector runs everything (${_sc_why:-rc $_sc_wrc})"
[ -n "$_sc_full" ] || [ -n "$(printf '%s' "$_sc_chg" | tr -d '[:space:]')" ] || _sc_full="no changeset could be read"
if [ -z "$_sc_full" ]; then
  while IFS= read -r _p; do
    [ -n "$_p" ] || continue
    { [ -f "$T_ROOT/$_p" ] || [ -L "$T_ROOT/$_p" ]; } && continue
    [ -n "$_sc_mb" ] && [ ! -e "$T_ROOT/$_p" ] && git -C "$T_ROOT" cat-file -e "$_sc_mb:$_p" 2>/dev/null && continue
    _sc_full="a listed path is neither a file nor a deletion: $_p"; break
  done <<PATHS
$_sc_chg
PATHS
fi
if [ -z "$_sc_full" ]; then
  t_section "6 · the false-positive set is swept over the changeset's files and the allowlist"
  sweep_files "the changeset's files" "$_sc_chg
$KNOWN_FP"
else
  t_section "6 · every tracked file is swept: $_sc_full"
  sweep_files "every tracked file" "$(sweep_tracked)"
fi
t_done
