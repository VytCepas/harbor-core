#!/usr/bin/env sh
# asked-holds.test.sh (harbor#1833) — the asked holds (D-102): discarding the operator's draft and deleting a memory file are denied on every try, the identical
# retry included (DE-44), until the operator answers "Yes" to an AskUserQuestion that quotes the exact command. That yes lets one
# run through: once a run of the same command completes, the next is denied again. A stale yes (over 30 min), a "No", a yes to
# another command and a yes inside a subagent's sidechain clear nothing. Through the real engine, against a throwaway config dir.
# Red-proofs seen: hold-draft-discard back on `once: match` (the identical retry passes); hl_question_yes returning 0 always
# (the "no yes" denies fail); the spent-run reset removed (the "after the run" deny fails); the word-boundary match back to a
# plain substring (the "longer word" deny fails); the quoted-span match back to "the question contains it" (the "more arguments" deny fails); the cd tracking removed (the cd cases fail).
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; REPO="$T/repo"; HOME="$T/home"; export HOME
PK="$T_ROOT/context-rules/user"
mkdir -p "$CFG/context-rules/user" "$CFG/bin" "$REPO" "$HOME"
cp "$PK"/* "$CFG/context-rules/user/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/"
BASEP="/usr/bin:/bin"; case "$(command -v jq)" in /usr/bin/*|/bin/*) ;; *) BASEP="$BASEP:$(dirname "$(command -v jq)")" ;; esac
CTL_SHIP="$T_ROOT/standards/naming/controls.tsv"
# The asked holds as their promotion ships them: block. The shipped register keeps them warn until policy-check --promotion
# allows the promotion (28 days, policy.promotion-too-early); the last section holds the shipped rows to that.
awk -F'\t' -v OFS='\t' '$1 == "context.hold-draft-discard" || $1 == "context.hold-memory-delete" { $2 = "block" } { print }' "$CTL_SHIP" > "$T/ctl-block.tsv"

OUT=''; CTX=''; REASON=''; DEC=''
eng() { # <payload> -> OUT CTX REASON DEC, under the shipped register
  OUT="$(printf '%s' "$1" | env CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" PORT_ROOT="$T" PATH="$BASEP" \
        HARBOR_CONTEXT_CONTROLS="${CTL:-$T/ctl-block.tsv}" sh "$CFG/bin/injection-rule.sh" 2>/dev/null || true)"
  CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
  REASON="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || true)"
  DEC="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || true)"
}
bash_pl() { # <session> <command> <transcript> [permission_mode]
  jq -cn --arg s "$1" --arg c "$2" --arg tp "$3" --arg pm "${4:-default}" --arg d "$REPO" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,cwd:$d,transcript_path:$tp,permission_mode:$pm,tool_input:{command:$c}}'
}
NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
OLD="$(date -u -r $(( $(date +%s) - 7200 )) +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d '-2 hours' +%Y-%m-%dT%H:%M:%SZ)"
ask() { # <id> <question> <answer> <ts> [sidechain] -> two transcript lines: the question and the operator's answer
  jq -cn --arg i "$1" --arg q "$2" '{type:"assistant",message:{content:[{type:"tool_use",id:$i,name:"AskUserQuestion",input:{questions:[{question:$q}]}}]}}'
  jq -cn --arg i "$1" --arg q "$2" --arg a "$3" --arg ts "$4" --argjson sc "${5:-false}" \
    '{type:"user",isSidechain:$sc,timestamp:$ts,message:{content:[{type:"tool_result",tool_use_id:$i,content:"answered"}]},toolUseResult:{answers:{($q):$a}}}'
}
ran() { # <id> <command> -> a completed Bash run of that command
  jq -cn --arg i "$1" --arg c "$2" '{type:"assistant",message:{content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}}'
  jq -cn --arg i "$1" '{type:"user",message:{content:[{type:"tool_result",tool_use_id:$i,content:"ok"}]}}'
}
nospeak() { t_eq "$1" 0 "$(printf '%s' "$2" | grep -cF -- "$3")"; }

DISC='gmail-write discard r-123'
MEMF="$HOME/.claude/projects/-x/memory/old-rule.md"
for _case in "draft|hold-draft-discard|$DISC" "memory|hold-memory-delete|rm -f $MEMF"; do
  _k="${_case%%|*}"; _r="${_case#*|}"; _id="${_r%%|*}"; C="${_r#*|}"
  t_section "$_id: denied until the operator's yes, one run per yes"
  printf '{}\n' > "$T/$_k-none.jsonl"
  eng "$(bash_pl $_k-1 "$C" "$T/$_k-none.jsonl")"
  t_eq "[$_k] no yes: denied" deny "$DEC"; t_has "...the reason names the rule" "$REASON" "$_id:"
  t_has "...and says how the operator clears it" "$REASON" 'AskUserQuestion'
  eng "$(bash_pl $_k-1 "$C" "$T/$_k-none.jsonl")"
  t_eq "[$_k] the identical retry is denied too (DE-44)" deny "$DEC"
  ask q1 "Run \`$C\`?" "Yes" "$NOW" > "$T/$_k-yes.jsonl"
  eng "$(bash_pl $_k-2 "$C" "$T/$_k-yes.jsonl")"
  t_eq "[$_k] a fresh yes quoting the exact command lets it through" "" "$DEC"; nospeak "...silently" "$OUT" "$_id"
  { cat "$T/$_k-yes.jsonl"; ran b1 "$C"; } > "$T/$_k-spent.jsonl"
  eng "$(bash_pl $_k-3 "$C" "$T/$_k-spent.jsonl")"
  t_eq "[$_k] after that run completed, the next is denied: one run per yes" deny "$DEC"
  eng "$(bash_pl $_k-3b "$(printf '%s' "$C" | sed 's/ /  /')" "$T/$_k-spent.jsonl")"
  t_eq "[$_k] ...and the same command respaced is the same run, so it is denied too" deny "$DEC"
  ask q1 "Run \`$C\`?" "Yes" "$OLD" > "$T/$_k-old.jsonl"
  eng "$(bash_pl $_k-4 "$C" "$T/$_k-old.jsonl")"; t_eq "[$_k] a yes over 30 minutes old clears nothing" deny "$DEC"
  ask q1 "Run \`$C\`?" "No" "$NOW" > "$T/$_k-no.jsonl"
  eng "$(bash_pl $_k-5 "$C" "$T/$_k-no.jsonl")"; t_eq "[$_k] a No clears nothing" deny "$DEC"
  ask q1 "Run \`$C\`?" "Yes, but not this one" "$NOW" > "$T/$_k-cond.jsonl"
  eng "$(bash_pl $_k-5b "$C" "$T/$_k-cond.jsonl")"; t_eq "[$_k] a yes with a condition clears nothing" deny "$DEC"
  t_has "...and the reason says which answers clear it" "$REASON" 'with no condition'
  ask q1 "Run \`ls\`?" "Yes" "$NOW" > "$T/$_k-other.jsonl"
  ask q1 "Run \`${C}x\`?" "Yes" "$NOW" > "$T/$_k-longer.jsonl"
  eng "$(bash_pl $_k-6b "$C" "$T/$_k-longer.jsonl")"; t_eq "[$_k] a yes to a longer word (another id or file) clears nothing" deny "$DEC"
  ask q1 "Run \`$C --project other\`?" "Yes" "$NOW" > "$T/$_k-args.jsonl"
  eng "$(bash_pl $_k-6c "$C" "$T/$_k-args.jsonl")"; t_eq "[$_k] a yes to the same command with more arguments clears nothing" deny "$DEC"
  ask q1 "Run \`echo x && $C\`?" "Yes" "$NOW" > "$T/$_k-tail.jsonl"
  eng "$(bash_pl $_k-6d "$C" "$T/$_k-tail.jsonl")"; t_eq "[$_k] ...nor a yes to a longer line that ends in it" deny "$DEC"
  ask q1 "Never run $C, right?" "Yes" "$NOW" > "$T/$_k-prose.jsonl"
  eng "$(bash_pl $_k-6e "$C" "$T/$_k-prose.jsonl")"; t_eq "[$_k] ...nor a yes to a sentence that only mentions it" deny "$DEC"
  eng "$(bash_pl $_k-6 "$C" "$T/$_k-other.jsonl")"; t_eq "[$_k] a yes to another command clears nothing" deny "$DEC"
  ask q1 "Run \`$C\`?" "Yes" "$NOW" true > "$T/$_k-side.jsonl"
  eng "$(bash_pl $_k-7 "$C" "$T/$_k-side.jsonl")"; t_eq "[$_k] a yes in a sidechain record clears nothing" deny "$DEC"
  eng "$(bash_pl $_k-8 "$C" "$T/$_k-none.jsonl" bypassPermissions)"
  t_eq "[$_k] unattended: denied" deny "$DEC"; nospeak "...and it asks nobody" "$REASON" 'AskUserQuestion'
done

t_section "hold-draft-discard: the session's own drafts stay free"
printf '%s\n' '{"type":"user","message":{"content":[{"type":"tool_result","content":"NOT SENT. Discard with: gmail-write discard r-555"}]}}' > "$T/own.jsonl"
eng "$(bash_pl o1 'gmail-write discard r-555' "$T/own.jsonl")"; t_eq "an own draft is not held" "" "$OUT"
eng "$(bash_pl o2 'gmail-write drafts' "$T/own.jsonl")"; t_eq "reading drafts is not held" "" "$OUT"

t_section "hold-memory-delete: the family, and what stays silent"
for _c in "rm $MEMF" "rm -rf $HOME/.claude/projects/-x/memory" "rm -f ~/.claude/projects/-x/memory/a.md" "mv $MEMF /tmp/a.md" \
  "unlink $MEMF" "find $HOME/.claude/projects/-x/memory -name '*.md' -delete" "trash $MEMF" "git -C $HOME/.claude/projects/-x rm memory/a.md" \
  "cd $HOME/.claude/projects/-x/memory && rm a.md" "cd $HOME/.claude/projects/-x && rm -rf memory" "rmdir $HOME/.claude/projects/-x/memory" \
  "rm $CFG/projects/-x/memory/a.md" "find $HOME/.claude/projects/-x/memory -exec rm {} +" "find $HOME/.claude/projects -name a.md -delete" \
  "rm $HOME/.claude/projects/*/memory/a.md" "rm $HOME/.claude/projects/-x/mem*ry/a.md"; do
  eng "$(bash_pl fam "$_c" "$T/memory-none.jsonl")"; t_eq "denied: $_c" deny "$DEC"
done
for _c in "cat $MEMF" "ls $HOME/.claude/projects/-x/memory" "rm -rf build/memory-cache" "rm $HOME/notes/memory/a.md" "echo 'rm $MEMF'" \
  "grep -l x $HOME/.claude/projects/-x/memory/a.md" "find $HOME/.claude/projects/-x/memory -name '*.md'" \
  "mv /tmp/new.md $HOME/.claude/projects/-x/memory/new.md" "rm $HOME/.claude/projects/-x/abc.jsonl" "cd $HOME/.claude/projects/-x/memory && cat a.md" \
  "find build -delete"; do
  eng "$(bash_pl sil "$_c" "$T/memory-none.jsonl")"; nospeak "silent: $_c" "$OUT" 'hold-memory-delete'
done

t_section "at warn the asked holds are notes, so the register alone decides the mode"
awk -F'\t' -v OFS='\t' '$1 == "context.hold-draft-discard" || $1 == "context.hold-memory-delete" { $2 = "warn" } { print }' "$CTL_SHIP" > "$T/ctl-warn.tsv"
CTL="$T/ctl-warn.tsv"
eng "$(bash_pl w1 "$DISC" "$T/draft-none.jsonl")"; t_eq "hold-draft-discard at warn: no deny" "" "$DEC"; t_has "...a note" "$CTX" '[context:hold-draft-discard]'
eng "$(bash_pl w2 "rm $MEMF" "$T/memory-none.jsonl")"; t_eq "hold-memory-delete at warn: no deny" "" "$DEC"; t_has "...a note" "$CTX" '[context:hold-memory-delete]'
t_red context.hold-draft-discard context.hold-memory-delete   # denied at block and noted at warn above
CTL=''
t_eq "the shipped rows are warn until their promotion (harbor/D-102)" "warn warn" "$(awk -F'\t' '$1 == "context.hold-draft-discard" || $1 == "context.hold-memory-delete" { printf "%s%s", s, $2; s = " " }' "$CTL_SHIP")"

t_done
