#!/usr/bin/env sh
# The false-positive sweep on every run, over the changeset's files plus the allowlist (harbor#1706): a file that newly trips
# the detector fails the change that adds it. The full sweep (sweep.test.sh) runs only when the detector can change.
# The changeset is the selector's own, read BEFORE t_init clears the HARBOR_* knobs it reads (HARBOR_TEST_CHANGED, HARBOR_CI_BASE).
# Empty or unreadable — a bare local run with no base, a shallow clone — means every tracked file: an uncertainty runs the sweep.
_sc_root="$(CDPATH= cd -- "$(dirname -- "$0")/../../.." && pwd)"
_sc_chg="$(HARBOR_SCOPE_ROOT="$_sc_root" sh "$_sc_root/bin/test-suite-select.sh" --changed 2>/dev/null)" || _sc_chg=''
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/context/injection-rule/fixture.sh"
. "$T_ROOT/tests/context/injection-rule/sweep.sh"
if [ -n "$(printf '%s' "$_sc_chg" | tr -d '[:space:]')" ]; then
  t_section "6 · the false-positive set is swept over the changeset's files and the allowlist"
  sweep_files "the changeset's files" "$_sc_chg
$KNOWN_FP"
else
  t_section "6 · no changeset could be read, so every tracked file is swept"
  sweep_files "every tracked file" "$(cd "$T_ROOT" && git ls-files 2>/dev/null)"
fi
t_done
