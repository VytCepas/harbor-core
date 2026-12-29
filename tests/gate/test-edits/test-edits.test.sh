#!/usr/bin/env sh
# check-test-edits.sh (check gate.test-edits): a branch that deletes, skips or thins a test is a WARN naming the file and
# the shape; a rename, a non-test file and an untouched suite are silent; no repo or no base is exit 3, never a green.
. "$(dirname "$0")/../../lib/core.sh"; t_init
S="$T_ROOT/bin/check-test-edits.sh"
R="$T_TMP/repo"
g() { git -C "$R" "$@" >/dev/null 2>&1; }
run() { ( cd "$R" && sh "$S" "$@" 2>&1 ); }
code() { ( cd "$R" && sh "$S" "$@" >/dev/null 2>&1; echo "exit $?" ); }
fresh() { # a main with one shell suite, one pytest file and one non-test script; HEAD on a branch off it
  rm -rf "$R"; mkdir -p "$R/tests/a" "$R/src"
  g init -q -b main; g config user.email t@example.invalid; g config user.name t; g config commit.gpgsign false
  printf 't_eq "one" 1 1\nt_has "two" ab b\nt_eq "three" 3 3\n' > "$R/tests/a/a.test.sh"
  printf 'def test_x():\n    assert 1 == 1\n' > "$R/src/test_x.py"
  printf 'skip() { :; }\n' > "$R/src/tool.sh"
  g add -A; g commit -q -m base; g switch -q -c work
}
commit() { g add -A; g commit -q -m change; }

t_section "an untouched suite is silent and exit 0"
fresh; printf 'echo hi\n' >> "$R/src/tool.sh"; commit
t_eq "exit 0" "exit 0" "$(code main)"
t_has "says what it checked" "$(run main)" "[check:gate.test-edits] no test deleted, skipped or thinned"

t_section "a deleted test file is a WARN naming it"
fresh; g rm -q tests/a/a.test.sh; commit
t_eq "exit 1" "exit 1" "$(code main)"
t_has "names the file and the shape" "$(run main)" "WARN: [check:gate.test-edits] deleted tests/a/a.test.sh"
t_has "asks for the reason, not a revert only" "$(run main)" "say why in the PR body"

fresh; g switch -q main; mkdir -p "$R/tests/helpers"; printf 'x\n' > "$R/tests/helpers/fixture.sh"; commit; g switch -q -c work2
g rm -q tests/helpers/fixture.sh; commit
t_has "a file under tests/ counts by its directory alone" "$(run main)" "deleted tests/helpers/fixture.sh"

t_section "a moved test is a rename, not a delete"
fresh; mkdir -p "$R/tests/b"; g mv tests/a/a.test.sh tests/b/a.test.sh; commit
t_eq "exit 0" "exit 0" "$(code main)"

t_section "an added skip or focus in a test file is a WARN with the line"
fresh; printf 'import pytest\n@pytest.mark.skip(reason="flaky")\ndef test_y():\n    assert True\n' >> "$R/src/test_x.py"; commit
t_has "pytest skip" "$(run main)" "skipped src/test_x.py: adds: @pytest.mark.skip(reason=\"flaky\")"
fresh; mkdir -p "$R/web"; printf "it.only('x', () => { expect(1).toBe(1) })\n" > "$R/web/a.spec.ts"; commit
t_has "a focused it.only in a new spec file" "$(run main)" "skipped web/a.spec.ts: adds: it.only("
fresh; mkdir -p "$R/pkg"; printf 'func TestA(t *testing.T) { t.Skip("later") }\n' > "$R/pkg/a_test.go"; commit
t_has "go t.Skip" "$(run main)" "skipped pkg/a_test.go"

t_section "a skip marker quoted inside a string is data, not a skip"
fresh; printf 't_has "flags it" "$(run)" "@pytest.mark.skip"\necho '"'"'it.only(x)'"'"'\n' >> "$R/tests/a/a.test.sh"; commit
t_eq "a fixture quoting markers is silent" "exit 0" "$(code main)"

t_section "a skip-shaped word outside a test file is silent"
fresh; printf 'it.skip("not a test")\n' >> "$R/src/tool.sh"; commit
t_eq "exit 0" "exit 0" "$(code main)"

t_section "a test file losing more assertion lines than it gains is thinned"
fresh; printf 't_eq "one" 1 1\n' > "$R/tests/a/a.test.sh"; commit
t_has "counts both sides" "$(run main)" "thinned tests/a/a.test.sh: removes 2 assertion line(s), adds 0"
fresh; printf 't_eq "one" 1 1\nt_has "two" abc b\nt_eq "three" 3 3\n' > "$R/tests/a/a.test.sh"; commit
t_eq "an assertion rewritten in place is not thinning" "exit 0" "$(code main)"

t_section "review findings: names git quotes, renames, an apostrophe before a real skip"
fresh; printf "it.skip('x', () => {})\n" > "$R/tests/a/café.test.ts"; commit
t_has "a non-ASCII test name is read, not dropped as a quoted pathspec" "$(run main)" "skipped tests/a/café.test.ts"
fresh; printf "it.skip('y', () => {})\n" > "$R/tests/a/sp ace.test.ts"; commit
t_has "a name with a space is whole" "$(run main)" "skipped tests/a/sp ace.test.ts"
fresh; printf 'it.skip("old flaky", () => {})\nexpect(1)\nexpect(2)\nexpect(3)\n' > "$R/tests/a/old.spec.js"; g add -A; g commit -q -m more
g switch -q main; g merge -q --ff-only work 2>/dev/null || g reset -q --hard work; g switch -q -c moved
g mv tests/a/old.spec.js tests/a/moved.spec.js; commit
t_eq "a pure rename carries no new skip" "exit 0" "$(code main)"
fresh; printf 'it("a", () => {})\nexpect(1)\nexpect(2)\nexpect(3)\n%s\n' "$(seq 1 20 | tr '\n' ' ')" > "$R/tests/a/old.spec.js"; g add -A; g commit -q -m more
g switch -q main; g reset -q --hard work; g switch -q -c moved
g mv tests/a/old.spec.js tests/a/moved.spec.js; printf 'it("a", () => {})\nexpect(1)\n%s\n' "$(seq 1 20 | tr '\n' ' ')" > "$R/tests/a/moved.spec.js"; commit
t_has "a rename that drops assertions is thinned" "$(run main)" "thinned tests/a/moved.spec.js: removes 2 assertion line(s), adds 0"
fresh; printf 'it("doesn'"'"'t work", () => {}); it.skip("x", () => {})\n' > "$R/tests/a/q.spec.js"; commit
t_has "an apostrophe inside a double-quoted string does not hide a real skip" "$(run main)" "skipped tests/a/q.spec.js"

t_section "every skip shape the header names is caught, and a removed '-- assert' line is content"
fresh; mkdir -p "$R/py" "$R/web" "$R/rs" "$R/java"
printf 'import pytest\ndef test_a():\n    pytest.skip("later")\n' > "$R/py/test_a.py"
printf 'import unittest\n@unittest.skip("later")\nclass T(unittest.TestCase): pass\n' > "$R/py/test_b.py"
printf "xit('a', () => {})\nxdescribe('b', () => {})\nxtest('c', () => {})\n" > "$R/web/x.spec.js"
printf '#[test]\n#[ignore]\nfn a() {}\n' > "$R/rs/a_test.go"
printf '@Disabled\nvoid a() {}\n@Ignore\nvoid b() {}\n' > "$R/java/AThing.test.java"
commit; _all="$(run main)"
t_has "a bare pytest.skip(" "$_all" "adds: pytest.skip(\"later\")"
t_has "@unittest.skip" "$_all" "adds: @unittest.skip(\"later\")"
t_has "xit(" "$_all" "adds: xit('a'"
t_has "xdescribe(" "$_all" "adds: xdescribe('b'"
t_has "xtest(" "$_all" "adds: xtest('c'"
t_has "#[ignore]" "$_all" "adds: #[ignore]"
t_has "@Disabled" "$_all" "adds: @Disabled"
t_has "@Ignore" "$_all" "adds: @Ignore"
fresh; printf 'x\n-- assert a\n-- assert b\n-- assert c\n' > "$R/tests/a/q.sql.test.sh"; g add -A; g commit -q -m more
g switch -q main; g reset -q --hard work; g switch -q -c thin; printf 'x\n' > "$R/tests/a/q.sql.test.sh"; commit
t_has "removed lines that read '-- assert' are counted, not taken for a header" "$(run main)" "thinned tests/a/q.sql.test.sh: removes 3 assertion line(s)"

t_section "it cannot judge, it says so: exit 3, never a green"
fresh; g rm -q tests/a/a.test.sh; commit
mkdir -p "$T_TMP/shim"; printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = diff ] && { echo "fatal: planted" >&2; exit 128; }; done\nexec %s "$@"\n' "$(command -v git)" > "$T_TMP/shim/git"; chmod +x "$T_TMP/shim/git"
t_eq "a git diff that fails is exit 3, not a clean branch" "exit 3" "$(cd "$R" && PATH="$T_TMP/shim:$PATH" sh "$S" main >/dev/null 2>&1; echo "exit $?")"
t_has "...and says so" "$(cd "$R" && PATH="$T_TMP/shim:$PATH" sh "$S" main 2>&1)" "git diff failed"
fresh
t_eq "no such base" "exit 3" "$(code no-such-ref)"
t_has "…and names it" "$(run no-such-ref)" "no merge-base with no-such-ref"
mkdir -p "$T_TMP/plain"
t_eq "not a git work tree" "exit 3" "$(cd "$T_TMP/plain" && GIT_CEILING_DIRECTORIES="$T_TMP" sh "$S" >/dev/null 2>&1; echo "exit $?")"

t_section "the off switch and the usage"
fresh; g rm -q tests/a/a.test.sh; commit
t_eq "HARBOR_TEST_EDITS=off is silent, exit 0" "exit 0" "$(cd "$R" && HARBOR_TEST_EDITS=off sh "$S" main >/dev/null 2>&1; echo "exit $?")"
t_eq "an unknown flag is exit 2" "exit 2" "$(code --bogus)"

t_red check.gate-test-edits   # the falsifier controls.tsv names for it (harbor#1809)
t_done
