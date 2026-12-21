#!/usr/bin/env sh
# reply-handover.sh, the blocking Stop hook: a reply that hands the operator a wrong-route command (gh pr merge, an
# approve, a bare gcloud login) or a runnable one the turn never ran is blocked once; a command the turn ran and saw
# refused, the operator's own steps, prose and a second Stop pass. Transcripts are fixtures.
. "$(dirname "$0")/../../tests/lib/core.sh"; t_init
TOOL="$T_ROOT/hooks/reply-handover/reply-handover.sh"
T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; CFG="$T/cfg"; mkdir -p "$CFG"
PROMPT='{"type":"user","message":{"role":"user","content":"do the thing"}}'
RESULT='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","content":"ok"}]}}'
bash_call() { jq -nc --arg c "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"x",name:"Bash",input:{command:$c}}]}}'; }
say() { jq -nc --arg t "$1" '{type:"assistant",message:{role:"assistant",content:[{type:"text",text:$t}]}}'; }
fixture() { n="$1"; shift; printf '%s\n' "$@" > "$T/$n.jsonl"; }
run() { # <fixture> [stop_hook_active]
  printf '{"session_id":"s","transcript_path":"%s/%s.jsonl","stop_hook_active":%s}' "$T" "$1" "${2:-false}" > "$T/p.json"
  CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" > "$T/out" 2> "$T/err" < "$T/p.json"; RC=$?; }
out() { cat "$T/out"; }
F='```'

# The 2026-12-20 hand-overs, verbatim in shape.
fixture merge "$PROMPT" "$(say "Run these in your own terminal:
${F}sh
gh pr review 563 -R acme/widgets --approve
gh pr merge 563 -R acme/widgets --squash
${F}")"
fixture merge_only "$PROMPT" "$(say "${F}
gh pr merge 1824 -R VytCepas/harbor --squash
${F}")"
# The operator's 2026-12-20 paste: approve && merge with a substitution, the branch behind main; both failed.
fixture approve_chain "$PROMPT" "$(say "${F}
gh pr review 264 -R acme/monitoring --approve && gh pr merge 264 -R acme/monitoring --squash --match-head-commit \$(gh pr view 264 -R acme/monitoring --json headRefOid -q .headRefOid)
${F}")"
fixture login "$PROMPT" "$(say "${F}sh
gcloud auth login tools@example.com
gcx tools gcloud logging read 'x' --project p --limit 10
${F}")"
fixture chain "$PROMPT" "$(say "${F}
cd /w/om72 && git commit -m x && git push
${F}")"
fixture rerun_untried "$PROMPT" "$(say "${F}
gh run rerun 505 -R o/r --failed
${F}")"
fixture rerun_other "$PROMPT" "$(bash_call 'gh run view 505 -R o/r')" "$RESULT" "$(say "${F}
gh run rerun 505 -R o/r --failed
${F}")"
fixture rerun_tried "$PROMPT" "$(bash_call 'gh run rerun 505 -R o/r --failed')" "$RESULT" "$(say "Refused (HTTP 403):
${F}
gh run rerun 505 -R o/r --failed
${F}")"
fixture deploy "$PROMPT" "$(say "${F}
git -C /h pull --ff-only origin main
harbor deploy --apply --live --only inject
gcx login tools
${F}")"
fixture prose "$PROMPT" "$(say 'Merged #254 with gate-merge. Nothing for you to run; gh pr merge was not needed.')"
fixture bang "$PROMPT" "$(say 'Type this:
! gh pr merge 12 -R o/r')"
fixture old_turn "$PROMPT" "$(say "${F}
gh pr merge 1 -R o/r
${F}")" "$PROMPT" "$(say 'Done.')"

t_section "wrong routes are blocked, with the right route named"
run merge; t_has "gh pr merge: block" "$(out)" '"decision":"block"'
t_has "...stamped with its id" "$(out)" '[check:session.reply-handover]'
t_has "...naming gate-merge.sh" "$(out)" 'gate-merge.sh'
t_has "an approve is named wrong too" "$(out)" 'no approval is needed'
t_has "...and the disable switch" "$(out)" 'reply-handover.off'
t_eq "...exit 0 (the verdict is JSON, never exit 2)" 0 "$RC"
run merge_only; t_has "gh pr merge alone: block, naming it wrong" "$(out)" 'wrong: `gh pr merge 1824'
t_has "...and why the gate lands it" "$(out)" 'the App bypasses the review rule'
run approve_chain; t_has "the operator's approve && merge chain: the approve is wrong" "$(out)" 'wrong: `gh pr review 264'
t_has "...and the merge is wrong" "$(out)" 'wrong: `gh pr merge 264'
run login; t_has "a bare gcloud login: block, naming gcx login" "$(out)" 'gcx login <role>'
t_has "an untried gcx call in the same block is named runnable" "$(out)" 'runnable: `gcx tools gcloud logging read'
run bang; t_has "a ! line outside a fence is judged too" "$(out)" '"decision":"block"'

t_section "runnable commands pass only when the turn ran them"
run rerun_untried; t_has "gh run rerun never tried: block" "$(out)" 'this turn never ran it'
run rerun_other; t_has "a different gh command with the same first two words is not the tried one: block" "$(out)" 'this turn never ran it'
run rerun_tried; t_eq "gh run rerun tried and refused: passes" "" "$(out)"
run chain; t_has "a chain is split: git commit judged" "$(out)" 'runnable: `git commit -m x`'
t_has "...and git push" "$(out)" 'runnable: `git push`'

t_section "the operator's own steps, prose, an old turn and the second Stop pass"
run deploy; t_eq "harbor deploy --apply and gcx login are the operator's; git pull is not judged" "" "$(out)"
run prose; t_eq "a command named in prose, not handed over: passes" "" "$(out)"
run old_turn; t_eq "only the last turn counts" "" "$(out)"
run merge true; t_eq "stop_hook_active: passes (one block per turn)" "" "$(out)"
touch "$CFG/reply-handover.off"; run merge; t_eq "the sentinel turns it off" "" "$(out)"; rm -f "$CFG/reply-handover.off"
REPLY_HANDOVER=off; export REPLY_HANDOVER; run merge; t_eq "REPLY_HANDOVER=off turns it off" "" "$(out)"; unset REPLY_HANDOVER

t_done
