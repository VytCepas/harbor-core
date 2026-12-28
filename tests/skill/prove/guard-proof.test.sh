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
t_eq   'GP-4a a limit the run cannot meet is not a pass' 4 "$GP_RC"
t_has  'GP-4b ...and is called COULD-NOT-LOOK' "$GP_OUT" 'COULD-NOT-LOOK'
t_has  'GP-4c ...for being out of time, not for anything else' "$GP_OUT" 'out of time'
_gp block demo/seed.md --budget soon
t_eq   'GP-4d a limit that is not a number is a usage error' 2 "$GP_RC"
GO="$T/guard-overbroad"; mkdir -p "$GO"; cp -R "$PT/demo" "$GO/demo"; cp "$PT/overbroad.target" "$GO/overbroad.target"
GT_="$GT"; GT="$GO"; _gp block demo/seed.md; GT="$GT_"
t_eq   'GP-4e a red control means no mutant ran, and that is not a pass either' 4 "$GP_RC"
t_has  'GP-4f ...and the line says why' "$GP_OUT" 'a control is red'

# fx: a guard file of its own. FX_OFF is its off switch; on its line WIDE-1 changes nothing and WIDE-2 breaks the switch.
FR="$T/fr"; FXT="$FR/targets"; mkdir -p "$FR/bin" "$FXT"
printf '#!/usr/bin/env sh\n[ "${FX_OFF:-0}" = "1" ] && exit 0\n[ "$1" = bad ] && exit 2\nexit 0\n' > "$FR/bin/admission-fx.sh"
cat > "$FXT/check.sh" <<'CHK'
#!/usr/bin/env sh
# the run counter lets one arm hang: from run FX_HANG on, this checker sleeps past any limit the suite sets
printf 'x\n' >> "$2/n"
[ "${FX_HANG:-0}" = 0 ] || [ "$(wc -l < "$2/n")" -lt "$FX_HANG" ] || sleep 120
sh "$1" bad; [ $? = 2 ] || exit 1
sh "$1" ok || exit 1
exit 0
CHK
cat > "$FXT/fx.target" <<'TGT'
target        fx
subject-kind  posix-shell
lane          fast
cost          1
seed          repo:bin/admission-fx.sh
place         $WORK/admission-fx.sh
checker-cmd   sh $TDIR/check.sh $WORK/admission-fx.sh $WORK
green         0
red           1

mutate  WIDE  threshold-widen

control C-OK  cmd sh $SUBJECT ok
        varies: shape
        why:    an ordinary call
TGT
_fx() { # <accepted rows> <args...> — block mode over the fx root; GP_OUT/GP_RC/GP_SECS
  printf '%b' "$1" > "$ACC"; shift; GP_RC=0; _t0=$(date +%s)
  GP_OUT="$(env HARBOR_SCOPE_ROOT="$FR" PROVE_TARGETS="$FXT" PROVE_WORK="$WRK" FX_HANG="${FXH:-0}" HARBOR_TEST_GUARD_PROOF_ACCEPTED="$ACC" \
    HARBOR_TEST_GUARD_PROOF_MODE=block sh "$GP" bin/admission-fx.sh "$@" 2>&1)" || GP_RC=$?
  GP_SECS=$(($(date +%s) - _t0)); FXH=0
}

t_section "GP-6 · the time limit: it stops the run in flight, says so, and names what was left"
_fx ''
t_has  'GP-6a a run that ends says it finished' "$GP_OUT" 'finished: all 2 mutants ran'
_lim() { _l="$(printf '%s\n' "$GP_OUT" | sed -n "s/.*$1\([0-9][0-9]*\)s$2.*/\1/p" | head -n 1)"; [ "${_l:-0}" -le "$3" ] && [ "${_l:-0}" -ge $(($3 - 10)) ] && echo yes || echo "no: ${_l:-none}"; }   # <before> <after> <limit>: it prints what is left of the limit
t_eq   'GP-6b ...under the 300 s default' yes "$(_lim '(limit ' ')' 300)"
FXH=4 _fx 'fx\tWIDE-1\tequal\tFX_OFF:-0\n' --budget 20   # runs 1 to 3 are the baseline, the canary and WIDE-1; run 4 (WIDE-2) hangs
t_eq   'GP-6c a run cut short is exit 4 in block mode, never a pass' 4 "$GP_RC"
t_eq   'GP-6d it says it ran out of time' yes "$(_lim 'out of time: ' ' limit reached' 20)"
t_has  'GP-6e how far it got' "$GP_OUT" '1 of 2 mutants ran'
t_has  'GP-6f and what is unproved' "$GP_OUT" 'left unproved: WIDE-2'
t_hasnt 'GP-6g and no line reads OK, though its one survivor so far is accepted' "$GP_OUT" '] OK'
t_eq   'GP-6h the hung checker was cut at the limit, not at its own 120 s' yes "$([ "$GP_SECS" -lt 100 ] && echo yes || echo "no: ${GP_SECS}s")"

t_section "GP-7 · an accepted row holds for the line it was accepted on"
_fx 'fx\tWIDE-1\tequal\tFX_OFF:-0\nfx\tWIDE-2\tfixture\tFX_OFF:-0\n'
t_eq   'GP-7a rows whose text is on the survivor line accept it' 0 "$GP_RC"
_fx 'fx\tWIDE-1\tequal\tFX_OFF:-0\nfx\tWIDE-2\tfixture\tSOME_OTHER_LINE\n'
t_eq   'GP-7b a row whose text is not on that line does not' 1 "$GP_RC"
t_has  'GP-7c and the survivor is named' "$GP_OUT" 'unaccepted: WIDE-2(threshold-widen)'

t_section "GP-8 · the floor target's checker reads the guard tables (harbor#1852)"
FC="$T_ROOT/skills/test-strength/targets/floor/check.sh"
_fc() { FC_RC=0; FC_OUT="$(sh "$FC" "$1" "$T/fc" 2>&1)" || FC_RC=$?; }
_fc "$T_ROOT/bin/admission-bash.sh"
t_eq   "GP-8a every row it names exists and the shipped guard answers it right: $FC_OUT" 0 "$FC_RC"
mkdir -p "$T/off"; printf '#!/usr/bin/env sh\nexit 0\n' > "$T/off/admission-bash.sh"
_fc "$T/off/admission-bash.sh"
t_eq   'GP-8b a guard that allows everything is refused' 1 "$FC_RC"
printf '#!/usr/bin/env sh\nexit 2\n' > "$T/off/admission-bash.sh"
_fc "$T/off/admission-bash.sh"
t_eq   'GP-8c so is one that blocks everything, which the old corpus could not see' 1 "$FC_RC"
rm -rf "$T/fc"; FC_RC=0; FC_OUT="$(sh "$FC" "$T_ROOT/bin/admission-bash.sh" "$T/fc" "$T/none.tsv" 2>&1)" || FC_RC=$?
t_eq   'GP-8d no rows to fire is could-not-look, never a pass' 4 "$FC_RC"
_fr() { FC_RC=0; FC_OUT="$(T_ROW_SECS=1 sh "$FC" "$1" "$2" "$3" 2>&1)" || FC_RC=$?; }   # <guard> <scratch> <rows>
printf 'gate\tno-such-row\twhy\n' > "$T/gone.tsv"; _fr "$T/off/admission-bash.sh" "$T/fc-e" "$T/gone.tsv"
t_eq   'GP-8e a row its table does not hold is could-not-look' 4 "$FC_RC"
{ grep -v '^#' "${FC%/*}/rows.tsv" | grep . | head -n 1; printf 'gate\tno-such-row\twhy'; } > "$T/noeol.tsv"; _fr "$T_ROOT/bin/admission-bash.sh" "$T/fc-i" "$T/noeol.tsv"
t_eq   'GP-8i ...on a last line with no newline too' 4 "$FC_RC"
mkdir -p "$T/fc-f/rows" "$T/fc-f/out" "$T/fc-f/home" "$T/fc-f/cfg" "$T/fc-f/tmp"; printf '101\n' > "$T/fc-f/rows/done"; _fr "$T/off/admission-bash.sh" "$T/fc-f" "$FC"
t_eq   'GP-8f rows that vanished after they were cut are could-not-look, not a pass over nothing' 4 "$FC_RC"
# 100 rows this guard answers right, then one it does not: a loop that stops at row file 199 passes.
mkdir -p "$T/fc-g/rows" "$T/fc-g/out" "$T/fc-g/home" "$T/fc-g/cfg" "$T/fc-g/tmp"; _k=100
while [ "$_k" -lt 200 ]; do _k=$((_k + 1)); _w=block; [ "$_k" -lt 200 ] || _w=allow; printf '{"id":"r%s","cmd":"ls","want":"%s"}\n' "$_k" "$_w" > "$T/fc-g/rows/$_k"; done
printf '200\n' > "$T/fc-g/rows/done"; _fr "$T/off/admission-bash.sh" "$T/fc-g" "$FC"
t_eq   'GP-8g the hundredth row is fired too' 1 "$FC_RC"
printf '#!/usr/bin/env sh\nexec sleep 3\n' > "$T/off/admission-bash.sh"
mkdir -p "$T/fc-h/rows" "$T/fc-h/out" "$T/fc-h/home" "$T/fc-h/cfg" "$T/fc-h/tmp"; printf '{"id":"slow","cmd":"ls","want":"allow"}\n' > "$T/fc-h/rows/101"; printf '101\n' > "$T/fc-h/rows/done"
_fr "$T/off/admission-bash.sh" "$T/fc-h" "$FC"
t_eq   'GP-8h a guard that never answers is could-not-look' 4 "$FC_RC"

t_section "GP-5 · the proof of the guard files this change touches (the CI line)"
# The real run: warn prints, block fails. Bounded by guard-proof's own limit.
GP_RC=0; GP_OUT="$(env -u HARBOR_TEST_GUARD_PROOF_GLOBS -u HARBOR_TEST_GUARD_PROOF_ACCEPTED -u HARBOR_TEST_GUARD_PROOF_MODE HARBOR_SCOPE_ROOT="$T_ROOT" PROVE_WORK="$WRK" \
  sh "$GP" --changed 2>&1)" || GP_RC=$?
printf '%s\n' "$GP_OUT"
t_eq 'GP-5a the change is judged: exit 0 in warn, never 1 or 4 in block' 0 "$GP_RC"
t_has 'GP-5b and one stamped line says what was proved' "$GP_OUT" '[check:test.guard-proof]'
t_done
