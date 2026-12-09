#!/usr/bin/env sh
# bin/lint-name.sh --gen validators (harbor#1259): a validator that rejects its example goes red. Split from
# tests/lint/name/validators.test.sh for CI time (harbor#1706): the restore half stays there. Works in a mini copy.
. "$(dirname "$0")/../../lib/core.sh"; t_init
# the suite never reads the box's private overlay (D-85)
HARBOR_SCOPE_PRIVATE="$TMP/no-private"; export HARBOR_SCOPE_PRIVATE; unset PORT_ROOT
. "$T_ROOT/tests/checks/lint-fixture.sh"
LN="$T_ROOT/bin/lint-name.sh"
REG="$T_ROOT/standards/naming"
. "$T_ROOT/tests/lint/name/fixture.sh"
M="$TMP/validators"; mini "$M"; cp "$T_ROOT/bin/name-check" "$M/bin/"
V="$M/build/validators.txt"; NC="$M/bin/name-check"
SURF="$M/standards/naming/surfaces.tsv"
sh "$M/bin/lint-name.sh" --root "$M" --gen validators > /dev/null 2>&1   # what validators.test.sh asserts exits 0

t_section "a validator that rejects its example goes red: break it on disk, the self-test goes red"
cp "$V" "$TMP/v-good"
sed -e '/^bin[[:space:]]/s/(access|admission|/(access|/' "$V" > "$TMP/v-broken" && cp "$TMP/v-broken" "$V"
# one run, rc and text: --rule keeps the validator checks (bin/lint-name.sh header) and judges one fixture, not ~78 s of them
_brk="$(sh "$M/bin/lint-name.sh" --root "$M" --self-test --rule standard.env-registered 2>&1)"; _brkrc=$?
t_eq "the broken file is not the derivation: the self-test exits 1" "exit 1" "exit $_brkrc"
t_has "…and names the example its validator refuses" "$_brk" "bin its example admission-bash.sh does not match its validator"
t_has "…and says the file is not what the derivation gives" "$_brk" "build/validators.txt is not what --gen validators derives"
t_done
