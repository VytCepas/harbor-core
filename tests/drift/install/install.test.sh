#!/usr/bin/env sh
# drift-install.sh, the install-vs-repo classifier (harbor#431): every verdict has a case that
# produces it, commit distance alone is never drift, and a bad ref aborts rather than reporting
# mass drift. The tool reads the tree it sits in, so it runs from a throwaway checkout.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; R="$T/repo"; CFG="$T/install"
mkdir -p "$R/bin" "$CFG/bin" "$R/docs/reference" "$CFG/bin/docs/reference"; cp "$T_ROOT/bin/drift-install.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/deploy-install-lib.sh" "$R/bin/"
git init -q "$R"; git -C "$R" symbolic-ref HEAD refs/heads/main
g() { git -C "$R" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
printf 'guard-a v1\n' > "$R/bin/guard-a.sh"; printf 'guard-b v1\n' > "$R/bin/guard-b.sh"; g add bin; g commit -qm v1
printf 'guard-a v2\n' > "$R/bin/guard-a.sh"; g add bin; g commit -qm v2
printf 'guard-a v3\n' > "$R/bin/guard-a.sh"; g add bin; g commit -qm v3
g branch -f ref-main HEAD
drift() { sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main 2>&1; }
rc() { sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main >/dev/null 2>&1; echo $?; }
reset_install() { rm -rf "$CFG"/bin/*; printf 'guard-a v3\n' > "$CFG/bin/guard-a.sh"; printf 'guard-b v1\n' > "$CFG/bin/guard-b.sh"; }

t_section "current: clean and green, however many commits behind"
reset_install; out="$(drift)"
t_has "a current install is reported clean" "$out" "current=2 stale=0 modified=0 unsourced=0"
t_eq "a current install" 0 "$(rc)"
t_eq "stale count for a file unchanged since commit one" 0 "$(printf '%s' "$out" | sed -n 's/.*stale=\([0-9]*\).*/\1/p')"

t_section "stale: the live bytes are an earlier version"
reset_install; printf 'guard-a v1\n' > "$CFG/bin/guard-a.sh"; out="$(drift)"
t_has "reported stale, as a FAIL naming the file" "$out" "  FAIL: stale guard-a.sh ("
t_has "names the distance" "$out" "2 commit(s) behind ref-main"
t_eq "a stale install" 1 "$(rc)"
t_eq "...the fix under it re-runs the installers at this dir, spelled for their gate" \
  "  fix: sh $R/bin/deploy-runtime-install.sh --apply --dir '$CFG' && sh $R/bin/admission-install.sh --apply --dir '$CFG'" \
  "$(printf '%s\n' "$out" | grep -A1 '^  FAIL: stale' | sed -n 2p)"
t_eq "...and the run ends on the summary, one ok and one failure" "install-drift: 1 ok, 1 failed, 0 warnings" "$(printf '%s\n' "$out" | tail -1)"

t_section "modified: bytes match no commit for that path"
reset_install; printf 'guard-a HAND EDITED\n' > "$CFG/bin/guard-a.sh"; out="$(drift)"
t_has "reported modified" "$out" "  FAIL: modified guard-a.sh ("
t_hasnt "not misreported as stale" "$out" "FAIL: stale guard-a.sh"
t_has "...its fix says a person must capture it first" "$(printf '%s\n' "$out" | grep -A1 '^  FAIL: modified' | sed -n 2p)" "  fix: none automatic — see bin/drift-install.sh (diff "

t_section "unsourced: never in the repo, or deleted from it"
reset_install; printf 'never committed\n' > "$CFG/bin/memory-log-token-save.sh"; out="$(drift)"
t_has "reported unsourced" "$out" "  FAIL: unsourced memory-log-token-save.sh ("
t_has "says it is in no commit" "$out" "in no commit of this repository"
printf 'guard-c v1\n' > "$R/bin/guard-c.sh"; g add bin; g commit -qm add-c
g rm -q bin/guard-c.sh; g commit -qm rm-c; g branch -f ref-main HEAD
reset_install; printf 'guard-c v1\n' > "$CFG/bin/guard-c.sh"
t_has "a deleted file is told apart" "$(drift)" "deleted from the repo"

t_section "the private layer's manual jobs are held to the layer's file, not to a commit (harbor#1630)"
MJL="$T/mjlayer"; mkdir -p "$MJL"; printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\n' > "$MJL/manual-jobs.tsv"
mjdrift() { HARBOR_SCOPE_PRIVATE="$MJL" sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main 2>&1; }
reset_install; cp "$MJL/manual-jobs.tsv" "$CFG/bin/manual-jobs-private.tsv"; out="$(mjdrift)"
t_has "an installed copy equal to the layer's file is current, not unsourced" "$out" "current=3 stale=0 modified=0 unsourced=0"
printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\nnew-job\t1d\tx.sh\tadded since\n' > "$MJL/manual-jobs.tsv"; out="$(mjdrift)"
t_has "a layer that changed since the install makes the copy stale" "$out" "  FAIL: stale manual-jobs-private.tsv ("
t_has "...saying why" "$out" "the private layer's manual-jobs.tsv is not these bytes"
t_has "...counted stale, never unsourced" "$out" "current=2 stale=1 modified=0 unsourced=0"
rm -f "$MJL/manual-jobs.tsv"
t_has "a layer with no file leaves the copy stale too" "$(mjdrift)" "  FAIL: stale manual-jobs-private.tsv ("
rm -rf "$MJL"

t_section "a ref that does not resolve aborts"
reset_install
out="$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref no/such/ref 2>&1)"; r=$?
t_eq "a bad ref" 2 "$r"
t_has "says the ref does not resolve" "$out" "ref does not resolve"
t_hasnt "reports no per-file drift" "$out" "unsourced"

t_section "every line carries the registry id, in the log shape"
reset_install; printf 'guard-a v1\n' > "$CFG/bin/guard-a.sh"
out="$(drift)"  # printf, not a pipe from drift: empty output must count as one unstamped line
t_eq "the header names the check" "── install-drift · [check:install-drift] $CFG/bin vs ref-main" "$(printf '%s\n' "$out" | head -1)"
t_eq "every result line but a fix carries [check:install-drift]" 0 \
  "$(printf '%s\n' "$out" | grep -E '^  (ok|FAIL|WARN|note|skip): ' | grep -cv '\[check:install-drift\]$')"
t_eq "...and there are result lines to check" yes "$([ "$(printf '%s\n' "$out" | grep -cE '^  (ok|FAIL|note): ')" -ge 3 ] && echo yes || echo no)"
t_eq "every line is a header, a TAG line or the summary (contracts/logging.md)" "" \
  "$(printf '%s\n' "$out" | grep -vE '^(── install-drift · |  (ok|FAIL|WARN|note|skip|fix): |install-drift: [0-9]+ ok, [0-9]+ failed, [0-9]+ warnings$)')"
t_eq "every FAIL is followed by its fix line" "$(printf '%s\n' "$out" | grep -c '^  FAIL: ')" \
  "$(printf '%s\n' "$out" | grep -A1 '^  FAIL: ' | grep -c '^  fix: ')"

t_section "a SUITE-installed file resolves through runtime-install's mapping at the ref (harbor#763)"
mkdir -p "$R/tests/deploy/restore" "$R/tests/lib"; g branch -f ref-before HEAD
printf 'SUITE="tests/deploy/restore/recover.test.sh:bin/recover-test.sh tests/lib/core.sh:lib/core.sh"\n' > "$R/bin/deploy-runtime-install.sh"
printf 'recover v1\n' > "$R/tests/deploy/restore/recover.test.sh"; printf 'core v1\n' > "$R/tests/lib/core.sh"; g add bin tests; g commit -qm suite-v1
printf 'recover v2\n' > "$R/tests/deploy/restore/recover.test.sh"; printf 'core v2\n' > "$R/tests/lib/core.sh"; g add tests; g commit -qm suite-v2
g branch -f ref-main HEAD
suite_install() { reset_install; [ ! -f "$R/bin/deploy-runtime-install.sh" ] || cp "$R/bin/deploy-runtime-install.sh" "$CFG/bin/"
  printf 'recover v2\n' > "$CFG/bin/recover-test.sh"; }
suite_install; out="$(drift)"
t_has "the installed suite matching tests/deploy/restore/recover.test.sh at the ref is current" "$out" "current=4 stale=0 modified=0 unsourced=0"
t_hasnt "...and is never unsourced again" "$out" "unsourced recover-test.sh"
t_has "...the control: at a ref whose runtime-install has no SUITE, the same copy reads unsourced" \
  "$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-before 2>&1)" "unsourced recover-test.sh"
t_eq "...so the install is clean" 0 "$(rc)"
suite_install; printf 'recover v1\n' > "$CFG/bin/recover-test.sh"; out="$(drift)"
t_has "an older copy of it is stale" "$out" "  FAIL: stale recover-test.sh (installed copy is 1 commit(s) behind ref-main)"
suite_install; printf 'recover EDITED\n' > "$CFG/bin/recover-test.sh"; out="$(drift)"
t_has "edited bytes are modified" "$out" "  FAIL: modified recover-test.sh ("
t_has "...and the fix names the source the mapping resolved" "$out" "(diff $R/tests/deploy/restore/recover.test.sh $CFG/bin/recover-test.sh and capture"

t_section "a DATA-installed file resolves through the same mapping: docs/reference/checks.md into bin/ is not unsourced"
printf 'register v1\n' > "$R/docs/reference/checks.md"; g add docs/reference/checks.md; g commit -qm data-v0; g branch -f ref-nodata HEAD
printf 'SUITE="tests/deploy/restore/recover.test.sh:bin/recover-test.sh tests/lib/core.sh:lib/core.sh"\nDATA="docs/reference/checks.md:bin/docs/reference/checks.md"\n' > "$R/bin/deploy-runtime-install.sh"
g add bin; g commit -qm data-v1; g branch -f ref-main HEAD
suite_install; mkdir -p "$CFG/bin/docs/reference"; printf 'register v1\n' > "$CFG/bin/docs/reference/checks.md"; out="$(drift)"
t_hasnt "the installed register matching docs/reference/checks.md at the ref is never unsourced" "$out" "unsourced docs/reference/checks.md"
t_has "...the control: at a ref whose runtime-install has no DATA, the same copy reads unsourced" \
  "$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-nodata 2>&1)" "unsourced docs/reference/checks.md"
t_has "...it counts as current" "$out" "unsourced=0"
printf 'register EDITED\n' > "$CFG/bin/docs/reference/checks.md"
t_has "...and an edited copy reads modified, naming the root source" "$(drift)" "  FAIL: modified docs/reference/checks.md ("
rm -f "$CFG/bin/docs/reference/checks.md"; g rm -q docs/reference/checks.md
printf 'SUITE="tests/deploy/restore/recover.test.sh:bin/recover-test.sh tests/lib/core.sh:lib/core.sh"\n' > "$R/bin/deploy-runtime-install.sh"; g add bin; g commit -qm data-out; g branch -f ref-main HEAD

t_section "lib/ is checked too: the SUITE mapping and the install manifest name it (harbor#763, §3)"
suite_install; mkdir -p "$CFG/lib"; printf 'core v1\n' > "$CFG/lib/core.sh"; out="$(drift)"
t_has "a stale lib/core.sh is found, named by its path" "$out" "  FAIL: stale lib/core.sh (installed copy is 1 commit(s) behind ref-main)"
printf 'core v2\n' > "$CFG/lib/core.sh"
t_has "...and a current one counts" "$(drift)" "current=5 stale=0 modified=0 unsourced=0"
rm -f "$R/bin/deploy-runtime-install.sh"; g rm -q bin/deploy-runtime-install.sh; g commit -qm no-suite; g branch -f ref-main HEAD
suite_install; rm -f "$CFG/bin/deploy-runtime-install.sh" "$CFG/bin/recover-test.sh"; mkdir -p "$CFG/lib/x"
printf 'core v1\n' > "$CFG/lib/core.sh"; printf 'box\n' > "$CFG/lib/x/extra.sh"
t_hasnt "with no mapping and no manifest row, lib/ is not enumerated" "$(drift)" "lib/core.sh"
h1="$(git hash-object "$CFG/lib/core.sh")"; h2="$(git hash-object "$CFG/lib/x/extra.sh")"
printf '# header\n%s 100644 lib/core.sh runtime-install -\n%s 100644 lib/x/extra.sh skills-install -\n' "$h1" "$h2" > "$CFG/.harbor-manifest"
out="$(drift)"
t_has "a manifest row of runtime-install brings lib/core.sh into the set, resolved by its own path" "$out" "unsourced lib/core.sh"
t_hasnt "...a row of another installer does not" "$out" "lib/x/extra.sh"
t_has "...and the verdict is still git's, never the row's: with no mapping, lib/core.sh has no source" "$out" "  FAIL: unsourced lib/core.sh (in no commit of this repository)"
rm -f "$CFG/.harbor-manifest"; rm -rf "$CFG/lib"
printf 'SUITE="tests/deploy/restore/recover.test.sh:bin/recover-test.sh tests/lib/core.sh:lib/core.sh"\n' > "$R/bin/deploy-runtime-install.sh"; g add bin; g commit -qm suite-back; g branch -f ref-main HEAD

t_section "--quiet: silent when clean, the whole report when not"
reset_install
t_eq "a clean install under --quiet prints nothing" "" "$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main --quiet 2>&1)"
t_eq "...and exits 0" 0 "$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main --quiet >/dev/null 2>&1; echo $?)"
printf 'guard-a v1\n' > "$CFG/bin/guard-a.sh"
t_has "a stale install under --quiet still reports it" "$(sh "$R/bin/drift-install.sh" --dir "$CFG" --ref ref-main --quiet 2>&1)" "  FAIL: stale guard-a.sh"

t_section "an engine moved into hooks/<engine>/ keeps its history: the copy from before the move is stale (D-88)"
reset_install; printf 'eng v1\n' > "$R/bin/eng.sh"; g add bin; g commit -qm eng-v1
mkdir -p "$R/hooks/eng"; g mv bin/eng.sh hooks/eng/eng.sh; printf 'eng v2\n' > "$R/hooks/eng/eng.sh"; g add hooks; g commit -qm eng-moved; g branch -f ref-main HEAD
printf 'eng v2\n' > "$CFG/bin/eng.sh"
t_has "the moved engine's current bytes are current" "$(drift)" "current=3 stale=0 modified=0"
printf 'eng v1\n' > "$CFG/bin/eng.sh"; out="$(drift)"
t_has "bytes from its old bin/ path are stale" "$out" "  FAIL: stale eng.sh (installed copy is 1 commit(s) behind ref-main)"
t_hasnt "...never modified" "$out" "modified eng.sh"
printf 'eng v0\n' > "$CFG/bin/eng.sh"
t_has "bytes no commit had, at either path, are still modified" "$(drift)" "  FAIL: modified eng.sh"

t_section "a core-share register installs cut to the core share and is held to that cut (harbor#1436)"
reset_install; cp "$T_ROOT/bin/standard-kit.sh" "$R/bin/"; mkdir -p "$R/standards/naming" "$CFG/bin/standards/naming"
printf 'id\titem\tref\tkinds\tshare\tvendored\tnote\nregister.terms\tregister\tstandards/naming/terms.tsv\t*\tcore\tyes\tn\nregister.exemptions\tregister\tstandards/naming/exemptions.tsv\t*\tcore\tyes\tn\n' > "$R/standards/naming/kit.tsv"
printf 'id\tx\nt1\ta\n' > "$R/standards/naming/terms.tsv"; printf 'id\trule\nlegacy-1\tname.case\n' > "$R/standards/naming/exemptions.tsv"
g add bin standards; g commit -qm kit; g branch -f ref-main HEAD
cp "$R/standards/naming/terms.tsv" "$CFG/bin/standards/naming/terms.tsv"
sh "$R/bin/standard-kit.sh" --root "$R" --core-file exemptions.tsv > "$CFG/bin/standards/naming/exemptions.tsv"
out="$(drift)"
t_hasnt "an installed core register is sourced, not unsourced" "$out" "unsourced standards/naming"
t_hasnt "...and the cut one is held to the cut, not the whole file" "$out" "modified standards/naming"
printf 'x\n' > "$CFG/bin/standards/naming/stray.tsv"
t_has "control: a register no repo path feeds IS reported unsourced" "$(drift)" "unsourced standards/naming/stray.tsv"
rm -f "$CFG/bin/standards/naming/stray.tsv"
printf 'legacy-9\tname.case\n' >> "$CFG/bin/standards/naming/exemptions.tsv"
t_has "bytes that are neither the cut nor an older commit's are modified" "$(drift)" "  FAIL: modified standards/naming/exemptions.tsv"
# bin/controls.tsv is the SAME repo file installed whole beside the cut one: only bin/standards/naming/ is held to the cut.
reset_install; printf 'DATA="standards/naming/exemptions.tsv:bin/exemptions.tsv"\n' > "$R/bin/deploy-runtime-install.sh"; g add bin; g commit -qm data-whole; g branch -f ref-main HEAD
cp "$R/standards/naming/exemptions.tsv" "$CFG/bin/exemptions.tsv"
t_hasnt "a whole copy of a core register is held to the whole file, not the cut" "$(drift)" "modified exemptions.tsv"
printf 'legacy-9\tname.case\n' >> "$CFG/bin/exemptions.tsv"
t_has "...the control: an edited whole copy reads modified" "$(drift)" "  FAIL: modified exemptions.tsv"

t_section "a built binary is held to its source tree at its manifest commit (D6)"
# bin/admission-bash is compiled on the box, so no git blob is its bytes; the deploy that built it read `unsourced` and rolled back.
reset_install; mkdir -p "$R/go/admission-bash"; printf 'package main\n' > "$R/go/admission-bash/main.go"
g add go; g commit -qm go-v1; _c1="$(g rev-parse HEAD)"; g branch -f ref-main HEAD
printf 'built bytes\n' > "$CFG/bin/admission-bash"
printf '# header\n%s 100755 bin/admission-bash floor-install %s\n' 0123456789abcdef0123456789abcdef01234567 "$_c1" > "$CFG/.harbor-manifest"
out="$(drift)"
t_hasnt "built from the source the ref has, it is never unsourced" "$out" "unsourced admission-bash"
t_hasnt "...nor stale" "$out" "stale admission-bash"
printf 'package main // v2\n' > "$R/go/admission-bash/main.go"; g add go; g commit -qm go-v2; g branch -f ref-main HEAD
t_has "the source changed at the ref: it reads stale" "$(drift)" "  FAIL: stale admission-bash (built from go/admission-bash at"
rm -f "$CFG/.harbor-manifest"
t_has "control: with no manifest row it has no source, and reads unsourced" "$(drift)" "  FAIL: unsourced admission-bash (in no commit"
rm -f "$CFG/bin/admission-bash"

t_section "a cut that fails inside a background job is never the answer (harbor#737)"
# The uncut register installed whole is MODIFIED against the cut. If the prefetch job's cut fails and the job reports the bare blob
# instead, the uncut bytes read current and the verdict turns green; the loop must rerun the cut inline, as it always did.
reset_install; mkdir -p "$CFG/bin/standards/naming"; cp "$R/standards/naming/exemptions.tsv" "$CFG/bin/standards/naming/exemptions.tsv"
t_has "control: the uncut register installed whole reads modified" "$(drift)" "  FAIL: modified standards/naming/exemptions.tsv"
mv "$R/bin/standard-kit.sh" "$R/bin/standard-kit.real.sh"
# A job's own scratch is <tmp>.w<n>.reg. A looser `.w[0-9]` also met a tmp name that starts with w and a digit, and hit the main run.
printf '#!/bin/sh\ncase "$*" in *.w[0-9].reg*|*.w[0-9][0-9].reg*) exit 1 ;; esac\nexec sh "$(dirname "$0")/standard-kit.real.sh" "$@"\n' > "$R/bin/standard-kit.sh"
t_has "a cut that fails only in the background job still reads modified" "$(drift)" "  FAIL: modified standards/naming/exemptions.tsv"
t_eq "...and the run still exits 1" 1 "$(rc)"
# A job killed outright leaves no result either, and the shell's own report of the kill is not this check's output.
printf '#!/bin/sh\ncase "$*" in *.w[0-9].reg*|*.w[0-9][0-9].reg*) kill -9 $PPID; exit 1 ;; esac\nexec sh "$(dirname "$0")/standard-kit.real.sh" "$@"\n' > "$R/bin/standard-kit.sh"
out="$(drift)"
t_has "a job killed outright still reads modified" "$out" "  FAIL: modified standards/naming/exemptions.tsv"
t_hasnt "...and the shell's job-kill report stays out of the output" "$out" "Killed"
t_done
