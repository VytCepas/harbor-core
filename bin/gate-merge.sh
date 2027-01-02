#!/usr/bin/env sh
# gate-merge.sh (harbor#1018) — the unattended merge: a PR whose change touches no protected path, green on its
# exact head, merged at that head by the ship.config `method` (default squash). Where ship.config says `agent-review
# required`, every head needs a successful `agent-review` status (bin/gate-review.sh) and a protected PR lands on it.
# A protected PR also merges when the ship.config `approver` approved that head on GitHub; else it is queued (D-99, §4).
#
#   <cfg>/bin/gate-merge.sh <owner/repo> <pr>
#
# Runs only as the installed copy, the path its allow rule names. Refuses while <cfg>/.harbor-autoship.off exists,
# for a repo with no .agents/ship.config on its default branch, for a red or moving head, and for a protected change:
# that one is queued and its exact approve command printed. Refuses too when the ledger or the queue cannot be
# written, as inside the Bash sandbox: run it with the sandbox off. The manifest and register are read from GitHub,
# never from a local checkout. Exit 0 merged, 1 refused (the FAIL line says why), 2 usage. There is no override.
set -eu
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -P -- "$HERE" && pwd -P)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2   # stdout carries only a queued approve command
. "$HERE/library-log.sh"
. "$HERE/library-gate.sh"
log_init gate-merge
usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; }
case "${1:-}" in -h|--help) usage; exit 0 ;; esac
[ $# -eq 2 ] && gate_repo_ok "$1" && case "$2" in ''|*[!0-9]*) false ;; esac \
  || { usage >&2; exit 2; }
gate_init gate-merge.sh
R="$1"; N="$2"
log_head "merge $R#$N"
! gate_killed || die "the kill switch $GATE_CFG/.harbor-autoship.off exists: no unattended merge" "rm $GATE_CFG/.harbor-autoship.off   # the operator, from a terminal"
gate_fetch_conf "$R"
[ -f "$GATE_ROOT/$GATE_MANIFEST" ] || die "$R has no .agents/ship.config on $GATE_MAIN: nothing about it is unattended" "gh pr view $N -R $R   # a person merges it"
gate_records_ready "$GATE_BIN/gate-merge.sh $R $N"
A="$(gate_pr_head "$N")"
gate_pr_paths "$A" >"$GATE_TMP/paths"
rc=0; gate_classify "$GATE_ROOT" <"$GATE_TMP/paths" >"$GATE_TMP/protected" || rc=$?
# `agent-review required`: every head needs the review fan-out's status, and a protected one lands on it (D-99).
AGR="$(gate_conf "$GATE_ROOT" agent-review | head -1)"; AGOK=no
[ -z "$AGR" ] || ! gate_agent_reviewed "$A" || AGOK=yes
AGFIX="spawn audit-review-fanout on the branch, fix what it confirms, $GATE_RECORD_FORM, then gate-push (it sets agent-review on the head)"
case "$rc" in
  0) log_ok "$R#$N at $A touches no protected path ($(grep -c . "$GATE_TMP/paths") path(s))"
     [ -z "$AGR" ] || [ "$AGOK" = yes ] || { gate_ledger merge-auto "$R $N $A" refused-unreviewed
       die "$R#$N at $A has no agent-review status: $R's ship.config requires the review on every head (D-99)" "$AGFIX"; } ;;
  1) while IFS="$GATE_TAB" read -r _ p c; do log_note "protected: $p ($c)"; done <"$GATE_TMP/protected"
     if [ "$AGOK" = yes ]; then
       case "$GATE_REVIEW_SAYS" in
         "NOT REVIEWED"*) _act=merge-max-lane; log_warn "$R#$N: nobody reviewed $A; the operator's max lane is its approval in $R (D-111)" ;;
         *) _act=merge-agent-reviewed; log_ok "$R#$N: the agent review passed at $A, which is the approval in $R (D-99)" ;;
       esac
       gate_merge_pr "$N" "$A" "$_act"
       gate_queue_close "$(gate_qid merge "$R" "$N" "$A")" merged
       log_end; exit $?
     fi
     [ -z "$AGR" ] || log_note "or $AGFIX"
     if gate_gh_approved "$N" "$A"; then
       log_ok "$R#$N: $(gate_conf "$GATE_ROOT" approver | head -1) approved $A on GitHub, which is the approval (D-99)"
       gate_merge_pr "$N" "$A" merge-reviewed
       gate_queue_close "$(gate_qid merge "$R" "$N" "$A")" merged
       log_end; exit $?
     fi
     [ -z "$(gate_conf "$GATE_ROOT" approver)" ] || log_note "or the operator approves it at $A on GitHub, then this command again merges it: https://github.com/$R/pull/$N/files"
     _first="$(head -1 "$GATE_TMP/protected" | cut -f2-3 | tr '\t' ' ')"
     gate_ledger merge-auto "$R $N $A" queued-protected
     gate_queue_add merge "$R" "$N" "$A" "protected: $_first"   # first: its note must not split FAIL from fix
     log_fail "$R#$N touches $(grep -c . "$GATE_TMP/protected") protected path(s): only the operator merges it"
     log_fix "$GATE_QCMD"; printf '%s\n' "$GATE_QCMD"
     log_end || :; exit 1 ;;
  *) die "the register of $R could not be read" "gh api repos/$R/contents/$(gate_register_path "$GATE_ROOT")" ;;
esac
gate_merge_pr "$N" "$A" merge-auto
log_end
