#!/usr/bin/env sh
# bin/test-suite-fast.sh against a fake repo (HARBOR_SCOPE_ROOT): each cover rule picks the suite it names and no wider
# one, a file no suite is about is named UNCOVERED, and a run goes through test-suite-run.sh and prints its wall time.
. "$(dirname "$0")/../../lib/core.sh"; t_init
unset RUNNER_TEMP
F="$T_ROOT/bin/test-suite-fast.sh"; R="$T_TMP/repo"; ORD="$T_TMP/order"
mkdir -p "$R/tests/a" "$R/tests/b" "$R/tests/w" "$R/contracts" "$R/bin"
mk() { printf '#!/bin/sh\necho %s >> "%s"\necho "%s: 1 passed, 0 failed"\n' "$1" "$ORD" "$1" > "$R/tests/$1.test.sh"; }
for s in a/own a/other b/user b/cheap w/wide w/glob; do mk "$s"; done
printf 'tests/%s.test.sh\n' a/own a/other b/user b/cheap w/wide w/glob > "$R/contracts/suites.txt"
cat > "$R/contracts/suite-paths.txt" <<'EOF'
# fixture
tests/a/own.test.sh bin/x.sh bin/lib.sh tests/a/*
tests/a/other.test.sh bin/y.sh tests/a/other.test.sh
tests/b/user.test.sh bin/z.sh bin/lib.sh
tests/b/cheap.test.sh bin/q.sh bin/lib.sh bin/z.sh
tests/w/wide.test.sh bin/* docs/*
tests/w/glob.test.sh bin/w.sh docs/guide/*
EOF
printf '# generated\n50\ttests/b/user.test.sh\n2\ttests/b/cheap.test.sh\n90\ttests/w/wide.test.sh\n' > "$R/tests/suite-durations.tsv"
plan() { HARBOR_SCOPE_ROOT="$R" sh "$F" --plan "$@" 2>&1; }
row() { plan "$1" | awk -v f="$1" '$1 == f { print $2; exit }'; }

t_section "each file gets the suites that are about it, not the wide ones"
t_eq "a suite file covers itself" tests/a/other.test.sh "$(row tests/a/other.test.sh)"
t_eq "a file is covered by the suite that names it first (its subject)" tests/a/own.test.sh "$(row bin/x.sh)"
t_eq "...even when a cheaper suite also names it" tests/b/user.test.sh "$(row bin/z.sh)"
t_eq "...and never by a suite that only reaches it through bin/*" "" "$(plan bin/x.sh | grep wide.test.sh || :)"
t_eq "a helper under tests/ is covered by its own directory's suite" tests/a/own.test.sh "$(row tests/a/fixture.sh)"
t_eq "a shared file no suite is about: the cheapest suite naming it by path" tests/b/cheap.test.sh "$(row bin/lib.sh)"
t_eq "a file only a glob reaches: the most specific glob's suite, not bin/* or docs/*" tests/w/glob.test.sh "$(row docs/guide/x.md)"
t_eq "a file only a top-level glob reaches: the selector's own suites for it (review finding 3)" tests/w/wide.test.sh "$(row docs/other.md)"
t_has "...named as the selector's" "$(plan docs/other.md)" "the selector's suites"
t_eq "a file no declaration classifies: the selector runs every suite, so it is left to CI" "-" "$(row zz/new.txt)"
t_has "...in one line naming the count" "$(plan zz/new.txt)" "left to CI: zz/new.txt selects 6 suites"
t_eq "a file over the cap (--cap 0) is left to CI too" "-" "$(plan --cap 0 docs/other.md | awk '$1 == "docs/other.md" { print $2 }')"
t_eq "...and at the cap (--cap 1) it runs" tests/w/wide.test.sh "$(plan --cap 1 docs/other.md | awk '$1 == "docs/other.md" { print $2 }')"
t_has "the env sets the cap as the flag does" "$(HARBOR_TEST_SUITE_FAST_CAP=0 HARBOR_SCOPE_ROOT="$R" sh "$F" --plan bin/x.sh 2>&1)" "left to CI: bin/x.sh selects 1 suites"
t_eq "./tests/ is read as tests/" tests/a/other.test.sh "$(plan ./tests/a/other.test.sh | awk '{ print $2; exit }')"
t_has "the summary counts files, suites and their recorded seconds" "$(plan bin/x.sh bin/lib.sh)" "2 file(s) -> 2 suite(s)"

t_section "a run goes through test-suite-run.sh, only the covering suites, and prints its wall time"
: > "$ORD"
O="$(HARBOR_SCOPE_ROOT="$R" sh "$F" bin/x.sh bin/z.sh 2>&1)"; RC=$?
t_eq "exit 0" 0 "$RC"
t_eq "only the two subject suites ran" "own user" "$(sort "$ORD" | sed 's#.*/##' | tr '\n' ' ' | sed 's/ $//')"
t_has "...through the runner (its summary line)" "$O" "suite-run: 2 ok, 0 failed"
t_has "...and the wall time and the full-selection command are printed" "$O" "note: 2 suite(s) in "
mk a/own; printf 'echo boom; exit 3\n' >> "$R/tests/a/own.test.sh"
O="$(HARBOR_TEST_SUITE_RERUN=0 HARBOR_SCOPE_ROOT="$R" sh "$F" bin/x.sh 2>&1)"; RC=$?
t_eq "a red suite: the runner's exit" 1 "$RC"
mk a/own; : > "$ORD"
O="$(HARBOR_SCOPE_ROOT="$R" sh "$F" docs/other.md 2>&1)"; RC=$?
t_eq "only a top-level glob reaches it: the selector's suite runs, exit 0" "0:wide" "$RC:$(sed 's#.*/##' "$ORD" | tr '\n' ' ' | sed 's/ $//')"
: > "$ORD"
O="$(HARBOR_SCOPE_ROOT="$R" sh "$F" bin/x.sh zz/new.txt 2>&1)"; RC=$?
t_eq "a file left to CI beside one that is covered: the covered suite runs, exit 0 (review round 2)" "0:own" "$RC:$(sed 's#.*/##' "$ORD" | tr '\n' ' ' | sed 's/ $//')"
t_has "...and the left file is named in one line" "$O" "left to CI: zz/new.txt selects 6 suites"
: > "$ORD"
O="$(HARBOR_SCOPE_ROOT="$R" sh "$F" zz/new.txt 2>&1)"; RC=$?
t_eq "only a left-out file: nothing would run, exit 3 (never a quiet 0)" "3:" "$RC:$(cat "$ORD")"

t_section "a registry that only registers suites maps to the suites whose lines changed"
git -C "$R" init -q . 2>/dev/null; git -C "$R" add -A; git -C "$R" -c user.email=t@t -c user.name=t commit -q -m base; git -C "$R" branch -q base
mk b/fresh; printf 'tests/b/fresh.test.sh\n' >> "$R/contracts/suites.txt"
printf 'tests/b/fresh.test.sh bin/fresh.sh\n' >> "$R/contracts/suite-paths.txt"
sed 's#^tests/b/user.test.sh bin/z.sh bin/lib.sh$#tests/b/user.test.sh bin/z.sh bin/lib.sh bin/more.sh#' "$R/contracts/suite-paths.txt" > "$T_TMP/sp" && cat "$T_TMP/sp" > "$R/contracts/suite-paths.txt"
regp() { HARBOR_CI_BASE=base HARBOR_SCOPE_ROOT="$R" sh "$F" --plan "$@" 2>&1; }
t_eq "suite-paths.txt: the added row's suite and the edited row's suite" "tests/b/fresh.test.sh tests/b/user.test.sh" \
  "$(regp contracts/suite-paths.txt | awk '$1 == "contracts/suite-paths.txt" { print $2 }' | sort | tr '\n' ' ' | sed 's/ $//')"
t_eq "suites.txt: the suite its added line names" tests/b/fresh.test.sh "$(regp contracts/suites.txt | awk '$1 == "contracts/suites.txt" { print $2 }')"
t_has "no base to diff against: left to CI, not guessed" "$(HARBOR_CI_BASE=nope HARBOR_SCOPE_ROOT="$R" sh "$F" --plan contracts/suite-paths.txt 2>&1)" "left to CI: contracts/suite-paths.txt"
# Red-proof: with rule 2 (subject) removed, bin/z.sh fell to the cheaper tests/b/cheap.test.sh and two assertions went red.
t_done
