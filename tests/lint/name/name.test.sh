#!/usr/bin/env sh
# lint-conventions.sh (harbor#3), part: N4 and bin/lint-name.sh, the naming registry's own lint (harbor#950).
# Its fixtures are fixtures/naming/; every red here is read from LINT_REDLOG or the lint's own output,
# never from the fixture text. The suite path is the harness's (C9 reads tests/lint/conventions/*.test.sh).
# Split for CI time (harbor#1706): self-test.test.sh, registers.test.sh and controls.test.sh hold the other sections.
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

t_section "--self-test: every fail fixture goes red and every pass stays green"
_red="$TMP/self.red"; : > "$_red"
_st="$(LINT_REDLOG="$_red" sh "$LN" --self-test 2>&1)"; _strc=$?
t_eq "--self-test exits 0 on the real registry and fixtures" "exit 0" "exit $_strc"
t_has "…and says every rule went red in this run" "$_st" "every rule in controls.tsv went red at least once"
t_has "…and on every surface each rule declares" "$_st" "every rule went red on every surface it declares"
t_hasnt "…and no fixture failed" "$_st" "  FAIL:"
_never=""
for _r in $(rules "$REG"); do grep -qx -- "$_r" "$_red" || _never="$_never $_r"; done
t_eq "every rule in controls.tsv is in the caller's LINT_REDLOG" "" "$_never"
t_eq "…and the red log holds nothing that is not a rule" "" "$(sort -u "$_red" | grep -vxF "$(rules "$REG")")"
t_has "…and the real-tree self-test says every register file has its row" "$_st" "has a registers.tsv row ("
# This suite stays every lint-name row's red_proof after the split (harbor#1706): the ids its moved sections logged, the
# self-test above watched go red, asserted line by line. t_red writes them only if the whole suite passes.
# shellcheck disable=SC2046 # one id per word, split on purpose
t_red $(sort -u "$_red")

t_section "--check case, path.test and repo-kind exit 0 or 1, never 2 (harbor#996 item 10, #961 items 3 and 6)"
okrc() { sh -c 'sh "$1" --check "$2" "$3" > /dev/null 2>&1; test $? -le 1' _ "$LN" "$1" "$2"; }   # <surface> <name>: exit 0 or 1
WL="README.md AGENTS.md CLAUDE.md justfile docs/"
t_exit "case: a path with a finding" 0 okrc case docs/Notes.md
t_exit "case: a clean path" 0 okrc case docs/notes.md
t_exit "path.test: a test path with a finding" 0 okrc path.test tests/lint/conventions/conventions.test.sh
t_exit "path.test: a clean test path" 0 okrc path.test tests/admission/bash/destroy.test.sh
t_exit "repo-kind: a repo that has everything" 0 okrc repo-kind "$(mkrk whole workload $WL)"
t_exit "repo-kind: a repo that lacks something" 0 okrc repo-kind "$(mkrk lacking workload README.md)"

t_section "repo-kind: --check <dir> reads the kind .agents/config.yaml declares, and the entries repo-kinds.tsv requires of it"
t_has "a workload with every required entry is clean" "$(rk "$(mkrk whole workload $WL)")" "no finding"
t_has "…with optional entries and entries the kind does not list beside them (valid but unusual)" \
  "$(rk "$(mkrk extras workload $WL bin/ src/ .github/ .gitignore build/ notes.txt)")" "no finding"
t_has "…and a double-quoted kind with a trailing comment" \
  "$(mkrk quoted workload $WL >/dev/null; printf 'repo-kind: "workload"  # standards/naming/repo-kinds.tsv\n' > "$RKD/quoted/.agents/config.yaml"; rk "$RKD/quoted")" "no finding"
t_has "…and a single-quoted one" \
  "$(mkrk single workload $WL >/dev/null; printf "repo-kind: 'workload'\n" > "$RKD/single/.agents/config.yaml"; rk "$RKD/single")" "no finding"
t_has "…and the kind line among other keys" \
  "$(mkrk keys workload $WL >/dev/null; printf 'context: repo\nscope: project\nrepo-kind: workload\n' > "$RKD/keys/.agents/config.yaml"; rk "$RKD/keys")" "no finding"
t_has "a control plane needs its longer list, and has it" "$(rk "$(mkrk plane control-plane README.md AGENTS.md CLAUDE.md LICENSE CHANGELOG.md justfile bin/ tests/ docs/)")" "no finding"
t_has "a required file that is missing is a name.repo-kind finding naming it" "$(rk "$(mkrk nofile workload AGENTS.md CLAUDE.md justfile docs/)")" "[name.repo-kind] repo-kind:$RKD/nofile:README.md"
t_has "a required directory that is missing is one too" "$(rk "$(mkrk nodir workload README.md AGENTS.md CLAUDE.md justfile)")" "repo-kind:$RKD/nodir:docs/"
t_has "…and it says what the kind carries" "$(rk "$RKD/nodir")" "a \`workload\` repo carries \`docs/\`"
t_has "a file where the kind wants a directory is a finding" "$(rk "$(mkrk docfile workload README.md AGENTS.md CLAUDE.md justfile docs)")" "\`docs/\` is a directory in a \`workload\` repo and this one has a file"
t_has "a directory where the kind wants a file is a finding" "$(rk "$(mkrk dirfile workload README.md AGENTS.md CLAUDE.md docs/ justfile/)")" "\`justfile\` is a file in a \`workload\` repo and this one has a directory"
t_has "a repo with no .agents/config.yaml declares no kind" "$(rk "$(mkrk nocfg '' $WL)")" "declares no repo-kind"
t_has "a config with no repo-kind line declares none" "$(mkrk noline '' $WL >/dev/null; printf 'context: repo\n' > "$RKD/noline/.agents/config.yaml"; rk "$RKD/noline")" "declares no repo-kind"
t_has "a kind that is not a row of repo-kinds.tsv is a finding" "$(rk "$(mkrk unknown monorepo $WL)")" "its kind \`monorepo\` is not a row of repo-kinds.tsv"
t_hasnt "…and an unknown kind is not also judged for entries" "$(rk "$RKD/unknown")" "carries"
t_has "a relative directory is read from --root" "$(sh "$LN" --root "$RKD" --registry "$REG" --check repo-kind whole 2>&1)" "no finding"
t_exit "a directory that is not there is usage, never clean" 2 sh "$LN" --check repo-kind "$RKD/nowhere"
t_exit "…and so is a file given for a directory" 2 sh "$LN" --check repo-kind "$RKD/whole/README.md"
t_eq "the red log carries name.repo-kind for a finding" "name.repo-kind" "$(: > "$TMP/rk.red"; LINT_REDLOG="$TMP/rk.red" sh "$LN" --check repo-kind "$RKD/nofile" > /dev/null 2>&1; sort -u "$TMP/rk.red")"
RB="$TMP/rkblock"; mini "$RB"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "name.repo-kind" { $2 = "block" } { print }' "$REG/controls.tsv" > "$RB/standards/naming/controls.tsv"
t_exit "at block, a missing entry fails the check" 1 sh "$RB/bin/lint-name.sh" --root "$RB" --check repo-kind "$RKD/nofile"
t_exit "…and a complete repo does not" 0 sh "$RB/bin/lint-name.sh" --root "$RB" --check repo-kind "$RKD/whole"
mkdir -p "$RB/.agents"; printf 'repo-kind: workload\n' > "$RB/.agents/config.yaml"
t_hasnt "never a tree scan: a tree whose own root is a workload missing its entries is not reported by the tree run" "$(sh "$RB/bin/lint-name.sh" --root "$RB" 2>&1)" "name.repo-kind"
t_hasnt "…nor by --changed" "$(git -C "$RB" init -q -b main 2>/dev/null; git -C "$RB" add -A >/dev/null 2>&1; git -C "$RB" -c user.email=t@example.invalid -c user.name=t commit -q -m base >/dev/null 2>&1; : > "$RB/New_Bad.md"; sh "$RB/bin/lint-name.sh" --root "$RB" --base main --changed 2>&1)" "name.repo-kind"
t_has "…while --check on that same root names what it lacks" "$(sh "$RB/bin/lint-name.sh" --root "$RB" --check repo-kind . 2>&1)" "a \`workload\` repo carries \`README.md\`"
RD="$TMP/rkdrop"; mini "$RD"
rd() { sh "$RD/bin/lint-name.sh" --root "$RD" --check repo-kind "$RKD/whole" 2>&1; }
t_has "positive control: the copy's registry names repo-kinds.tsv and judges a valid repo clean" "$(rd)" "no finding"
grep -v '^repo-kind	' "$REG/registers.tsv" > "$RD/standards/naming/registers.tsv"
t_eq "the cut removed exactly the repo-kind row" 1 "$(diff "$REG/registers.tsv" "$RD/standards/naming/registers.tsv" | grep -c '^<')"
t_exit "a registers.tsv that stops naming repo-kinds.tsv is UNCHECKED, never a verdict on the repo" 3 sh "$RD/bin/lint-name.sh" --root "$RD" --check repo-kind "$RKD/whole"
t_has "…and says which file" "$(rd)" "registers.tsv has no row naming repo-kinds.tsv"
t_hasnt "…and does not tell a valid repo its kind is unknown" "$(rd)" "is not a row of repo-kinds.tsv"
cp "$REG/registers.tsv" "$RD/standards/naming/registers.tsv"
t_has "restored, the same copy judges the same repo clean again" "$(rd)" "no finding"

t_section "name.test-path judges the family slot's boundary and the extension (main did)"
for _n in tests/admission-extra/helper.sh tests/admission.d/helper.sh tests/admission/bash/x.test.s-h tests/admission/bash/x.test.V2; do
  t_has "$_n is a name.test-path finding" "$(sh "$LN" --check test "$_n" 2>&1)" "[name.test-path]"
done
t_has "…and a good test path is not" "$(sh "$LN" --check test tests/admission/bash/x.test.sh 2>&1)" "no finding"

t_section "terms.tsv: depends_on, the level chain and the closed sets (D-57, D-60)"
t_eq "level and subsystem read as D-57: containment, and a family is not a subsystem" "yes" \
  "$(awk -F'\t' '$1 == "level" && $11 ~ /containment/ { a = 1 } $1 == "subsystem" && $11 ~ /is not one/ && $9 !~ /family/ { b = 1 } END { print (a && b) ? "yes" : "no" }' "$REG/terms.tsv")"
t_eq "there are seven levels, one chain" 7 "$(awk -F'\t' '$2 ~ /(^|,)level(,|$)/ { n++ } END { print n }' "$REG/terms.tsv")"
t_eq "event is a family; with pack (D-84), session (D-86) and agent (#1010), library (#961), member, hub and the log projection (#1278) there are 31" 31 "$(awk -F'\t' '$2 ~ /(^|,)family(,|$)/ { n++ } END { print n }' "$REG/terms.tsv")"
t_eq "obligation is a concept under the status family" status "$(awk -F'\t' '$1 == "obligation" { print $4 }' "$REG/terms.tsv")"
t_eq "core registers no workload system term: a workload's pack does, and the private overlay (harbor#950, D-85)" "" \
  "$(awk -F'\t' '$2 ~ /(^|,)system(,|$)/ && $1 != "fleet" && $1 != "memory-store" { print $1 }' "$REG/terms.tsv" | sort | tr '\n' ' ' | sed 's/ $//')"
t_eq "no control id of the modularity rules collides with a lint id" 0 "$(grep -c '^M[0-9]' "$REG/controls.tsv")"
t_eq "…the rules are module.* ids: D-60's five, layer-direction and module.graph-conform (harbor#996)" 7 "$(grep -c '^module\.' "$REG/controls.tsv")"

t_section "an alias warns until its remove_by date and blocks from it (harbor#968)"
AER="$TMP/aereg"; mkdir -p "$AER"; cp -R "$REG/." "$AER/"   # a register of its own with one fixture legacy row, whatever the real one retires
printf 'oldword\talerting\tlegacy\tglossary\t2026-11-15\ta fixture legacy row\n' >> "$AER/aliases.tsv"
_ae() { sh "$LN" --check registry "$AER" --root "$T_ROOT" --registry "$AER" --today "$1" 2>&1; echo "exit $?"; }
_aw="$(_ae 2026-11-02)"
t_has "within 14 days of 2026-11-15: a warning" "$_aw" "WARN: [name.alias-expired] alias:oldword"
t_has "…and the run exits 0" "$_aw" "exit 0"
_ab="$(_ae 2026-11-15)"
t_has "on 2026-11-15 itself: a block" "$_ab" "FAIL: [name.alias-expired] alias:oldword"
t_has "…and the run exits 1" "$_ab" "exit 1"

t_section "harbor's tree exits 0 with advisories only"
_tr="$(sh "$LN" 2>&1)"; _trrc=$?
t_eq "the whole-tree run exits 0" "exit 0" "exit $_trrc"
t_hasnt "…with no block-level finding" "$_tr" "  FAIL:"
t_has "…and says what the exemptions hid, without listing it" "$_tr" "exempted by standards/naming/exemptions.tsv"

t_section "one term changes the lint result and the glossary, with no other edit"
O="$TMP/oneterm"; mini "$O"
_before="$(sh "$O/bin/lint-name.sh" --root "$O" --check bin audit-triage.sh 2>&1)"
sh "$O/bin/lint-name.sh" --root "$O" --gen glossary > /dev/null 2>&1; cp "$O/build/naming/glossary.md" "$TMP/glossary.before"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "audit" && $2 == "family" { $2 = "concept" } { print }' "$O/standards/naming/terms.tsv" > "$TMP/terms.new"
mv "$TMP/terms.new" "$O/standards/naming/terms.tsv"
t_eq "the edit touched one row of terms.tsv" 1 "$(diff "$REG/terms.tsv" "$O/standards/naming/terms.tsv" | grep -c '^>')"
_after="$(sh "$O/bin/lint-name.sh" --root "$O" --check bin audit-triage.sh 2>&1)"
sh "$O/bin/lint-name.sh" --root "$O" --gen glossary > /dev/null 2>&1
t_has "before: audit-triage.sh is a family script" "$_before" "no finding"
t_has "after: the same name is a name.family finding" "$_after" "[name.family] bin/audit-triage.sh"
t_eq "the glossary changed on exactly the audit row" 1 "$(diff "$TMP/glossary.before" "$O/build/naming/glossary.md" | grep -c '^> | \*\*audit\*\*')"
t_has "…which now reads concept" "$(grep '^| \*\*audit\*\*' "$O/build/naming/glossary.md")" "| concept |"

t_red check.repo-verbs   # the falsifier this suite names for them (harbor#1422)
t_done
