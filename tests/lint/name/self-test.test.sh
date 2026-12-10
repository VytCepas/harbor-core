#!/usr/bin/env sh
# lint-conventions.sh (harbor#3), part: bin/lint-name.sh, the naming registry's own lint (harbor#950): the self-test goes red on a mutated renderer, an uncovered rule and an uncovered surface, and --rule narrows it.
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

t_section "a mutated renderer goes red: the self-test fails when name.case stops judging"
M="$TMP/mutant"; mini "$M"
sed 's|if (seg ~ /\[A-Z\]/) emit("name.case"|if (0) emit("name.case"|' "$LN" > "$M/bin/lint-name.sh"
t_eq "the mutation changed exactly one line" 1 "$(diff "$LN" "$M/bin/lint-name.sh" | grep -c '^>')"
_mo="$(sh "$M/bin/lint-name.sh" --self-test --rule name.case 2>&1)"; _morc=$?
t_eq "the mutant's self-test exits 1" "exit 1" "exit $_morc"
t_has "…naming the fail fixture that stayed green" "$_mo" "did not go red on name.case"
t_has "…and the rule that never went red" "$_mo" "never went red in this self-test: name.case"
cp "$LN" "$M/bin/lint-name.sh"
t_eq "the unmutated copy is the tree's inputs, so the real-tree self-test above covers it" "" "$(same_inputs "$M")"
t_eq "the limited self-test of the unmutated copy passes" "exit 0" "exit $(sh "$M/bin/lint-name.sh" --self-test --rule name.case > /dev/null 2>&1; echo $?)"

t_section "--self-test --rule limits the run to the named rules (harbor#667)"
_lo="$(sh "$M/bin/lint-name.sh" --self-test --rule name.case 2>&1)"
t_has "the limited run says it is limited" "$_lo" "limited to --rule name.case"
t_has "…and its coverage line says selected, not every rule" "$_lo" "every selected rule went red at least once (1 rules; limited to --rule)"
t_hasnt "…so it never claims the full census" "$_lo" "every rule in controls.tsv went red at least once"
# the mutant of name.case is invisible to a run limited to another rule: the flag really narrows what is judged
sed 's|if (seg ~ /\[A-Z\]/) emit("name.case"|if (0) emit("name.case"|' "$LN" > "$M/bin/lint-name.sh"
t_eq "a mutant of name.case passes a run limited to name.separator" "exit 0" "exit $(sh "$M/bin/lint-name.sh" --self-test --rule name.separator > /dev/null 2>&1; echo $?)"
t_eq "…and fails a run limited to name.case" "exit 1" "exit $(sh "$M/bin/lint-name.sh" --self-test --rule name.case > /dev/null 2>&1; echo $?)"
t_has "same_inputs can fail: it names a copy whose lint is the mutant" "$(same_inputs "$M")" "lint-name.sh"
cp "$LN" "$M/bin/lint-name.sh"
t_exit "a rule id that is not a lint-name rule is a usage error" 2 sh "$LN" --self-test --rule name.no-such-rule
t_exit "--rule without --self-test is a usage error" 2 sh "$LN" --rule name.case
t_exit "--rule with no id is a usage error" 2 sh "$LN" --self-test --rule

t_section "the self-test refuses a declared surface no fixture turns red (21 of 57 pairs, harbor#950)"
P="$TMP/pair"; mini "$P"
grep -v '^docs/Reports	' "$P/fixtures/naming/directory/fail/expect.tsv" > "$TMP/dir.fail"
mv "$TMP/dir.fail" "$P/fixtures/naming/directory/fail/expect.tsv"
t_eq "the cut removed exactly the one name.case row on directory" 1 \
  "$(diff "$T_ROOT/fixtures/naming/directory/fail/expect.tsv" "$P/fixtures/naming/directory/fail/expect.tsv" | grep -c '^<')"
_po="$(sh "$P/bin/lint-name.sh" --root "$P" --self-test --rule name.case 2>&1)"; _porc=$?
t_eq "a rule red on four of its five surfaces fails the self-test" "exit 1" "exit $_porc"
t_has "…naming the pair" "$_po" "a declared surface never went red: name.case on directory"
t_hasnt "…while the rule itself still went red somewhere" "$_po" "never went red in this self-test: name.case"
cp "$T_ROOT/fixtures/naming/directory/fail/expect.tsv" "$P/fixtures/naming/directory/fail/expect.tsv"
t_eq "the uncut copy is the tree's inputs, so the real-tree self-test above covers it" "" "$(same_inputs "$P")"

t_section "the three new surfaces are held by the self-test: delete their fail fixtures and it goes red"
GD="$TMP/gone"; mini "$GD"
rm -rf "$GD/fixtures/naming/case/fail" "$GD/fixtures/naming/path.test/fail" "$GD/fixtures/naming/repo-kind/fail"
_gdo="$(sh "$GD/bin/lint-name.sh" --root "$GD" --self-test --rule name.case --rule name.test-path --rule name.repo-kind 2>&1)"; _gdrc=$?
t_eq "with the fail fixtures of case, path.test and repo-kind gone, --self-test exits 1" "exit 1" "exit $_gdrc"
t_has "…naming case" "$_gdo" "a declared surface never went red: "
t_has "…the case pair" "$_gdo" "name.case on case"
t_has "…the path.test pair" "$_gdo" "name.test-path on path.test"
t_has "…the repo-kind pair" "$_gdo" "name.repo-kind on repo-kind"
t_has "…and the rule that never went red at all" "$_gdo" "never went red in this self-test: name.repo-kind"
cp -R "$T_ROOT/fixtures/naming/case/fail" "$GD/fixtures/naming/case/fail"; cp -R "$T_ROOT/fixtures/naming/path.test/fail" "$GD/fixtures/naming/path.test/fail"; cp -R "$T_ROOT/fixtures/naming/repo-kind/fail" "$GD/fixtures/naming/repo-kind/fail"
t_eq "restored, the same copy is the tree's inputs, so the real-tree self-test covers it" "" "$(same_inputs "$GD")"
VW="$TMP/views"; mini "$VW"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "case" { $7 = "path.test" } { print }' "$REG/surfaces.tsv" > "$VW/standards/naming/surfaces.tsv"
t_has "a view of a view is a shape finding" "$(sh "$VW/bin/lint-name.sh" --root "$VW" --check registry standards/naming 2>&1)" "view \`path.test\` is itself a view"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "case" { $7 = "path:name.nope" } { print }' "$REG/surfaces.tsv" > "$VW/standards/naming/surfaces.tsv"
t_has "a view rule that is not a control is one too" "$(sh "$VW/bin/lint-name.sh" --root "$VW" --check registry standards/naming 2>&1)" "view rule \`name.nope\` is not a row of controls.tsv"
cp "$REG/surfaces.tsv" "$VW/standards/naming/surfaces.tsv"   # the copy, not harbor's tree: a registry check reads the whole root
t_has "…and a view whose surface is not a row" "$(sh "$LN" --root "$VW" --check registry fixtures/naming/registry/fail/surface-bad-view 2>&1)" "view \`no-such-surface\` is not a row of surfaces.tsv"
t_done
