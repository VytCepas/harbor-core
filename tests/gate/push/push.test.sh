#!/usr/bin/env sh
# push.test.sh (harbor#1411) — bin/gate-push.sh: the checks run before git connects, and the push skips them only
# for a pass a real verify run recorded. Real hooks/pre-push, real git, a local bare remote; the linter is a stub
# that counts its runs and fails on demand. Proves: the end-to-end skip (1); a failing run records nothing (2); a
# different sha (3), an edited check set (4), a hand-written or altered record (5) and every other mismatch (6) run
# the full checks.
. "$(dirname "$0")/../../lib/core.sh"; t_init

GP="$T_ROOT/bin/gate-push.sh"
R="$T_TMP/repo"; REM="$T_TMP/remote.git"; RUNS="$T_TMP/lint-runs"; RED="$T_TMP/lint-red"
gc() { git -C "$R" -c user.email=t@t.invalid -c user.name=t commit -q --allow-empty -m "$1" >/dev/null 2>&1; }
runs() { if [ -f "$RUNS" ]; then grep -c . "$RUNS"; else echo 0; fi; }

git init -q --bare "$REM" >/dev/null 2>&1
# The stub linter below is the check these cases count, and FULL mode is where the hook runs it; the default mode has its own section.
export HARBOR_GATE_PREPUSH_FULL=1
git init -q -b topic "$R" >/dev/null 2>&1
mkdir -p "$R/hooks" "$R/bin" "$R/contracts"
cp "$T_ROOT/hooks/pre-push" "$T_ROOT/hooks/lib.sh" "$R/hooks/"
cp "$GP" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/library-gate.sh" "$T_ROOT/bin/library-fs.sh" "$T_ROOT/bin/library-hub.sh" "$T_ROOT/bin/gate-secrets.sh" "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/check-test-edits.sh" "$R/bin/"
# The sections before the last test the pass record, not the review gate: gate.push-review is off until then (D-99).
mkdir -p "$HOME/.local/state/harbor"; : > "$HOME/.local/state/harbor/push-review.off"
: > "$R/bin/test-suite-select.sh"
printf '# none\n' > "$R/contracts/suites.txt"
cat > "$R/bin/lint-conventions.sh" <<EOF
#!/usr/bin/env sh
echo "run \$*" >> "$RUNS"
[ ! -f "$RED" ]
EOF
git -C "$R" config core.hooksPath hooks
git -C "$R" remote add origin "$REM"
( cd "$R" && git add -A ) && gc base
S1="$(git -C "$R" rev-parse HEAD)"

t_section "end to end: gate-push runs the checks once, before the push, and the push skips them"
_o="$(cd "$R" && sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "gate-push exits 0" 0 "$_rc"
t_eq "the linter ran exactly once (the dry run), not again at the push" 1 "$(runs)"
t_has "the push says it skipped on a verified pass" "$_o" "0 check(s) run — gate-push verified"
t_eq "the remote has the sha" "$S1" "$(git -C "$REM" rev-parse refs/heads/topic 2>/dev/null)"
REC="$(git -C "$R" rev-parse --absolute-git-dir)/gate-push/$S1"
t_eq "a record exists for the sha" yes "$([ -f "$REC" ] && echo yes || echo no)"
_k="$HOME/.cache/harbor/secrets/gate-push/key"
. "$T_ROOT/bin/library-fs.sh"; t_eq "the key is mode 600" 600 "$(fs_mode "$_k")"

# The recorded push, replayed against `check` directly: the control every forge case below differs from in one thing.
LINE="$(cut -f6 "$REC")"
chk() { ( cd "$R" && printf '%s\n' "$1" | sh bin/gate-push.sh check origin "$REM" >/dev/null 2>&1 ); echo $?; }
t_eq "control: the recorded push, replayed, skips" 0 "$(chk "$LINE")"

t_section "a failing run records nothing and pushes nothing"
gc second; S2="$(git -C "$R" rev-parse HEAD)"
: > "$RED"
_o="$(cd "$R" && sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "gate-push exits 1 when the checks fail" 1 "$_rc"
t_has "...and says nothing was recorded" "$_o" "nothing recorded"
t_eq "no record for the failing sha" no "$([ -f "$(dirname "$REC")/$S2" ] && echo yes || echo no)"
t_eq "the remote did not move" "$S1" "$(git -C "$REM" rev-parse refs/heads/topic)"
rm -f "$RED"

t_section "a different sha does not skip"
_l2="$(printf '%s' "$LINE" | awk -v s="$S2" '{ $2 = s; print }')"
t_eq "the recorded push line with another sha runs the checks" 1 "$(chk "$_l2")"
cp "$REC" "$(dirname "$REC")/$S2"
t_eq "...even with the pass copied to that sha's record" 1 "$(chk "$_l2")"
rm -f "$(dirname "$REC")/$S2"
_o="$( cd "$R" && printf 'refs/heads/topic %s refs/heads/topic %s\n' "$S2" "$S1" | git push origin topic 2>&1 )"
t_has "a plain push of a new sha runs the full checks" "$_o" "no recorded pass for"

t_section "an edited check set does not skip"
cp "$R/hooks/lib.sh" "$T_TMP/lib.bak"; printf '\n# edited\n' >> "$R/hooks/lib.sh"
t_eq "a file the hook declares (lib.sh) changed" 1 "$(chk "$LINE")"
cp "$T_TMP/lib.bak" "$R/hooks/lib.sh"
cp "$R/hooks/pre-push" "$T_TMP/pp.bak"; printf '\n# edited\n' >> "$R/hooks/pre-push"
t_eq "the hook itself changed" 1 "$(chk "$LINE")"
cp "$T_TMP/pp.bak" "$R/hooks/pre-push"
t_eq "a declared env var changes the check set (FULL mode, then not)" 1 \
  "$( ( cd "$R" && printf '%s\n' "$LINE" | HARBOR_GATE_PREPUSH_FULL=0 sh bin/gate-push.sh check origin "$REM" >/dev/null 2>&1 ); echo $?)"
t_eq "control after the restores: it skips again" 0 "$(chk "$LINE")"

t_section "a hand-written record does not skip: the tag needs the key"
cp "$REC" "$T_TMP/rec.bak"
_f="$(cut -f5 "$REC")"; _fp="$(cut -f4 "$REC")"; _at="$(cut -f2 "$REC")"
printf 'v1\t%s\t%s\t%s\t%s\t%s\n' "$_at" "$(printf 'x' | shasum -a 256 | cut -c1-64)" "$_fp" "$_f" "$LINE" > "$REC"
t_eq "every field right but a tag computed without the key" 1 "$(chk "$LINE")"
_wk="$( { printf 'not-the-key-not-the-key-not-the-key\n'; printf 'harbor gate-push v1\nat %s\nremote %s\npush %s\nfingerprint %s\n' "$_at" "$_f" "$LINE" "$_fp"; } | shasum -a 256 | cut -c1-64)"
printf 'v1\t%s\t%s\t%s\t%s\t%s\n' "$_at" "$_wk" "$_fp" "$_f" "$LINE" > "$REC"
t_eq "the right message tagged under another key" 1 "$(chk "$LINE")"
awk -F'\t' -v OFS='\t' '{ $2 = $2 + 1; print }' "$T_TMP/rec.bak" > "$REC"
t_eq "a real record with its time edited" 1 "$(chk "$LINE")"
cp "$T_TMP/rec.bak" "$REC"
mv "$_k" "$T_TMP/key.bak"
t_eq "the key unreadable (a sandboxed push)" 1 "$(chk "$LINE")"
mv "$T_TMP/key.bak" "$_k"
mkdir -p "$T_TMP/plain/gate-push" "$T_TMP/elsewhere/harbor"; cp "$_k" "$T_TMP/plain/gate-push/key"
ln -s "$T_TMP/plain" "$T_TMP/elsewhere/harbor/secrets"
t_eq "a key reached through a symlinked secrets/ that resolves elsewhere is refused" 1 \
  "$( ( cd "$R" && printf '%s\n' "$LINE" | XDG_CACHE_HOME="$T_TMP/elsewhere" sh bin/gate-push.sh check origin "$REM" >/dev/null 2>&1 ); echo $?)"
t_eq "control after the restores: it skips again" 0 "$(chk "$LINE")"

t_section "every other mismatch runs the full checks"
_l3="$(printf '%s' "$LINE" | awk -v s="$S2" '{ $4 = s; print }')"
t_eq "the remote moved since the pass" 1 "$(chk "$_l3")"
t_eq "another remote" 1 "$( ( cd "$R" && printf '%s\n' "$LINE" | sh bin/gate-push.sh check fork "$REM" >/dev/null 2>&1 ); echo $?)"
t_eq "two refs in one push" 1 "$(chk "$(printf '%s\n%s' "$LINE" "$_l2")")"
t_eq "past the TTL" 1 "$( ( cd "$R" && printf '%s\n' "$LINE" | HARBOR_GATE_PUSH_TTL=0 sh -c 'sleep 1; sh bin/gate-push.sh check origin x' >/dev/null 2>&1 ); echo $?)"
t_eq "a verify run (capture set) never skips" 1 \
  "$( ( cd "$R" && printf '%s\n' "$LINE" | HARBOR_GATE_PUSH_CAPTURE="$T_TMP/cap" sh bin/gate-push.sh check origin "$REM" >/dev/null 2>&1 ); echo $?)"

t_section "gate-push refuses what it cannot bind to a sha"
printf 'dirty\n' >> "$R/contracts/suites.txt"
_n="$(runs)"
t_exit "uncommitted tracked changes are refused" 1 sh -c "cd '$R' && sh bin/gate-push.sh origin"
t_eq "...before any check ran" "$_n" "$(runs)"
git -C "$R" checkout -q -- contracts/suites.txt

t_section "any repo: a bash hook reaches gate-push through the PATH shim, and a declared cmd is in the check set"
F="$T_TMP/foreign"; FREM="$T_TMP/foreign.git"; FRUNS="$T_TMP/foreign-runs"
git init -q --bare "$FREM" >/dev/null 2>&1; git init -q -b topic "$F" >/dev/null 2>&1
git -C "$F" remote add origin "$FREM"
ln -s "$GP" "$T_BIN/gate-push"
printf 'lint test\n' > "$F/recipe.txt"
cat > "$F/.git/hooks/pre-push" <<EOF
#!/usr/bin/env bash
# gate-push: cmd cat recipe.txt
if command -v gate-push >/dev/null 2>&1; then
  _gp_in="\$(mktemp)"; cat > "\$_gp_in"
  if gate-push check "\$@" < "\$_gp_in"; then rm -f "\$_gp_in"; exit 0; fi
  exec < "\$_gp_in"; rm -f "\$_gp_in"
fi
while read -r _ _ _ _; do :; done
echo run >> "$FRUNS"
EOF
chmod +x "$F/.git/hooks/pre-push"
( cd "$F" && git add -A ) && git -C "$F" -c user.email=t@t.invalid -c user.name=t commit -q -m base >/dev/null 2>&1
_o="$(cd "$F" && gate-push origin 2>&1)"; _rc=$?
t_eq "gate-push through the symlink exits 0" 0 "$_rc"
t_eq "the foreign hook's checks ran once" 1 "$(grep -c . "$FRUNS" 2>/dev/null || echo 0)"
t_has "...and its push skipped them" "$_o" "0 check(s) run — gate-push verified"
_fs="$(git -C "$F" rev-parse HEAD)"
_fl="$(cut -f6 "$(git -C "$F" rev-parse --absolute-git-dir)/gate-push/$_fs")"
fchk() { ( cd "$F" && printf '%s\n' "$_fl" | gate-push check origin "$FREM" >/dev/null 2>&1 ); echo $?; }
t_eq "control: the recorded foreign push skips" 0 "$(fchk)"
printf 'lint\n' > "$F/recipe.txt"
t_eq "the declared cmd's output changed (a recipe edit)" 1 "$(fchk)"

t_section "the review comes first: no covering gate-review record, no push (D-99, check gate.push-review)"
rm -f "$HOME/.local/state/harbor/push-review.off"
# post names the GitHub repo the pushed remote is configured as; git rewrites that URL to the local bare remote
git -C "$R" remote set-url origin https://github.com/acme/widgets.git
git -C "$R" config "url.$REM.insteadOf" https://github.com/acme/widgets.git
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"; chmod +x "$T_BIN/gh"
gp() { _o="$(cd "$R" && sh bin/gate-push.sh origin 2>&1)"; _rc=$?; }
printf '$ sh tests/x.test.sh\nx.test: 3 passed, 0 failed\n' > "$T_TMP/ev.txt"
RECF="--evidence $T_TMP/ev.txt --no-plan fixture"   # the full record form: evidence, and no plan said with a reason
remote() { git -C "$REM" rev-parse refs/heads/topic 2>/dev/null; }
gcf() { seq 1 "$2" > "$R/$1"; ( cd "$R" && git add -A ) && gc "$1"; }
_was="$(remote)"; gcf a.txt 5; S5="$(git -C "$R" rev-parse HEAD)"; _n="$(runs)"
gp; t_eq "an unreviewed head is refused" 1 "$_rc"
t_has "...by gate.push-review, naming the fan-out" "$_o" "[check:gate.push-review] no review covers"
t_has "...and the record's full form, which the block-mode review gates accept" "$_o" "--evidence <file"
t_has "...plan or no plan" "$_o" "--no-plan '<why>'"
t_eq "...before any check ran, and nothing pushed" "$_n $_was" "$(runs) $(remote)"
t_exit "a record with a confirmed finding left unfixed says so" 1 sh -c "cd '$R' && sh bin/gate-review.sh record 1 'one bug left' $RECF"
gp; t_eq "...and covers nothing" 1 "$_rc"
t_exit "a clean review is recorded" 0 sh -c "cd '$R' && sh bin/gate-review.sh record 0 'nine lenses, 2 confirmed, both fixed' $RECF"
git -C "$R" update-ref refs/remotes/origin/main "$S1"   # a base for the test-edits check to judge against
gp; t_eq "the reviewed head pushes" "0 $S5" "$_rc $(remote)"
t_has "...after the diff-decided test-edits check judged the branch (check gate.test-edits)" "$_o" "[check:gate.test-edits] no test deleted, skipped or thinned since"
git -C "$R" update-ref -d refs/remotes/origin/main
t_has "...and gets the agent-review status" "$(cat "$T_TMP/gh.log")" "api -X POST repos/acme/widgets/statuses/$S5 -f state=success -f context=agent-review -f description=reviewed at $(printf %s "$S5" | cut -c1-12), +0 line(s) since, 0 unfixed"
gcf b.txt 40; gp; t_eq "a 40-line fix after the review is covered" "0 $(git -C "$R" rev-parse HEAD)" "$_rc $(remote)"
S40="$(git -C "$R" rev-parse HEAD)"
seq 1 2 > "$R/a.txt"; seq 1 157 > "$R/c.txt"; ( cd "$R" && git add -A ) && gc edge
t_exit "exactly 200 changed lines since the review, 3 of them deletions, are covered" 0 sh -c "cd '$R' && sh bin/gate-review.sh check"
seq 1 158 > "$R/c.txt"; ( cd "$R" && git add -A ) && gc over
t_exit "201 are not" 1 sh -c "cd '$R' && sh bin/gate-review.sh check"
: > "$T_TMP/gh.log"
t_exit "post on a head no record covers refuses" 1 sh -c "cd '$R' && sh bin/gate-review.sh post HEAD origin"
t_eq "...and posts nothing" "" "$(cat "$T_TMP/gh.log")"
t_exit "a revision that does not exist is a usage error" 2 sh -c "cd '$R' && sh bin/gate-review.sh check no-such-rev"
mv "$R/bin/check-test-edits.sh" "$T_TMP/cte.away"; gcf f.txt 1
( cd "$R" && sh bin/gate-review.sh record 0 'check-missing case' $RECF ) >/dev/null 2>&1; gp
t_has "with the test-edits check missing the push says the tests were not judged, never silent" "$_o" "skip: [check:gate.test-edits]"
rm -f "$T_TMP/cte.away"; git --git-dir="$REM" update-ref refs/heads/topic "$S40"   # the remote back where the next case expects it
git -C "$R" reset -q --hard "$S40"
printf '#!/bin/sh\nexit 1\n' > "$T_BIN/gh"
gcf e.txt 2; gp; t_eq "a failed post does not undo the push" "0 $(git -C "$R" rev-parse HEAD)" "$_rc $(remote)"
t_has "...it says so, with the command to post again" "$_o" "agent-review not set on"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"
git -C "$R" update-ref refs/remotes/origin/main "$S5"
t_exit "a review of a commit already on the default branch covers no new change" 1 sh -c "cd '$R' && sh bin/gate-review.sh check"
git -C "$R" update-ref -d refs/remotes/origin/main
printf 'x\n' >> "$R/a.txt"
t_exit "a record of an uncommitted tree is refused" 1 sh -c "cd '$R' && sh bin/gate-review.sh record 0 dirty $RECF"
git -C "$R" checkout -q -- a.txt
gcf d.txt 3; sed 's/if \[ ! -e "\${HARBOR_STATUS_DIR/if false \&\& [ ! -e "${HARBOR_STATUS_DIR/' "$GP" > "$R/bin/gate-push.sh"
t_exit "M-PR1: the mutation applies" 1 cmp -s "$GP" "$R/bin/gate-push.sh"
( cd "$R" && git update-index --assume-unchanged bin/gate-push.sh )
gp; t_eq "M-PR1: with the gate cut, an unreviewed head pushes" 0 "$_rc"
cp "$GP" "$R/bin/gate-push.sh"

t_section "an open PR's body is judged against the pushed diff, never refusing the push (harbor#1847)"
ln -sf "$T_ROOT/bin/lint-pr.sh" "$R/bin/lint-pr.sh"
git -C "$R" update-ref refs/remotes/origin/main "$S1"
printf '%s\n' '**What:** x (#1).' '**Touches:** bin/not-in-this-diff.sh.' '**Breaks:** Nothing.' '**Tested:** TESTS_LINE' '**BPN:** none.' '**Merge:** ready.' > "$T_TMP/pr-body.md"
printf OPEN > "$T_TMP/pr-state"
# the stub honours the OPEN filter the way gh's --jq would: a merged PR prints no body
cat > "$T_BIN/gh" <<EOF
#!/bin/sh
case "\$1 \$2" in "pr view") case "\$*" in *'.state=="OPEN"'*) [ "\$(cat "$T_TMP/pr-state")" = OPEN ] || exit 0 ;; esac; cat "$T_TMP/pr-body.md" ;; esac
EOF
gcf p1.txt 1; ( cd "$R" && sh bin/gate-review.sh record 0 'pr-body case' $RECF ) >/dev/null 2>&1; gp
t_eq "a PR body that does not fit the diff still pushes" "0 $(git -C "$R" rev-parse HEAD)" "$_rc $(remote)"
t_has "...and names the Touches rule" "$_o" "[lint.pr-touches-diff]"
t_has "...and the Tested rule" "$_o" "[lint.pr-tested-evidence]"
sed -i.bak 's|bin/not-in-this-diff.sh|p1.txt|; s|TESTS_LINE|suite 12/0|' "$T_TMP/pr-body.md"
gcf p2.txt 1; ( cd "$R" && sh bin/gate-review.sh record 0 'pr-body case 2' $RECF ) >/dev/null 2>&1; gp
t_hasnt "a body that fits the diff prints no finding" "$_o" "[lint.pr-"
printf MERGED > "$T_TMP/pr-state"; sed -i.bak 's|p1.txt|bin/not-in-this-diff.sh|' "$T_TMP/pr-body.md"
gcf p2b.txt 1; ( cd "$R" && sh bin/gate-review.sh record 0 'pr-body merged' $RECF ) >/dev/null 2>&1; gp
t_hasnt "a merged PR on a reused branch name is not judged" "$_o" "[lint.pr-"
printf OPEN > "$T_TMP/pr-state"; grep -v Touches "$T_TMP/pr-body.md" > "$T_TMP/pr-body2.md"; mv "$T_TMP/pr-body2.md" "$T_TMP/pr-body.md"
gcf p2c.txt 1; ( cd "$R" && sh bin/gate-review.sh record 0 'pr-body unlabelled' $RECF ) >/dev/null 2>&1; gp
t_hasnt "a body without a Touches line (another repo's PR) is not judged" "$_o" "[lint.pr-"
printf '#!/bin/sh\nexit 1\n' > "$T_BIN/gh"
gcf p3.txt 1; ( cd "$R" && sh bin/gate-review.sh record 0 'pr-body case 3' $RECF ) >/dev/null 2>&1; gp
t_eq "a gh that fails neither blocks the push nor prints a finding" "0 $(git -C "$R" rev-parse HEAD) 0" "$_rc $(remote) $(printf '%s' "$_o" | grep -c '\[lint.pr-')"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"
git -C "$R" update-ref -d refs/remotes/origin/main

t_section "one run per input: a check that passed on this exact input is not run again (harbor#1278)"
# A verify run (capture set) goes past the push record, so each dry run reaches the per-check reuse.
dry() { ( cd "$R" && HARBOR_GATE_PUSH_CAPTURE="$T_TMP/cap" git push --dry-run origin topic 2>&1 ); }
gcf f.txt 3; _n="$(runs)"
dry >/dev/null; t_eq "a new input runs the linter" "$((_n + 1))" "$(runs)"
_o="$(dry)"; t_eq "the same input again does not" "$((_n + 1))" "$(runs)"
t_has "...and its row says so, naming the input" "$_o" "reuse lint-conventions.sh  passed on this exact input"
t_has "...and the summary counts it as reused, not run" "$_o" "pre-push: 0 check(s) run, 1 reused on the same input,"
same() { if [ -n "$1" ] && [ "$1" = "$2" ]; then echo same; elif [ -n "$1" ] && [ -n "$2" ]; then echo differs; else echo "no digest"; fi; }
dig() { ( cd "$R" && sh bin/gate-push.sh reuse lint-conventions 2>/dev/null ); }  # the input digest
t_eq "the pushed range is part of the input: a suite can read it (sweep-changed)" differs "$(same "$(HARBOR_TEST_CHANGED=a.txt dig)" "$(HARBOR_TEST_CHANGED=b.txt dig)")"
t_eq "control: the same range is the same input" same "$(same "$(HARBOR_TEST_CHANGED=a.txt dig)" "$(HARBOR_TEST_CHANGED=a.txt dig)")"
_d0="$(HARBOR_CI_BASE=origin/develop dig)"; git -C "$R" update-ref refs/heads/main "$S1"; _d1="$(HARBOR_CI_BASE=origin/develop dig)"
t_eq "no origin/main: local main, which the linter then reads, is part of the input" differs "$(same "$_d0" "$_d1")"
git -C "$R" update-ref refs/remotes/origin/main "$S2"
t_eq "origin/main is part of the input when the base is another branch" differs "$(same "$_d1" "$(HARBOR_CI_BASE=origin/develop dig)")"
git -C "$R" update-ref -d refs/remotes/origin/main; git -C "$R" update-ref -d refs/heads/main
echo x > "$R/untracked.txt"; dry >/dev/null
t_eq "an untracked file is a new input: it runs" "$((_n + 2))" "$(runs)"
rm -f "$R/untracked.txt"; dry >/dev/null
t_eq "...and the recorded input, back, is reused" "$((_n + 2))" "$(runs)"
echo y >> "$R/f.txt"; dry >/dev/null
t_eq "an edited tracked file is a new input: it runs" "$((_n + 3))" "$(runs)"
git -C "$R" checkout -q -- f.txt
mkdir -p "$(git -C "$R" rev-parse --absolute-git-dir)/info"; printf '*.ign\n' >> "$(git -C "$R" rev-parse --absolute-git-dir)/info/exclude"; echo 1 > "$R/rc.ign"; _m="$(runs)"; dry >/dev/null; dry >/dev/null
t_exit "control: the file is gitignored, so the tree alone would miss it" 0 git -C "$R" check-ignore -q rc.ign
t_eq "a gitignored file is part of the input: first run runs, the second reuses" "$((_m + 1))" "$(runs)"
echo 2 > "$R/rc.ign"; dry >/dev/null
t_eq "...and a change to it runs the check (a linter can read it)" "$((_m + 2))" "$(runs)"
rm -f "$R/rc.ign"; _n="$(( _n + 2 ))"
gc same-tree; dry >/dev/null
t_eq "a new commit on the same tree runs it (the linter reads commit messages)" "$((_n + 4))" "$(runs)"
echo z > "$R/u2.txt"; : > "$RED"; dry >/dev/null; rm -f "$RED"; dry >/dev/null
t_eq "a failed check records nothing: the same input runs again" "$((_n + 6))" "$(runs)"
_cd="$(git -C "$R" rev-parse --absolute-git-dir)/gate-push/checks"
echo w > "$R/u2.txt"; _d="$(cd "$R" && sh bin/gate-push.sh reuse lint-conventions 2>/dev/null)"; mkdir -p "$_cd"
printf 'v1\t%s\t%s\tlint-conventions\n' "$(date +%s)" "$(printf x | shasum -a 256 | cut -c1-64)" > "$_cd/$_d"
_n="$(runs)"; dry >/dev/null; t_eq "a hand-written record does not skip: the tag needs the key" "$((_n + 1))" "$(runs)"
mv "$_k" "$T_TMP/key.bak"; _n="$(runs)"; dry >/dev/null
t_eq "the key unreadable (a sandboxed push): it runs" "$((_n + 1))" "$(runs)"
mv "$T_TMP/key.bak" "$_k"; rm -f "$R/u2.txt"

t_section "a merge of the default branch is not the PR's change: only what main did not bring counts (harbor#1278)"
G="$T_TMP/gr"; git init -q -b main "$G" >/dev/null 2>&1; mkdir -p "$G/bin"; cp "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/library-gate.sh" "$T_ROOT/bin/library-fs.sh" "$G/bin/"
ggc() { ( cd "$G" && git add -A && git -c user.email=t@t.invalid -c user.name=t commit -q -m "$1" ) >/dev/null 2>&1; }
gchk() { ( cd "$G" && sh bin/gate-review.sh check 2>/dev/null ); }
seq 1 5 > "$G/shared.txt"; ggc base; git -C "$G" update-ref refs/remotes/origin/main HEAD
git -C "$G" switch -q -c topic; seq 1 10 > "$G/own.txt"; ggc own
( cd "$G" && sh bin/gate-review.sh record 0 'reviewed' $RECF ) >/dev/null 2>&1
git -C "$G" switch -q main; seq 1 500 > "$G/main.txt"; ggc "main moved"; git -C "$G" update-ref refs/remotes/origin/main HEAD
git -C "$G" switch -q topic; git -C "$G" -c user.email=t@t.invalid -c user.name=t merge -q --no-edit main >/dev/null 2>&1
t_eq "a clean merge of 500 lines from main needs no new review" "0" "$(gchk | sed -n 's/.*, \([0-9]*\) line(s) changed since/\1/p')"
seq 1 40 > "$G/own2.txt"; ggc "own fix"
t_eq "an own 40-line edit after it counts 40, not 540" "40" "$(gchk | sed -n 's/.*, \([0-9]*\) line(s) changed since/\1/p')"
seq 1 300 > "$G/own3.txt"; ggc "own big"
t_exit "an own 300-line edit after the merge is not covered" 1 sh -c "cd '$G' && sh bin/gate-review.sh check"
git -C "$G" reset -q --hard HEAD~2
git -C "$G" switch -q main; seq 1 9 > "$G/shared.txt"; ggc "main edits shared"; git -C "$G" update-ref refs/remotes/origin/main HEAD
git -C "$G" switch -q topic; seq 1 7 > "$G/shared.txt"; ggc "topic edits shared"
git -C "$G" -c user.email=t@t.invalid -c user.name=t merge -q --no-edit main >/dev/null 2>&1; seq 1 260 > "$G/shared.txt"; ggc "resolved by hand"
t_exit "a conflict resolved by hand counts as the PR's change (260 lines: not covered)" 1 sh -c "cd '$G' && sh bin/gate-review.sh check"

t_section "a repo with no pre-push hook still pushes through gate-push and posts agent-review (plain git push left it unset)"
N="$T_TMP/nohook"; NREM="$T_TMP/nohook.git"
git init -q --bare "$NREM" >/dev/null 2>&1; git init -q -b topic "$N" >/dev/null 2>&1
git -C "$N" remote add origin https://github.com/acme/nohook.git
git -C "$N" config "url.$NREM.insteadOf" https://github.com/acme/nohook.git
git -C "$N" config core.hooksPath "$T_TMP/no-hooks-here"
printf 'x\n' > "$N/x.txt"; ( cd "$N" && git add -A )
git -C "$N" -c user.email=t@t.invalid -c user.name=t commit -q -m base >/dev/null 2>&1
NS="$(git -C "$N" rev-parse HEAD)"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"; chmod +x "$T_BIN/gh"; : > "$T_TMP/gh.log"
_o="$(cd "$N" && sh "$GP" origin 2>&1)"; _rc=$?
t_eq "an unreviewed head is still refused with no hook" 1 "$_rc"
t_has "...by gate.push-review" "$_o" "[check:gate.push-review] no review covers"
( cd "$N" && sh "$T_ROOT/bin/gate-review.sh" record 0 'reviewed' $RECF ) >/dev/null 2>&1
_o="$(cd "$N" && sh "$GP" origin 2>&1)"; _rc=$?
t_eq "a reviewed head exits 0 with no hook" 0 "$_rc"
t_has "...says there were no checks to verify" "$_o" "no pre-push hook here: no checks to verify"
t_eq "...the remote has the sha" "$NS" "$(git -C "$NREM" rev-parse refs/heads/topic 2>/dev/null)"
t_has "...and the head gets the agent-review status" "$(cat "$T_TMP/gh.log")" "api -X POST repos/acme/nohook/statuses/$NS -f state=success -f context=agent-review"

t_section "harbor/D-100: inside the sandbox the key is out of reach, and the push runs the hook's checks"
# A `secrets` that is a file, not a directory: the key can be neither made nor read, as under the session sandbox.
mkdir -p "$T_TMP/nokey/harbor"; : > "$T_TMP/nokey/harbor/secrets"; : > "$HOME/.local/state/harbor/push-review.off"
gc sandboxed; SB="$(git -C "$R" rev-parse HEAD)"; _n="$(runs)"
_o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh -u origin 2>&1)"; _rc=$?
t_eq "it pushes instead of refusing" 0 "$_rc"
t_has "...and says why the checks ran at the push" "$_o" "is out of reach here (the sandbox)"
t_eq "...the hook ran the checks once, during the push" "$((_n + 1))" "$(runs)"
t_eq "...the remote has the sha" "$SB" "$(git -C "$REM" rev-parse refs/heads/topic 2>/dev/null)"
t_eq "...and no pass was recorded for it" no "$([ -f "$(git -C "$R" rev-parse --absolute-git-dir)/gate-push/$SB" ] && echo yes || echo no)"
gc sandboxed-red; : > "$RED"; _n="$(runs)"
_o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "a red check still refuses the push" 1 "$_rc"
t_hasnt "...so the remote does not move" "$(git -C "$REM" rev-parse refs/heads/topic 2>/dev/null)" "$(git -C "$R" rev-parse HEAD)"
t_has "...and the fix tells a red check from an expired login" "$_o" "HTTP 401 above: the login expired"
rm -f "$RED"
# harbor#1865: one slot around the push, not one wait per check on git's token. The stub governor logs what each slot runs.
cat > "$R/bin/ci-governor.sh" <<EOF
#!/usr/bin/env sh
echo "\$*" >> "$T_TMP/slots"; shift; _o=
while [ "\$1" != -- ]; do [ "\$1" != --out ] || { _o="\$2"; shift; }; shift; done; shift
if [ -n "\$_o" ]; then exec "\$@" > "\$_o" 2>&1; fi; exec "\$@"
EOF
gc sandboxed-slot; SL="$(git -C "$R" rev-parse HEAD)"
( cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh origin >/dev/null 2>&1 ); _rc=$?
t_eq "with a governor the sandboxed push still lands" "0 $SL" "$_rc $(git -C "$REM" rev-parse refs/heads/topic 2>/dev/null)"
t_has "...its first slot holds the whole push, so the wait is over before git connects" "$(sed -n 1p "$T_TMP/slots")" "gate-push.sh --queued "
t_has "...and it queues ahead of suites (harbor#1877)" "$(sed -n 1p "$T_TMP/slots")" "run --first -- "
# The default push must not wait for a slot: its checks are short, and the wait spent the login (2026-12-22).
gc sandboxed-default; SF="$(git -C "$R" rev-parse HEAD)"; : > "$T_TMP/slots"; _n="$(runs)"
_o="$(cd "$R" && HARBOR_GATE_PREPUSH_FULL=0 XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "the default sandboxed push lands" "0 $SF" "$_rc $(git -C "$REM" rev-parse refs/heads/topic 2>/dev/null)"
t_eq "...takes no CPU slot" "" "$(cat "$T_TMP/slots")"
t_eq "...and runs only the linter's leak rules" 0 "$(tail -n +"$((_n + 1))" "$RUNS" | grep -vc -- "--only" || :)"
# This stub waits by back-dating --queued <epoch>. The login that counts is the remote owner's, found through orgs.tsv.
cat > "$R/bin/ci-governor.sh" <<'EOF'
#!/usr/bin/env sh
shift; _o=; while [ "$1" != -- ]; do [ "$1" != --out ] || { _o="$2"; shift; }; shift; done; shift
if [ -n "$_o" ]; then exec "$@" > "$_o" 2>&1; fi
if [ "${3:-}" = --queued ]; then _g="$2"; _t="$4"; shift 4; set -- sh "$_g" --queued $((_t - ${WAITED:-0})) "$@"; fi
exec "$@"
EOF
LG="$T_TMP/login"; mkdir -p "$LG"; printf 'acme\tAcme-Org\n' > "$LG/orgs.tsv"
git -C "$R" config remote.origin.url https://github.com/acme/r.git; git -C "$R" config "url.$REM.insteadOf" https://github.com/acme/r.git
login() { printf '%s\nnot-a-token\n' $(($(date +%s) + $2 * 60 + 30)) > "$LG/gh-$1"; }  # <account> <minutes left>
queued() { ( cd "$R" && WAITED="$1" HARBOR_ACCESS_CONFINEMENT_CACHE="$LG" XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh origin 2>&1 ); }
at() { git -C "$REM" rev-parse refs/heads/topic 2>/dev/null; }
gc sandboxed-queued; SQ="$(git -C "$R" rev-parse HEAD)"; login Acme-Org 25; login Other 55
_n="$(runs)"; _o="$(queued 1800)"; _rc=$?
t_eq "a queue that spent the login: refused, no check run, nothing pushed" "1 $_n $SF" "$_rc $(runs) $(at)"
t_has "...and the fix is to run it again" "$_o" "run gate-push again now, as is"
login Acme-Org 31; login Other 0; queued 1440 >/dev/null; _rc=$?
t_eq "enough login left after a queue: pushed, whatever another account's login says" "0 $SQ" "$_rc $(at)"
gc sandboxed-short; SS="$(git -C "$R" rev-parse HEAD)"; login Acme-Org 20; queued 0 >/dev/null; _rc=$?
t_eq "a short login with no queue is not refused: running again would not renew it" "0 $SS" "$_rc $(at)"
# Over the 200 lines an earlier section's review still covers.
rm -f "$HOME/.local/state/harbor/push-review.off"; seq 1 300 > "$R/unreviewed.txt"; git -C "$R" add unreviewed.txt; gc sandboxed-unreviewed
_o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh --queued "$(date +%s)" "$(git rev-parse HEAD):topic" origin 2>&1)"; _rc=$?
t_eq "the second start called by hand still refuses a head with no review" "1 $SS" "$_rc $(at)"
t_has "...by the same check" "$_o" "[check:gate.push-review]"
: > "$HOME/.local/state/harbor/push-review.off"
git -C "$R" switch -q -c other; _o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh --queued "$(date +%s)" "$(git rev-parse HEAD):topic" origin 2>&1)"; _rc=$?
t_eq "the checkout switched to another branch in the queue: neither branch is pushed" "1 $SS none" \
  "$_rc $(at) $(git -C "$REM" rev-parse -q --verify refs/heads/other || echo none)"
t_has "...and the refusal names both" "$_o" "moved to other at"
git -C "$R" switch -q topic
printf '#!/bin/sh\necho hook-ran >> "%s"\n' "$T_TMP/plain-hook" > "$R/hooks/pre-push"; git -C "$R" add hooks/pre-push; gc plain-hook
rm -f "$T_TMP/slots"; ( cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh bin/gate-push.sh origin >/dev/null 2>&1 ); _rc=$?
t_eq "a repo whose hook never queues is pushed with no slot, so it does not start to wait" "0 hook-ran no" \
  "$_rc $(cat "$T_TMP/plain-hook" 2>/dev/null) $([ -e "$T_TMP/slots" ] && echo yes || echo no)"
rm -f "$R/bin/ci-governor.sh" "$HOME/.local/state/harbor/push-review.off"

t_section "gate-review through its PATH shim finds its library (the ~/.local/bin link)"
mkdir -p "$T_TMP/shim"; ln -s "$T_ROOT/bin/gate-review.sh" "$T_TMP/shim/gate-review"
_o="$("$T_TMP/shim/gate-review" 2>&1)"; _rc=$?
t_hasnt "the link does not look for library-log.sh beside itself" "$_o" "library-log.sh"
t_eq "...and a bare call is a usage error, not a crash" 2 "$_rc"
mkdir -p "$T_TMP/shim/rel"; ln -s ../gate-review "$T_TMP/shim/rel/gate-review"
_o="$("$T_TMP/shim/rel/gate-review" 2>&1)"; _rc=$?
_miss=no; case "$_o" in *library-log.sh*) _miss=yes ;; esac
t_eq "a relative link to that link (two hops) also finds it" "2 no" "$_rc $_miss"

t_done
