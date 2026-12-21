#!/usr/bin/env sh
# guard-proof.test.sh (harbor#1833) — skills/test-strength/bin/guard-proof.sh: a changed guard file gets the mutation proof of its
# target, bounded, and an unaccepted survivor is a finding. Fixtures are the engine's own demo targets (prove-fixture.sh).
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/skills/prove-fixture.sh"
GP="$T_ROOT/skills/test-strength/bin/guard-proof.sh"
ACC="$T/accepted.tsv"; : > "$ACC"
GT="$T/guard-targets"; mkdir -p "$GT"; cp -R "$PT/demo" "$GT/demo"; cp "$PT/demo.target" "$GT/demo.target"   # one target owns demo/seed.md
_gp() { # <mode> <args…> — GP_OUT/GP_RC; the demo seed stands in for a guard file
  _m=$1; shift; GP_RC=0
  GP_OUT="$(env HARBOR_SCOPE_ROOT="$T_ROOT" PROVE_TARGETS="$GT" PROVE_WORK="$WRK" PROVE_BUDGET=900 PROVE_ALLOW_EXTERNAL=1 \
    HARBOR_TEST_GUARD_PROOF_GLOBS='demo/seed.md bin/admission-*.sh' HARBOR_TEST_GUARD_PROOF_ACCEPTED="$ACC" HARBOR_TEST_GUARD_PROOF_MODE="$_m" sh "$GP" "$@" 2>&1)" || GP_RC=$?
}

t_section "GP-1 · a changed guard file with an unaccepted survivor"
_gp block demo/seed.md
t_has 'GP-1a the line is stamped with the check id' "$GP_OUT" '[check:test.guard-proof]'
t_has 'GP-1b it names the target and the survivor' "$GP_OUT" 'demo'
t_has 'GP-1c ...and the surviving mutator' "$GP_OUT" 'DATE'
t_eq   'GP-1d in block mode a survivor exits 1' 1 "$GP_RC"
t_red test.guard-proof   # a planted survivor turned the check red in block mode
_gp warn demo/seed.md
t_eq   'GP-1e in warn mode the same run prints and exits 0' 0 "$GP_RC"
t_has  'GP-1f ...and says WARN' "$GP_OUT" 'WARN'

t_section "GP-2 · an accepted survivor is not a finding"
printf 'demo\tDATE\tfixture: the date mutant is the declared survivor\n' > "$ACC"
_gp block demo/seed.md
t_eq   'GP-2a every survivor accepted exits 0' 0 "$GP_RC"
t_has  'GP-2b and the line says so' "$GP_OUT" 'accepted'

t_section "GP-3 · what is not a guard file, or has no target, never runs the engine"
_gp block docs/readme.md
t_eq   'GP-3a a non-guard path exits 0' 0 "$GP_RC"
t_has  'GP-3b ...and says nothing was proved' "$GP_OUT" 'no guard file changed'
_gp block bin/admission-nonexistent.sh
t_eq   'GP-3c a guard file with no target exits 0' 0 "$GP_RC"
t_has  'GP-3d ...and names the gap, never a quiet pass' "$GP_OUT" 'no target'

t_section "GP-4 · the engine could not look"
_gp block demo/seed.md --budget 0
t_eq   'GP-4a a budget the run cannot meet is not a pass' 4 "$GP_RC"
t_has  'GP-4b ...and is called COULD-NOT-LOOK' "$GP_OUT" 'COULD-NOT-LOOK'

t_section "GP-5 · the proof of the guard files this change touches (the CI line)"
# The real run: warn prints, block fails. Cost is the target's own, bounded at 600 s a target.
GP_RC=0; GP_OUT="$(env -u HARBOR_TEST_GUARD_PROOF_GLOBS -u HARBOR_TEST_GUARD_PROOF_ACCEPTED -u HARBOR_TEST_GUARD_PROOF_MODE HARBOR_SCOPE_ROOT="$T_ROOT" PROVE_WORK="$WRK" \
  sh "$GP" --changed --budget 600 2>&1)" || GP_RC=$?
printf '%s\n' "$GP_OUT"
t_eq 'GP-5a the change is judged: exit 0 in warn, never 1 or 4 in block' 0 "$GP_RC"
t_has 'GP-5b and one stamped line says what was proved' "$GP_OUT" '[check:test.guard-proof]'
t_done
