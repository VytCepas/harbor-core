#!/usr/bin/env sh
# deploy.sh, part: a yard or fleet install that fails, or whose clone fell behind during the run, leaves Harbor's own install
# standing (harbor#1923). The clones, `just` and every installer are tests/install/deploy-fixture.sh's stubs.
. "$(dirname "$0")/../../lib/core.sh"; t_init
unset CLAUDECODE HARBOR_DEPLOY_ACTIVE  # a run inside a session or a deploy must not decide a case
T_TMP="$(cd "$T_TMP" && pwd -P)"  # deploy reports the config dir physically (install-lib's il_target)
. "$(dirname "$0")/../../install/deploy-fixture.sh"
need_pty
two() { fixture "$1"; xgit "$STUB_PI"; xgit "$STUB_PO"; }
# An installer's exit code is part of its repo, so the clone stays clean and in sync.
rc_apply() { echo "$2" > "$1/.rc.apply"; xsave "$1" rc; git -C "$1" push -q origin main; }
xsave() { git -C "$1" add -A && git -C "$1" -c user.name=t -c user.email=t@t commit -qm "$2"; }
head_of() { git -C "$1" rev-parse HEAD; }
main_of() { git -C "$1.origin.git" rev-parse main; }
applies() { grep -c "^$1 .*--apply" "$LOGF" || :; }
# What happens to a clone once the run is past its checks: the first installer's apply runs this script.
during() { printf '%s\n' "$1" > "$T/during.sh"; STUB_HOOK_policyconstitutioninstallsh="sh '$T/during.sh'"; export STUB_HOOK_policyconstitutioninstallsh; }
# A commit made ready before the run and published to the clone's origin during it, as a merge is.
merged() { rm -rf "$1.other"; git clone -q "$1.origin.git" "$1.other"; echo merged > "$1.other/merged.txt"; xsave "$1.other" merged; printf "git -C '%s.other' push -q origin main" "$1"; }

t_section "yard's installer fails: Harbor stays, fleet still runs, nothing is restored"
two yfail; rc_apply "$STUB_PI" 3
run 'y\nn\n' --apply --live
t_eq "the deploy fails" 1 "$RC"
t_has "...naming the repo and its exit code" "$(out)" "  FAIL: not installed: yard: just install --apply (rc=3)"
t_eq "...fleet's apply still ran" 1 "$(applies "just $STUB_PO install")"
t_hasnt "...no restore is offered" "$(out)" "Restore the snapshot now?"
t_has "...Harbor's own install was verified" "$(out)" "floor-verify: FLOOR IS ON"
t_has "...the re-pin question is still reached" "$(out)" "instruction surfaces match their pin; nothing to re-pin"
t_has "...and the result says what stands" "$(out)" "NOT in place: yard. After the fix above"
t_has "...and that no restore is needed" "$(out)" "Everything else this run selected is installed and verified, so no restore is offered"
t_has "...the next step is that component alone" "$(out)" "next: sh '$REPO/bin/deploy.sh' --apply --only yard --live"
t_eq "...yard's --check is not asked: its failure is said once" 0 "$(grep -c "^just $STUB_PI install --check" "$LOGF" || :)"
t_eq "...fleet's is" 1 "$(grep -c "^just $STUB_PO install --check" "$LOGF" || :)"
t_exit "...every FAIL followed by its fix line" 0 fixfollows

t_section "both fail: one next step for both"
two bfail; rc_apply "$STUB_PI" 1; rc_apply "$STUB_PO" 1
run 'y\nn\n' --apply --live
t_eq "the deploy fails" 1 "$RC"
t_has "...both in the next step" "$(out)" "--apply --only yard,fleet --live"
t_hasnt "...no restore is offered" "$(out)" "Restore the snapshot now?"

t_section "a Harbor check that fails too still offers the restore"
two hfail; rc_apply "$STUB_PO" 1
STUB_FV=bash; export STUB_FV; run 'y\nn\nn\n' --apply --live; unset STUB_FV
t_eq "the deploy fails" 1 "$RC"
t_has "...fleet's failure is named" "$(out)" "  FAIL: not installed: fleet:"
t_has "...with its own next step" "$(out)" "next: sh '$REPO/bin/deploy.sh' --apply --only fleet --live"
t_has "...only Harbor's own failure is counted as a verification" "$(out)" "installed, but 1 verification(s) failed"
t_has "...and the restore is offered" "$(out)" "Restore the snapshot now?"

t_section "a build that does not match its tree after its own install is that repo's failure too"
fixture xcheck; echo 1 > "$STUB_PI/.rc.check"
run 'y\nn\n' --apply --live
t_eq "the deploy fails" 1 "$RC"
t_has "...saying which" "$(out)" "  FAIL: yard: the installed build differs from its tree (just install --check, rc=1)"
t_hasnt "...no restore is offered" "$(out)" "Restore the snapshot now?"
t_has "...the next step is that component alone" "$(out)" "next: sh '$REPO/bin/deploy.sh' --apply --only yard --live"

t_section "a clone that fell behind during the run is fast-forwarded before its install"
two behind; OLD="$(head_of "$STUB_PI")"; during "$(merged "$STUB_PI")"
run 'y\nn\n' --apply --live
t_eq "yard behind: the deploy passes" 0 "$RC"
t_has "...the run says from where to where" "$(out)" "  ok: yard: fast-forwarded $STUB_PI from $(printf %.9s "$OLD") to $(git -C "$STUB_PI" rev-parse --short=9 HEAD) (1 commit(s) merged"
t_has "...the clone holds the merged commit" "$(git -C "$STUB_PI" log -1 --format=%s)" "merged"
t_eq "...and is at origin's main" "$(main_of "$STUB_PI")" "$(head_of "$STUB_PI")"
t_eq "...the guard copied from yard is installed again, before yard's own install" "prod-guard-install.sh,prod-guard-install.sh,just," \
  "$(grep -e '^prod-guard-install.sh .*--apply' -e "^just $STUB_PI install --apply" "$LOGF" | awk '{print $1}' | tr '\n' ',')"
two fbehind; during "$(merged "$STUB_PO")"
run 'y\nn\n' --apply --live
t_eq "fleet behind: the deploy passes" 0 "$RC"
t_eq "...fleet's clone moved" "$(main_of "$STUB_PO")" "$(head_of "$STUB_PO")"
t_eq "...and the guard, which is yard's, is installed once" 1 "$(applies prod-guard-install.sh)"
two onlyyard; unset STUB_HOOK_policyconstitutioninstallsh
_m="$(merged "$STUB_PI")"; printf '%s\n' "$_m" > "$STUB_PI.during.dry"  # merged after the sync check, before the prompt
run 'y\nn\n' --apply --only yard --live
t_eq "--only yard, behind: the deploy passes" 0 "$RC"
t_has "...its clone moved" "$(out)" "yard: fast-forwarded"
t_eq "...and the guard, which was not selected, is left alone" 0 "$(applies prod-guard-install.sh)"
two still; during ':'
run 'y\nn\n' --apply --live
t_eq "nothing merged: the deploy passes" 0 "$RC"
t_hasnt "...and moves no clone" "$(out)" "fast-forwarded"
t_eq "...the guard is installed once" 1 "$(applies prod-guard-install.sh)"

t_section "a guard that can not be installed again is Harbor's own failure"
two reguard; during "$(merged "$STUB_PI")"
printf '#!/bin/sh\necho "  FAIL: stub"; echo "  fix: none automatic — see the stub"; exit 1\n' > "$T/badguard"
STUB_HOOK_skillcatalogsh="cp '$T/badguard' '$REPO/bin/prod-guard-install.sh'"; export STUB_HOOK_skillcatalogsh
run 'y\nn\n' --apply --live; unset STUB_HOOK_skillcatalogsh
t_eq "the deploy fails" 1 "$RC"
t_has "...naming the step" "$(out)" "stopped at: prod-guard-install.sh --live --apply (after yard moved)"
t_eq "...yard's own install did not run" 0 "$(applies "just $STUB_PI install")"
t_has "...and the restore is offered" "$(out)" "Restore the snapshot now?"

t_section "a clone that is not clean, on main and only behind is left alone"
unmoved() { # <case> <what else happens to yard's clone during the run>
  two "$1"; OLD="$(head_of "$STUB_PI")"; _m="$(merged "$STUB_PI")"; during "$_m; cd '$STUB_PI' && $2"
  run 'y\nn\n' --apply --live
  t_hasnt "$1: not fast-forwarded" "$(out)" "fast-forwarded"
  t_eq "$1: its own installer is still asked" 1 "$(applies "just $STUB_PI install")"
}
unmoved dirty 'echo mine > new.txt'
t_eq "...the clone is where it was" "$OLD" "$(head_of "$STUB_PI")"
t_eq "...with its file" mine "$(cat "$STUB_PI/new.txt")"
unmoved ahead 'echo mine > new.txt && git add -A && git -c user.name=t -c user.email=t@t commit -qm mine'
t_eq "...its own commit is still the tip" mine "$(git -C "$STUB_PI" log -1 --format=%s)"
unmoved branch 'git switch -q -c feat/x'
t_eq "...the clone is where it was" "$OLD" "$(head_of "$STUB_PI")"
unmoved offline "git remote set-url origin '$T_TMP/nowhere.git'"
t_eq "...the clone is where it was" "$OLD" "$(head_of "$STUB_PI")"
unset STUB_HOOK_policyconstitutioninstallsh

t_section "a child's apply-time refusal becomes deploy's own FAIL and fix lines (harbor#736)"
xrfail2() { fixture "$1"; echo 1 > "$STUB_PO/.rc.apply"; }
xrfail2 xrline
printf '  FAIL: not in sync with origin/main (ahead 0, behind 5)\n  fix: git -C /x/po pull --ff-only origin main\n' > "$STUB_PO/.out.apply"
run 'y\nn\n' --apply --live
t_eq "a child refusing at apply fails the deploy" 1 "$RC"
t_eq "...deploy's FAIL carries the child's reason" "  FAIL: not installed: fleet: just install --apply (rc=1) — not in sync with origin/main (ahead 0, behind 5)" \
  "$(grep '^  FAIL: not installed' "$T/out.txt")"
t_eq "...and its fix is the child's" "  fix: git -C /x/po pull --ff-only origin main" "$(grep -A1 '^  FAIL: not installed' "$T/out.txt" | sed -n 2p)"
t_hasnt "...no pointer to lines that are not there" "$(out)" "see its FAIL and fix lines above"
t_has "...and the same line is in deploy's log file" "$(dlog)" "FAIL: not installed: fleet: just install --apply (rc=1) — not in sync with origin/main (ahead 0, behind 5)"
t_exit "...every FAIL followed by its fix line" 0 fixfollows
xrfail2 xrlegacy
printf 'refusing --apply:\n    - not in sync with origin/main (ahead 0, behind 5)\n    - on '"'"'feat/x'"'"', not main\n' > "$STUB_PO/.out.apply"
run 'y\nn\n' --apply --live
t_has "an older child's report: its first reason, in deploy's FAIL" "$(out)" "  FAIL: not installed: fleet: just install --apply (rc=1) — not in sync with origin/main (ahead 0, behind 5)"
t_has "...its second as a FAIL of its own" "$(out)" "  FAIL: fleet: on 'feat/x', not main"
t_has "...a fix that says the child gave none, and where its dry run is" "$(out)" "  fix: none automatic — see the output above, where fleet gave no fix; \`just install\` in $STUB_PO is its dry run"
t_hasnt "...two FAILs of one repo still offer no restore" "$(out)" "Restore the snapshot now?"
t_exit "...every FAIL followed by its fix line" 0 fixfollows
xrfail2 xrsilent
run 'y\nn\n' --apply --live
t_has "a child that printed neither says so" "$(out)" "  FAIL: not installed: fleet: just install --apply (rc=1) — it printed no FAIL or fix line"
t_hasnt "...and does not point at lines that are not there" "$(out)" "see its FAIL and fix lines above"
t_exit "...every FAIL followed by its fix line" 0 fixfollows
unset STUB_PI STUB_PO
t_done
