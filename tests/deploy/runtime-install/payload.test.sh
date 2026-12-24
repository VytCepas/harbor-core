#!/usr/bin/env sh
# deploy-runtime-install.sh (harbor#59), part of runtime-install.test.sh split for CI time (harbor#1706): the pins it
# replaces, the dry-run exit rule over a regression, the data files a checkout must carry, the private layer's manual jobs,
# and the session-state and member.tests wiring (moved from wiring.test.sh to even the parts' times).
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/deploy/runtime-install/fixture.sh"   # TOOL SRCB T ri copy_data copy_hooks

t_section "harbor#285: a pin floor-install re-pins is a note; any other keeps the banner"
P2="$T/p285"; mkdir -p "$P2/.helm-pins"; printf '{}\n' > "$P2/settings.json"
printf 'stale\n' > "$P2/.helm-pins/library-admission.sh.sha256"
_o285="$(ri --apply --dir "$P2" 2>&1)"
t_hasnt "a pin in floor-install's payload claims no lockout" "$_o285" 'will be BLOCKED'
t_has "...and names floor-install as the remedy" "$_o285" "floor-install re-pins them: sh $SRCB/admission-install.sh"
printf 'stale\n' > "$P2/.helm-pins/library-admission.sh.sha256"
_o285d="$(env -u CLAUDE_CONFIG_DIR HARBOR_DEPLOY_ACTIVE=1 sh "$TOOL" --apply --dir "$P2" 2>&1)"
t_hasnt "under deploy it does not: floor-install re-pins a step later" "$_o285d" 'B6 CONTENT PINS ARE NOW STALE'
t_has "...and it says what happens instead" "$_o285d" 'floor-install re-pins them next in this deploy'
P3="$T/p285b"; mkdir -p "$P3/.helm-pins"; printf '{}\n' > "$P3/settings.json"
printf 'stale\n' > "$P3/.helm-pins/alert-probe.sh.sha256"
t_has "a pin floor-install does NOT carry keeps the banner" "$(ri --apply --dir "$P3" 2>&1)" 'B6 CONTENT PINS ARE NOW STALE — the next SessionStart will be BLOCKED'
printf 'stale\n' > "$P3/.helm-pins/alert-probe.sh.sha256"
t_has "...under deploy too: nothing later re-pins it" "$(env -u CLAUDE_CONFIG_DIR HARBOR_DEPLOY_ACTIVE=1 sh "$TOOL" --apply --dir "$P3" 2>&1)" 'will be BLOCKED: this install replaced content-pinned file(s): alert-probe.sh'
# The covered set is read from admission-install.sh: empty its GUARDS and library-admission.sh is banner-worthy again.
CG="$T/cg"; mkdir -p "$CG/bin" "$CG/tests/deploy/restore" "$CG/tests/lib" "$CG/contracts"
# the whole payload (merge-stack's .py too, harbor#1060; DATA via copy_data), or the copy is a refused half install
cp "$T_ROOT"/bin/*.sh "$T_ROOT"/bin/*.awk "$T_ROOT"/bin/*.py "$T_ROOT"/bin/*.ts "$T_ROOT"/bin/*.mjs "$T_ROOT"/bin/secret "$CG/bin/"; cp "$T_ROOT/tests/deploy/restore/recover.test.sh" "$CG/tests/deploy/restore/"
cp "$T_ROOT/tests/lib/core.sh" "$CG/tests/lib/"; copy_data "$CG"; copy_hooks "$CG"
sed "s/^GUARDS='.*'\$/GUARDS=''/" "$T_ROOT/bin/admission-install.sh" > "$CG/bin/admission-install.sh"
P4="$T/p285c"; mkdir -p "$P4/.helm-pins"; printf '{}\n' > "$P4/settings.json"; printf 'stale\n' > "$P4/.helm-pins/library-admission.sh.sha256"
t_has "mutation: floor-install with no GUARDS brings the banner back" "$(env -u CLAUDE_CONFIG_DIR sh "$CG/bin/deploy-runtime-install.sh" --apply --dir "$P4" 2>&1)" 'will be BLOCKED: this install replaced content-pinned file(s): library-admission.sh'

t_section "the dry-run exit rule over a regression: runtime-install and floor-install refuse in both modes"
# A copied bin/ whose deploy-install-stamp.sh reports a regression, so the installers' own handling is what runs.
CB="$T/copy"; mkdir -p "$CB/bin" "$CB/tests/deploy/restore" "$CB/tests/lib"
cp "$T_ROOT"/bin/*.sh "$T_ROOT"/bin/*.awk "$T_ROOT"/bin/*.py "$T_ROOT"/bin/*.ts "$T_ROOT"/bin/*.mjs "$T_ROOT"/bin/secret "$CB/bin/"
cp "$T_ROOT/tests/deploy/restore/recover.test.sh" "$CB/tests/deploy/restore/"; cp "$T_ROOT/tests/lib/core.sh" "$CB/tests/lib/"
copy_data "$CB"; copy_hooks "$CB"
printf '#!/bin/sh\n[ "$1" = --check ] || exit 0\nprintf "  FAIL: %%s would remove 2 installed commit(s) from %%s\\n  fix: x\\n  note: abc1234 a commit only the box has\\n" "$3" "$2"\nexit 1\n' > "$CB/bin/deploy-install-stamp.sh"
for tool in deploy-runtime-install admission-install; do
  RD="$T/rg-$tool"; mkdir -p "$RD"; printf '{"permissions":{"deny":[]}}\n' > "$RD/settings.json"
  cp "$RD/settings.json" "$T/rg-$tool.before"
  _o="$(env -u CLAUDE_CONFIG_DIR sh "$CB/bin/$tool.sh" --dir "$RD" 2>&1)"; _c=$?
  t_eq "$tool: its dry run over a regression exits 1" 1 "$_c"
  t_has "...saying what --apply would refuse" "$_o" '  FAIL: --apply would refuse: '
  t_has "...naming the loss from install-stamp" "$_o" 'would remove 2 installed commit(s)'
  t_has "...then the fix with --accept-loss" "$_o" "  fix: sh $CB/bin/$tool.sh --apply --dir '$RD' --accept-loss"
  t_has "...relaying the commits it would remove" "$_o" '  note: abc1234 a commit only the box has'
  _o="$(env -u CLAUDE_CONFIG_DIR sh "$CB/bin/$tool.sh" --apply --dir "$RD" 2>&1)"; _c=$?
  t_eq "$tool: its apply refuses, exit 1" 1 "$_c"
  t_eq "...and writes nothing" same "$(cmp -s "$RD/settings.json" "$T/rg-$tool.before" && echo same || echo changed)"
  _o="$(env -u CLAUDE_CONFIG_DIR sh "$CB/bin/$tool.sh" --apply --dir "$RD" --accept-loss 2>&1)"; _c=$?
  t_eq "$tool: --accept-loss proceeds" 0 "$_c"
  t_has "...with a WARN naming exactly what is lost" "$_o" '  WARN: --accept-loss: '
  t_has "...and the loss in it" "$_o" 'would remove 2 installed commit(s)'
done
t_section "a script's data file ships beside bin/, and a checkout without it is refused (harbor#1115)"
DR="$T/data"; mkdir -p "$DR"; printf '{}' > "$DR/settings.json"
# No private layer here: the installed rows are core's alone (the composed case is tests/ci/required-checks/compose.test.sh, harbor#1149)
env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$T/no-layer" sh "$TOOL" --apply --dir "$DR" >/dev/null 2>&1
t_exit "status-obligations.sh reads bin/obligation-kinds.tsv once installed, and the installer puts it there" 0 cmp -s "$T_ROOT/contracts/obligation-kinds.tsv" "$DR/bin/obligation-kinds.tsv"
t_eq "...inside bin/: no new top-level entry for deploy's snapshot set to miss" no "$([ -e "$DR/contracts" ] && echo yes || echo no)"
t_exit "...and the script itself ships" 0 cmp -s "$T_ROOT/bin/status-obligations.sh" "$DR/bin/status-obligations.sh"
t_has "...and the manifest has a row for the data file" "$(cat "$DR/.harbor-manifest" 2>/dev/null)" "bin/obligation-kinds.tsv"
t_eq "merge-stack ships with what it runs from its own dir, and its union list beside it (ship contract 5b.9, harbor#1060)" "yes yes yes yes" \
  "$(for f in gate-merge-stack.sh gate-merge-stack-resolve.py gate-merge-check.sh; do cmp -s "$T_ROOT/bin/$f" "$DR/bin/$f" && printf 'yes ' || printf 'no '; done
     cmp -s "$T_ROOT/contracts/merge-stack-union.txt" "$DR/bin/merge-stack-union.txt" && echo yes || echo no)"
_mcs="$(grep -oE 'sh "\$MC_DIR/[a-z-]+\.sh' "$T_ROOT/bin/gate-merge-check.sh" | sed 's#.*/##' | sort -u)"
t_has "(control) the merge check runs policy-check.sh from its own dir" "$_mcs" "policy-check.sh"
t_eq "...and every script it runs from there ships, one it tests for with -f aside (#1802 was refused for one that did not)" "" \
  "$(for f in $_mcs; do [ -f "$DR/bin/$f" ] || grep -v '^ *#' "$T_ROOT/bin/gate-merge-check.sh" | grep -qF -- "[ -f \"\$MC_DIR/$f\" ]" || echo "$f"; done)"
t_exit "...and harbor's required-checks rows, which it unions with a repo's own (r5 #3)" 0 cmp -s "$T_ROOT/contracts/required-checks.tsv" "$DR/bin/required-checks.tsv"
rm -f "$CB/contracts/obligation-kinds.tsv"; DN="$T/nodata"; mkdir -p "$DN"; printf '{}' > "$DN/settings.json"
_o="$(env -u CLAUDE_CONFIG_DIR sh "$CB/bin/deploy-runtime-install.sh" --apply --dir "$DN" 2>&1)"; _c=$?
t_eq "a checkout that lacks the data file is a refused half install" 1 "$_c"
t_has "...naming it" "$_o" "contracts/obligation-kinds.tsv is missing"
t_eq "...and nothing is installed" no "$([ -e "$DN/bin" ] && echo yes || echo no)"
cp "$T_ROOT/contracts/obligation-kinds.tsv" "$CB/contracts/"
rm -f "$CB/bin/gate-required-generate.sh"; DM="$T/nocomposer"; mkdir -p "$DM"; printf '{}' > "$DM/settings.json"
_o="$(env -u CLAUDE_CONFIG_DIR sh "$CB/bin/deploy-runtime-install.sh" --apply --dir "$DM" 2>&1)"; _c=$?
t_eq "a checkout that lacks the required-checks composer is a refused half install (harbor#1149)" 1 "$_c"
t_has "...naming it" "$_o" "gate-required-generate.sh is missing"
t_eq "...and nothing is installed" no "$([ -e "$DM/bin" ] && echo yes || echo no)"
cp "$T_ROOT/bin/gate-required-generate.sh" "$CB/bin/"

t_section "the private layer's manual jobs install as a copy beside bin/, and harbor run reads it from there (harbor#1630)"
MJL="$T/mjlayer"; mkdir -p "$MJL"; MJD="$T/mjdir"; mkdir -p "$MJD"; printf '{}' > "$MJD/settings.json"
printf '# the layer\ncu-doctor\t1d\tcu-doctor-run.sh\tnot measured\nweekly-thing\t7d\tweekly.sh --live\tweekly\n' > "$MJL/manual-jobs.tsv"
_o="$(env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --dir "$MJD" 2>&1)"
t_has "the dry run plans it" "$_o" "bin/manual-jobs-private.tsv (new)"
t_eq "...and writes nothing" no "$([ -e "$MJD/bin/manual-jobs-private.tsv" ] && echo yes || echo no)"
env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --apply --dir "$MJD" >/dev/null 2>&1
t_exit "--apply installs the layer's file byte for byte" 0 cmp -s "$MJL/manual-jobs.tsv" "$MJD/bin/manual-jobs-private.tsv"
t_has "...with a manifest row" "$(cat "$MJD/.harbor-manifest" 2>/dev/null)" "bin/manual-jobs-private.tsv"
_l="$(CLAUDE_CONFIG_DIR="$MJD" HARBOR_SCOPE_CACHE_DIR="$MJD/cache" sh "$MJD/bin/check-manual-run.sh" --list 2>/dev/null)"
t_has "the installed harbor run lists the private job from it" "$_l" "cu-doctor"
t_has "...marked as the private layer's" "$(printf '%s\n' "$_l" | grep '^cu-doctor ')" "(private layer)"
t_has "a checkout's harbor run takes that installed copy over the live layer (config dir = the install)" "$(CLAUDE_CONFIG_DIR="$MJD" HARBOR_SCOPE_CACHE_DIR="$MJD/cache" HARBOR_SCOPE_PRIVATE="$T/no-layer" sh "$T_ROOT/bin/check-manual-run.sh" --list 2>/dev/null | grep '^weekly-thing ')" "(private layer)"
# a change in the live layer is not live until the next deploy
printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\nlive-only\t1d\tx.sh\tadded after the install\n' > "$MJL/manual-jobs.tsv"
t_hasnt "a row added to the live layer after the install is not listed by the installed runner" "$(CLAUDE_CONFIG_DIR="$MJD" HARBOR_SCOPE_CACHE_DIR="$MJD/cache" HARBOR_SCOPE_PRIVATE="$MJL" sh "$MJD/bin/check-manual-run.sh" --list 2>/dev/null)" "live-only"
_o="$(env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --dir "$MJD" 2>&1)"
t_has "the next plan replaces the copy" "$_o" "bin/manual-jobs-private.tsv (replace)"
t_has "...and names the job that row left (weekly-thing)" "$_o" "DROPS the private manual job(s) weekly-thing"
env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --apply --dir "$MJD" >/dev/null 2>&1
t_exit "...and --apply installs the new bytes" 0 cmp -s "$MJL/manual-jobs.tsv" "$MJD/bin/manual-jobs-private.tsv"
# a row harbor run refuses refuses the install, and the installed copy stays as it was
cp "$MJD/bin/manual-jobs-private.tsv" "$T/mj.before"
printf 'status.usage\t1d\tx.sh\ta core id\n' > "$MJL/manual-jobs.tsv"
_o="$(env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --apply --dir "$MJD" 2>&1)"; _c=$?
t_eq "a row that shadows a core id refuses the install: exit 1" 1 "$_c"
t_has "...naming the row" "$_o" "line 1: status.usage is a core manual job"
t_has "...and writing nothing" "$_o" "nothing was written"
t_exit "...the installed copy is untouched" 0 cmp -s "$T/mj.before" "$MJD/bin/manual-jobs-private.tsv"
printf 'cu-doctor\t1d\t../x.sh\ta path\n' > "$MJL/manual-jobs.tsv"
env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --apply --dir "$MJD" >/dev/null 2>&1; _c=$?
t_eq "a script with a path refuses it too" 1 "$_c"
# a layer with no file removes the copy, saying what goes
rm -f "$MJL/manual-jobs.tsv"
_o="$(env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --dir "$MJD" 2>&1)"
t_has "the plan says the copy is removed" "$_o" "bin/manual-jobs-private.tsv (removed: the private layer has no manual-jobs.tsv)"
t_has "...and names the jobs that go" "$_o" "DROPS the private manual job(s) cu-doctor"
env -u CLAUDE_CONFIG_DIR HARBOR_SCOPE_PRIVATE="$MJL" sh "$TOOL" --apply --dir "$MJD" >/dev/null 2>&1
t_eq "--apply removes it" no "$([ -e "$MJD/bin/manual-jobs-private.tsv" ] && echo yes || echo no)"
t_eq "...and a box with no layer file never had one installed" no "$([ -e "$DR/bin/manual-jobs-private.tsv" ] && echo yes || echo no)"

t_section "harbor#1043: session-state.sh is wired at Stop, once, and its sentinel stops the wiring"
_ssn() { jq -r '[.hooks.Stop[]?.hooks[]?.command // empty | select(contains("session-state.sh"))] | length' "$1/settings.json"; }
SS="$T/ss-on"; mkdir -p "$SS"; printf '{}' > "$SS/settings.json"; ri --apply --dir "$SS" >/dev/null 2>&1; ri --apply --dir "$SS" >/dev/null 2>&1
t_eq "two installs wire exactly one Stop entry" 1 "$(_ssn "$SS")"
t_eq "...and ship the hook, its library and the pattern table" yes "$([ -f "$SS/bin/session-state.sh" ] && [ -f "$SS/bin/session-react-lib.sh" ] && [ -f "$SS/bin/session-waiting.tsv" ] && echo yes || echo no)"
t_eq "...and the banner helper the library and pulse-notify source beside them (harbor#618)" yes "$([ -f "$SS/bin/library-alert.sh" ] && [ -f "$SS/bin/alert-notify.sh" ] && echo yes || echo no)"
SO="$T/ss-off"; mkdir -p "$SO"; printf '{}' > "$SO/settings.json"; : > "$SO/session-state.off"; ri --apply --dir "$SO" >/dev/null 2>&1
t_eq "session-state.off in the config dir: not wired" 0 "$(_ssn "$SO")"

t_section "harbor#1278: the box wires member.tests (snapshot at UserPromptSubmit, check at Stop), and runs it on a registered project only"
_bt() { jq -r --arg ev "$2" '[.hooks[$ev][]?.hooks[]?.command // empty | select(contains("box-tests.sh"))] | length' "$1/settings.json"; }
BT="$T/bt-on"; mkdir -p "$BT"; printf '{}' > "$BT/settings.json"; ri --apply --dir "$BT" >/dev/null 2>&1; ri --apply --dir "$BT" >/dev/null 2>&1
t_eq "two installs wire exactly one UserPromptSubmit entry (the snapshot)" 1 "$(_bt "$BT" UserPromptSubmit)"
t_eq "...and exactly one Stop entry (the check)" 1 "$(_bt "$BT" Stop)"
t_eq "...and ship the check, its git library and its architecture table" yes "$([ -f "$BT/bin/member-tests.sh" ] && [ -f "$BT/bin/library-git-safe.sh" ] && [ -f "$BT/bin/agent-architectures.tsv" ] && echo yes || echo no)"
# Red: the same count over settings with the wiring removed, and over a box that switched it off, is 0.
mkdir -p "$T/bt-cut"; jq 'del(.hooks.Stop, .hooks.UserPromptSubmit)' "$BT/settings.json" > "$T/bt-cut/settings.json"
t_eq "wiring removed: the case reads 0 at Stop" 0 "$(_bt "$T/bt-cut" Stop)"
t_eq "...and 0 at UserPromptSubmit" 0 "$(_bt "$T/bt-cut" UserPromptSubmit)"
BO="$T/bt-off"; mkdir -p "$BO"; printf '{}' > "$BO/settings.json"; : > "$BO/box-tests.off"; ri --apply --dir "$BO" >/dev/null 2>&1
t_eq "box-tests.off in the config dir: not wired at Stop" 0 "$(_bt "$BO" Stop)"
t_eq "...nor at UserPromptSubmit" 0 "$(_bt "$BO" UserPromptSubmit)"
# The installed hook on a box-shaped HOME: HOME/.claude/bin, HOME/port/<project>, HOME/port/harbor-private/repos.tsv.
BH="$T/bt-home"; rm -rf "$BH"; mkdir -p "$BH/.claude" "$BH/port/harbor-private" "$BH/port/proj" "$BH/port/harbor/bin" "$BH/port/harbor/contracts"; printf '{}' > "$BH/.claude/settings.json"
env -u CLAUDE_CONFIG_DIR HOME="$BH" sh "$TOOL" --live --apply >/dev/null 2>&1
export GIT_AUTHOR_NAME=m GIT_AUTHOR_EMAIL=m@example.invalid GIT_COMMITTER_NAME=m GIT_COMMITTER_EMAIL=m@example.invalid
: > "$BH/port/harbor/bin/harbor"; : > "$BH/port/harbor/contracts/roots.tsv"
for _p in proj harbor; do git -C "$BH/port/$_p" init -q; printf 'x\n' > "$BH/port/$_p/app.py"; git -C "$BH/port/$_p" add -A; git -C "$BH/port/$_p" commit -qm base; done
printf 'proj\tproj\tworkload\t-\tstream-aligned\tx-as-a-service\t-\t-\tyes\t-\ta project\nharbor\tharbor\tworkload\t-\tstream-aligned\tx-as-a-service\t-\t-\tyes\t-\tthe floor\n' > "$BH/port/harbor-private/repos.tsv"
_bth() { env -i PATH=/usr/bin:/bin HOME="$BH" PORT_ROOT="$BH/port" TMPDIR="$T" sh "$BH/.claude/bin/box-tests.sh"; }
_bte() { printf '{"hook_event_name":"%s","session_id":"%s"%s}' "$1" "$2" "${3:-}" | _bth; }
_bte UserPromptSubmit bt1
printf 'def f():\n    return 1\n' >> "$BH/port/proj/app.py"
_bto="$(_bte Stop bt1)"
t_eq "the installed Stop hook blocks a registered non-harbor project's code change with no test" block "$(printf '%s' "$_bto" | jq -r .decision)"
t_has "...naming that project" "$(printf '%s' "$_bto" | jq -r .reason)" "member.tests: code changed in proj"
t_eq "...and stands down once stop_hook_active is set (never a second block)" "" "$(_bte Stop bt1 ',"stop_hook_active":true')"
t_eq "an event it is not bound to prints nothing" "" "$(_bte SessionStart bt1)"
git -C "$BH/port/proj" checkout -q -- app.py
_bte UserPromptSubmit bt2
printf 'def f():\n    return 1\n' >> "$BH/port/harbor/app.py"
t_eq "a code change in the harbor checkout alone: silent, harbor has its own gates" "" "$(_bte Stop bt2)"
t_done
