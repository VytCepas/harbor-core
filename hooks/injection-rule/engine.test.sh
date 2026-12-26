#!/usr/bin/env sh
# inject-hook.sh, the engine, against packs this suite writes: event and tool routing, the
# predicates and their substring traps, malformed packs, the once-ledger, run: bodies and
# decisions, and the provenance stamp (harbor#173, #180, #254). Every narrowing is asserted
# both ways: a silent arm is written after the pack whose absence it would pass without.
. "$(dirname "$0")/../../tests/lib/core.sh"; t_init
. "$T_ROOT/tests/context/injection-rule/fixture.sh"

t_section "1 · event and tool routing"
pack "$CFG/context-rules/user" 10-sub.md <<'PACK'
---
id: sub
event: SubagentStart
when: always
once: never
---
SUBAGENT-NOTE
PACK
t_has "the matching event fires" "$(fire '{"hook_event_name":"SubagentStart","session_id":"a"}')" SUBAGENT-NOTE
t_eq "a different event says nothing" "" "$(fire '{"hook_event_name":"PreCompact","session_id":"a"}')"
t_eq "a payload with no event says nothing" "" "$(fire '{"session_id":"a"}')"
t_eq "malformed JSON fails open, silently" "" "$(fire 'not json at all')"
pack "$REPO/context-rules/repo" 10-merge.md <<'PACK'
---
id: merge
event: PreToolUse
tool: Bash
when: cmd-prefix gh pr merge
once: never
---
MERGE-NOTE
PACK
t_has "a repo pack fires alongside the box packs" "$(fire "$(bash_ev PreToolUse 'gh pr merge 173 --squash')")" MERGE-NOTE
t_has "the envelope names the event it answered" "$(fire "$(bash_ev PreToolUse 'gh pr merge 173')")" '"hookEventName":"PreToolUse"'
t_eq "a tool the rule does not name says nothing" "" "$(fire "$(tool_ev PreToolUse Write file_path /tmp/x)")"

t_section "1 · frontmatter ends at its closing ---: a key-shaped body line is body (harbor#1633)"
pack "$CFG/context-rules/user" 12-body-key.md <<'PACK'
---
id: body-key
event: PreToolUse
when: always
once: never
---
BODY-KEY-NOTE
tool: Write
PACK
t_has "a body line shaped like tool: does not narrow the pack" "$(fire "$(bash_ev PreToolUse 'ls')")" BODY-KEY-NOTE
rm -f "$CFG/context-rules/user/12-body-key.md"
printf -- '---\nid: body-key-sp\nevent: PreToolUse\nwhen: always\nonce: never\n---  \nBODY-SP-NOTE\ntool: Write\n' > "$CFG/context-rules/user/12-body-sp.md"
t_has "a closing --- with trailing blanks still ends it" "$(fire "$(bash_ev PreToolUse 'ls')")" BODY-SP-NOTE
rm -f "$CFG/context-rules/user/12-body-sp.md"
pack "$CFG/context-rules/user" 12-two-sp.md <<'PACK'
---
id: two-sp
event: PreToolUse
when: always
once: never
---
TWOSP-A  TWOSP-B
PACK
_m="$(fire "$(bash_ev PreToolUse 'ls')")"
t_has "a one-line note's double blank is squeezed" "$_m" 'TWOSP-A TWOSP-B'
rm -f "$CFG/context-rules/user/12-two-sp.md"

t_section "1 · a CRLF pack reads as LF: its values match and an empty id: falls back to the file name (harbor#1633)"
for _n in a b; do
  printf -- '---\r\nid:\r\nevent: PreToolUse\r\ntool: Bash\r\nwhen: always\r\nonce: never\r\n---\r\nCRLF-NOTE-%s\r\n' "$_n" > "$CFG/context-rules/user/12-crlf-$_n.md"
done
_m="$(fire "$(bash_ev PreToolUse 'ls')")"
t_has "a CRLF pack's event: and tool: still match" "$_m" CRLF-NOTE-a
t_has "a second empty-id CRLF pack is not dropped as a duplicate id" "$_m" CRLF-NOTE-b
_x="$(printf '%s' "$(bash_ev PreToolUse 'ls')" | CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" sh "$SUT" --explain 2>&1)"
t_has "its empty id: falls back to the file name" "$_x" 'FIRE 12-crlf-a'
t_eq "--list prints no carriage return" 0 "$(CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" sh "$SUT" --list | tr -cd '\r' | wc -c | tr -d ' ')"
rm -f "$CFG/context-rules/user/12-crlf-a.md" "$CFG/context-rules/user/12-crlf-b.md"

t_section "1 · a tier that is the same directory twice is loaded once"
pack "$T/same/context-rules/repo" 10-once.md <<'PACK'
---
id: once
event: SubagentStart
when: always
once: never
---
ONCE-NOTE
PACK
_fires() { # <config-dir> <project-dir> → how many times ONCE-NOTE appears
  printf '%s' '{"hook_event_name":"SubagentStart","session_id":"dup1"}' \
    | CLAUDE_CONFIG_DIR="$1" CLAUDE_PROJECT_DIR="$2" sh "$SUT" 2>/dev/null | grep -o ONCE-NOTE | wc -l | tr -d ' '
}
t_eq "project dir = \$HOME: one directory, one delivery" 1 "$(_fires "$T/same/.claude" "$T/same")"
ln -s "$T/same" "$T/samelink"
t_eq "the same directory reached through a symlink is still one" 1 "$(_fires "$T/samelink/.claude" "$T/same")"

t_section "1 · source-is: SessionStart says why it started"
pack "$CFG/context-rules/user" 11-src.md <<'PACK'
---
id: src
event: SessionStart
when: source-is compact
once: never
---
SOURCE-NOTE
PACK
t_has "source-is matches the declared source" "$(fire '{"hook_event_name":"SessionStart","source":"compact","session_id":"s1"}')" SOURCE-NOTE
t_eq "silent on a different source" "" "$(fire '{"hook_event_name":"SessionStart","source":"startup","session_id":"s2"}')"
t_eq "silent when the payload carries no source" "" "$(fire '{"hook_event_name":"SessionStart","session_id":"s3"}')"
t_eq "source-is compact does not match \"compacted\"" "" "$(fire '{"hook_event_name":"SessionStart","source":"compacted","session_id":"s4"}')"
rm -f "$CFG/context-rules/user/11-src.md"

t_section "2 · the predicates, and the substring traps they exist to avoid"
for c in 'gh pr list --search "pr merge"' 'echo "run gh pr merge 173 later"' 'git commit -m "gh pr merge"' 'gh pr merge --help'; do
  t_eq "silent on: $c" "" "$(fire "$(bash_ev PreToolUse "$c")")"
done
t_eq "the phrase inside a heredoc body says nothing" "" "$(fire "$(bash_ev PreToolUse 'cat <<NOTE
gh pr merge 173 --squash is what we ran yesterday
NOTE')")"
t_has "a real command after a heredoc still fires" "$(fire "$(bash_ev PreToolUse 'cat <<NOTE
context
NOTE
gh pr merge 173')")" MERGE-NOTE
pack "$REPO/context-rules/repo" 20-path.md <<'PACK'
---
id: pathrule
event: PreToolUse
tool: Write|Edit
when: path-contains vault/
once: never
---
PATH-NOTE
PACK
t_has "path-contains fires, and the alternation accepts Edit" "$(fire "$(tool_ev PreToolUse Edit file_path /x/vault/report.md)")" PATH-NOTE
t_has "the alternation accepts Write too" "$(fire "$(tool_ev PreToolUse Write file_path /x/vault/a.md)")" PATH-NOTE
t_eq "path-contains says nothing off the path" "" "$(fire "$(tool_ev PreToolUse Edit file_path /x/src/report.md)")"
# The prefilter drops a literal list's misses in awk (harbor#1508): whole names only, and a regex still reaches the grep.
t_eq "a literal tool list rejects a tool it does not name" "" "$(fire "$(tool_ev PreToolUse Read file_path /x/vault/a.md)")"
t_eq "a literal tool list rejects a name that only contains one" "" "$(fire "$(tool_ev PreToolUse NotebookEdit file_path /x/vault/a.md)")"
pack "$REPO/context-rules/repo" 25-rx.md <<'PACK'
---
id: rxtool
event: PreToolUse
tool: mcp__harbor_.*
when: path-contains vault/
once: never
---
RX-NOTE
PACK
t_has "a regex tool pattern still matches" "$(fire "$(tool_ev PreToolUse mcp__harbor_chrome__goto file_path /x/vault/a.md)")" RX-NOTE
t_eq "a regex tool pattern still rejects" "" "$(fire "$(tool_ev PreToolUse mcp__other__goto file_path /x/vault/a.md)")"
rm -f "$REPO/context-rules/repo/25-rx.md"
pack "$REPO/context-rules/repo" 30-multi.md <<'PACK'
---
id: multipred
event: PreToolUse
tool: Bash
when: cmd-prefix just corpus
when: repo-has context-rules/repo
once: never
---
MULTI-NOTE
PACK
pack "$REPO/context-rules/repo" 31-multi-fail.md <<'PACK'
---
id: multifail
event: PreToolUse
tool: Bash
when: cmd-prefix just corpus
when: repo-has NOTHING-IS-HERE
once: never
---
MULTIFAIL-NOTE
PACK
_jc="$(fire "$(bash_ev PreToolUse 'just corpus')")"
t_has "two predicates both satisfied fire" "$_jc" MULTI-NOTE
t_hasnt "predicates are ANDed: one false is silent" "$_jc" MULTIFAIL-NOTE
pack "$REPO/context-rules/repo" 32-neg.md <<'PACK'
---
id: negated
event: PreToolUse
tool: Bash
when: not repo-has NOTHING-IS-HERE
once: never
---
NEG-NOTE
PACK
t_has "not <predicate> inverts" "$(fire "$(bash_ev PreToolUse 'ls')")" NEG-NOTE
rm -f "$REPO/context-rules/repo/32-neg.md" "$REPO/context-rules/repo/31-multi-fail.md"

t_section "3 · a malformed pack is silent (skill-catalog's --chekc shape)"
pack "$REPO/context-rules/repo" 40-typo.md <<'PACK'
---
id: typo
event: PreToolUse
tool: Bash
when: cmd-prefx gh pr merge
once: never
---
TYPO-NOTE
PACK
pack "$REPO/context-rules/repo" 41-nowhen.md <<'PACK'
---
id: nowhen
event: PreToolUse
tool: Bash
once: never
---
NOWHEN-NOTE
PACK
gone "a misspelled predicate never fires" "$(fire "$(bash_ev PreToolUse 'gh pr merge 1')")" TYPO-NOTE
gone "a pack with no when: refuses to fire" "$(fire "$(bash_ev PreToolUse 'ls')")" NOWHEN-NOTE
rm -f "$REPO/context-rules/repo/40-typo.md" "$REPO/context-rules/repo/41-nowhen.md"

t_section "3b · the five adversarial-pass defects, each pinned"
pack "$REPO/context-rules/repo" 42-negtypo.md <<'PACK'
---
id: negtypo
event: PreToolUse
tool: Bash
when: not cmd-prefx git push
once: never
---
NEGTYPO-NOTE
PACK
gone "(1) not <unknown predicate> stays silent" "$(fire "$(bash_ev PreToolUse 'ls -la')")" NEGTYPO-NOTE
rm -f "$REPO/context-rules/repo/42-negtypo.md"
gone "(1b) a parenthesised aside in a commit message" \
  "$(fire "$(bash_ev PreToolUse 'git commit -m "docs: record the gate (gh pr merge needs the backstop first)"')")" MERGE-NOTE
gone "(1b) a multi-line quoted commit body" "$(fire "$(bash_ev PreToolUse 'git commit -m "line one
gh pr merge is what we did yesterday"')")" MERGE-NOTE
gone "(1b) a semicolon inside a quoted body" \
  "$(fire "$(bash_ev PreToolUse 'gh issue comment 12 --body "then; gh pr merge 3 --squash"')")" MERGE-NOTE
fire "$(bash_ev PreToolUse 'git commit -m "note: (gh pr merge) later"' quote-budget)" >/dev/null
t_has "(1b) the real command still fires after a benign quoted mention" \
  "$(fire "$(bash_ev PreToolUse 'gh pr merge 3 --squash' quote-budget)")" MERGE-NOTE
t_has "(1b) an unquoted second command still fires" "$(fire "$(bash_ev PreToolUse 'git status && gh pr merge 3')")" MERGE-NOTE
t_has "(2) -h inside a quoted argument does not silence a real merge" \
  "$(fire "$(bash_ev PreToolUse "gh pr merge 12 --body 'pass -h to see the flags'")")" MERGE-NOTE
gone "(2) --help still silences" "$(fire "$(bash_ev PreToolUse 'gh pr merge --help')")" MERGE-NOTE
pack "$REPO/context-rules/repo" 43-null.md <<'PACK'
---
id: nullprobe
event: PreToolUse
tool: Bash
when: content-contains null
once: never
---
NULL-NOTE
PACK
gone "(3) an absent tool_response is empty content, not \"null\"" "$(fire "$(bash_ev PreToolUse 'ls')")" NULL-NOTE
rm -f "$REPO/context-rules/repo/43-null.md"
# (4) one fork per segment blew the 10 s hook timeout. harbor#789: bound the hook's CPU (every child it
# reaped), never the host's wall clock, as #755 did. Measured 2026-09-28: 0.5-0.8 s of CPU, 0.8 s beside
# 80 busy loops that took the wall to 6 s, 17.6 s with a tr per segment. A hang is killed at 60 s.
_cost() { # <stdin> <cmd...> -> "<done|killed> <cpu s> <wall s>" for cmd and every child it reaped
  perl -MTime::HiRes=time -e '
    my ($in, @cmd) = @ARGV; my $t0 = time; my $p = fork // die;
    if (!$p) { setpgrp; open STDIN, "<", $in; open STDOUT, ">", "/dev/null"; open STDERR, ">&", \*STDOUT; exec @cmd; exit 127 }
    $SIG{ALRM} = sub { kill "-KILL", $p }; alarm 60;
    1 while waitpid($p, 0) == -1 && $!{EINTR}; alarm 0;
    printf "%s %.2f %.2f\n", ($? == 0 ? "done" : "killed"), (times)[2] + (times)[3], time - $t0' "$@"
}
_big="$(awk 'BEGIN { for (i = 0; i < 3000; i++) printf "echo seg%d && ", i; print "true" }')"
bash_ev PreToolUse "$_big" > "$T/big.json"
# (4b) CPU cannot see a hook that sleeps or blocks, and one past its timeout fails OPEN. So its wall, less
# the queueing the host's load explains (its CPU times the wall/CPU of a CPU-bound baseline run either side
# of it, the larger), stays under the old 5 s bound, capped by the timeout inject-install really wires.
mkdir -p "$T/wired"; printf '{}\n' > "$T/wired/settings.json"
env -u CLAUDE_CONFIG_DIR -u CLAUDECODE sh "$T_ROOT/bin/context-injection-install.sh" --dir "$T/wired" --apply >/dev/null 2>&1
_to="$(jq -r '[.hooks.PreToolUse[]?.hooks[]? | select(.command | test("injection-rule")) | .timeout // 600] | min // empty' \
  "$T/wired/settings.json" 2>/dev/null)"
_base() { _cost /dev/null awk 'BEGIN { for (i = 0; i < 10000000; i++) s += i }'; }
_b1="$(_base)"
_cost="$(_cost "$T/big.json" env CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" sh "$SUT")"
_b2="$(_base)"
t_eq "(4) a 3,000-segment command costs the hook at most 3s of CPU (${_cost:-no measurement}: exit, cpu s, wall s)" yes \
  "$(printf '%s\n' "$_cost" | awk '$1 == "done" && $2 <= 3 { print "yes" }')"
_est="$(printf '%s %s %s\n' "$_cost" "$_b1" "$_b2" | awk '$1 == "done" && $5 > 0 && $8 > 0 {
  f = $6 / $5; if ($9 / $8 > f) f = $9 / $8; if (f < 1) f = 1; printf "%.2f", $3 - $2 * (f - 1) }')"
_cap="$(awk -v t="${_to:-0}" 'BEGIN { print (t > 0 && t < 5) ? t : 5 }')"
t_eq "(4b) and is not blocked: wall less host load = ${_est:-unmeasured} s, bound ${_cap} s (hook timeout ${_to:-unread}s; $_cost; baselines $_b1 / $_b2)" yes \
  "$(awk -v e="$_est" -v c="$_cap" -v t="${_to:-}" 'BEGIN { if (e != "" && t != "" && e + 0 <= c + 0) print "yes" }')"

t_section "4 · the once-ledger"
pack "$REPO/context-rules/repo" 50-once.md <<'PACK'
---
id: oncerule
event: PreToolUse
tool: Bash
when: cmd-prefix make deploy
once: session
---
ONCE-NOTE
PACK
t_has "once: session delivers the first time" "$(fire "$(bash_ev PreToolUse 'make deploy' sess-once)")" ONCE-NOTE
gone "once: session stays quiet the second time" "$(fire "$(bash_ev PreToolUse 'make deploy' sess-once)")" ONCE-NOTE
t_has "a different session gets its own first delivery" "$(fire "$(bash_ev PreToolUse 'make deploy' sess-other)")" ONCE-NOTE
t_has "once: never repeats without limit" "$(fire "$(bash_ev PreToolUse 'gh pr merge 1' sess-once)")" MERGE-NOTE
# harbor#180: a Bash rule at PreToolUse has no path or content, so `match` fell back to `session`.
pack "$REPO/context-rules/repo" 51-match.md <<'PACK'
---
id: matchrule
event: PreToolUse
tool: Bash
when: cmd-prefix deploy
once: match
---
MATCH-NOTE
PACK
t_has "once: match delivers the first command" "$(fire "$(bash_ev PreToolUse 'deploy alpha' sess-m)")" MATCH-NOTE
gone "once: match is quiet on the same command twice" "$(fire "$(bash_ev PreToolUse 'deploy alpha' sess-m)")" MATCH-NOTE
t_has "once: match still speaks for a DIFFERENT command" "$(fire "$(bash_ev PreToolUse 'deploy beta' sess-m)")" MATCH-NOTE
fire "$(jq -cn '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:"../../escape",tool_input:{command:"make deploy"}}')" >/dev/null
t_eq "a traversing session id is refused, not used as a path" no \
  "$([ -e "$CFG/state/inject/../../escape.seen" ] && echo yes || echo no)"

t_section "5 · run: — a dynamic body"
pack "$REPO/context-rules/repo" dyn.sh <<'PACK'
#!/bin/sh
[ -f MARKER ] && printf 'DYNAMIC-NOTE %s\n' "$(cat MARKER)"
exit 0
PACK
pack "$REPO/context-rules/repo" 60-run.md <<'PACK'
---
id: dynrule
event: PreToolUse
tool: Bash
when: cmd-prefix make ship
once: never
run: dyn.sh
---
PACK
gone "run: producing no output produces no note" "$(fire "$(bash_ev PreToolUse 'make ship')")" DYNAMIC-NOTE
printf 'from-the-repo\n' > "$REPO/MARKER"
t_has "run: stdout becomes the note, with cwd = the session repo" "$(fire "$(bash_ev PreToolUse 'make ship')")" 'DYNAMIC-NOTE from-the-repo'
# A real script outside the pack dir: the legacy `../../../../bin/sh` target did not exist, so it proved nothing.
printf '#!/bin/sh\necho ESCAPE-RAN\n' > "$REPO/escape.sh"; cp "$REPO/escape.sh" "$REPO/context-rules/repo/inside.sh"
printf -- '---\nid: escaper\nevent: PreToolUse\ntool: Bash\nwhen: cmd-prefix make ship\nonce: never\nrun: %s\n---\n' ../../escape.sh \
  > "$REPO/context-rules/repo/61-escape.md"
gone "run: with .. is refused" "$(fire "$(bash_ev PreToolUse 'make ship')")" ESCAPE-RAN
sed 's|^run: ../../escape.sh$|run: inside.sh|' "$REPO/context-rules/repo/61-escape.md" > "$T/e.md" && mv "$T/e.md" "$REPO/context-rules/repo/61-escape.md"
t_has "the same script beside its pack does run (the needle can appear)" "$(fire "$(bash_ev PreToolUse 'make ship')")" ESCAPE-RAN
# No closing --- and no final newline: the last line is still frontmatter (harbor#1633).
printf '#!/bin/sh\necho OPEN-NOTE\n' > "$REPO/context-rules/repo/open.sh"
printf -- '---\nid: openrule\nevent: PreToolUse\ntool: Bash\nwhen: cmd-prefix make ship\nonce: never\nrun: open.sh' > "$REPO/context-rules/repo/62-open.md"
t_has "an unclosed pack's last line, with no newline, is still read" "$(fire "$(bash_ev PreToolUse 'make ship')")" OPEN-NOTE
rm -f "$REPO/context-rules/repo/62-open.md" "$REPO/context-rules/repo/open.sh"
rm -f "$REPO/context-rules/repo/61-escape.md" "$REPO/context-rules/repo/inside.sh" "$REPO/escape.sh" "$REPO/context-rules/repo/60-run.md" "$REPO/context-rules/repo/dyn.sh" "$REPO/MARKER"

t_section "7 · provenance"
t_has "with no salt the note is unstamped and still fires" "$(fire '{"hook_event_name":"SubagentStart","session_id":"p1"}')" '[HARBOR GOVERNANCE]'
printf 'test-salt\n' > "$CFG/.helm-govern-salt"
_a="$(fire '{"hook_event_name":"SubagentStart","session_id":"p1"}')"; _b="$(fire '{"hook_event_name":"SubagentStart","session_id":"p2"}')"
t_has "with a salt the note carries a session token" "$_a" 'HARBOR GOVERNANCE '
t_eq "two sessions get different stamps" yes "$([ "$_a" != "$_b" ] && echo yes)"
rm -f "$CFG/.helm-govern-salt"

t_section "7 · every note starts [context:<id>] (harbor#957)"
pack "$CFG/context-rules/user" 12-ctx-a.md <<'PACK'
---
id: ctx-static
class: route
event: SessionStart
when: always
once: never
---
STATIC-BODY
PACK
pack "$CFG/context-rules/user" 13-ctx-b.md <<'PACK'
---
id: ctx-dynamic
event: SessionStart
when: always
once: never
run: ctx-b.sh
---
PACK
printf '#!/bin/sh\necho DYNAMIC-BODY\n' > "$CFG/context-rules/user/ctx-b.sh"
_c="$(fire '{"hook_event_name":"SessionStart","session_id":"c1"}')"
t_has "a static note leads with its own id" "$_c" '[context:ctx-static] [route] STATIC-BODY'
t_has "a run: note leads with its own id" "$_c" '[context:ctx-dynamic] [finding] DYNAMIC-BODY'
rm -f "$CFG/context-rules/user/12-ctx-a.md" "$CFG/context-rules/user/13-ctx-b.md" "$CFG/context-rules/user/ctx-b.sh"

t_section "7 · the class rides beside the id: class: route or finding, never typed in the note (SPEC item 15)"
for _k in route finding bogus; do
  pack "$CFG/context-rules/user" "14-cls-$_k.md" <<PACK
---
id: cls-$_k
class: $_k
event: SessionStart
when: always
once: never
---
CLS-BODY-$_k
PACK
done
pack "$CFG/context-rules/user" 14-cls-none.md <<'PACK'
---
id: cls-none
event: SessionStart
when: always
once: never
---
CLS-BODY-none
PACK
_c="$(fire '{"hook_event_name":"SessionStart","session_id":"cls1"}')"
t_has "class: route prints [route] beside the id" "$_c" '[context:cls-route] [route] CLS-BODY-route'
t_has "class: finding prints [finding] beside the id" "$_c" '[context:cls-finding] [finding] CLS-BODY-finding'
t_has "no class: defaults to [finding], the class that asks nothing" "$_c" '[context:cls-none] [finding] CLS-BODY-none'
t_has "an unknown class is [finding] too, never an invented tag" "$_c" '[context:cls-bogus] [finding] CLS-BODY-bogus'
t_hasnt "the engine prints no class a pack did not state or default" "$_c" '[bogus]'
rm -f "$CFG"/context-rules/user/14-cls-*.md

t_section "7 · HARBOR_CONTEXT_NO_HUMAN: the floor's own floor_no_human, handed to a run: script (SPEC item 15)"
pack "$CFG/context-rules/user" 15-nh.md <<'PACK'
---
id: nh-probe
event: PreToolUse
tool: Bash
when: always
once: never
run: nh.sh
---
PACK
printf '#!/bin/sh
echo "NH=${HARBOR_CONTEXT_NO_HUMAN:-unset}"
' > "$CFG/context-rules/user/nh.sh"
_ev() { jq -cn --arg s "$1" --arg pm "$2" --arg tp "$3" --arg at "$4" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,tool_input:{command:"ls"},permission_mode:$pm,transcript_path:$tp,agent_type:$at}'; }
t_has "an ordinary session: 0, a human is there" "$(fire "$(_ev nh1 default /x/t.jsonl '')")" 'NH=0'
t_has "bypassPermissions: 1" "$(fire "$(_ev nh2 bypassPermissions /x/t.jsonl '')")" 'NH=1'
t_has "a transcript under /subagents/: 1" "$(fire "$(_ev nh3 default /x/subagents/t.jsonl '')")" 'NH=1'
t_has "a subagent agent_type: 1" "$(fire "$(_ev nh4 default /x/t.jsonl general-subagent)")" 'NH=1'
rm -f "$CFG/context-rules/user/15-nh.md" "$CFG/context-rules/user/nh.sh"

t_section "a run: pack can decide, and only where the harness can hear it (harbor#254)"
DEC="$T/dec"; mkdir -p "$DEC/context-rules/user"
pack "$DEC/context-rules/user" decider.sh <<'PACK'
#!/usr/bin/env sh
printf 'HARBOR-DECISION deny: the backstop refused, route via merge-check --merge\n'
PACK
pack "$DEC/context-rules/user" 90-decide.md <<'PACK'
---
id: decide-test
event: PreToolUse
tool: Bash
when: cmd-prefix perilous
run: decider.sh
once: never
---
PACK
_d="$(fire_cfg "$DEC" "$(bash_ev PreToolUse 'perilous thing' "d-$$")")"
t_has "a run: pack sentinel becomes a real PreToolUse deny" "$_d" '"permissionDecision":"deny"'
t_has "the reason travels with the decision" "$_d" 'route via merge-check --merge'
t_hasnt "a decision does not double as a note" "$_d" 'additionalContext'
sed 's/^event: PreToolUse$/event: PostToolUse/' "$DEC/context-rules/user/90-decide.md" > "$T/d.md" && mv "$T/d.md" "$DEC/context-rules/user/90-decide.md"
_d2="$(fire_cfg "$DEC" "$(bash_ev PostToolUse 'perilous thing' "d-$$")")"
t_hasnt "a deny on an event that cannot carry one is downgraded" "$_d2" 'permissionDecision'
t_has "and the text still arrives, as a note" "$_d2" 'route via merge-check --merge'
t_has "the downgraded note rides additionalContext" "$_d2" 'additionalContext'
sed 's/^event: PostToolUse$/event: PreToolUse/' "$DEC/context-rules/user/90-decide.md" > "$T/d.md" && mv "$T/d.md" "$DEC/context-rules/user/90-decide.md"
pack "$DEC/context-rules/user" 91-static.md <<'PACK'
---
id: static-test
event: PreToolUse
tool: Bash
when: cmd-prefix staticcase
once: never
---
HARBOR-DECISION deny: this is prose about the mechanism, not a decision.
PACK
_d3="$(fire_cfg "$DEC" "$(bash_ev PreToolUse 'staticcase here' "d-$$")")"
t_has "a static body quoting the sentinel is delivered" "$_d3" 'prose about the mechanism'
t_hasnt "only run: output can decide; the static body is prose" "$_d3" 'permissionDecision'

t_section "2 · cmd-word: the command word, however it is spelled in front, and never an argument"
pack "$CFG/context-rules/user" 12-word.md <<'PACK'
---
id: word
event: PreToolUse
tool: Bash
when: cmd-word zzwrite
once: never
---
WORD-NOTE
PACK
for _c in 'zzwrite add x' 'cd /tmp && zzwrite add x' 'true; zzwrite add' 'echo a | zzwrite add' \
  'X=$(zzwrite add x)' 'D=/tmp E="a b" zzwrite add' '/opt/bin/zzwrite add' '~/.local/bin/zzwrite add'; do
  t_has "fires: $_c" "$(fire "$(bash_ev PreToolUse "$_c" "w-$$")")" WORD-NOTE
done
for _c in 'gh pr create --body "uses zzwrite add"' 'grep -rn zzwrite .' "sed 's/zzwrite/x/' SKILL.md" \
  'echo zzwrite' 'zzwrite-helper add' 'zzwrite --help' "git commit -m 'zzwrite; zzwrite add'" \
  "$(printf 'cat <<EOF\nzzwrite add\nEOF')"; do
  gone "silent: $_c" "$(fire "$(bash_ev PreToolUse "$_c" "w-$$")")" WORD-NOTE
done

t_section "the mode is the register's: shadow records and is silent, warn speaks, block decides (harbor#1422)"
# An installed layout, so the decision log has a sink: <cfg>/bin holds the engine, the library and the register copy.
ML="$T/modecfg"; mkdir -p "$ML/bin" "$ML/context-rules/user" "$ML/MEMORY/OBSERVABILITY/probehost"
cp "$SUT" "$T_ROOT/bin/library-admission.sh" "$ML/bin/"; printf 'probehost\n' > "$ML/.helm-obs-host"
: > "$ML/MEMORY/OBSERVABILITY/probehost/guard-decisions.jsonl"; chmod 0500 "$ML/MEMORY/OBSERVABILITY/probehost"
MS="$ML/MEMORY/OBSERVABILITY/probehost/guard-decisions.jsonl"
printf '#!/bin/sh\nprintf "HARBOR-DECISION deny: the register said block\\n"\n' > "$ML/context-rules/user/modedeny.sh"
pack "$ML/context-rules/user" modenote.md <<'PACK'
---
id: mode-note
event: PreToolUse
tool: Bash
when: cmd-prefix modeprobe
once: never
---
MODE-NOTE-BODY
PACK
pack "$ML/context-rules/user" modedeny.md <<'PACK'
---
id: mode-deny
event: PreToolUse
tool: Bash
when: cmd-prefix modeprobe
run: modedeny.sh
once: never
---
PACK
modefire() { # <mode of mode-note> <mode of mode-deny> -> the engine's stdout, with the register copy rewritten first
  { printf 'id\tmode\ttype\tengine\tsurfaces\tmoment\tfunction\tstability\tsuccessor\towner\tred_proof\temitted\ttitle\n'
    printf 'context.mode-note\t%s\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tmode-note\tx\n' "$1"
    printf 'context.mode-deny\t%s\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tmode-deny\tx\n' "$2"; } > "$ML/bin/controls.tsv"
  printf '%s' "$(bash_ev PreToolUse 'modeprobe now' "m-$$-$1-$2")" \
    | CLAUDE_CONFIG_DIR="$ML" CLAUDE_PROJECT_DIR="$REPO" sh "$ML/bin/injection-rule.sh" 2>/dev/null
}
: > "$MS"
_m="$(modefire warn warn)"
t_has "warn: the note is spoken" "$_m" MODE-NOTE-BODY
t_hasnt "warn: a run: pack's deny is a note, not a decision" "$_m" '"permissionDecision"'
t_has "warn: the downgraded deny still arrives as text" "$_m" 'the register said block'
t_eq "warn: nothing is logged as shadow" 0 "$(grep -c '"d":"shadow"' "$MS")"
: > "$MS"
_m="$(modefire shadow shadow)"
t_eq "shadow: the engine prints nothing" "" "$_m"
t_has "shadow: the note was recorded, as d=shadow" "$(cat "$MS")" '"d":"shadow"'
t_eq "shadow: one record per rule that would have spoken" 2 "$(grep -c '"d":"shadow"' "$MS")"
_m="$(modefire warn block)"
t_has "block: the deny is a real PreToolUse decision" "$_m" '"permissionDecision":"deny"'
regfire() { # <emitted id> <mode>... -> the engine's stdout, the register holding exactly those rows (harbor#1633)
  _sid="r-$$-$1-$2-$#"
  { printf 'id\tmode\ttype\tengine\tsurfaces\tmoment\tfunction\tstability\tsuccessor\towner\tred_proof\temitted\ttitle\n'
    while [ $# -ge 2 ]; do
      printf 'context.%s\t%s\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\t%s\tx\n' "$1" "$2" "$1"; shift 2
    done; } > "$ML/bin/controls.tsv"
  printf '%s' "$(bash_ev PreToolUse 'modeprobe now' "$_sid")" \
    | CLAUDE_CONFIG_DIR="$ML" CLAUDE_PROJECT_DIR="$REPO" sh "$ML/bin/injection-rule.sh" 2>/dev/null
}
t_hasnt "two rows for one id: the first one rules, as the per-pack awk did" "$(regfire mode-note shadow mode-note warn mode-deny warn)" MODE-NOTE-BODY
t_has "...and the other order speaks, so the silence above is the row, not the engine" "$(regfire mode-note warn mode-note shadow mode-deny warn)" MODE-NOTE-BODY
t_has "a row whose id only ends with the pack's id is not the pack's row" "$(regfire x-mode-note shadow mode-deny warn)" MODE-NOTE-BODY
rm -f "$ML/bin/controls.tsv"
_m="$(printf '%s' "$(bash_ev PreToolUse 'modeprobe now' "m-nore-$$")" | CLAUDE_CONFIG_DIR="$ML" CLAUDE_PROJECT_DIR="$REPO" sh "$ML/bin/injection-rule.sh" 2>/dev/null)"
t_has "no register at all: a deny is still honoured, as before" "$_m" '"permissionDecision":"deny"'

t_section "a deny leaves the same usage stamp a note does: the rule id in the session's once-ledger (U5)"
# A once: never rule is the case that left none: the stamp used to be written only for a rule that could be suppressed. Reuses the mode section's layout.
DSEEN="$ML/state/inject/dstamp-1.seen"; DWANT='{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"[HARBOR GOVERNANCE] [context:mode-deny] the register said block"}}'
dfire() { printf '%s' "$(bash_ev PreToolUse 'modeprobe now' "$1")" | CLAUDE_CONFIG_DIR="$ML" CLAUDE_PROJECT_DIR="$REPO" sh "$ML/bin/injection-rule.sh" 2>/dev/null; }
dstamp() { grep -c '^mode-deny$' "$1" 2>/dev/null || :; }
rm -rf "$ML/state/inject"
{ printf 'id\tmode\ttype\tengine\tsurfaces\tmoment\tfunction\tstability\tsuccessor\towner\tred_proof\temitted\ttitle\n'
  printf 'context.mode-note\twarn\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tmode-note\tx\n'
  printf 'context.mode-deny\tblock\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tmode-deny\tx\n'; } > "$ML/bin/controls.tsv"
_d="$(dfire dstamp-1)"; _x=$?
t_eq "a deny still denies: the same output, byte for byte" "$DWANT" "$_d"
t_eq "...and the same exit" 0 "$_x"
t_eq "a once: never deny leaves its stamp, the rule id" 1 "$(dstamp "$DSEEN")"
t_eq "...and the stamp is the rule id alone, as a note's is" mode-deny "$(head -1 "$DSEEN")"
_d="$(dfire dstamp-1)"
t_eq "a second call is refused exactly the same: once: never never suppresses" "$DWANT" "$_d"
t_eq "...and the ledger is still read as before: one entry per call" 2 "$(dstamp "$DSEEN")"
_d="$(dfire dstamp-2)"
t_eq "another session stamps its own ledger" 1 "$(dstamp "$ML/state/inject/dstamp-2.seen")"
rm -rf "$ML/state/inject"
printf '%s' "$(bash_ev PreToolUse 'modeprobe now' dstamp-3)" | CLAUDE_CONFIG_DIR="$ML" CLAUDE_PROJECT_DIR="$REPO" sh "$ML/bin/injection-rule.sh" --explain >/dev/null 2>&1
t_eq "--explain spends nothing, so it leaves no stamp" "" "$(ls "$ML/state/inject" 2>/dev/null)"

t_section "a run: pack may supply the person's line, at most one a session (harbor#1485)"
# An installed layout, so the ledger has a sink, the salt gives a session key and the claim is real.
UL="$T/linecfg"; UB="$UL/context-rules/user"; mkdir -p "$UL/bin" "$UB" "$UL/MEMORY/OBSERVABILITY/probehost"
cp "$SUT" "$T_ROOT/bin/library-admission.sh" "$UL/bin/"; printf 'probehost\n' > "$UL/.helm-obs-host"
UK=0123456789abcdef0123456789abcdef; printf '%s\n' "$UK" > "$UL/.helm-obs-salt"
US="$UL/MEMORY/OBSERVABILITY/probehost/guard-decisions.jsonl"; : > "$US"; chmod 0500 "${US%/*}"
UI="$UL/state/inject"
# run: prints the file `out`; with `bar` present it first waits for a second caller, so two calls reach the claim together.
pack "$UB" line.sh <<EOS
#!/bin/sh
printf x >> "$UL/ran"
if [ -d "$UL/bar" ]; then
  : > "$UL/bar/\$\$"; i=0
  while [ "\$(ls "$UL/bar" | wc -l)" -lt 2 ] && [ "\$i" -lt 400 ]; do sleep 0.05; i=\$((i + 1)); done
fi
cat "$UL/out"
EOS
pack "$UB" line-spoke.sh <<EOS
#!/bin/sh
printf '%s|%s\n' "\$#" "\$*" >> "$UL/spoken"
echo SPOKE-NOISE
echo SPOKE-ERR >&2
exit 3
EOS
pack "$UB" 20-spoke-probes.md <<'PACK'
---
id: spoke-probes
event: PreToolUse
tool: Bash
when: cmd-prefix lineprobe
mode: notify
summary: THE-SUMMARY
run: line.sh
spoke: line-spoke.sh
---
PACK
ufire() { # <session> [command] -> the engine's stdout
  printf '%s' "$(bash_ev PreToolUse "${2:-lineprobe now}" "$1")" \
    | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" 2>/dev/null
}
uout() { printf '%s\n' "$@" > "$UL/out"; }            # what run: prints, one line per argument
umsg() { printf '%s' "$1" | jq -r '.systemMessage // empty'; }
unote() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext // empty'; }
urec() { jq -c --arg r "$1" 'select(.r == $r)' "$US" | wc -l | tr -d ' '; }  # <ledger rule> -> how many records
uclaim() { [ -e "$UI/$1.seen.line" ] && echo claimed || echo free; }
uspoken() { cat "$UL/spoken" 2>/dev/null || true; }
ukey() { grep -qs spoke-probes "$UI/$1.seen" && echo spent || echo kept; }
ureset() { : > "$US"; rm -f "$UL/spoken" "$UL/ran"; }
uset() { sed "s|^$1:.*|$1: $2|" "$UB/20-spoke-probes.md" > "$T/u.md" && mv "$T/u.md" "$UB/20-spoke-probes.md"; }  # <key> <value>
usk() { if command -v sha256sum >/dev/null 2>&1; then printf '%s:sid:%s' "$UK" "$1" | sha256sum; else printf '%s:sid:%s' "$UK" "$1" | shasum -a 256; fi | cut -c1-16; }

ureset; uout 'HARBOR-USER-LINE row-a: The plain line.' 'The agent note,' 'on two lines.'
_u="$(ufire l1)"
t_eq "the sentinel's text is the person's line, and summary: gives way" 'harbor: The plain line.' "$(umsg "$_u")"
t_eq "the rest is the note, one paragraph, led by the pack id, the sentinel gone" \
  '[HARBOR GOVERNANCE] [context:spoke-probes] [finding] The agent note, on two lines.' "$(unote "$_u")"
t_eq "spoke: ran once with the row id as its one argument" '1|row-a' "$(uspoken)"
t_eq "the spoken line left one record under its row token" 1 "$(jq -c 'select(.r == "spoke-probes-row-a" and .d == "advise" and .g == "inject")' "$US" | wc -l | tr -d ' ')"
t_eq "the record carries the salted session key" "$(usk l1)" "$(jq -r 'select(.r == "spoke-probes-row-a") | .sk' "$US")"
t_eq "the claim is taken" claimed "$(uclaim l1)"
_u="$(ufire l1)"
t_eq "once: session: the second call is silent" "" "$_u"
t_eq "and the rule did not run again" x "$(cat "$UL/ran")"
t_eq "and spoke: did not run again" '1|row-a' "$(uspoken)"

# A session with the claim already gone: the state a parallel call leaves.
ureset; : > "$UI/l2.seen.line"
t_eq "a loser says nothing at all: the line is dropped and the note with it" "" "$(ufire l2)"
t_eq "a loser leaves no record" 0 "$(urec spoke-probes-row-a)"
t_eq "a loser does not run spoke:" "" "$(uspoken)"
t_eq "a loser spends its key, since no line can follow" spent "$(ukey l2)"
# uutils mkdir 0.10 (Ubuntu 26.04) exits 0 when it loses a creation race; this one always loses (harbor#1378).
UU="$T_TMP/uu"; mkdir -p "$UU"; MKD="$(command -v mkdir)"
printf '#!/bin/sh\ncase "$1" in -*) exec %s "$@" ;; esac\n%s -p -- "$@" && sleep 1\n' "$MKD" "$MKD" > "$UU/mkdir"; chmod +x "$UU/mkdir"
ureset; mkdir -p "$UI/l3.seen.line"
t_eq "where mkdir cannot lock, a taken claim still silences the loser (harbor#1378)" "" "$( PATH="$UU:$PATH"; ufire l3 )"

# Two calls past the once-ledger at the same moment, held there by the barrier in line.sh.
ureset; mkdir "$UL/bar"
ufire lrace > "$T/race1" & _p1=$!
ufire lrace > "$T/race2" & _p2=$!
wait "$_p1"; wait "$_p2"; rm -rf "$UL/bar"
t_eq "both parallel calls reached the rule" xx "$(cat "$UL/ran")"
t_eq "two parallel calls: one line" 1 "$(cat "$T/race1" "$T/race2" | grep -c systemMessage)"
t_eq "two parallel calls: one note" 1 "$(cat "$T/race1" "$T/race2" | grep -c additionalContext)"
t_eq "two parallel calls: one spoke:" 1 "$(uspoken | wc -l | tr -d ' ')"
t_eq "two parallel calls: one record" 1 "$(urec spoke-probes-row-a)"

t_section "the row id is held to the ledger's token rules, and a bad row is dropped whole (harbor#1485)"
_r27=abcdefghijklmnopqrstuvwxyz0; _r28=abcdefghijklmnopqrstuvwxyz01
ureset; uout "HARBOR-USER-LINE $_r27: The longest id." 'note'
t_eq "a 27-character id is a row" 'harbor: The longest id.' "$(umsg "$(ufire lmax)")"
t_eq "and its 40-character token reaches the ledger whole" 1 "$(urec "spoke-probes-$_r27")"
_n=0
for _bad in "HARBOR-USER-LINE $_r28: text" 'HARBOR-USER-LINE Upper: text' 'HARBOR-USER-LINE -lead: text' 'HARBOR-USER-LINE a_b: text' \
  'HARBOR-USER-LINE ../x: text' 'HARBOR-USER-LINE : text' 'HARBOR-USER-LINE nocolon text' 'HARBOR-USER-LINE nocolon' 'HARBOR-USER-LINE row-a: ' 'HARBOR-USER-LINE row-a:    '; do
  _n=$((_n + 1)); ureset; uout "$_bad" 'BADROW-NOTE'
  t_eq "bad row $_n, the whole output is dropped: $_bad" "" "$(ufire "lbad$_n")"
  t_eq "bad row $_n leaves no claim" free "$(uclaim "lbad$_n")"
  t_eq "bad row $_n runs no spoke:" "" "$(uspoken)"
  t_eq "bad row $_n is logged as a bad row, shadow, not spoken" 1 "$(jq -c 'select(.r == "spoke-probes--bad-row" and .d == "shadow")' "$US" | wc -l | tr -d ' ')"
done
ufire "lbad$_n" >/dev/null
t_eq "a bad row logs once a session, not on every tool call" 1 "$(urec spoke-probes--bad-row)"
t_eq "and it spends no pack key: the rule still runs" xx "$(cat "$UL/ran")"
ureset; printf 'HARBOR-USER-LINE row-a: A line with no note.\n' > "$UL/out"
t_eq "a sentinel with no note: nothing is shown" "" "$(ufire lnone)"
t_eq "and it is logged as a defect" 1 "$(urec spoke-probes--no-note)"
t_eq "and it leaves no claim, so the row can still speak" free "$(uclaim lnone)"
t_eq "and it runs no spoke:" "" "$(uspoken)"
ureset; uout 'HARBOR-USER-LINE row-a: A line.' "$(printf '\t \t')"
t_eq "a note of tabs is no note: nothing is shown" "" "$(ufire ltab)"
t_eq "and it is logged as a defect" 1 "$(urec spoke-probes--no-note)"
t_eq "and it leaves no claim, so the row can still speak" free "$(uclaim ltab)"
t_eq "and it runs no spoke:" "" "$(uspoken)"
ureset; uout 'note first' 'HARBOR-USER-LINE row-a: Second line.'
_u="$(ufire lsecond)"
t_eq "the sentinel counts only on the first line: summary: stands" 'harbor: THE-SUMMARY' "$(umsg "$_u")"
t_has "and that output is an ordinary note" "$(unote "$_u")" 'note first'
t_eq "and no spoke: runs for it" "" "$(uspoken)"
ureset; uout 'HARBOR-USER-LINE row-a: A line.' 'HARBOR-DECISION deny: not a verdict down here'
_u="$(ufire lnodeny)"
t_hasnt "a deny after the sentinel is not a decision" "$_u" permissionDecision
t_has "it stays note text" "$(unote "$_u")" 'not a verdict down here'

t_section "the line is honoured only from a box-tier mode: notify pack (harbor#1485)"
pack "$REPO/context-rules/repo" repo-line.sh <<'PACK'
#!/bin/sh
printf 'HARBOR-USER-LINE rowx: COMPUTED-TEXT\nREPO-NOTE\n'
PACK
pack "$REPO/context-rules/repo" repo-spoke.sh <<EOS
#!/bin/sh
: > "$UL/repo-spoke-ran"
EOS
pack "$REPO/context-rules/repo" 97-repo-line.md <<'PACK'
---
id: repo-line
event: PreToolUse
tool: Bash
when: cmd-prefix repolineprobe
mode: notify
summary: REPO-SUMMARY
run: repo-line.sh
spoke: repo-spoke.sh
---
PACK
ureset; _u="$(ufire lrepo repolineprobe)"
t_eq "a repo pack's sentinel falls back to summary:" 'harbor: REPO-SUMMARY' "$(umsg "$_u")"
t_hasnt "a repo pack's computed text reaches neither channel" "$_u" COMPUTED-TEXT
t_eq "the rest of its output is its note" '[HARBOR GOVERNANCE] [context:repo-line] [finding] REPO-NOTE' "$(unote "$_u")"
t_eq "a repo pack's stdout never names a ledger token" "0 1" "$(urec repo-line-rowx) $(urec repo-line)"
t_eq "a repo pack takes no claim" free "$(uclaim lrepo)"
t_eq "a repo pack's spoke: never runs" no "$([ -e "$UL/repo-spoke-ran" ] && echo yes || echo no)"
rm -f "$REPO/context-rules/repo/97-repo-line.md" "$REPO/context-rules/repo/repo-line.sh" "$REPO/context-rules/repo/repo-spoke.sh"
ureset; uout 'HARBOR-USER-LINE row-a: Unsaid.' 'INFORM-NOTE'; uset mode inform
_u="$(ufire linform)"
t_eq "a box pack without mode: notify shows no line" "" "$(umsg "$_u")"
t_eq "and is still a note, the sentinel gone" '[HARBOR GOVERNANCE] [context:spoke-probes] [finding] INFORM-NOTE' "$(unote "$_u")"
t_eq "and takes no claim" free "$(uclaim linform)"
t_eq "and runs no spoke:" "" "$(uspoken)"
uset mode notify
printf '#!/bin/sh\n: > "%s/idle-spoke-ran"\n' "$UL" > "$UB/idle-spoke.sh"
pack "$UB" 21-static-line.md <<'PACK'
---
id: static-line
event: PreToolUse
tool: Bash
when: cmd-prefix staticlineprobe
mode: notify
summary: STATIC-SUMMARY
spoke: idle-spoke.sh
---
HARBOR-USER-LINE row-a: prose about the mechanism, not a line.
PACK
_u="$(ufire lstatic staticlineprobe)"
t_eq "only run: output is inspected: a static body is prose" 'harbor: STATIC-SUMMARY' "$(umsg "$_u")"
t_has "and is delivered whole" "$(unote "$_u")" 'HARBOR-USER-LINE row-a: prose about the mechanism'
t_eq "spoke: on a pack with no run: is inert" no "$([ -e "$UL/idle-spoke-ran" ] && echo yes || echo no)"
rm -f "$UB/21-static-line.md" "$UB/idle-spoke.sh"

t_section "a later deny spends nothing, and shadow speaks nothing (harbor#1485)"
pack "$REPO/context-rules/repo" 98-line-deny.md <<'PACK'
---
id: line-deny
event: PreToolUse
tool: Bash
when: cmd-prefix lineprobe deny
run: line-deny.sh
once: never
---
PACK
printf '#!/bin/sh\nprintf "HARBOR-DECISION deny: refused later in the sweep\\n"\n' > "$REPO/context-rules/repo/line-deny.sh"
ureset; uout 'HARBOR-USER-LINE row-a: The plain line.' 'The agent note.'
_u="$(ufire ldeny 'lineprobe deny')"
t_has "the deny stands" "$_u" '"permissionDecision":"deny"'
t_hasnt "the line does not ride a deny" "$_u" systemMessage
t_eq "a deny spends no claim" free "$(uclaim ldeny)"
t_eq "a deny spends no once key" kept "$(ukey ldeny)"
t_eq "a deny writes no record of a line" 0 "$(urec spoke-probes-row-a)"
t_eq "a deny runs no spoke:" "" "$(uspoken)"
t_eq "so the next call in the session still speaks" 'harbor: The plain line.' "$(umsg "$(ufire ldeny)")"
printf 'id\tmode\ttype\tengine\tsurfaces\tmoment\tfunction\tstability\tsuccessor\towner\tred_proof\temitted\ttitle\ncontext.spoke-probes\tshadow\tinjection\thooks/injection-rule/injection-rule.sh\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tspoke-probes\tx\n' > "$UL/bin/controls.tsv"
ureset
t_eq "shadow: nothing is spoken" "" "$(ufire lshadow)"
t_eq "shadow: recorded under the row token" 1 "$(jq -c 'select(.r == "spoke-probes-row-a" and .d == "shadow")' "$US" | wc -l | tr -d ' ')"
t_eq "shadow: no claim" free "$(uclaim lshadow)"
t_eq "shadow: no spoke:" "" "$(uspoken)"
t_eq "shadow: the once key is spent, one record a session" spent "$(ukey lshadow)"
ureset; ufire lshadowdeny 'lineprobe deny' >/dev/null
t_eq "shadow: a later deny means it would not have spoken, so no record" 0 "$(urec spoke-probes-row-a)"
t_eq "shadow: and no key is spent" kept "$(ukey lshadowdeny)"
sed 's/\tshadow\t/\twarn\t/' "$UL/bin/controls.tsv" > "$T/c.tsv" && mv "$T/c.tsv" "$UL/bin/controls.tsv"
ureset; uout 'HARBOR-DECISION deny: HARBOR-USER-LINE row-a: smuggled' 'rest'
_u="$(ufire lwarn)"
t_eq "a deny downgraded to a note is not then read as a line" 'harbor: THE-SUMMARY' "$(umsg "$_u")"
t_eq "and runs no spoke:" "" "$(uspoken)"
rm -f "$UL/bin/controls.tsv" "$REPO/context-rules/repo/98-line-deny.md" "$REPO/context-rules/repo/line-deny.sh"

t_section "spoke: fails silent, and runs only after a line really left (harbor#1485)"
ureset; uout 'HARBOR-USER-LINE row-a: The plain line.' 'The agent note.'
_base="$(ufire lsp0)"
t_hasnt "a spoke: script's stdout never reaches the hook's answer" "$_base" SPOKE-NOISE
t_eq "and it ran, and exited 3, without changing the answer" '1|row-a' "$(uspoken)"
ureset; uset spoke ../outside-spoke.sh; printf '#!/bin/sh\n: > "%s/outside-ran"\n' "$UL" > "$UL/context-rules/outside-spoke.sh"
t_eq "spoke: with .. is refused, and the line still speaks" "$_base" "$(ufire lsp1)"
t_eq "the script past .. never ran" no "$([ -e "$UL/outside-ran" ] && echo yes || echo no)"
uset spoke "$UL/context-rules/outside-spoke.sh"
t_eq "spoke: with an absolute path is refused too" "$_base" "$(ufire lsp2)"
t_eq "the absolute script never ran" no "$([ -e "$UL/outside-ran" ] && echo yes || echo no)"
uset spoke no-such-spoke.sh
t_eq "a missing spoke: script changes nothing" "$_base" "$(ufire lsp3)"
t_has "and --explain names it" "$(printf '%s' "$(bash_ev PreToolUse 'lineprobe now' lsp3x)" | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" --explain 2>&1)" \
  'skip spoke spoke-probes: no-such-spoke.sh not found'
# The hook has 10 s (hooks/injection-rule/manifest.tsv). A hung spoke: is cut off, and the answer already made still leaves.
for _h in "plain|sleep 20" "ignores-term|trap '' TERM; i=0; while [ \"\$i\" -lt 25 ]; do sleep 1; i=\$((i + 1)); done"; do
  ureset; rm -f "$UL/hang-ran"
  printf '#!/bin/sh\n: > "%s/hang-ran"\n%s\n' "$UL" "${_h#*|}" > "$UB/hang-spoke.sh"
  uset spoke hang-spoke.sh
  _t0="$(date +%s)"; _ho="$(ufire "lhang-${_h%%|*}")"; _t1="$(date +%s)"
  t_eq "a hung spoke: (${_h%%|*}) did run" yes "$([ -e "$UL/hang-ran" ] && echo yes || echo no)"
  t_eq "...and the hook is back inside its 10 s" yes "$([ $((_t1 - _t0)) -lt 10 ] && echo yes || echo no)"
  t_eq "...with the line in its answer" 'harbor: The plain line.' "$(umsg "$_ho")"
done
uset spoke line-spoke.sh
mkdir -p "$T/jqstub"; printf '#!/bin/sh\ncase "$1" in -cn) exit 1 ;; esac\nexec "%s" "$@"\n' "$(command -v jq)" > "$T/jqstub/jq"; chmod +x "$T/jqstub/jq"
ureset
_u="$(printf '%s' "$(bash_ev PreToolUse 'lineprobe now' lsp4)" | PATH="$T/jqstub:$PATH" CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" 2>/dev/null)"
t_eq "an emit that failed leaves nothing on stdout" "" "$_u"
t_eq "an emit that failed runs no spoke:, since nothing was spoken" "" "$(uspoken)"
pack "$UB" 22-compact-line.md <<'PACK'
---
id: compact-line
event: PreCompact
when: always
mode: notify
run: line.sh
spoke: line-spoke.sh
---
PACK
ureset
_u="$(printf '%s' '{"hook_event_name":"PreCompact","session_id":"lsp5"}' | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" 2>/dev/null)"
t_eq "on an event with no model channel the line still leaves, alone" '{"systemMessage":"harbor: The plain line."}' "$_u"
t_eq "and spoke: runs for it" '1|row-a' "$(uspoken)"
rm -f "$UB/22-compact-line.md"

t_section "one line a sweep, beside whatever else speaks (harbor#1485)"
printf '#!/bin/sh\nprintf "HARBOR-USER-LINE row-b: The other line.\\nOTHER-NOTE\\n"\n' > "$UB/line-two.sh"
pack "$UB" 23-suggest-two.md <<'PACK'
---
id: suggest-two
event: PreToolUse
tool: Bash
when: cmd-prefix lineprobe
mode: notify
run: line-two.sh
spoke: line-spoke.sh
---
PACK
pack "$UB" 24-static-notify.md <<'PACK'
---
id: static-notify
event: PreToolUse
tool: Bash
when: cmd-prefix lineprobe
mode: notify
summary: A-STATIC-SUMMARY
---
STATIC-NOTIFY-NOTE
PACK
ureset; uout 'HARBOR-USER-LINE row-a: The plain line.' 'The agent note.'
_u="$(ufire lsweep)"
t_eq "two sentinel packs in one sweep: one line, and a plain notify pack keeps its summary" 'harbor: A-STATIC-SUMMARY; The plain line.' "$(umsg "$_u")"
t_hasnt "the second sentinel pack's note goes with its line" "$_u" OTHER-NOTE
t_has "a plain pack's note is untouched by the held line" "$(unote "$_u")" '[context:static-notify] [finding] STATIC-NOTIFY-NOTE'
t_eq "one spoke:, for the row that spoke" '1|row-a' "$(uspoken)"
rm -f "$UB/23-suggest-two.md" "$UB/24-static-notify.md" "$UB/line-two.sh"

t_section "no ledger, no line; --explain spends nothing; the claim is pruned (harbor#1485)"
ureset
_u="$(printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"lineprobe now"}}' | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" 2>/dev/null)"
t_eq "a call with no session id cannot claim, so it stays silent" "" "$_u"
t_eq "and it runs no spoke:" "" "$(uspoken)"
ureset
_u="$(printf '%s' "$(bash_ev PreToolUse 'lineprobe now' lexp)" | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" --explain 2>&1)"
t_has "--explain reports the fire" "$_u" 'FIRE spoke-probes'
t_has "--explain shows what would be said" "$_u" '"systemMessage":"harbor: The plain line."'
t_eq "--explain takes no claim" free "$(uclaim lexp)"
t_eq "--explain runs no spoke:" "" "$(uspoken)"
t_eq "--explain writes no record" 0 "$(urec spoke-probes-row-a)"
uout 'HARBOR-USER-LINE Bad: text' 'note'
printf '%s' "$(bash_ev PreToolUse 'lineprobe now' lexp2)" | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" --explain >/dev/null 2>&1
t_eq "--explain writes no defect record either" 0 "$(urec spoke-probes--bad-row)"
uout 'HARBOR-USER-LINE row-a: The plain line.' 'The agent note.'
mkdir -p "$UI/old.seen.line"; : > "$UI/old.seen"; : > "$UI/fresh.seen.line"
touch -t 202001010000 "$UI/old.seen.line" "$UI/old.seen"
ufire lprune >/dev/null
t_eq "a week-old claim is pruned with its ledger" "no no" "$([ -e "$UI/old.seen.line" ] && echo yes || echo no) $([ -e "$UI/old.seen" ] && echo yes || echo no)"
t_eq "a recent claim stays" yes "$([ -e "$UI/fresh.seen.line" ] && echo yes || echo no)"

t_section "every inject record carries the session key, and only that (harbor#1485)"
pack "$UB" 25-plain.md <<'PACK'
---
id: plain-rule
event: PreToolUse
tool: Bash
when: cmd-prefix skprobe
once: never
---
PLAIN-NOTE
PACK
: > "$US"
ufire lsk1 skprobe >/dev/null
t_eq "a plain pack's record has the session key" "$(usk lsk1)" "$(jq -r 'select(.r == "plain-rule") | .sk' "$US")"
: > "$US"
printf '%s' '{"session_id":"lsk2","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"skprobe"}}' \
  | CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" >/dev/null 2>&1
t_eq "whatever the payload's key order" "$(usk lsk2)" "$(jq -r 'select(.r == "plain-rule") | .sk' "$US")"
: > "$US"; mkdir -p "$T/mg"; : > "$T/mg/harbor-confinement"
printf '%s' '{"session_id":"lsk3","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"skprobe","dangerouslyDisableSandbox":true}}' \
  | HARBOR_SCOPE_MANAGED_SETTINGS="$T/mg/managed-settings.json" CLAUDE_CONFIG_DIR="$UL" CLAUDE_PROJECT_DIR="$REPO" sh "$UL/bin/injection-rule.sh" >/dev/null 2>&1
t_eq "the writer still reads no payload text: c stays what the marker says" confined "$(jq -r 'select(.r == "plain-rule") | .c' "$US")"

t_section "one jq reads every field, and hands them to run: scripts (harbor#1633 follow-up)"
FX="$CFG/context-rules/user"
cat > "$FX/fx-env.sh" <<'SCRIPT'
cat > /dev/null
printf 'FX|%s|%s|%s|%s|%s|%s|\n' "${HARBOR_CONTEXT_FIELDS-unset}" "${HARBOR_CONTEXT_TOOL-unset}" "${HARBOR_CONTEXT_SID-unset}" "${HARBOR_CONTEXT_CWD-unset}" "${HARBOR_CONTEXT_AGENT-unset}" "${HARBOR_CONTEXT_COMMAND-unset}"
SCRIPT
pack "$FX" 90-fx-env.md <<'PACK'
---
id: fx-env
event: PreToolUse
tool: Bash
when: cmd-contains fxprobe
once: never
run: fx-env.sh
---
PACK
fxout() { fire "$1" | jq -r '.hookSpecificOutput.additionalContext' | sed -n 's/^.*\(FX|.*|\)$/\1/p' | head -1; }
t_eq "a run: script gets the engine's one reading of the payload" "FX|1|Bash|fx1|/work|agent7|fxprobe a|" \
  "$(fxout '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"fx1","cwd":"/work","agent_id":"agent7","tool_input":{"command":"fxprobe a"}}')"
t_eq "no cwd, no agent: both arrive empty, not unset" "FX|1|Bash|fx2|||fxprobe b|" \
  "$(fxout '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"fx2","tool_input":{"command":"fxprobe b"}}')"
t_eq "a command that is not a string cannot be split exactly: nothing here matches, nothing is handed over" "" \
  "$(fxout '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"fx3","tool_input":{"command":123}}')"
t_eq "a command holding the unit separator takes the long way and the script gets no fields" "FX|unset|unset|unset|unset|unset|unset|" \
  "$(fxout '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"fx4","tool_input":{"command":"fxprobe \u001f x"}}')"
BIGC="fxprobe $(awk 'BEGIN { for (i = 0; i < 9000; i++) printf "x" }')"
t_eq "a payload past 8 KB is read per field (splitting it in the shell is quadratic): the script gets no fields, the pack still fires" "FX|unset|unset|unset|unset|unset|unset|" \
  "$(fxout "$(jq -cn --arg c "$BIGC" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:"fx5",tool_input:{command:$c}}')")"
t_eq "trailing newlines of the command go, as a \$(...) read made them go" "FX|1|Bash|fx6|||fxprobe a b|" \
  "$(fxout '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"fx6","tool_input":{"command":"fxprobe a\nb\n\n"}}')"
rm -f "$FX/90-fx-env.md" "$FX/fx-env.sh"

t_section "payload-contains: a word of the event's raw JSON, the gate that keeps a run: script from forking"
pack "$FX" 91-fx-gate.md <<'PACK'
---
id: fx-gate
event: PreToolUse
tool: Bash
when: payload-contains alphaword|betaword
once: never
---
FXGATE-NOTE
PACK
t_has "the first word, anywhere in the payload" "$(fire "$(bash_ev PreToolUse 'echo alphaword')")" FXGATE-NOTE
t_has "the second word" "$(fire "$(bash_ev PreToolUse 'echo x betaword')")" FXGATE-NOTE
t_has "a word in another field counts: it is a gate, a superset" "$(fire '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"g1","tool_input":{"command":"ls","description":"betaword"}}')" FXGATE-NOTE
t_eq "neither word: silent" "" "$(fire "$(bash_ev PreToolUse 'echo gamma')" | grep -o FXGATE-NOTE)"
t_eq "a prefix of a word is not the word" "" "$(fire "$(bash_ev PreToolUse 'echo alpha beta')" | grep -o FXGATE-NOTE)"
pack "$FX" 91-fx-gate.md <<'PACK'
---
id: fx-gate
event: PreToolUse
tool: Bash
when: not payload-contains alphaword
once: never
---
FXGATE-NOTE
PACK
t_eq "not inverts it" "" "$(fire "$(bash_ev PreToolUse 'echo alphaword')" | grep -o FXGATE-NOTE)"
t_has "not, word absent" "$(fire "$(bash_ev PreToolUse 'echo gamma')")" FXGATE-NOTE
pack "$FX" 91-fx-gate.md <<'PACK'
---
id: fx-gate
event: PreToolUse
tool: Bash
when: payload-contains
once: never
---
FXGATE-NOTE
PACK
t_eq "an empty word list matches nothing" "" "$(fire "$(bash_ev PreToolUse 'echo anything')" | grep -o FXGATE-NOTE)"
pack "$FX" 91-fx-gate.md <<'PACK'
---
id: fx-gate
event: PreToolUse
tool: Bash
when: cmd-word echo
when: payload-contains alphaword|betaword
when: payload-contains > |tee 
once: never
---
FXGATE-NOTE
PACK
t_has "stacked gates: both hold" "$(fire "$(bash_ev PreToolUse 'echo betaword > f')")" FXGATE-NOTE
t_eq "stacked gates: the second fails, silent" "" "$(fire "$(bash_ev PreToolUse 'echo betaword 2>f')" | grep -o FXGATE-NOTE)"
t_eq "past 8 KB the shell answers the gate: silent with no word" "" "$(fire "$(bash_ev PreToolUse "echo $BIGC > f")" | grep -o FXGATE-NOTE)"
t_has "  and fires with one" "$(fire "$(bash_ev PreToolUse "echo $BIGC betaword > f")")" FXGATE-NOTE
tpay() { jq -cn --arg c "$1" --arg tp "$2" '{session_id:"tp",transcript_path:$tp,cwd:"/w",hook_event_name:"PreToolUse",tool_name:"Bash",tool_input:{command:$c}}'; }
t_eq "the transcript's own path opens no gate" "" "$(fire "$(tpay 'echo x > f' '/h/alphaword/s.jsonl')" | grep -o FXGATE-NOTE)"
t_has "  and hides no word of the call" "$(fire "$(tpay 'echo alphaword > f' '/h/alphaword/s.jsonl')")" FXGATE-NOTE
# cmd-word fails first in the shell's order, so naming the gate shows that prefilter dropped the pack before the sweep read it (harbor#1801).
t_has "a failed gate is dropped by prefilter, not by the sweep" \
  "$(bash_ev PreToolUse 'ls' | CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="$REPO" sh "$SUT" --explain 2>&1)" 'skip fx-gate: predicate failed -> payload-contains alphaword|betaword'
pack "$FX" 91-fx-gate.md <<'PACK'
---
id: fx-gate
event: PreToolUse
tool: Bash|Write
when: writes-file
once: never
---
FXGATE-NOTE
PACK
for _c in 'echo x > f' 'echo x >f' 'echo x >> f' 'ls 2>&1 >f' 'cat <<E' 'x | tee f' "sed -i.bak s/a/b/ f" "sed -n -i p f" 'python3 -c "p.write_text(s)"' \
  "sed -rni 's/x/y/p' f" "sed -nEi 's/x/y/' f" "gsed -nri 's/x/y/' f" "sed -nrEi.bak s/a/b/ f" "x | tee${TAB:-	}f" \
  "python3 -c \"print('x', file=open('a.py','w'))\"" "python3 -c \"import json; json.dump({}, open('a.py','w'))\""; do
  t_has "writes-file: $_c" "$(fire "$(bash_ev PreToolUse "$_c")")" FXGATE-NOTE
done
for _c in 'ls -la' 'ls 2>/dev/null' 'ls > /dev/null 2>&1' 'ls 2>> /dev/null' 'sed -n 1,4p f' 'grep -i x f' "sed -nE '/x/p' my-item.py"; do
  t_eq "writes-file, silent: $_c" "" "$(fire "$(bash_ev PreToolUse "$_c")" | grep -o FXGATE-NOTE)"
done
t_has "writes-file: any tool but Bash" "$(fire "$(tool_ev PreToolUse Write file_path /w/f)")" FXGATE-NOTE
rm -f "$FX/91-fx-gate.md"

t_section "the command is split once a call: cmd-prefix, cmd-word and cmd-contains share it and each answers as it did alone"
pack "$FX" 92-fx-seg.md <<'PACK'
---
id: fx-seg
event: PreToolUse
tool: Bash
when: cmd-prefix fxtool run
when: cmd-word fxtool
when: cmd-contains --flag
when: not cmd-prefix fxtool stop
once: never
---
FXSEG-NOTE
PACK
t_has "every predicate of one pack reads the one split" "$(fire "$(bash_ev PreToolUse 'echo hi && fxtool run --flag')")" FXSEG-NOTE
t_eq "a later predicate still fails on its own" "" "$(fire "$(bash_ev PreToolUse 'fxtool run --flag && fxtool stop')" | grep -o FXSEG-NOTE)"
t_eq "a quoted body is no segment (the shared split blanks it too)" "" "$(fire "$(bash_ev PreToolUse 'echo "fxtool run --flag"')" | grep -o FXSEG-NOTE)"
pack "$FX" 93-fx-seg2.md <<'PACK'
---
id: fx-seg2
event: PreToolUse
tool: Bash
when: cmd-word env
once: never
---
FXSEG2-NOTE
PACK
t_has "a second pack with another predicate kind, one call" "$(fire "$(bash_ev PreToolUse 'FOO=1 fxtool run --flag; /usr/bin/env x')")" FXSEG2-NOTE
rm -f "$FX/92-fx-seg.md" "$FX/93-fx-seg2.md"

t_section "once: match shares one subject checksum across the packs of a call, and still tells commands apart"
pack "$FX" 94-fx-m1.md <<'PACK'
---
id: fx-m1
event: PreToolUse
tool: Bash
when: cmd-contains fxmatch
once: match
---
FXM1-NOTE
PACK
pack "$FX" 95-fx-m2.md <<'PACK'
---
id: fx-m2
event: PreToolUse
tool: Bash
when: cmd-contains fxmatch
once: match
---
FXM2-NOTE
PACK
o1="$(fire "$(bash_ev PreToolUse 'fxmatch one' fxm)")"
t_has "both match packs speak for the first command" "$o1" FXM1-NOTE; t_has "the second pack too" "$o1" FXM2-NOTE
t_eq "the same command again: both silent" "" "$(fire "$(bash_ev PreToolUse 'fxmatch one' fxm)" | grep -o 'FXM[12]-NOTE')"
o3="$(fire "$(bash_ev PreToolUse 'fxmatch two' fxm)")"
t_has "another command speaks again (pack 1)" "$o3" FXM1-NOTE; t_has "(pack 2)" "$o3" FXM2-NOTE
t_eq "the ledger key is <id>:<cksum><size> of the raw command, as it was" "fx-m1:$(printf '%s' 'fxmatch one' | cksum | tr -d ' ')" "$(grep -F 'fx-m1:' "$CFG/state/inject/fxm.seen" | head -1)"
rm -f "$FX/94-fx-m1.md" "$FX/95-fx-m2.md"

t_section "the per-tool gate: a call no pack's event: and tool: selects stops before the token, the ledger and the sweep (harbor#1805)"
# An installed layout whose token script leaves a mark: the token is the first work past the gate, so no mark is "the engine did not start".
GL="$T/gatecfg"; mkdir -p "$GL/bin" "$GL/context-rules/user"; cp "$SUT" "$GL/bin/"
printf '#!/bin/sh\n: > "%s/token-ran"\n' "$GL" > "$GL/bin/govern-token.sh"
pack "$GL/context-rules/user" gate-bash.md <<'PACK'
---
id: gate-bash
event: PreToolUse
tool: Bash|mcp__gate__.*
when: always
once: never
---
GATE-BASH-NOTE
PACK
gfire() { # <payload> [mode flag] -> the engine's stdout, and stderr under --explain
  printf '%s' "$1" | CLAUDE_CONFIG_DIR="$GL" CLAUDE_PROJECT_DIR="$REPO" sh "$GL/bin/injection-rule.sh" ${2:-} 2>&1; }
gran() { if [ -e "$GL/token-ran" ]; then echo ran; else echo not; fi; rm -f "$GL/token-ran"; rm -rf "$GL/state"; }
t_eq "a Read no pack selects is silent" "" "$(gfire "$(tool_ev PreToolUse Read file_path "$REPO/README.md" g1)")"
t_eq "...and the engine stopped at the gate: no token was asked for" not "$(gran)"
gfire "$(tool_ev PreToolUse Read file_path "$REPO/README.md" g1)" >/dev/null
t_eq "...and no ledger was opened for the session" absent "$([ -d "$GL/state/inject" ] && echo present || echo absent)"
t_has "--explain says why, in one line" "$(gfire "$(tool_ev PreToolUse Read file_path "$REPO/README.md" g1)" --explain)" 'skip every pack: no event: and tool: selects PreToolUse Read'
gran >/dev/null
t_eq "a tool name a prefix pattern does not cover is stopped too" not "$(gfire "$(tool_ev PreToolUse mcp__other__goto file_path /x g1)" >/dev/null; gran)"
t_has "(control) a tool the prefix pattern covers passes the gate and speaks" "$(gfire "$(tool_ev PreToolUse mcp__gate__goto file_path /x g1)")" GATE-BASH-NOTE
t_eq "(control) ...and the token was asked for, so the mark above is reachable" ran "$(gran)"
t_has "(control) Bash is never gated" "$(gfire "$(bash_ev PreToolUse ls g1)")" GATE-BASH-NOTE
gran >/dev/null
pack "$GL/context-rules/user" gate-read.md <<'PACK'
---
id: gate-read
event: PreToolUse
tool: Read|Grep
when: always
once: never
---
GATE-READ-NOTE
PACK
t_has "a Read a box pack selects passes the gate and speaks" "$(gfire "$(tool_ev PreToolUse Read file_path "$REPO/README.md" g2)")" GATE-READ-NOTE
gran >/dev/null
t_eq "a Glob that pack does not name is still stopped" not "$(gfire "$(tool_ev PreToolUse Glob path "$REPO" g2)" >/dev/null; gran)"
rm -f "$GL/context-rules/user/gate-read.md"
pack "$REPO/context-rules/repo" gate-repo.md <<'PACK'
---
id: gate-repo
event: PreToolUse
tool: Glob
when: always
once: never
---
GATE-REPO-NOTE
PACK
t_has "a governed repo's own pack keeps its tool alive" "$(gfire "$(tool_ev PreToolUse Glob path "$REPO" g3)")" GATE-REPO-NOTE
rm -f "$REPO/context-rules/repo/gate-repo.md"
# A reached tree's scope: box pack: the gate walks up from the call's path, so a registered tree the call names is never cut off.
GO="$T/gateother"; mkdir -p "$GO/context-rules/other"; ( cd "$GO" && git init -q . ); printf 'x\n' > "$GO/README.md"
printf 'gateother\t%s\n' "$GO" > "$GL/context-rules/user/projects.tsv"
pack "$GO/context-rules/other" gate-far.md <<'PACK'
---
id: gate-far
event: PreToolUse
tool: Read
scope: box
when: always
once: never
---
GATE-FAR-NOTE
PACK
t_has "a Read in a registered tree whose box-scoped pack names Read speaks" "$(gfire "$(tool_ev PreToolUse Read file_path "$GO/README.md" g4)")" GATE-FAR-NOTE
t_has "...also when the file does not exist yet" "$(gfire "$(tool_ev PreToolUse Read file_path "$GO/no/such/file.md" g5)")" GATE-FAR-NOTE
mkdir -p "$T/gatelinks" "$GO/sub"; printf 'x\n' > "$GO/sub/a.md"; ln -s "$GO/sub" "$T/gatelinks/in"
t_has "...and through a link into that tree, whose own path holds no .git above it" "$(gfire "$(tool_ev PreToolUse Read file_path "$T/gatelinks/in/a.md" g6)")" GATE-FAR-NOTE
gran >/dev/null
t_eq "the same Read in the governed tree is stopped" not "$(gfire "$(tool_ev PreToolUse Read file_path "$REPO/README.md" g7)" >/dev/null; gran)"
rm -rf "$GO" "$T/gatelinks"; rm -f "$GL/context-rules/user/projects.tsv"

t_section "the per-tool gate: the two notes that select every Read cost nothing once spent (harbor#1805)"
# The shipped packs themselves, beside the same marking token script. index-first speaks once a session; repo-tier only about a second tree.
GS="$T/spentcfg"; mkdir -p "$GS/bin" "$GS/context-rules/user"; cp "$SUT" "$GS/bin/"; sed "s|$GL/|$GS/|" "$GL/bin/govern-token.sh" > "$GS/bin/govern-token.sh"
for _p in index-first.md index-first.sh repo-tier-not-loaded.md repo-tier.sh route-lib.sh; do cp "$T_ROOT/context-rules/user/$_p" "$GS/context-rules/user/"; done
printf '# index\n' > "$GS/INDEX.md"
GP="$T/spentrepo"; GF="$T/spentother"; mkdir -p "$GP" "$GF/context-rules/other"; ( cd "$GP" && git init -q . ); ( cd "$GF" && git init -q . ); printf 'x\n' > "$GF/README.md"
pack "$GF/context-rules/other" far-rule.md <<'PACK'
---
id: far-rule
event: PreToolUse
tool: Bash
when: always
once: never
---
FAR-NOTE
PACK
sfire() { # <session> <tool> <path> [cwd] -> the engine's stdout
  jq -cn --arg s "$1" --arg t "$2" --arg p "$3" --arg c "${4:-$GP}" \
    '{hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,cwd:$c,tool_input:{file_path:$p,path:$p}}' \
    | CLAUDE_CONFIG_DIR="$GS" CLAUDE_PROJECT_DIR="$GP" sh "$GS/bin/injection-rule.sh" 2>/dev/null; }
sran() { if [ -e "$GS/token-ran" ]; then echo ran; else echo not; fi; rm -f "$GS/token-ran"; }
t_has "a first Read, the index not read: the index note arrives" "$(sfire s1 Read "$GP/a")" '[context:index-first]'
sran >/dev/null
for _t in Read Glob Grep; do
  t_eq "...then a $_t in the governed tree is silent" "" "$(sfire s1 "$_t" "$GP/a")"
  t_eq "...and stops at the gate" not "$(sran)"
done
t_has "the session moves into a tree whose rules are not loaded: said then" "$(sfire s1 Read "$GF/README.md" "$GF")" 'REPO RULES NOT LOADED'
sran >/dev/null
t_eq "...once: the next Read there is silent" "" "$(sfire s1 Read "$GF/README.md" "$GF")"
t_eq "...and stops at the gate" not "$(sran)"
t_eq "a first call that reads the index is silent" "" "$(sfire s2 Read "$GS/INDEX.md")"
sran >/dev/null
t_eq "...and the next Read is silent" "" "$(sfire s2 Read "$GP/a")"
t_eq "...stopping at the gate" not "$(sran)"
# A worktree inside its own checkout: the checkout above it is not a tree this call stands in or names.
mkdir -p "$GF/wt"; ( cd "$GF/wt" && git init -q . ); printf 'x\n' > "$GF/wt/a"
jq -cn --arg p "$GF/wt/a" --arg c "$GF/wt" '{hook_event_name:"PreToolUse",tool_name:"Read",session_id:"s2",cwd:$c,tool_input:{file_path:$p}}' \
  | CLAUDE_CONFIG_DIR="$GS" CLAUDE_PROJECT_DIR="$GF/wt" sh "$GS/bin/injection-rule.sh" >/dev/null 2>&1
t_eq "a Read in a worktree nested in a checkout that carries rules stops at the gate" not "$(sran)"
t_has "...while a path into the other tree, from a folder in no tree, still speaks" "$(sfire s2 Grep "$GF" /)" 'REPO RULES NOT LOADED'
t_has "a path in no tree, the cwd in the other: still speaks" "$(sfire s3 Read "$T/outside.txt" "$GF")" 'REPO RULES NOT LOADED'
# s6 has read the index and repo-tier has not spoken, so only needs: can end its calls.
sfire s6 Read "$GS/INDEX.md" >/dev/null; sran >/dev/null
mkdir -p "$GP/context-rules/repo"; cp "$GF/context-rules/other/far-rule.md" "$GP/context-rules/repo/"
sfire s6 Read "$GP/a" >/dev/null; t_eq "the governed tree's own rules do not make it another tree" not "$(sran)"
sfire s6 Read "$GF/wt/a" "$GF/wt" >/dev/null; t_eq "only the nearest tree counts: a bare worktree in a checkout with rules" not "$(sran)"
GU="$T/spentuser"; mkdir -p "$GU/context-rules/user"; ( cd "$GU" && git init -q . ); cp "$GF/context-rules/other/far-rule.md" "$GU/context-rules/user/"
sfire s6 Read "$GU/a" "$GU" >/dev/null; t_eq "a tree with only user/ rules carries no repo rules" not "$(sran)"
t_has "--match lists a needs: pack" "$(cd "$GP" && CLAUDE_CONFIG_DIR="$GS" sh "$SUT" --match PreToolUse Read)" repo-tier-not-loaded.md
jq -cn --arg c "cat $GS/INDEX.md" --arg d "$GP" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:"s7",cwd:$d,tool_input:{command:$c}}' \
  | HL_LIB="$T_ROOT/bin/library-admission.sh" CLAUDE_CONFIG_DIR="$GS" CLAUDE_PROJECT_DIR="$GP" sh "$GS/bin/injection-rule.sh" >/dev/null 2>&1
sran >/dev/null
t_eq "a Bash read of the index spends index-first's key" "" "$(sfire s7 Read "$GP/a")"
t_eq "...so the next Read stops at the gate" not "$(sran)"
spack() { # <once> — the one pack left to select s6's Reads
  pack "$GS/context-rules/user" gate-once.md <<PACK
---
id: gate-once
event: PreToolUse
tool: Read
when: always
once: $1
---
GATE-ONCE-NOTE
PACK
}
spack context
t_has "a once: context pack speaks" "$(sfire s6 Read "$GP/a")" GATE-ONCE-NOTE
sran >/dev/null; sfire s6 Read "$GP/a" >/dev/null
t_eq "...and its ctx: key ends the next call at the gate" not "$(sran)"
printf 'gate-once\n' >> "$GS/state/inject/s6.seen"
for _o in never match; do
  spack "$_o"; t_has "once: $_o is not spent by its id in the ledger" "$(sfire s6 Read "$GP/a")" GATE-ONCE-NOTE
done
spack session
_se="$(jq -cn --arg d "$GP" '{hook_event_name:"PreToolUse",tool_name:"Read",session_id:"s6",cwd:$d,tool_input:{file_path:($d+"/a")}}' \
  | CLAUDE_CONFIG_DIR="$GS" CLAUDE_PROJECT_DIR="$GP" sh "$GS/bin/injection-rule.sh" --explain 2>&1)"
t_has "--explain reads no ledger, at the gate as in the sweep" "$_se" 'FIRE gate-once'
rm -rf "$GP" "$GF" "$GU"

t_section "--match: the packs whose event: and tool: can select a call, derived from their front matter (harbor#1805)"
pack "$GL/context-rules/user" gate-read.md <<'PACK'
---
id: gate-read
event: PreToolUse
tool: Read|Grep
when: always
once: never
---
GATE-READ-NOTE
PACK
_gm="$(cd "$REPO" && CLAUDE_CONFIG_DIR="$GL" sh "$SUT" --match PreToolUse Read)"
t_has "it lists a pack that names the tool" "$_gm" gate-read.md
t_hasnt "it leaves out a pack that does not" "$_gm" gate-bash.md
t_has "a prefix pattern is decided, not passed through" "$(cd "$REPO" && CLAUDE_CONFIG_DIR="$GL" sh "$SUT" --match PreToolUse mcp__gate__x)" gate-bash.md
pack "$GL/context-rules/user" gate-any.md <<'PACK'
---
id: gate-any
event: PostToolUse
tool: Write|.*
when: always
once: never
---
GATE-ANY-NOTE
PACK
t_has "a bare .* alternative selects every tool" "$(gfire "$(tool_ev PostToolUse Glob path "$REPO" g8)")" GATE-ANY-NOTE
rm -f "$GL/context-rules/user/gate-any.md"
t_eq "no event or tool is a usage error" 2 "$(CLAUDE_CONFIG_DIR="$GL" sh "$SUT" --match PreToolUse >/dev/null 2>&1; echo $?)"

t_section "the once-ledger keys a repo pack apart from a box pack of the same id (harbor#1906)"
# Physical paths: the gate's walk answers physically, and the nested-tree case below needs both spellings alike.
KP="$(cd "$T" && pwd -P)"; KC="$KP/keycfg"; KR="$KP/keyrepo"; KO="$KP/keyother"; mkdir -p "$KC/context-rules/user" "$KR" "$KO"
( cd "$KR" && git init -q . ); ( cd "$KO" && git init -q . ); printf 'keyother\t%s\n' "$KO" > "$KC/context-rules/user/projects.tsv"
kpack() { # <dir> <NOTE> <word> <once> [extra front matter line] — id: twin in every tier, told apart by the command that selects it
  pack "$1" twin.md <<PACK
---
id: twin
event: PreToolUse
tool: Bash|Read
when: $3
once: $4
${5:-}
---
$2
PACK
}
kfire() { # <session> <tool> <command or path> [event]
  jq -cn --arg s "$1" --arg t "$2" --arg v "$3" --arg d "$KR" --arg e "${4:-PreToolUse}" \
    '{hook_event_name:$e,tool_name:$t,session_id:$s,cwd:$d,source:"compact",tool_input:{command:$v,file_path:$v}}' \
    | CLAUDE_CONFIG_DIR="$KC" CLAUDE_PROJECT_DIR="$KR" sh "$SUT" 2>/dev/null; }
for _o in session context match; do
  kpack "$KC/context-rules/user" TWIN-BOX 'cmd-contains twin' "$_o"; kpack "$KR/context-rules/repo" TWIN-REPO 'cmd-contains twin' never
  # The repo pack alone first, on the same command, so the box pack comes to a ledger the repo pack has written.
  mv "$KC/context-rules/user/twin.md" "$T/twin.box"; kpack "$KR/context-rules/repo" TWIN-REPO 'cmd-contains twin' "$_o"
  t_has "once: $_o - the repo pack speaks first" "$(kfire "k-$_o" Bash 'echo twin')" TWIN-REPO
  t_eq "...once by its own key" "" "$(kfire "k-$_o" Bash 'echo twin')"
  mv "$T/twin.box" "$KC/context-rules/user/twin.md"
  t_has "...and the box pack of the same id still speaks" "$(kfire "k-$_o" Bash 'echo twin')" TWIN-BOX
  t_eq "...once, and the repo pack stays spent" "" "$(kfire "k-$_o" Bash 'echo twin')"
done
t_eq "the ledger: the box key as it was, the repo key behind repo/" "repo/twin twin" \
  "$(kpack "$KC/context-rules/user" TWIN-BOX always session; kpack "$KR/context-rules/repo" TWIN-REPO always session; kfire k-both Bash ls >/dev/null; sort "$KC/state/inject/k-both.seen" | tr '\n' ' ' | sed 's/ $//')"
kpack "$KC/context-rules/user" TWIN-BOX always context; kpack "$KR/context-rules/repo" TWIN-REPO always context
kfire k-ctx Bash ls >/dev/null
t_eq "both context keys start with ctx:" "ctx:repo/twin ctx:twin" "$(sort "$KC/state/inject/k-ctx.seen" | tr '\n' ' ' | sed 's/ $//')"
kfire k-ctx Bash ls SessionStart >/dev/null
t_eq "...so a compaction drops both" "" "$(cat "$KC/state/inject/k-ctx.seen")"
# The per-tool gate reads the same keys: a Read, the box pack's key spent by the repo pack alone.
kpack "$KR/context-rules/repo" TWIN-REPO always session; mv "$KC/context-rules/user/twin.md" "$T/twin.box"
kfire k-gate Read "$KR/a" >/dev/null
mv "$T/twin.box" "$KC/context-rules/user/twin.md"; kpack "$KC/context-rules/user" TWIN-BOX always session
t_has "the gate: a repo pack's key does not end a box pack's Read" "$(kfire k-gate Read "$KR/a")" TWIN-BOX
rm -f "$KR/context-rules/repo/twin.md"
kfire k-gate2 Read "$KR/a" >/dev/null; kpack "$KR/context-rules/repo" TWIN-REPO always session
t_has "...nor a box pack's key a repo pack's" "$(kfire k-gate2 Read "$KR/a")" TWIN-REPO
# A tree the call reaches is a repo tier too; all repo tiers share the one repo/ key.
rm -f "$KR/context-rules/repo/twin.md"; mv "$KC/context-rules/user/twin.md" "$T/twin.box"
kpack "$KO/context-rules/other" TWIN-FAR always session 'scope: box'
t_has "a reached tree's pack speaks" "$(kfire k-far Read "$KO/a")" TWIN-FAR
mv "$T/twin.box" "$KC/context-rules/user/twin.md"
t_has "...and spends no box key" "$(kfire k-far Read "$KO/a")" TWIN-BOX
kpack "$KR/context-rules/repo" TWIN-REPO always session
t_hasnt "two repos, one id: the first to speak spends repo/<id> for both" "$(kfire k-far Bash ls) x" TWIN-REPO
# A git tree under the box folder is a repo tier: only a file directly in that folder is a box pack, at the gate as in the sweep.
rm -f "$KR/context-rules/repo/twin.md"; kfire k-nest Read "$KR/a" >/dev/null
_kr="$KR"; KR="$KC/context-rules/user/nest"; mkdir -p "$KR"; ( cd "$KR" && git init -q . )
kpack "$KR/context-rules/x" TWIN-NEST always session
t_has "the gate: a tree nested under the box folder keys repo/" "$(kfire k-nest Read "$KR/a")" TWIN-NEST
rm -rf "$KC" "$_kr" "$KO"
t_done
