#!/usr/bin/env sh
# bin/lint-pr.sh (harbor#978): a PR's title, body and branch against the git naming standard.
# Every rule is born warn (D-64): a finding prints WARN with its rule id and the exit stays 0.
. "$(dirname "$0")/../../lib/core.sh"; t_init
GC="$T_ROOT/bin/lint-pr.sh"
LN="$T_ROOT/bin/lint-name.sh"
GOODBODY="$T_TMP/good.md"
{ printf '%s\n' '**What:** stop exit-127 in admission (#949).' '**Touches:** bin/admission-bash.sh.' \
    '**Breaks:** Nothing.' '**Tested:** suite 12/0.' '**BPN:** not needed.' '**Merge:** ready once CI is green.'; } > "$GOODBODY"
run() { sh "$GC" "$@" 2>&1; }
good() { run --title 'fix(admission): stop exit-127' --body-file "$GOODBODY" --branch 'fix/949-admission-missing-hook' "$@"; }

t_section "the commit and branch surfaces are checkable"
t_has "a person id is not a family" "$(sh "$LN" --check commit 'feat(PI-42): x' 2>&1)" "[name.commit]"
t_has "a family-scoped subject is clean" "$(sh "$LN" --check commit 'fix(admission): stop exit-127' 2>&1)" "0 failed, 0 warnings"
t_has "an unregistered type warns" "$(sh "$LN" --check commit 'wip(admission): x' 2>&1)" "[name.commit]"
t_has "a branch of <type>/<issue>-<slug> is clean" "$(sh "$LN" --check branch 'fix/949-admission-missing-hook' 2>&1)" "0 failed, 0 warnings"
t_eq "perf is a registered commit type" "0 failed, 0 warnings" "$(sh "$LN" --check commit 'perf(admission): x' 2>&1 | sed -n 's/^lint-name: [0-9]* ok, //p')"
t_has "a domain is a valid scope" "$(sh "$LN" --check commit 'feat(tracking): x' 2>&1)" "0 failed, 0 warnings"
t_has "an unregistered scope warns" "$(sh "$LN" --check commit 'fix(nosuchscope): x' 2>&1)" "not a registered domain"
t_has "a capitalised branch warns" "$(sh "$LN" --check branch 'Feature/foo' 2>&1)" "[name.branch]"

t_section "a PR that follows the standard is clean"
out="$(good)"; rc=$?
t_eq "exit 0" 0 "$rc"
t_has "no warning" "$out" "0 failed, 0 warnings"

t_section "a title that breaks it warns and names the rule"
out="$(run --title 'feat(PI-42): x' --body-file "$GOODBODY" --branch 'fix/949-admission-missing-hook')"; rc=$?
t_has "the rule id is named" "$out" "[name.commit]"
W="$T_TMP/warnroot"; mkdir -p "$W/standards" "$W/hooks"; cp -R "$T_ROOT/bin" "$W/bin"; cp -R "$T_ROOT/standards/naming" "$W/standards/naming"; cp "$T_ROOT/hooks/commit-msg" "$W/hooks/"
sed 's/^name.commit\t[a-z]*/name.commit\twarn/' "$T_ROOT/standards/naming/controls.tsv" > "$W/standards/naming/controls.tsv"
t_eq "warn mode exits 0" 0 "$(HARBOR_SCOPE_ROOT="$W" sh "$GC" --title 'feat(PI-42): x' >/dev/null 2>&1; echo $?)"
t_eq "a block-mode rule (controls.tsv today) exits 1" 1 "$rc"

t_section "a body that breaks it warns"
printf '%s\n' '**What:** x (#949).' 'Co-Authored-By: Claude <noreply@anthropic.com>' > "$T_TMP/ai.md"
t_has "an AI trailer names its rule" "$(run --title 'fix(admission): x' --body-file "$T_TMP/ai.md" --branch 'fix/949-x')" "[lint.pr-no-ai-attribution]"
sed '/Tested/d' "$GOODBODY" > "$T_TMP/short.md"
out="$(run --title 'fix(admission): x' --body-file "$T_TMP/short.md" --branch 'fix/949-x')"
t_has "a missing labelled line names its rule" "$out" "[lint.pr-body-shape]"
t_has "and says which line" "$out" "Tested"
sed 's/#949//' "$GOODBODY" > "$T_TMP/noref.md"
t_has "a body with no #<n> warns" "$(run --title 'fix(admission): x' --body-file "$T_TMP/noref.md" --branch 'fix/949-x')" "[lint.pr-issue-link]"

t_section "a branch that breaks it warns"
t_has "a bad branch names its rule" "$(run --title 'fix(admission): x' --body-file "$GOODBODY" --branch 'Feature/foo')" "[name.branch]"

t_section "a scaffolded repo's own title and branch form wins there (harbor#1706)"
SC="$T_TMP/scaffold"; mkdir -p "$SC/.agents" "$T_TMP/bare"; echo 'project_key: PI' > "$SC/.agents/config.yaml"
git -C "$SC" init -q; git -C "$T_TMP/bare" init -q
there() { ( cd "$1" && sh "$GC" --title "$2" --branch "$3" 2>&1 ); }
t_has "the keyed form is clean" "$(there "$SC" 'feat(PI-42): x' 'feat/PI-42-one-path')" "0 failed, 0 warnings"
t_has "the no-issue form is clean" "$(there "$SC" 'chore: x' 'chore/pre-push-lint-only')" "0 failed, 0 warnings"
t_has "Harbor's own form is still clean there" "$(there "$SC" 'fix(admission): x' 'fix/949-x')" "0 failed, 0 warnings"
t_has "a type the repo's CI refuses is not" "$(there "$SC" 'wip(PI-42): x' 'fix/949-x')" "[name.commit]"
t_has "a branch its push hook refuses is not" "$(there "$SC" 'chore: x' 'Feature/foo')" "[name.branch]"
t_has "a repo with no marker gets Harbor's form" "$(there "$T_TMP/bare" 'feat(PI-42): x' 'fix/949-x')" "[name.commit]"
t_has "a keyed title on a branch with no key is flagged: its CI refuses the pair" "$(there "$SC" 'feat(PI-42): x' 'feat/slug')" "[name.branch]"
t_has "so is another issue's key" "$(there "$SC" 'feat(PI-42): x' 'feat/PI-99-y')" "[name.branch]"
t_has "so is a keyed branch under a title with none" "$(there "$SC" 'feat: x' 'feat/PI-42-y')" "[name.commit]"
for _opt in 'scope: user' 'context: ambient' "scope:$(printf '\t')user" '"scope" : "user"  # why'; do
  printf '%s\n' 'project_key: PI' "$_opt" > "$SC/.agents/config.yaml"
  t_has "one that opted out ($_opt) gets Harbor's form" "$(there "$SC" 'feat(PI-42): x' 'fix/949-x')" "[name.commit]"
done

mv "$SC/.agents/config.yaml" "$T_TMP/real.yaml"; echo 'project_key: PI' > "$T_TMP/real.yaml"; ln -s "$T_TMP/real.yaml" "$SC/.agents/config.yaml"
t_has "a symlinked marker is no marker (contracts/marker.md)" "$(there "$SC" 'feat(PI-42): x' 'fix/949-x')" "[name.commit]"
rm -f "$SC/.agents/config.yaml"; echo 'project_key: PI' > "$SC/.agents/config.yaml"
t_eq "a legacy bracket title is one finding, not two" 1 "$(there "$SC" '[PI-42][feat] x' 'feat/PI-42-y' | grep -c 'FAIL: \[')"

t_section "only a block rule fails the run"
B="$T_TMP/blockroot"; mkdir -p "$B/standards" "$B/hooks"; cp -R "$T_ROOT/bin" "$B/bin"; cp -R "$T_ROOT/standards/naming" "$B/standards/naming"; cp "$T_ROOT/hooks/commit-msg" "$B/hooks/"
sed 's/^name.commit\t[a-z]*/name.commit\tblock/' "$T_ROOT/standards/naming/controls.tsv" > "$B/standards/naming/controls.tsv"
out="$(HARBOR_SCOPE_ROOT="$B" sh "$GC" --title 'feat(PI-42): x' 2>&1)"; rc=$?
t_eq "a block rule exits 1" 1 "$rc"
t_has "and prints FAIL with its id" "$out" "FAIL: [name.commit]"

t_section "the Touches line is judged against the diff (harbor#1847)"
FX="$T_ROOT/fixtures/lint-pr"
t_has "a body copied from another PR is flagged against its own files" "$(run --body-file "$FX/copied-body.md" --files "$FX/other-files.txt")" "[lint.pr-touches-diff]"
t_has "the same body against the PR it describes is clean" "$(run --body-file "$FX/copied-body.md" --files "$FX/own-files.txt")" "0 failed, 0 warnings"
mkdir -p "$T_TMP"; : > "$T_TMP/empty.txt"
printf '%s\n' bin/gate-push.sh bin/lint-pr.sh skills/doc-atlas/SKILL.md > "$T_TMP/files.txt"
touches() { sed "s|^\*\*Touches:\*\* .*|**Touches:** $1|" "$GOODBODY" > "$T_TMP/t.md"; run --body-file "$T_TMP/t.md" --files "${2:-$T_TMP/files.txt}"; }
t_has "a path that is not in the diff is flagged" "$(touches 'bin/admission-bash.sh.')" "[lint.pr-touches-diff]"
t_has "prose with no path is not judged" "$(touches 'the harness.')" "0 failed, 0 warnings"
t_has "a brace group expands" "$(touches 'skills/{agent-routing,doc-atlas}/SKILL.md.')" "0 failed, 0 warnings"
t_has "a glob matches" "$(touches 'bin/lint-*.')" "0 failed, 0 warnings"
t_has "a directory covers its files" "$(touches 'skills/ (prose).')" "0 failed, 0 warnings"
t_has "a prefix without its extension matches (bin/lint-pr is bin/lint-pr.sh)" "$(touches 'bin/lint-pr, prose.')" "0 failed, 0 warnings"
t_has "a name that starts mid-word does not match (push.sh is not gate-push.sh)" "$(touches 'push.sh.')" "[lint.pr-touches-diff]"
t_has "a word that starts with a wildcard is not judged" "$(touches '*.md, **/*.sh, {gate-push,none}.sh.')" "0 failed, 0 warnings"
t_has "a near-miss that stops inside a name does not match" "$(touches 'bin/gate-pus, bin/gate.')" "[lint.pr-touches-diff]"
t_has "a version number is not a path, so it is not judged" "$(touches 'bump to 0.10.1.')" "0 failed, 0 warnings"
t_has "a bare file name matches its path" "$(touches 'gate-push.sh, ten suites.')" "0 failed, 0 warnings"
t_has "backticks and :line are shed" "$(touches '`bin/lint-pr.sh:84`, prose.')" "0 failed, 0 warnings"
t_has "one hit among misses is enough" "$(touches 'bin/none.sh, bin/gate-push.sh.')" "0 failed, 0 warnings"
t_has "the list may come on stdin" "$(run --body-file "$T_TMP/t.md" --files - < "$T_TMP/files.txt")" "0 failed, 0 warnings"
t_has "an empty list is a failed lookup, not judged" "$(touches 'bin/none.sh.' "$T_TMP/empty.txt")" "0 failed, 0 warnings"
t_exit "a files list that is not there" 2 sh "$GC" --body-file "$GOODBODY" --files "$T_TMP/none.txt"

t_section "the Tested line must carry evidence (harbor#1847)"
tested() { sed "s|^\*\*Tested:\*\* .*|**Tested:** $1|" "$GOODBODY" > "$T_TMP/q.md"; run --body-file "$T_TMP/q.md"; }
t_has "the TESTS_LINE placeholder is flagged" "$(tested 'TESTS_LINE')" "[lint.pr-tested-evidence]"
t_has "prose with no evidence is flagged" "$(tested 'suite green.')" "[lint.pr-tested-evidence]"
t_has "a count is evidence" "$(tested 'selftest 108 passed.')" "0 failed, 0 warnings"
t_has "a link is evidence" "$(tested 'https://example.test/runs/latest.')" "0 failed, 0 warnings"
t_has "a red-first statement is evidence" "$(tested 'red before the fix, green after.')" "0 failed, 0 warnings"
t_has "red inside a word is not evidence" "$(tested 'covered the cases.')" "[lint.pr-tested-evidence]"
t_has "an issue reference is not a count" "$(tested 'TODO (#1847), see #1847.')" "[lint.pr-tested-evidence]"
t_has "a hash name and a date are not counts" "$(tested 'sha256 on 2026-12-21.')" "[lint.pr-tested-evidence]"
printf '%s\n' '**What:** x (#949).' '**Touches:** bin/a.sh.' '**Breaks:** Nothing.' '**Tested:** TESTS_LINE' '**BPN:** none.' '**Merge:** ready after 3 reviews.' > "$T_TMP/stop.md"
t_has "the Tested section stops at the next label" "$(run --body-file "$T_TMP/stop.md")" "[lint.pr-tested-evidence]"
t_has "a mutation statement is evidence" "$(tested 'twelve mutants, each caught.')" "0 failed, 0 warnings"
printf '%s\n' '**What:** x (#949).' '**Touches:** bin/a.sh.' '**Breaks:** Nothing.' '**Tested:**' '- 30 of 30 pass.' '**BPN:** none.' '**Merge:** ready.' > "$T_TMP/list.md"
t_hasnt "a Tested list below the label counts" "$(run --body-file "$T_TMP/list.md")" "lint.pr-tested-evidence"

t_section "usage"
t_exit "no arguments" 2 sh "$GC"
t_exit "an unknown flag" 2 sh "$GC" --nope
t_exit "a body file that is not there" 2 sh "$GC" --title t --body-file "$T_TMP/none.md" --branch b
t_exit "--help" 0 sh "$GC" --help
t_red lint.pr-body-shape lint.pr-issue-link lint.pr-no-ai-attribution   # the falsifier this suite names for them (harbor#1422)
t_red lint.pr-touches-diff lint.pr-tested-evidence   # the new rules' falsifier is the sections above (harbor#1847)
t_red lint.pr-body-shape lint.pr-issue-link lint.pr-no-ai-attribution   # bin/lint-pr.sh runs outside the conventions linter, so its rules log here (harbor#1422)
t_done
