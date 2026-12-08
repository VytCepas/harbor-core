#!/usr/bin/env sh
# lint-conventions.sh (harbor#3), part: bin/lint-name.sh, the naming registry's own lint (harbor#950): a rule with no fixture, the modes, the case and path.test views, and the census of control ids (D-62).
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

t_section "the self-test refuses a rule with no fail fixture"
U="$TMP/uncovered"; mini "$U"
printf 'name.ghost-rule\twarn\tlint\tbin/lint-name.sh\tpath\tci\tdetective\texperimental\t-\tstandard\t-\t-\ta rule no fixture exercises\n' >> "$U/standards/naming/controls.tsv"
_uo="$(sh "$U/bin/lint-name.sh" --self-test --rule name.ghost-rule 2>&1)"; _uorc=$?
t_eq "an uncovered rule fails the self-test" "exit 1" "exit $_uorc"
t_has "…and is named" "$_uo" "never went red in this self-test: name.ghost-rule"

t_section "mode (D-29, D-64): shadow records, warn prints, advisory is an alias of warn"
W="$TMP/mode"; mini "$W"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "name.case" { $2 = "shadow" } $1 == "name.separator" { $2 = "advisory" } { print }' \
  "$W/standards/naming/controls.tsv" > "$TMP/rules.mode"; mv "$TMP/rules.mode" "$W/standards/naming/controls.tsv"
_wr="$TMP/mode.red"; : > "$_wr"
_wo="$(LINT_REDLOG="$_wr" sh "$W/bin/lint-name.sh" --root "$W" --check path docs/Bad_Name.md 2>&1)"; _worc=$?
t_eq "a shadow finding does not fail the run" "exit 0" "exit $_worc"
t_hasnt "…and is not printed" "$_wo" "[name.case]"
t_has "…but is counted" "$_wo" "1 shadow finding(s) recorded"
t_has "…and is red in LINT_REDLOG under its own id" "$(cat "$_wr")" "name.case"
t_has "an advisory row prints as warn" "$_wo" "WARN: [name.separator] docs/Bad_Name.md"
t_hasnt "…and is not a control-shape finding" "$(sh "$W/bin/lint-name.sh" --root "$W" --check registry standards/naming 2>&1)" "is not shadow, warn or block"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "name.case" { $2 = "strict" } { print }' "$W/standards/naming/controls.tsv" > "$TMP/rules.mode"
mv "$TMP/rules.mode" "$W/standards/naming/controls.tsv"
t_has "a mode outside the closed set is a control-shape finding" \
  "$(sh "$W/bin/lint-name.sh" --root "$W" --check registry standards/naming 2>&1)" "mode \`strict\` is not shadow, warn or block"
t_eq "harbor's controls.tsv uses no legacy mode word" "" "$(awk -F'\t' '/^#/ || !h++ { next } $2 != "shadow" && $2 != "warn" && $2 != "block"' "$REG/controls.tsv")"

t_section "case is path judged for name.case alone, so a path that breaks another rule is green on it"
t_has "an uppercase path is a name.case finding" "$(sh "$LN" --check case docs/Notes.md 2>&1)" "[name.case] docs/Notes.md"
t_has "…and so is an uppercase directory" "$(sh "$LN" --check case Docs/notes.md 2>&1)" "[name.case] Docs"
t_has "a lowercase path with a separator the standard refuses: green on case" "$(sh "$LN" --check case docs/my_notes.md 2>&1)" "no finding"
t_has "…and red on path, where the separator rule judges it" "$(sh "$LN" --check path docs/my_notes.md 2>&1)" "[name.separator] docs/my_notes.md"
t_has "a legacy alias in a lowercase path: green on case" "$(sh "$LN" --check case docs/golden-log-export.md 2>&1)" "no finding"
t_has "…and red on path" "$(sh "$LN" --check path docs/golden-log-export.md 2>&1)" "[name.alias] docs/golden-log-export.md"
t_has "a UK spelling in a path is an alias finding that names the US word (D-16)" "$(sh "$LN" --check path docs/colour-guide.md 2>&1)" '[name.alias] docs/colour-guide.md — `colour` is a UK spelling: write `color`'
t_has "…and its US spelling is green" "$(sh "$LN" --check path docs/color-guide.md 2>&1)" "no finding"
for _n in README.md LICENSE CHANGELOG.md SKILL.md .github/ISSUE_TEMPLATE/bug.md CLAUDE.md.tmpl; do
  t_has "a name a tool requires in capitals stays green: $_n" "$(sh "$LN" --check case "$_n" 2>&1)" "no finding"
done
_cr="$TMP/case.red"; : > "$_cr"; LINT_REDLOG="$_cr" sh "$LN" --check case docs/Notes_X.md > /dev/null 2>&1
t_eq "LINT_REDLOG records name.case alone for a path that breaks two rules" "name.case" "$(sort -u "$_cr" | tr '\n' ' ' | sed 's/ $//')"
CB="$TMP/caseblock"; mini "$CB"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "name.case" || $1 == "name.separator" { $2 = "block" } { print }' "$REG/controls.tsv" > "$CB/standards/naming/controls.tsv"
t_exit "with both rules at block, an uppercase path fails case" 1 sh "$CB/bin/lint-name.sh" --root "$CB" --check case docs/Notes.md
t_exit "…and a separator problem does not: the view reports name.case alone" 0 sh "$CB/bin/lint-name.sh" --root "$CB" --check case docs/my_notes.md
t_exit "…while path fails on that separator" 1 sh "$CB/bin/lint-name.sh" --root "$CB" --check path docs/my_notes.md

t_section "path.test is the test surface under its second name"
for _n in tests/lint/conventions/conventions.test.sh tests/admission/bash-test.sh tests/admission/baseline/b6.test.sh tests/admission/bash/destroy.test.v2.sh tests/admission/bash/destroy.test.sh tests/drift/undeployed/test_reconcile.py tests/README.md; do
  t_eq "the findings on $_n are the test surface's" "$(sh "$LN" --check test "$_n" 2>&1 | grep -E '^  (WARN|FAIL|ok)' | sed 's/path\.test tests/X tests/; s/test tests/X tests/')" \
    "$(sh "$LN" --check path.test "$_n" 2>&1 | grep -E '^  (WARN|FAIL|ok)' | sed 's/path\.test tests/X tests/; s/test tests/X tests/')"
done
t_has "a test file with a dot outside its extension chain is a name.test-path finding" "$(sh "$LN" --check path.test tests/floor/floor.b6-test.sh 2>&1)" "[name.test-path] tests/floor/floor.b6-test.sh"
t_has "a good test path is not" "$(sh "$LN" --check path.test tests/admission/bash/destroy.test.sh 2>&1)" "no finding"
t_has "a bare test name is read under tests/, as the test surface reads it" "$(sh "$LN" --check path.test admission/bash/destroy.test.sh 2>&1)" "no finding"

t_section "an id the tree carries and controls.tsv lacks is red, for each census (D-62)"
CN="$TMP/census"; mini "$CN"; mkdir -p "$CN/context-rules" "$CN/contracts" "$CN/docs/reference"
cp "$T_ROOT"/bin/admission-*.sh "$T_ROOT"/bin/library-admission.sh "$CN/bin/"; cp "$T_ROOT/bin/lint-conventions.sh" "$CN/bin/"; cp "$T_ROOT/docs/reference/checks.md" "$CN/docs/reference/"
cp "$T_ROOT/contracts/required-checks.tsv" "$CN/contracts/"; cp -R "$T_ROOT"/context-rules/. "$CN/context-rules/"
mkdir -p "$CN/hooks"; cp "$T_ROOT/hooks/pre-commit" "$T_ROOT/hooks/pre-push" "$T_ROOT/hooks/commit-msg" "$CN/hooks/"   # the hook census (harbor#1422)
cp "$T_ROOT/bin/access-desktop-helper.swift" "$T_ROOT/bin/access-desktop-mcp.ts" "$CN/bin/"   # the stamp census (harbor#1599)
cn() { sh "$CN/bin/lint-name.sh" --root "$CN" --check registry standards/naming 2>&1; }
t_has "the real guards, checks, packs and rules are all registered: no finding" "$(cn)" "no finding"
grep -v '^admission\.' "$REG/controls.tsv" > "$CN/standards/naming/controls.tsv"
t_eq "…and the census found the guard rules: with no admission row it reports each of them" yes \
  "$([ "$(cn | grep -c 'name.control-unregistered\] admission:')" -gt 50 ] && echo yes || echo no)"
cp "$REG/controls.tsv" "$CN/standards/naming/controls.tsv"
cp "$CN/bin/admission-bash.sh" "$TMP/guard-bash.keep"
printf '\nhit x && floor_block bash "a ghost refusal" ghost-refusal.flat\n' >> "$CN/bin/admission-bash.sh"
t_has "an admission refusal with no row is red" "$(cn)" "[name.control-unregistered] admission:bash:ghost-refusal"
cp "$TMP/guard-bash.keep" "$CN/bin/admission-bash.sh"
printf '\nrule_ZZ() {\nrule "lint.ghost-rule a rule no row holds"\n}\n' >> "$CN/bin/lint-conventions.sh"
t_has "a lint-conventions rule with no row is red" "$(cn)" "[name.control-unregistered] lint:lint.ghost-rule"
cp "$T_ROOT/bin/lint-conventions.sh" "$CN/bin/lint-conventions.sh"
awk '/^## Register/ { print; getline; print; getline; print; print "| `ghost-check` | nothing | never | none | a check no row holds |"; next } { print }' "$T_ROOT/docs/reference/checks.md" > "$CN/docs/reference/checks.md"
t_has "a check in docs/reference/checks.md with no row is red" "$(cn)" "[name.control-unregistered] check:ghost-check"
cp "$T_ROOT/docs/reference/checks.md" "$CN/docs/reference/checks.md"
printf -- '---\nevent: SessionStart\nwhen: always\n---\nbody\n' > "$CN/context-rules/user/ghost-pack.md"
t_has "a rule with no row is red, its id derived from the file name (harbor#1010)" "$(cn)" "[name.control-unregistered] injection:ghost-pack"
rm "$CN/context-rules/user/ghost-pack.md"
printf 'VytCepas/harbor\tghost gate\n' >> "$CN/contracts/required-checks.tsv"
t_has "a required CI check with no row is red" "$(cn)" "[name.control-unregistered] ci:ghost gate"
cp "$T_ROOT/contracts/required-checks.tsv" "$CN/contracts/required-checks.tsv"
printf '# control: git.ghost-hook a rule no row holds\n' >> "$CN/hooks/pre-push"
t_has "a hook rule with no row is red (harbor#1422)" "$(cn)" "[name.control-unregistered] hook:git.ghost-hook"
cp "$T_ROOT/hooks/pre-push" "$CN/hooks/pre-push"
printf '  throw Fail(msg: "[desktop:ghost-gate] refused")\n' >> "$CN/bin/access-desktop-helper.swift"
t_has "a stamped desktop refusal with no row is red (harbor#1599)" "$(cn)" "[name.control-unregistered] admission:desktop:ghost-gate"
cp "$T_ROOT/bin/access-desktop-helper.swift" "$CN/bin/access-desktop-helper.swift"
t_has "and the clean copy is clean again" "$(cn)" "no finding"
for _src in 'guard-rules:bin/admission-\*.sh' 'checks-table:docs/reference/checks.md' 'inject-ids:context-rules' 'lint-rules:bin/lint-conventions.sh' 'required-checks:contracts/required-checks.tsv' 'hook-rules:hooks/pre-commit,hooks/pre-push,hooks/commit-msg' 'stamp-rules:bin/access-desktop-helper.swift,bin/access-desktop-mcp.ts'; do
  _bad="${_src%%:*}:zz-missing"
  sed "s#$_src#$_bad#" "$REG/registers.tsv" > "$CN/standards/naming/registers.tsv"
  t_has "a census whose source is missing fails loud: $_src" "$(cn)" "found no id: its source is missing or empty"
done
cp "$REG/registers.tsv" "$CN/standards/naming/registers.tsv"
for _m in 'admission.pipe-to-shell' 'access.desktop-hard-deny' 'check.fleet-snapshot' 'context.subagent-contract' 'ci.public-ci'; do
  if grep -q "^$_m	" "$REG/controls.tsv"; then
    grep -v "^$_m	" "$REG/controls.tsv" > "$CN/standards/naming/controls.tsv"
    t_has "removing the row $_m turns the census red" "$(cn)" "[name.control-unregistered]"
    cp "$REG/controls.tsv" "$CN/standards/naming/controls.tsv"
  else t_eq "the row $_m exists in controls.tsv" present absent; fi
done
t_done
