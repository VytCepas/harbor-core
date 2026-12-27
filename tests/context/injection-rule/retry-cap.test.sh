#!/usr/bin/env sh
# retry-cap.test.sh — context.retry-cap through the real engine: a push or CI wait on a PR whose CI went red on two heads
# since its last green, or a suite run after the same suite failed the same way twice in a row, gets the stop note; one
# red, a red read twice on one head, a green between, another session, another checkout or another PR stay silent.
# Warn is a note, never a deny; the block cell turns the same text into a deny.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"; EV="$T/events"
mkdir -p "$BOX" "$CFG/bin" "$EV"
cp "$U"/retry-cap.* "$U/route-lib.sh" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/" 2>/dev/null
R="$T/repo"; mkdir -p "$R"; git -C "$R" init -q -b feat/x . 2>/dev/null || { git -C "$R" init -q . && git -C "$R" checkout -q -b feat/x; }
git -C "$R" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git -C "$R" remote add origin https://github.com/acme/w.git
O2="$T/other"; mkdir -p "$O2"; git -C "$O2" init -q . 2>/dev/null
# The same branch name in another repo (review finding 5).
O3="$T/o3"; mkdir -p "$O3"; git -C "$O3" init -q -b feat/x . 2>/dev/null || { git -C "$O3" init -q . && git -C "$O3" checkout -q -b feat/x; }
git -C "$O3" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init; git -C "$O3" remote add origin git@github.com:other/z.git
mode() { printf 'context.retry-cap\t%s\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tretry-cap\tx\n' "$1" > "$T/controls.tsv"; }
mode warn; HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS

NOW=1764936000                      # 2025-12-05T12:00:00Z
DAY="$(date -u -r "$NOW" +%Y-%m-%d 2>/dev/null || date -u -d "@$NOW" +%Y-%m-%d)"
F="$EV/$DAY.jsonl"
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
AGO=3000
ci() { # <subject> <exit> <sha> [session] [branch]
  AGO=$((AGO - 60))
  jq -nc --arg ts "$(iso $((NOW - AGO)))" --arg sub "$1" --argjson e "$2" --arg ev "branch=${5:-feat/x} sha=$3" --arg s "${4:-S}" \
    '{ts:$ts, src:"ci-wait", kind:"ci.verdict", subject:$sub, data:{session_id:$s, exit:$e, evidence:$ev}}' >> "$F"
}
TREE="$(cd "$R" && pwd -P | cksum | cut -d' ' -f1)"
sv() { # <suite> <exit> <sig> [session] [tree]
  AGO=$((AGO - 60))
  jq -nc --arg ts "$(iso $((NOW - AGO)))" --arg sub "$1" --argjson e "$2" --arg ev "tree=${5:-$TREE} sig=$3" --arg s "${4:-S}" \
    '{ts:$ts, src:"suite-run", kind:"suite.verdict", subject:$sub, data:{session_id:$s, exit:$e, evidence:$ev}}' >> "$F"
}
call() { # <command> [cwd]
  jq -nc --arg c "$1" --arg cwd "${2:-$R}" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:"S",cwd:$cwd,tool_input:{command:$c}}' > "$T/in.json"
  OUT="$(CLAUDE_PROJECT_DIR="$R" HARBOR_EVENT_DIR="$EV" HARBOR_TEST_NOW="$NOW" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
  NOTE="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
  DEC="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // "none"' 2>/dev/null)"; [ -n "$OUT" ] || DEC=none
}
fresh() { : > "$F"; AGO=3000; }

t_section "CI: two reds on two heads, then the next push or wait gets the stop note"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 bbbbbbbb22
call "git push origin feat/x"
t_has "a push from the PR's branch: the stop note" "$NOTE" "Stop retrying: CI on acme/w#9 red 2 times"
t_has "...naming both tries by head" "$NOTE" "on aaaaaaaa"
t_has "...and the second" "$NOTE" "on bbbbbbbb"
t_has "...and what to do: report and ask" "$NOTE" "then ask the operator"
t_eq "...a note, never a deny while the row is warn" none "$DEC"
call "sh ~/port/harbor/bin/ci-wait.sh acme/w#9 --timeout 1800"
t_has "a ci-wait on the PR: the note" "$NOTE" "acme/w#9 red 2 times"
call "harbor event ci https://github.com/acme/w/pull/9"
t_has "harbor event ci with a pull URL: the note" "$NOTE" "acme/w#9"
call "event-bus.sh ci acme/w#9"
t_has "event-bus.sh ci: the note" "$NOTE" "acme/w#9"
call "gate-push"
t_has "gate-push from the branch: the note" "$NOTE" "acme/w#9"

t_section "CI controls: what does not count"
fresh; ci acme/w#9 1 aaaaaaaa11; call "git push"
t_eq "one red: silent" "" "$NOTE"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 aaaaaaaa11; call "git push"
t_eq "the same head read red twice is one try: silent" "" "$NOTE"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 0 bbbbbbbb22; ci acme/w#9 1 cccccccc33; call "git push"
t_eq "a green between two reds resets the count: silent" "" "$NOTE"
fresh; ci acme/w#9 1 aaaaaaaa11 OTHER; ci acme/w#9 1 bbbbbbbb22 OTHER; call "git push"
t_eq "another session's reds: silent" "" "$NOTE"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 bbbbbbbb22; call "ci-wait acme/w#10"
t_eq "a wait on another PR: silent" "" "$NOTE"
call "ci-wait other/z#9"
t_eq "a wait on the same number in another repo: silent" "" "$NOTE"
call "gh pr checks 9"; t_eq "gh pr checks records no verdict, so it is not a counted wait: silent" "" "$NOTE"
call "sh bin/gate-pr-wait.sh acme/w 9"; t_eq "gate-pr-wait records no verdict either: silent" "" "$NOTE"
call "git push" "$O3"
t_eq "a push of the same branch name from another repo: silent" "" "$NOTE"
fresh; ci acme/w#9 1 ""; ci acme/w#9 1 ""; call "git push"
t_eq "two reds whose head could not be read are one try, not two: silent" "" "$NOTE"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 ""; call "git push"
t_eq "a known head and an unread one: still one try that can be proved, silent" "" "$NOTE"
call "git push" "$O2"
t_eq "a push from another branch: silent" "" "$NOTE"
call "git status"
t_eq "neither a push nor a wait: silent" "" "$NOTE"
call "echo 'git push'"
t_eq "a quoted mention: silent" "" "$NOTE"
rm -f "$F"; call "git push"
t_eq "no ledger: fails open" "" "$NOTE"

t_section "suites: the same assertions failing twice in a row, then the next run gets the note"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 111
call "sh bin/test-suite-run.sh --select tests/a/x.test.sh"
t_has "two reds, same signature: the stop note" "$NOTE" "the same assertions failed twice in a row in tests/a/x.test.sh"
t_has "...and what to do" "$NOTE" "report the failing assertion, the two tries"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 222; call "sh bin/test-suite-run.sh --select"
t_eq "different assertions: silent" "" "$NOTE"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 0 -; sv tests/a/x.test.sh 1 111; call "sh bin/test-suite-run.sh --select"
t_eq "a green between: not in a row, silent" "" "$NOTE"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 111 S 999; call "sh bin/test-suite-run.sh --select"
t_eq "the second red in another checkout: silent" "" "$NOTE"
fresh; sv tests/a/x.test.sh 1 111 OTHER; sv tests/a/x.test.sh 1 111 OTHER; call "sh bin/test-suite-run.sh --select"
t_eq "another session's reds: silent" "" "$NOTE"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 111; call "sh bin/test-suite-fast.sh"
t_has "the fast loop is a suite run too" "$NOTE" "tests/a/x.test.sh"
call "test-suite-run tests/b/other.test.sh"
t_eq "a run that names only other suites: silent" "" "$NOTE"
call "test-suite-run tests/a/x.test.sh"
t_has "a run that names the suite: the note" "$NOTE" "tests/a/x.test.sh"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 111; call "git push"
t_eq "a suite pair speaks only on a suite run" "" "$NOTE"

t_section "a compound command: one attempt list of several lines (review round 2, finding 1: macOS awk refused a newline in -v)"
fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 bbbbbbbb22
call "git push origin feat/x && sh bin/ci-wait.sh acme/w#9"
t_has "a push then a wait in one command: the note" "$NOTE" "acme/w#9 red 2 times"
fresh; sv tests/a/x.test.sh 1 111; sv tests/a/x.test.sh 1 111
call "test-suite-run tests/a/x.test.sh; test-suite-run tests/a/x.test.sh"
t_has "a suite run twice in one command: the note" "$NOTE" "tests/a/x.test.sh"
call "test-suite-run tests/a/x.test.sh tests/b/y.test.sh"
t_has "a run naming two suites: the note for the one capped" "$NOTE" "tests/a/x.test.sh"

call "test-suite-run --plan --select"; t_eq "a --plan run runs nothing, so it is no attempt: silent" "" "$NOTE"
call "sh bin/test-suite-fast.sh --plan"; t_eq "...nor a fast --plan" "" "$NOTE"
call "test-suite-run ./tests/a/x.test.sh"; t_has "./tests/ names the same suite" "$NOTE" "tests/a/x.test.sh"

t_section "end to end: two real reds through the runner, named ./tests/..., then the third run gets the note (review round 3)"
R2="$T/r2"; mkdir -p "$R2/tests/a" "$R2/contracts"; git -C "$R2" init -q . 2>/dev/null
printf 'tests/a/x.test.sh\n' > "$R2/contracts/suites.txt"; : > "$R2/contracts/suite-paths.txt"; printf '# g\n' > "$R2/tests/suite-durations.tsv"
printf '#!/bin/sh\necho "  FAIL: alpha" >&2; exit 1\n' > "$R2/tests/a/x.test.sh"
rm -f "$EV"/*.jsonl
for _i in 1 2; do ( cd "$R2" && CLAUDE_CODE_SESSION_ID=S HARBOR_EVENT_DIR="$EV" HARBOR_SCOPE_ROOT="$R2" HARBOR_TEST_SUITE_RERUN=0 \
  sh "$T_ROOT/bin/test-suite-run.sh" ./tests/a/x.test.sh >/dev/null 2>&1 ); done
_keep="$NOW"; NOW="$(date -u +%s)"   # the runner stamped the real clock; the hook reads the day files by it
call "sh bin/test-suite-run.sh ./tests/a/x.test.sh" "$R2"
t_has "the third run of ./tests/a/x.test.sh: the note" "$NOTE" "the same assertions failed twice in a row in tests/a/x.test.sh"
NOW="$_keep"

t_section "the block cell turns the same text into a deny (the operator's one-cell change)"
mode block; fresh; ci acme/w#9 1 aaaaaaaa11; ci acme/w#9 1 bbbbbbbb22; call "git push"
t_eq "block: deny" deny "$DEC"
mode warn; call "git push"
t_eq "warn again: no deny" none "$DEC"
t_red context.retry-cap   # went red with CAP=3 (no note on two reds) and with the green reset removed (a note after a green)
t_done
