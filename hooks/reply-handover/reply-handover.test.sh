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
t_has "...and says the merge needs no operator, a queued one apart" "$(out)" 'a merge needs no operator unless it answers that it queued'; t_has "...with the sandbox off, as gate-merge.sh asks" "$(out)" 'with the sandbox off'; t_hasnt "...so it sends nobody to ask for a yes" "$(out)" 'AskUserQuestion'
t_has "...and why the gate lands it" "$(out)" 'the App bypasses the review rule'
run approve_chain; t_has "the operator's approve && merge chain: the approve is wrong" "$(out)" 'wrong: `gh pr review 264'
t_has "...and the merge is wrong" "$(out)" 'wrong: `gh pr merge 264'
run login; t_has "a bare gcloud login: block, naming gcx login" "$(out)" 'gcx login <role>'
t_has "an untried gcx call in the same block is named runnable" "$(out)" 'runnable: `gcx tools gcloud logging read'
run bang; t_has "a ! line outside a fence is judged too" "$(out)" '"decision":"block"'

t_section "runnable commands pass only when the turn ran them"
run rerun_untried; t_has "gh run rerun never tried: block" "$(out)" 'nothing of this kind failed'
run rerun_other; t_has "a different gh command with the same first two words is not the tried one: block" "$(out)" 'nothing of this kind failed'
run rerun_tried; t_eq "gh run rerun tried and refused: passes" "" "$(out)"
run chain; t_has "a chain is split: git commit judged" "$(out)" 'runnable: `git commit -m x`'
t_has "...and git push" "$(out)" 'runnable: `git push`'

t_section "a hand-over passes once this session saw that kind of command fail (harbor#1932)"
ERROR='{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"x","is_error":true,"content":"HTTP 403"}]}}'
hand() { say "${F}
$1
${F}"; }
after() { # <fixture> <command run an earlier turn> <its result> <command handed over now>
  fixture "$1" "$PROMPT" "$(bash_call "$2")" "$3" "$(say 'Not yet.')" "$PROMPT" "$(hand "$4")"; run "$1"; }
after push_failed 'cd /w/a && git -C /w/a push -u origin x' "$ERROR" 'git push -u origin x'; t_eq "a push refused in an earlier turn: passes" "" "$(out)"
after push_ran 'git push -u origin x' "$RESULT" 'git push -u origin y'; t_has "a push that went through is no refusal: block" "$(out)" 'nothing of this kind failed'
after gate_failed '/c/bin/gate-merge.sh o/r 5' "$ERROR" 'gh pr merge 5 -R o/r --squash'; t_eq "the merge gate refused this repo: passes" "" "$(out)"
after gate_other '/c/bin/gate-merge.sh o/other 5' "$ERROR" 'gh pr merge 5 -R o/r --squash'; t_has "it refused another repo: block" "$(out)" 'wrong: `gh pr merge 5'
after gate_prefix 'sh /c/bin/gate-merge.sh o/r-two 5' "$ERROR" 'gh pr merge 5 -R o/r --squash'; t_has "it refused a repo whose name only begins the same: block" "$(out)" 'wrong: `gh pr merge 5'
after merge_raw 'gh pr merge 5 -R o/r' "$ERROR" 'gh pr merge 5 -R o/r'; t_has "the raw merge failed, the gate was never asked: block" "$(out)" 'wrong: `gh pr merge 5'
after run_named 'grep -n "gh run rerun" notes.md | cat' "$ERROR" 'gh run rerun 9 -R o/r'; t_has "a failed search for the words is no failed command: block" "$(out)" 'nothing of this kind failed'
after push_named 'grep -c "git push" notes.md' "$ERROR" 'git push'; t_has "...nor for a push" "$(out)" 'nothing of this kind failed'
after push_second "$(printf 'cat > f <<E\nx\nE\nGIT_TRACE=1 git push -u origin x')" "$ERROR" 'git push -u origin x'; t_eq "a push on the last line of the failed call: passes" "" "$(out)"
after gate_number '/c/bin/gate-merge.sh o/r 5' "$ERROR" 'gh pr merge 5 --squash'; t_eq "no repo named: the same PR number was refused: passes" "" "$(out)"
after gate_number2 '/c/bin/gate-merge.sh o/r 5' "$ERROR" 'gh pr merge 7 --squash'; t_has "...another number: block" "$(out)" 'wrong: `gh pr merge 7'
after api_read 'gh api repos/o/r/branches/main' "$ERROR" 'gh api -X DELETE repos/o/r/hooks/1'; t_has "a read through the API failed, this one writes: block" "$(out)" 'nothing of this kind failed'
after api_write 'gh api -X PUT repos/o/r/actions/variables/x -f value=1' "$ERROR" 'gh api -X DELETE repos/o/r/hooks/1'; t_eq "a write failed before: passes" "" "$(out)"
after gate_ran '/c/bin/gate-merge.sh o/r 5' "$RESULT" 'gh pr merge 6 -R o/r'; t_has "it did not refuse: block" "$(out)" 'wrong: `gh pr merge 6'
after merge_ran 'gh pr merge 6 -R o/r' "$RESULT" 'gh pr merge 6 -R o/r'; t_has "a merge tried by the wrong route is not a refusal: block" "$(out)" 'wrong: `gh pr merge 6'
after gcx_failed 'gcx tools gcloud logging read x' "$ERROR" 'gcx tools gcloud logging read y'; t_eq "gcx: the same role, tool and service refused before: passes" "" "$(out)"
after gcx_other 'gcx tools gcloud storage ls' "$ERROR" 'gcx tools gcloud logging read y'; t_has "gcx: another service of the same tool is another kind: block" "$(out)" 'nothing of this kind failed'

after odd_text 'bash .agents/scripts/x[1.sh (a|b' "$ERROR" 'bash .agents/scripts/y[2.sh
gh run rerun 9 -R o/r'
t_has "text that would be a broken pattern does not end the check" "$(out)" 'runnable: `gh run rerun 9'

t_section "what is the operator's by design is never sent back (harbor#1936)"
_seen=0
while IFS="$(printf '\t')" read -r _verb _script _; do
  case "$_script" in 'deploy.sh'*) ;; *) continue ;; esac
  _seen=$((_seen + 1)); fixture own "$PROMPT" "$(hand "$_verb --apply --live")"; run own
  t_eq "$_verb --apply runs deploy.sh: passes" "" "$(out)"
done < "$T_ROOT/contracts/verbs.tsv"
t_eq "...for every such verb of contracts/verbs.tsv, and there are some" yes "$([ "$_seen" -gt 3 ] && echo yes)"
for _c in 'harbor access add some-id --value-stdin' 'harbor access rotate some-id --value-stdin' 'gcx tools gcloud auth login tools@example.com' 'gcx login tools' \
          'gcx tools gcloud secrets versions access latest --secret s --project p | pbcopy' \
          'gcx tools gcloud iam service-accounts delete a@b --project p' 'gcx tools gcloud projects add-iam-policy-binding p --member m'; do
  fixture own "$PROMPT" "$(hand "$_c")"; run own; t_eq "$_c: passes" "" "$(out)"
done
fixture plan "$PROMPT" "$(hand 'harbor skills --live')"; run plan; t_has "a plan (no --apply) is the agent's: block" "$(out)" 'runnable: `harbor skills --live'

t_section "a turn is judged whatever its commands and its transcript look like (harbor#1932)"
HANDS="$(say "${F}
gh pr merge 7 -R o/r
${F}")"
many() { _i=0; while [ "$_i" -lt "$1" ]; do bash_call "echo $_i"; printf '%s\n' "$RESULT"; _i=$((_i + 1)); done; }
for _n in 2 5 50; do
  fixture "after_$_n" "$PROMPT" "$(many "$_n")" "$HANDS"; run "after_$_n"
  t_has "$_n commands in the turn: still blocked" "$(out)" 'wrong: `gh pr merge 7'
done
fixture multiline "$PROMPT" "$(bash_call "cat > a.txt <<'E'
one
two
E")" "$RESULT" "$(bash_call 'gh run rerun 505 -R o/r --failed')" "$RESULT" "$(say "Refused:
${F}
gh run rerun 505 -R o/r --failed
${F}")"
run multiline; t_eq "a command tried after one with several lines counts as tried" "" "$(out)"
fixture broken "$PROMPT" '{"type":"assistant","message":{"role":"assi' "$(bash_call 'ls')" "$RESULT" "$HANDS"
run broken; t_has "a broken line in the transcript: the rest is judged" "$(out)" 'wrong: `gh pr merge 7'
fixture torn "$PROMPT" "$(bash_call 'ls')" "$RESULT" "$HANDS" '{"type":"system","subt'
run torn; t_has "a last line that is still being written: the rest is judged" "$(out)" 'wrong: `gh pr merge 7'
awk 'BEGIN { for (i = 0; i < 20000; i++) print "some words on a line" }' > "$T/long.txt"   # 400 KB
{ printf '%s\n' "$PROMPT"
  jq -Rsc '{type:"assistant",message:{role:"assistant",content:[{type:"tool_use",id:"x",name:"Bash",input:{command:("cat > x <<E\n" + . + "E")}}]}}' "$T/long.txt"
  printf '%s\n%s\n' "$RESULT" "$HANDS"; } > "$T/long.jsonl"
cpu() { times > "$T/times"; awk 'NR == 2 { split($1, a, /[ms]/); print int(a[1] * 60 + a[2]) }' "$T/times"; }   # seconds the children used, whatever the load
cpu > "$T/t0"; run long; cpu > "$T/t1"; _t=$(($(cat "$T/t1") - $(cat "$T/t0")))
t_has "a 400 KB command in the turn: still blocked" "$(out)" 'wrong: `gh pr merge 7'
t_eq "...with under 10 s of processor time (it took more than 30)" yes "$([ "$_t" -lt 10 ] && echo yes || echo "no: $_t s")"

t_section "a check that could not judge says so in the ledger"
LCFG="$T/live"; mkdir -p "$LCFG/hooks" "$LCFG/bin" "$LCFG/MEMORY/OBSERVABILITY/h1"
cp "$TOOL" "$LCFG/hooks/reply-handover.sh"; cp "$T_ROOT/bin/library-admission.sh" "$LCFG/bin/"
printf 'h1\n' > "$LCFG/.helm-obs-host"; LEDGER="$LCFG/MEMORY/OBSERVABILITY/h1/guard-decisions.jsonl"; : > "$LEDGER"; chmod 500 "$LCFG/MEMORY/OBSERVABILITY/h1"
installed() { # <fixture>: the same hook from an installed config folder, where the ledger is
  printf '{"session_id":"s","transcript_path":"%s/%s.jsonl","stop_hook_active":false}' "$T" "$1" \
    | CLAUDE_CONFIG_DIR="$CFG" sh "$LCFG/hooks/reply-handover.sh" > "$T/out" 2> "$T/err"; RC=$?; }
printf 'not a transcript\nnor this\n' > "$T/garbage.jsonl"
installed garbage; t_eq "a transcript with nothing readable: exit 0, no block" "0 " "$RC $(out)"
t_eq "...and one record says that the check did not judge" 1 "$(grep -c 'reply-handover-unread' "$LEDGER")"
installed prose; t_eq "a clean reply leaves no such record" 1 "$(grep -c 'reply-handover-unread' "$LEDGER")"
installed merge_only; t_has "...and the installed hook blocks as the checkout's does" "$(out)" 'wrong: `gh pr merge 1824'

t_section "the operator's own steps, prose, an old turn and the second Stop pass"
run deploy; t_eq "harbor deploy --apply and gcx login are the operator's; git pull is not judged" "" "$(out)"
run prose; t_eq "a command named in prose, not handed over: passes" "" "$(out)"
run old_turn; t_eq "only the last turn counts" "" "$(out)"
run merge true; t_eq "stop_hook_active: passes (one block per turn)" "" "$(out)"
touch "$CFG/reply-handover.off"; run merge; t_eq "the sentinel turns it off" "" "$(out)"; rm -f "$CFG/reply-handover.off"
REPLY_HANDOVER=off; export REPLY_HANDOVER; run merge; t_eq "REPLY_HANDOVER=off turns it off" "" "$(out)"; unset REPLY_HANDOVER

t_done
