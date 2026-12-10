#!/usr/bin/env sh
# bin/lint-name.sh (harbor#950): the private overlay (D-85), harbor-private/terms.tsv, adds client and system terms and nothing else.
# Split from tests/lint/name/modes.test.sh for CI time (harbor#1706); the fixture tree comes from tests/lint/name/fixture.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
# the suite never reads the box's private overlay (D-85)
HARBOR_SCOPE_PRIVATE="$TMP/no-private"; export HARBOR_SCOPE_PRIVATE; unset PORT_ROOT
. "$T_ROOT/tests/checks/lint-fixture.sh"
LN="$T_ROOT/bin/lint-name.sh"
REG="$T_ROOT/standards/naming"
. "$T_ROOT/tests/lint/name/fixture.sh"
_G="GOLD$(printf EN)"   # the banned prefix, spelled apart so this file holds no such env name
t_section "private overlay (D-85): harbor-private/terms.tsv adds client and system terms and nothing else"
OV="$TMP/overlay"; mini "$OV"; PV="$TMP/priv"; mkdir -p "$PV"
_hdr="$(grep -m1 '^id	class' "$REG/terms.tsv")"
_row() { printf '%s\t%s\t%s\t-\t-\tstable\t-\ttest\t-\t-\ta fixture row\n' "$1" "$2" "$1"; }
ovf() { HARBOR_SCOPE_PRIVATE="$PV" sh "$OV/bin/lint-name.sh" --root "$OV" --format findings 2>/dev/null | grep -E "^[AV]	name\.registry-(shape|duplicate)	" || :; }
chk() { HARBOR_SCOPE_PRIVATE="$PV" sh "$OV/bin/lint-name.sh" --root "$OV" --check "$@" 2>&1; }
rm -f "$PV/terms.tsv"
t_eq "an absent overlay is not an error" "" "$(ovf)"
t_eq "core terms.tsv carries no client row" "" "$(awk -F'\t' '/^#/ || !h++ { next } $2 ~ /(^|,)client(,|$)/ { print $1 }' "$REG/terms.tsv")"
t_has "positive control: without the overlay a system prefix is unregistered" "$(chk env ACME_LINT_X)" "not a registered system"
{ printf '%s\n' "$_hdr"; _row acme client; _row acme-tool system; _row acmesys system; } > "$PV/terms.tsv"
t_eq "a client row and a system row are accepted" "" "$(ovf)"
{ printf '%s\n' "$_hdr"; _row acmeorg org; _row acmevendor vendor; } > "$PV/terms.tsv"
t_eq "an org row and a vendor row are accepted (harbor#978)" "" "$(ovf)"
{ printf '%s\n' "$_hdr"; _row acme client; _row acme-tool system; _row acmesys system; } > "$PV/terms.tsv"
t_has "…and a system row takes effect: its env prefix is registered" "$(chk env ACMESYS_LINT_X)" "no finding"
mkdir -p "$OV/bin"; printf '#!/usr/bin/env sh\nACMESYS_NOPE_X=1\n' > "$OV/bin/probe.sh"
t_has "…and env_tokens reads it: a token under that prefix in the tree is judged" "$(HARBOR_SCOPE_PRIVATE="$PV" sh "$OV/bin/lint-name.sh" --root "$OV" --format findings 2>/dev/null)" "$(printf 'name.env\tenv:ACMESYS_NOPE_X')"
t_hasnt "…and not when the overlay is absent" "$(HARBOR_SCOPE_PRIVATE="$TMP/none" sh "$OV/bin/lint-name.sh" --root "$OV" --format findings 2>/dev/null)" "env:ACMESYS_NOPE_X"
rm -f "$OV/bin/probe.sh"
t_exit "…and the run is never unchecked" 0 sh -c 'HARBOR_SCOPE_PRIVATE="$1" sh "$2" --root "$3" >/dev/null 2>&1; test $? -le 1' _ "$PV" "$OV/bin/lint-name.sh" "$OV"
{ printf '%s\n' "$_hdr"; _row acme client; _row sneaky family; } > "$PV/terms.tsv"
t_has "a row of another class goes red" "$(ovf)" "private-term:sneaky"
t_has "…as a block finding, shown by --check" "$(chk env HARBOR_SCOPE_X)" "FAIL: [name.registry-shape] private-term:sneaky"
{ printf '%s\n' "$_hdr"; printf 'acme\tclient\tacme\t-\t-\tstable\n'; } > "$PV/terms.tsv"
t_has "a row with the wrong column count goes red" "$(ovf)" "name.registry-shape"
t_exit "…as a block finding, so the run fails" 1 sh -c 'HARBOR_SCOPE_PRIVATE="$1" sh "$2" --root "$3" --check env HARBOR_SCOPE_X >/dev/null 2>&1' _ "$PV" "$OV/bin/lint-name.sh" "$OV"
printf 'id\tclass\tpref\nacme\tclient\tacme\n' > "$PV/terms.tsv"
t_has "a header that differs from core's goes red" "$(ovf)" "name.registry-shape"
t_exit "…and a malformed overlay fails the run" 1 sh -c 'HARBOR_SCOPE_PRIVATE="$1" sh "$2" --root "$3" --check env HARBOR_SCOPE_X >/dev/null 2>&1' _ "$PV" "$OV/bin/lint-name.sh" "$OV"
{ printf '%s\n' "$_hdr"; _row acme client; _row acme client; } > "$PV/terms.tsv"
t_has "a repeated id in the overlay goes red" "$(ovf)" "name.registry-duplicate"
{ printf '%s\n' "$_hdr"; _row family client; } > "$PV/terms.tsv"
t_has "an id that collides with a core term goes red" "$(ovf)" "name.registry-duplicate"
{ printf '%s\n' "$_hdr"; _row golden system; } > "$PV/terms.tsv"
t_has "an id that is a core alias goes red" "$(chk env "${_G}_ADMISSION_DISABLE")" "is a core alias"
t_has "…and --check does not let the alias through" "$(chk env "${_G}_ADMISSION_DISABLE")" "FAIL: [name.registry-duplicate]"
{ printf '%s\n' "$_hdr"; _row AcmeSys client; } > "$PV/terms.tsv"
t_has "an id that is not lowercase kebab goes red" "$(ovf)" "name.registry-shape"
t_has "…and --check blocks it, not just warns" "$(chk env ACME_LINT_X)" "FAIL: [name.registry-shape]"
{ printf '\357\273\277%s\r\n' "$_hdr"; _row acme client | sed 's/$/\r/'; } > "$PV/terms.tsv"
t_eq "a BOM and CRLF are stripped, not a malformed overlay" "" "$(chk env ACME_LINT_X | grep 'FAIL:' || :)"
t_has "…and say so" "$(chk env ACME_LINT_X)" "CRLF line endings; they were stripped"
t_has "…and the BOM" "$(chk env ACME_LINT_X)" "byte-order mark"
PS="$TMP/priv space"; mkdir -p "$PS"; { printf '%s\n' "$_hdr"; _row acme system; } > "$PS/terms.tsv"
t_has "a private root with a space in it is read, not unchecked" "$(HARBOR_SCOPE_PRIVATE="$PS" sh "$OV/bin/lint-name.sh" --root "$OV" --check env ACME_LINT_X 2>&1)" "no finding"
# a core term, so a child that read it turns the registry pass fixtures red on name.registry-duplicate: --rule judges just those
{ printf '%s\n' "$_hdr"; _row family client; } > "$PV/terms.tsv"
_hst="$(HARBOR_SCOPE_PRIVATE="$PV" sh "$LN" --root "$OV" --self-test --rule name.registry-duplicate 2>&1)"; _hstrc=$?
t_eq "--self-test never reads the box's overlay, even a bad one" "exit 0" "exit $_hstrc"
rm -f "$PV/terms.tsv"
t_eq "restored, no overlay means no overlay finding" "" "$(ovf)"
t_done
