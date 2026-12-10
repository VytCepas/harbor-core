#!/usr/bin/env sh
# lint-conventions.sh (harbor#3), part: bin/lint-name.sh, the naming registry's own lint (harbor#950): the grammar is surfaces.tsv's, the six registers, and registers.tsv as the file list.
# Split from tests/lint/name/name.test.sh for CI time (harbor#1706); the fixture tree comes from tests/lint/name/fixture.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
# the suite never reads the box's private overlay (D-85)
HARBOR_SCOPE_PRIVATE="$TMP/no-private"; export HARBOR_SCOPE_PRIVATE; unset PORT_ROOT
# the calendar is pinned before any alias window opens: a clean tree stays clean on every date; expiry passes --today
HARBOR_LINT_TODAY=2026-10-20; export HARBOR_LINT_TODAY
. "$T_ROOT/tests/checks/lint-fixture.sh"
LN="$T_ROOT/bin/lint-name.sh"
REG="$T_ROOT/standards/naming"
# the rules are the controls this lint evaluates: type lint, engine bin/lint-name.sh (the module.* rows are bin/lint-module.sh's, and module.family-shape has no engine yet)
rules() { awk -F'\t' '/^#/ || !h++ { next } $3 == "lint" && $4 == "bin/lint-name.sh" { print $1 }' "$1/controls.tsv"; }
. "$T_ROOT/tests/lint/name/fixture.sh"   # mini <dir>
# What a copy's self-test reads, against the tree's: empty = identical. A control that re-ran the whole self-test on an
# unmutated copy (about 55 s each) repeated the real-tree run above; the copy being the tree's inputs is the same proof
# (harbor#667). schemas.tsv and exemptions.tsv are the two files mini derives for a copy, so they are the only exceptions.
same_inputs() { # <copy dir>
  diff -rq "$T_ROOT/fixtures/naming" "$1/fixtures/naming" 2>&1
  diff -rq -x schemas.tsv -x exemptions.tsv "$REG" "$1/standards/naming" 2>&1
  cmp "$T_ROOT/standards/naming.md" "$1/standards/naming.md" 2>&1
  cmp "$LN" "$1/bin/lint-name.sh" 2>&1
}

t_section "the grammar is surfaces.tsv's, not the lint's (harbor#950, 09a S6)"
t_eq "--render builds a bin name from a tuple" "admission-bash.sh" "$(sh "$LN" --render bin family=admission object=bash ext=sh)"
t_eq "…with the optional verb when one is given" "admission-bash-install.sh" "$(sh "$LN" --render bin family=admission object=bash verb=install ext=sh)"
t_eq "…the bare family, which is a family's default action (D-13)" "worktree.sh" "$(sh "$LN" --render bin family=worktree ext=sh)"
t_eq "…an env name in capitals, a hyphenated system joined by _" "MEMORY_STORE_DRIFT_X_Y" "$(sh "$LN" --render env repo=memory-store family=drift name=x-y)"
t_eq "…a test path" "tests/drift/undeployed/install.test.sh" "$(sh "$LN" --render test family=drift subject=undeployed aspect=install ext=sh)"
t_eq "--parse reads a name back into its slots" "family=admission object=bash verb=install ext=sh" "$(sh "$LN" --parse bin admission-bash-install.sh | tr '\n' ' ' | sed 's/ $//')"
t_eq "…and an env name's tuple is the one the bin name gave, joiner aside" "repo=memory-store family=drift name=x-y" "$(sh "$LN" --parse env MEMORY_STORE_DRIFT_X_Y | tr '\n' ' ' | sed 's/ $//')"
for _t in "bin family=audit object=triage-load verb=run ext=sh" "skill family-or-domain=tracking object=standards" "skill family-or-domain=product" \
          "launchd system=harbor family=audit object=triage ext=x" "env repo=harbor family=admission name=disable" "test family=lint subject=name aspect=load ext=sh"; do
  _sf="${_t%% *}"; _kv="${_t#* }"
  # shellcheck disable=SC2086 # the slots are separate words by construction
  _n="$(sh "$LN" --render "$_sf" $_kv 2>/dev/null)"
  # shellcheck disable=SC2086
  _back="$(sh "$LN" --parse "$_sf" "$_n" 2>/dev/null | tr '\n' ' ' | sed 's/ $//')"
  _want="$(printf '%s\n' $_kv | tr '\n' ' ' | sed 's/ $//')"
  case "$_sf" in launchd) _want="$(printf '%s' "$_want" | sed 's/ ext=x//')" ;; esac
  case "$_sf" in env) _want="$(printf '%s' "$_want" | sed 's/^repo=/repo=/')" ;; esac
  t_eq "parse(render(t)) == t on $_sf: $_n" "$_want" "$_back"
done
t_exit "--render with a missing slot is refused" 1 sh "$LN" --render bin object=bash ext=sh
t_exit "--parse of a name the grammar does not parse is refused" 1 sh "$LN" --parse bin bash-admission.sh
t_exit "--render of a surface with no grammar is refused" 1 sh "$LN" --render path family=audit
SW="$TMP/swap"; mini "$SW"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "bin" { $2 = "<object>-<family>" } { print }' "$REG/surfaces.tsv" > "$SW/standards/naming/surfaces.tsv"
t_eq "the swap changed exactly the bin row" 1 "$(diff "$REG/surfaces.tsv" "$SW/standards/naming/surfaces.tsv" | grep -c '^>')"
sh "$SW/bin/lint-name.sh" --root "$SW" --self-test --rule name.family > "$TMP/swap.out" 2>&1; _swrc=$?
t_eq "with bin = <object>-<family>, --self-test exits 1" "exit 1" "exit $_swrc"
t_has "…because the pass fixtures of bin went red" "$(cat "$TMP/swap.out")" "bin/pass: admission-bash.sh went red on name.family"
t_has "…and the round trip says why" "$(cat "$TMP/swap.out")" "grammar bin:"
cp "$REG/surfaces.tsv" "$SW/standards/naming/surfaces.tsv"
t_eq "restored, the same copy is the tree's inputs, so the real-tree self-test covers it" "" "$(same_inputs "$SW")"
RT="$TMP/roundtrip"; mini "$RT"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "skill" { $5 = "Tracking-Standards" } { print }' "$REG/surfaces.tsv" > "$RT/standards/naming/surfaces.tsv"
_rto="$(sh "$RT/bin/lint-name.sh" --root "$RT" --self-test --rule name.surface-grammar 2>&1)"; _rtrc=$?
t_eq "an example that parse then render does not give back fails the self-test" "exit 1" "exit $_rtrc"
t_has "…naming the render" "$_rto" "grammar skill: render(parse(\`Tracking-Standards\`)) is \`tracking-standards\`"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "test" { $5 = "tests/drift/undeployed/test_install.py" } { print }' "$REG/surfaces.tsv" > "$RT/standards/naming/surfaces.tsv"
_rto="$(sh "$RT/bin/lint-name.sh" --root "$RT" --self-test --rule name.surface-grammar 2>&1)"
t_has "an example the grammar cannot parse fails it too, though --check accepts the name (D-14)" "$_rto" "grammar test: the example \`tests/drift/undeployed/test_install.py\` does not parse"
t_has "…though --check does accept that name" "$(sh "$LN" --check test tests/drift/undeployed/test_install.py 2>&1)" "no finding"
BG="$TMP/badgrammar"; mini "$BG"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "bin" { $2 = "<family>-<widget>.<ext>" } { print }' "$REG/surfaces.tsv" > "$BG/standards/naming/surfaces.tsv"
t_has "a renderer with a slot that is not a slot is a name.surface-grammar finding" \
  "$(sh "$BG/bin/lint-name.sh" --root "$BG" --check registry standards/naming 2>&1)" "[name.surface-grammar] surface:bin"

t_section "the six registers: controls, kinds, registers (harbor#950 PR 2)"
R2="$TMP/regs"; mini "$R2"
reg() { sh "$R2/bin/lint-name.sh" --root "$R2" --check registry standards/naming 2>&1; }
t_has "the copy of the real registry has no finding" "$(reg)" "no finding"
cell() { # <column> <value> → the finding text with that cell of the name.case control replaced
  awk -F'\t' -v c="$1" -v v="$2" 'BEGIN { OFS = "\t" } $1 == "name.case" { $c = v } { print }' "$REG/controls.tsv" > "$R2/standards/naming/controls.tsv"
  diff "$REG/controls.tsv" "$R2/standards/naming/controls.tsv" | grep -c '^>' >> "$TMP/cell.diffs"
  reg; cp "$REG/controls.tsv" "$R2/standards/naming/controls.tsv"
}
: > "$TMP/cell.diffs"
t_has "a mode outside the set" "$(cell 2 strict)" "mode \`strict\` is not shadow, warn or block"
t_has "a type that is not a control-type term" "$(cell 3 gadget)" "type \`gadget\` is not a control-type term"
t_has "an engine that is not in the tree" "$(cell 4 bin/nope.sh)" "engine \`bin/nope.sh\` is not in the tree"
t_has "a surface that is not a row of surfaces.tsv" "$(cell 5 nope)" "surface \`nope\` is not a row of surfaces.tsv"
t_has "a moment that is not a term" "$(cell 6 sometime)" "moment \`sometime\` is not a moment term"
t_has "a function that is not a term" "$(cell 7 beforehand)" "function \`beforehand\` is not a function term"
t_has "a stability outside the set" "$(cell 8 eternal)" "stability \`eternal\` is not experimental, stable or deprecated"
t_has "a successor that is not a control" "$(cell 9 name.nowhere)" "successor \`name.nowhere\` is not a control"
t_has "an owner that is not a family" "$(cell 10 widget)" "owner \`widget\` is not a registered family"
t_has "a red proof that is not in the tree" "$(cell 11 tests/nope.sh)" "red_proof \`tests/nope.sh\` is not in the tree"
t_eq "…and each of those edits changed exactly one row" 1 "$(sort -u "$TMP/cell.diffs" | tr '\n' ' ' | sed 's/ $//')"
t_eq "…and there were ten of them" 10 "$(grep -c . "$TMP/cell.diffs")"
t_has "a legacy mode spelling is read as warn, not refused" \
  "$(awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "name.case" { $2 = "advisory" } { print }' "$REG/controls.tsv" > "$R2/standards/naming/controls.tsv"; reg; cp "$REG/controls.tsv" "$R2/standards/naming/controls.tsv")" "no finding"
for _k in memory-store policy skill check; do
  grep -v "^$_k	" "$REG/kinds.tsv" > "$R2/standards/naming/kinds.tsv"
  t_has "a kind term with no kinds.tsv row is a finding: $_k" "$(reg)" "the kind term \`$_k\` has no row in kinds.tsv"
done
cp "$REG/kinds.tsv" "$R2/standards/naming/kinds.tsv"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "script" { $6 = "basement" } { print }' "$REG/kinds.tsv" > "$R2/standards/naming/kinds.tsv"
t_has "a kind whose layer is not a layer term is a finding" "$(reg)" "layer \`basement\` is not a layer term"
cp "$REG/kinds.tsv" "$R2/standards/naming/kinds.tsv"
for _t in lint admission check injection ci vale; do
  grep -v "^$_t	" "$REG/registers.tsv" > "$R2/standards/naming/registers.tsv"
  t_has "a control type with no register is a finding: $_t" "$(reg)" "has no \`$_t\` register"
done
cp "$REG/registers.tsv" "$R2/standards/naming/registers.tsv"
t_eq "memory-store is a kind, with its own folder" "memory-store/" "$(awk -F'\t' '$1 == "memory-store" { print $2 }' "$REG/kinds.tsv")"

t_section "registers.tsv lists every register file, and the lint reads its file list from it (harbor#950)"
t_eq "every standards/naming/*.tsv is named by a registers.tsv row" "" \
  "$(for _f in "$REG"/*.tsv; do awk -F'\t' -v b="${_f##*/}" '/^#/ || !h++ { next } $2 == b { f = 1 } END { if (!f) print b }' "$REG/registers.tsv"; done)"
t_eq "…renames, repo-kinds and dialects, which the lint used to list by hand, among them" "dialect=dialects.tsv rename=renames.tsv repo-kind=repo-kinds.tsv" \
  "$(awk -F'\t' '$1 == "rename" || $1 == "repo-kind" || $1 == "dialect" { print $1 "=" $2 }' "$REG/registers.tsv" | sort | tr '\n' ' ' | sed 's/ $//')"
t_eq "bin/lint-name.sh holds no hand-written file list" 0 "$(grep -c "^FILES='" "$LN")"
t_eq "the guard loop names exactly the files the judge has a handler for: a new handler cannot be left out of it" \
  "$(grep -o 'sh == "[a-z-]*\.tsv"' "$LN" | sed 's/^sh == "//; s/"$//' | LC_ALL=C sort -u | tr '\n' ' ')" \
  "$(sed -n 's/^for _f in \(.*\.tsv\); do$/\1/p' "$LN" | tr ' ' '\n' | LC_ALL=C sort -u | tr '\n' ' ')"
DL="$TMP/droprow"; mini "$DL"
dl() { sh "$DL/bin/lint-name.sh" --root "$DL" "$@" 2>&1; }
t_has "positive control: the copy's registry is clean" "$(dl --check registry standards/naming)" "no finding"
grep -v '^dialect	' "$REG/registers.tsv" > "$DL/standards/naming/registers.tsv"
t_eq "the cut removed exactly the dialect row" 1 "$(diff "$REG/registers.tsv" "$DL/standards/naming/registers.tsv" | grep -c '^<')"
t_has "a register file whose row is deleted is reported, not silently unread" "$(dl --check registry standards/naming)" \
  "[name.registry-shape] register-file:dialects.tsv — \`dialects.tsv\` is in the registry and registers.tsv has no row naming it"
t_has "…and by the whole-tree run" "$(dl)" "register-file:dialects.tsv"
t_exit "…as a block since its promotion (D-92), so the run exits 1" 1 sh "$DL/bin/lint-name.sh" --root "$DL" --check registry standards/naming
grep -v '^alias	' "$REG/registers.tsv" > "$DL/standards/naming/registers.tsv"
t_exit "a registers.tsv that stops naming a file the judge has a handler for is UNCHECKED, never clean" 3 sh "$DL/bin/lint-name.sh" --root "$DL" --check path docs/notes.md
t_has "…and says which file" "$(dl --check path docs/notes.md)" "registers.tsv has no row naming aliases.tsv"
cp "$REG/registers.tsv" "$DL/standards/naming/registers.tsv"
t_has "restored, the same copy is clean again" "$(dl --check registry standards/naming)" "no finding"
printf 'phantom\tphantom.tsv\t-\t-\ta row whose file is not there\n' >> "$DL/standards/naming/registers.tsv"
t_exit "a row naming a file that does not exist is UNCHECKED: the lint cannot read what the registry says it holds" 3 sh "$DL/bin/lint-name.sh" --root "$DL" --check path docs/notes.md
printf 'phantom\t../terms.tsv\t-\t-\ta file outside the registry\n' > "$TMP/phantom.row"
cp "$REG/registers.tsv" "$DL/standards/naming/registers.tsv"; cat "$TMP/phantom.row" >> "$DL/standards/naming/registers.tsv"
t_has "a row whose file is not a bare registry file name is a shape finding, and the path is not followed" "$(dl --check registry standards/naming)" \
  "[name.registry-shape] register:phantom — file \`../terms.tsv\` is not the name of a registry file"
cp "$REG/registers.tsv" "$DL/standards/naming/registers.tsv"
RO="$TMP/reorder"; mini "$RO"
awk 'BEGIN { FS = "\t" } /^#/ { print; next } !h++ { print; next } { r[++n] = $0 } END { for (i = n; i >= 1; i--) print r[i] }' "$REG/registers.tsv" > "$RO/standards/naming/registers.tsv"
t_eq "the reordered registers.tsv holds the same rows" "$(sort "$REG/registers.tsv")" "$(sort "$RO/standards/naming/registers.tsv")"
t_eq "…and its first row is no longer term" "no" "$(awk -F'\t' '/^#/ || !h++ { next } { print ($1 == "term") ? "yes" : "no"; exit }' "$RO/standards/naming/registers.tsv")"
t_has "valid but unusual: with the rows reversed (controls first, kinds before surfaces, terms last) the registry is still clean" \
  "$(sh "$RO/bin/lint-name.sh" --root "$RO" --check registry standards/naming 2>&1)" "no finding"
_ro="$(sh "$RO/bin/lint-name.sh" --root "$RO" 2>&1)"
t_has "…and the whole-tree run on that copy judged it" "$_ro" "lint-name:"
t_eq "…with no finding" "" "$(printf '%s\n' "$_ro" | grep -E 'WARN:|FAIL:')"
RC="$TMP/regcheck"; mini "$RC"   # the copy, not harbor's tree: a registry check reads the whole root
t_has "a register the lint was never written for is read once a row lists it: its bad row is judged" \
  "$(sh "$LN" --root "$RC" --check registry fixtures/naming/registry/fail/listed-register-bad-shape 2>&1)" "draft.tsv — line 7 has 3 columns, the header has 2"
t_has "…and a well-formed one is clean, with no edit to bin/lint-name.sh" \
  "$(sh "$LN" --root "$RC" --check registry fixtures/naming/registry/pass/new-register 2>&1)" "no finding"
UL="$TMP/unlisted"; mini "$UL"
cp "$REG/dialects.tsv" "$UL/standards/naming/ghost.tsv"   # a well-formed register file that no row names
_ulo="$(sh "$UL/bin/lint-name.sh" --root "$UL" --self-test --rule name.registry-shape 2>&1)"; _ulrc=$?
t_eq "a standards/naming/*.tsv with no registers.tsv row fails the self-test" "exit 1" "exit $_ulrc"
t_has "…naming the file" "$_ulo" "standards/naming holds a file registers.tsv has no row for: ghost.tsv"
rm "$UL/standards/naming/ghost.tsv"
t_eq "removed, the same copy is the tree's inputs, so the real-tree self-test covers it" "" "$(same_inputs "$UL")"
t_done
