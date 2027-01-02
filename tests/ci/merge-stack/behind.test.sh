#!/usr/bin/env sh
# harbor merge-stack, a pinned PR BEHIND its base (strict required checks): the stack brings it up to date (gh pr update-branch,
# a merge of the default branch into the head), judges the NEW head's CI, and merges pinned to it; the old head's agent-review
# is carried to the new head (D-99). A failed update, a red new head and a non-update head refuse. Mutants must go red.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/ci/merge-stack/fixture.sh"
PL="$T_TMP/plan"; MS_STRICT=1; export MS_STRICT
run() { sh "${1:-$GMS}" merge "$PL" >"$T_TMP/out" 2>&1; echo $?; }
OUT() { cat "$T_TMP/out"; }
pin() { sed -i.b "s/^pr 11\$/pr 11 $1/" "$PL"; }
# PR 11 pinned on its head, with main one commit ahead of it (no conflict): BEHIND
behind() { ms_world harbor; ms_branch feat; ms_add a.txt one; ms_push feat; ms_pr 11 feat "feat"; HEAD1="$(ms_tip feat)"
  ms_main b.txt other; ms_plan "$PL" 11; pin "head $HEAD1"; }
reviewed() { printf '[{"context":"agent-review","state":"success"}]\n' > "$MS_FIX/statuses/$HEAD1"; }
on_main() { git --git-dir="$MS_BARE" show "main:$1" 2>/dev/null; }

t_section "BEHIND: updated, judged on the new head, merged pinned to it"
behind
t_eq "exit 0" 0 "$(run)"
NEW="$(sed -n 's/.*--match-head-commit //p' "$MS_FIX/args.log")"
t_eq "the branch was updated once, by gh" "pr update-branch 11 -R acme/widgets" "$(cat "$MS_FIX/update.log")"
t_eq "the merge is pinned to the NEW head" "$(ms_tip feat)" "$NEW"
t_eq "...which is not the old one" no "$([ "$NEW" = "$HEAD1" ] && echo yes || echo no)"
t_eq "the new head is the old head plus a merge of main" "$HEAD1" "$(git --git-dir="$MS_BARE" rev-parse "$NEW^1")"
t_has "the log says it was updated" "$(OUT)" "updated: $HEAD1 -> $NEW"
t_eq "the PR's change and main's are both on main" "one other" "$(printf '%s %s' "$(on_main a.txt)" "$(on_main b.txt)")"
t_eq "no admin override and no forced push anywhere" 0 "$(grep -cE -- '--admin|--force' "$MS_FIX/calls.log" || true)"
t_eq "no review on the old head: none is invented for the new one" "" "$(cat "$MS_FIX/status-post.log" 2>/dev/null)"
ms_mutant "M1 a BEHIND PR is not updated" 's/^    if \[ -n "\$_pin" \]; then catch_up.*$/    true/'
behind; t_eq "the mutant meets the stale-head refusal: exit 1 (red-proof)" 1 "$(run "$M/bin/gate-merge-stack.sh")"
t_eq "...and nothing was updated" "" "$(cat "$MS_FIX/update.log" 2>/dev/null)"

t_section "a PR that is not behind is not touched"
ms_world harbor; ms_branch feat; ms_add a.txt one; ms_push feat; ms_pr 11 feat; HEAD1="$(ms_tip feat)"; ms_plan "$PL" 11; pin "head $HEAD1"
t_eq "exit 0" 0 "$(run)"
t_eq "no update-branch call" "" "$(cat "$MS_FIX/update.log" 2>/dev/null)"
t_eq "merged on the pinned head" "--squash --merge 11 --match-head-commit $HEAD1" "$(cat "$MS_FIX/args.log")"

t_section "the agent-review on the old head is carried to the new one (D-99)"
behind; reviewed
t_eq "exit 0" 0 "$(run)"
NEW="$(ms_tip feat)"
t_has "agent-review success posted on the new head" "$(cat "$MS_FIX/status-post.log")" "repos/acme/widgets/statuses/$NEW -f state=success -f context=agent-review"
t_has "and the log says it was carried" "$(OUT)" "agent-review carried from $HEAD1 to $NEW"
ms_mutant "M2 the review is not carried" 's/^  if \[ "\$_rv" = success \]; then$/  if false; then/'
behind; reviewed; run "$M/bin/gate-merge-stack.sh" >/dev/null
t_eq "the mutant leaves the new head without agent-review" "" "$(cat "$MS_FIX/status-post.log" 2>/dev/null)"

t_section "a head nobody reviewed stays called so on the new one (D-111)"
behind; printf '[{"context":"agent-review","state":"success","description":"NOT REVIEWED: the max lane"}]\n' > "$MS_FIX/statuses/$HEAD1"
t_eq "exit 0" 0 "$(run)"
t_has "the carried status says that nobody reviewed it" "$(cat "$MS_FIX/status-post.log")" "-f description=NOT REVIEWED: carried from"
behind; reviewed; run >/dev/null
t_has "a reviewed head is carried as before" "$(cat "$MS_FIX/status-post.log")" "-f description=carried from"

t_section "an update GitHub refuses (a conflict) stops with the reason, merging nothing"
behind; echo "merge conflict between base and head" > "$MS_FIX/update-refuse"
t_eq "exit 1" 1 "$(run)"
t_has "the conflict is named" "$(OUT)" "could not bring it up to date with main"
t_has "...with GitHub's own words" "$(OUT)" "merge conflict between base and head"
t_eq "the head did not move" "$HEAD1" "$(ms_tip feat)"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"
ms_mutant "M3 a failed update is ignored" 's/ || die "#\$1: GitHub could not bring it up to date[^"]*"[^"]*"[^"]*"$/ || :/'
behind; echo x > "$MS_FIX/update-refuse"
t_eq "the mutant would go on, so it no longer exits 1 with the conflict named" no "$(run "$M/bin/gate-merge-stack.sh" >/dev/null; grep -q 'could not bring it up to date' "$T_TMP/out" && echo yes || echo no)"

t_section "the new head's CI red: refused, never merged"
behind; printf '[{"databaseId":901,"status":"completed","conclusion":"failure"}]\n' > "$MS_FIX/update-runs"
printf 'failure' >"$MS_FIX/view/901"; echo 1 > "$MS_FIX/watch/901"
t_eq "exit 1" 1 "$(run)"
t_has "the red run on the new head is named" "$(OUT)" "CI run 901 is red"
t_eq "the branch was updated" "1" "$(wc -l < "$MS_FIX/update.log" | tr -d ' ')"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"
t_eq "the PR is still open" OPEN "$(cat "$MS_FIX/pr/11.state")"

# the stub's update, changed in one line: <sed expr on the stub gh>
tamper() { sed -i.b "$1" "$T_BIN/gh"; }
PUSHLINE='^    git -C "\$u" push -q origin "HEAD:refs\/heads\/\$br"$'
t_section "a head that is not the old head plus a merge of main is needs-rebase (exit 3)"
behind   # a commit on top of the update: the first parent is the merge, not the judged head
tamper "s/$PUSHLINE/    echo ride > \"\$u\/ride.txt\"; git -C \"\$u\" add -A; git -C \"\$u\" commit -q -m ride; git -C \"\$u\" push -q origin \"HEAD:refs\/heads\/\$br\"/"
t_eq "exit 3" 3 "$(run)"
t_has "it names needs-rebase" "$(OUT)" "needs-rebase #11"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"
behind   # the right parents, but the merge commit also carries a file of its own: the tree is not the merge's
tamper "s/$PUSHLINE/    echo evil > \"\$u\/evil.txt\"; git -C \"\$u\" add -A; git -C \"\$u\" commit -q --amend --no-edit; git -C \"\$u\" push -q origin \"HEAD:refs\/heads\/\$br\"/"
reviewed
t_eq "extra content under the right parents: exit 3" 3 "$(run)"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"
t_eq "...and no review was carried to it" "" "$(cat "$MS_FIX/status-post.log" 2>/dev/null)"
ms_mutant "M4 the tree is not compared" 's/\[ "\$_mt" = "\$(git -C "\$H" rev-parse "\$_n^{tree}")" \]/true/'
behind; tamper "s/$PUSHLINE/    echo evil > \"\$u\/evil.txt\"; git -C \"\$u\" add -A; git -C \"\$u\" commit -q --amend --no-edit; git -C \"\$u\" push -q origin \"HEAD:refs\/heads\/\$br\"/"
t_eq "the mutant merges the tampered head" 0 "$(run "$M/bin/gate-merge-stack.sh")"
behind   # a second parent that is not on main
tamper "s/git -C \"\$u\" merge -q --no-edit \"origin\/\$MS_DEF\"/git -C \"\$u\" checkout -q -b side \"origin\/\$MS_DEF\" \&\& echo s > \"\$u\/side.txt\" \&\& git -C \"\$u\" add -A \&\& git -C \"\$u\" commit -q -m side \&\& git -C \"\$u\" checkout -q --detach \"origin\/\$br\" \&\& git -C \"\$u\" merge -q --no-edit side/"
t_eq "a merge of a commit that is not main's: exit 3" 3 "$(run)"

t_section "an unreadable agent-review status stops the run instead of skipping the carry"
behind; : > "$MS_FIX/statuses/$HEAD1.fail"
t_eq "exit 1" 1 "$(run)"
t_has "it says it cannot read them" "$(OUT)" "cannot read the statuses of $HEAD1"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"

t_section "update-branch that never moves the head stops; a PR whose state is UNKNOWN is read again"
behind; : > "$MS_FIX/update-nomove"
t_eq "exit 1" 1 "$(run)"
t_has "it names the head that did not move" "$(OUT)" "its head never moved off $HEAD1"
t_eq "nothing was merged" "" "$(cat "$MS_FIX/merge.log" 2>/dev/null)"
behind; echo 2 > "$MS_FIX/unknown-n"
t_eq "UNKNOWN twice, then BEHIND: still updated and merged, exit 0" 0 "$(run)"
t_eq "...with one update" "1" "$(wc -l < "$MS_FIX/update.log" | tr -d ' ')"
ms_mutant "M5 UNKNOWN is read once" 's/\[ "\$_ms" = UNKNOWN \] \&\& \[ "\$_i" -lt 6 \] || break/break/'
behind; echo 2 > "$MS_FIX/unknown-n"; run "$M/bin/gate-merge-stack.sh" >/dev/null
t_eq "the mutant does not update a PR whose state read UNKNOWN (red-proof)" "" "$(cat "$MS_FIX/update.log" 2>/dev/null)"
ms_mutant "M6 an unreadable status is read as none" 's/_st="\$(gh api "repos\/\$R\/commits\/\$2\/statuses?per_page=100")" || die .*$/_st="$(gh api "repos\/$R\/commits\/$2\/statuses?per_page=100" 2>\/dev\/null || :)"/'
behind; : > "$MS_FIX/statuses/$HEAD1.fail"
t_eq "the mutant merges the new head unreviewed (red-proof)" 0 "$(run "$M/bin/gate-merge-stack.sh")"
t_done
