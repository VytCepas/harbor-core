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
git init -q -b topic "$R" >/dev/null 2>&1
mkdir -p "$R/hooks" "$R/bin" "$R/contracts"
cp "$T_ROOT/hooks/pre-push" "$T_ROOT/hooks/lib.sh" "$R/hooks/"
cp "$GP" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/gate-review.sh" "$R/bin/"
# The sections before the last test the pass record, not the review gate: push.review is off until then (D-99).
mkdir -p "$HOME/.local/state/harbor"; : > "$HOME/.local/state/harbor/push-review.off"
: > "$R/bin/test-suite-select.sh"
printf '# none\n' > "$R/contracts/suites.txt"
cat > "$R/bin/lint-conventions.sh" <<EOF
#!/usr/bin/env sh
echo run >> "$RUNS"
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
t_eq "a declared env var changes the check set (FULL mode)" 1 \
  "$( ( cd "$R" && printf '%s\n' "$LINE" | HARBOR_GATE_PREPUSH_FULL=1 sh bin/gate-push.sh check origin "$REM" >/dev/null 2>&1 ); echo $?)"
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

t_section "the review comes first: no covering gate-review record, no push (D-99, check push.review)"
rm -f "$HOME/.local/state/harbor/push-review.off"
# post names the GitHub repo the pushed remote is configured as; git rewrites that URL to the local bare remote
git -C "$R" remote set-url origin https://github.com/acme/widgets.git
git -C "$R" config "url.$REM.insteadOf" https://github.com/acme/widgets.git
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"; chmod +x "$T_BIN/gh"
gp() { _o="$(cd "$R" && sh bin/gate-push.sh origin 2>&1)"; _rc=$?; }
remote() { git -C "$REM" rev-parse refs/heads/topic 2>/dev/null; }
gcf() { seq 1 "$2" > "$R/$1"; ( cd "$R" && git add -A ) && gc "$1"; }
_was="$(remote)"; gcf a.txt 5; S5="$(git -C "$R" rev-parse HEAD)"; _n="$(runs)"
gp; t_eq "an unreviewed head is refused" 1 "$_rc"
t_has "...by push.review, naming the fan-out" "$_o" "[check:push.review] no review covers"
t_eq "...before any check ran, and nothing pushed" "$_n $_was" "$(runs) $(remote)"
t_exit "a record with a confirmed finding left unfixed says so" 1 sh -c "cd '$R' && sh bin/gate-review.sh record 1 'one bug left'"
gp; t_eq "...and covers nothing" 1 "$_rc"
t_exit "a clean review is recorded" 0 sh -c "cd '$R' && sh bin/gate-review.sh record 0 'nine lenses, 2 confirmed, both fixed'"
gp; t_eq "the reviewed head pushes" "0 $S5" "$_rc $(remote)"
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
git -C "$R" reset -q --hard "$S40"
printf '#!/bin/sh\nexit 1\n' > "$T_BIN/gh"
gcf e.txt 2; gp; t_eq "a failed post does not undo the push" "0 $(git -C "$R" rev-parse HEAD)" "$_rc $(remote)"
t_has "...it says so, with the command to post again" "$_o" "agent-review not set on"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\n' "$T_TMP/gh.log" > "$T_BIN/gh"
git -C "$R" update-ref refs/remotes/origin/main "$S5"
t_exit "a review of a commit already on the default branch covers no new change" 1 sh -c "cd '$R' && sh bin/gate-review.sh check"
git -C "$R" update-ref -d refs/remotes/origin/main
printf 'x\n' >> "$R/a.txt"
t_exit "a record of an uncommitted tree is refused" 1 sh -c "cd '$R' && sh bin/gate-review.sh record 0 dirty"
git -C "$R" checkout -q -- a.txt
gcf d.txt 3; sed 's/if \[ ! -e "\${HARBOR_STATUS_DIR/if false \&\& [ ! -e "${HARBOR_STATUS_DIR/' "$GP" > "$R/bin/gate-push.sh"
t_exit "M-PR1: the mutation applies" 1 cmp -s "$GP" "$R/bin/gate-push.sh"
( cd "$R" && git update-index --assume-unchanged bin/gate-push.sh )
gp; t_eq "M-PR1: with the gate cut, an unreviewed head pushes" 0 "$_rc"
cp "$GP" "$R/bin/gate-push.sh"

t_done
