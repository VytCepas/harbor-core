#!/usr/bin/env sh
# The false-positive sweep over every tracked file, both directions against the allowlist (harbor#173, #327). Its own suite
# (harbor#1706): it runs only when the detector or what feeds it can change; sweep-changed.test.sh covers every other change.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/context/injection-rule/fixture.sh"
. "$T_ROOT/tests/context/injection-rule/sweep.sh"
t_section "6 · the false-positive set is swept over every tracked file, not counted in prose"
sweep_files "every tracked file" "$(cd "$T_ROOT" && git ls-files 2>/dev/null)"
t_done
