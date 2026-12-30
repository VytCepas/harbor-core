#!/usr/bin/env sh
# route-test-with-change.test.sh (harbor#1811) — context.route-test-with-change through the real engine. The first write to a source
# file, in a repo that has tests and with no test changed yet, says the test is part of the change. Silent: a test already changed (in
# the tree, or written and committed this session), a test or non-source file, a repo with no tests, an ignored file, a comment-only
# edit, every later source write in the session, Read and Bash.
# Red-proofs seen: the pack absent (every fire case); the `status` read removed (the changed-test cases speak).
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"; ID='[context:route-test-with-change]'
mkdir -p "$BOX" "$CFG/bin"
cp "$U"/route-test-with-change.* "$U/route-lib.sh" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
ctl() { printf 'context.route-test-with-change\t%s\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\troute-test-with-change\tx\n' "$1" > "$T/controls.tsv"; }
ctl warn; HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS

g() { git -C "$R" -c user.email=t@t -c user.name=t "$@" >/dev/null 2>&1; }
repo() { # <name> — the quality bench's fix-pages shape: one module, one test
  R="$T/$1"; mkdir -p "$R/tests" "$R/build"; g init -q
  printf 'def f(page):\n    # offset\n    return page * 10\n' > "$R/pages.py"
  printf 'def test_f():\n    assert True\n' > "$R/tests/test_pages.py"
  printf 'gen/\n' > "$R/.gitignore"; g add -A; g commit -qm base
}
N=0
send() { # <payload>
  OUT="$(printf '%s' "$1" | CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" 2>/dev/null)"
  NOTE="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
}
edit() { # <path under the repo> [old] [new] — a fresh session each call unless SID is set
  N=$((N + 1)); send "$(jq -nc --arg f "$R/$1" --arg o "${2-return page * 10}" --arg n "${3-return (page - 1) * 10}" --arg s "${SID:-tc$N}" --arg c "$R" --arg tp "${TP:-$T/none}" \
    '{hook_event_name:"PreToolUse",tool_name:"Edit",session_id:$s,cwd:$c,transcript_path:$tp,tool_input:{file_path:$f,old_string:$o,new_string:$n}}')"
}
write() { N=$((N + 1)); send "$(jq -nc --arg f "$R/$1" --arg s "tc$N" --arg c "$R" \
    '{hook_event_name:"PreToolUse",tool_name:"Write",session_id:$s,cwd:$c,tool_input:{file_path:$f,content:"x = 1\n"}}')"; }

t_section "speaks"
repo a
edit pages.py;      t_has "a fix to source with no test changed" "$NOTE" "$ID"
t_red context.route-test-with-change
t_has "...answers the reason sessions gave for skipping it" "$NOTE" 'even when the request names only the source file'
t_has "...says what a fix's test does" "$NOTE" 'fails on the old code'
t_has "...and a refactor's" "$NOTE" 'every branch and boundary'
t_eq  "...and refuses nothing" "" "$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""')"
write util.py;      t_has "a new source file" "$NOTE" "$ID"
SID=one; edit pages.py; t_has "the first edit in a session speaks" "$NOTE" "$ID"
edit pages.py;      t_eq "the second edit of that file is silent" "" "$NOTE"
edit util.py;       t_eq "a second source file in the same session is silent" "" "$NOTE"
SID=two; edit README.md; t_eq "a silent call first..." "" "$NOTE"
edit pages.py;      t_has "...does not spend the session's one note" "$NOTE" "$ID"; SID=''
for f in src/a.ts lib/a.go bin/a.sh; do write "$f"; t_has "source: $f" "$NOTE" "$ID"; done

t_section "silent: a test already changed"
printf '\ndef test_g():\n    assert True\n' >> "$R/tests/test_pages.py"
edit pages.py;      t_eq "a tracked test modified" "" "$NOTE"
g add -A; edit pages.py; t_eq "...and staged" "" "$NOTE"
repo b; printf 'x\n' > "$R/tests/test new.py"
edit pages.py;      t_eq "an untracked test, with a space in its name" "" "$NOTE"
repo c
jq -nc --arg f "$R/tests/test_pages.py" '{type:"assistant",message:{content:[{type:"tool_use",name:"Edit",input:{file_path:$f}}]}}' > "$T/tp"
TP="$T/tp"; edit pages.py; t_eq "a test written and committed this session" "" "$NOTE"
jq -nc --arg f "$R/tests/test_pages.py" '{type:"assistant",message:{content:[{type:"tool_use",name:"Read",input:{file_path:$f}}]}}' > "$T/tp"
edit pages.py;      t_has "a test only read does not count" "$NOTE" "$ID"; TP=''

# A test Bash wrote is in no Write or Edit call, and once committed git status is clean: the commits since the session began show it.
R="$T/late"; mkdir -p "$R/tests"; g init -q; printf 'def f(page):\n    return page * 10\n' > "$R/pages.py"; printf 'x\n' > "$R/tests/test_pages.py"
g add -A; GIT_COMMITTER_DATE='2026-01-01T10:00:00Z' GIT_AUTHOR_DATE='2026-01-01T10:00:00Z' git -C "$R" -c user.email=t@t -c user.name=t commit -qm base
printf '{"type":"user","timestamp":"2026-01-02T10:00:00.000Z","message":{"content":"fix f"}}\n' > "$T/tp"; TP="$T/tp"
edit pages.py;      t_has "a test committed before the session does not count" "$NOTE" "$ID"
printf 'y\n' > "$R/tests/test_more.py"; g add -A; g commit -qm 'a test, written by Bash'
edit pages.py;      t_eq "a test committed since the session began, whatever wrote it" "" "$NOTE"; TP=''; R="$T/c"

t_section "silent: nothing to test"
for f in tests/test_pages.py tests/helper.py conftest.py src/a.test.ts src/a.spec.js pkg/a_test.go README.md rates.json __init__.py vite.config.ts a.d.ts gen/out.py \
  test.py src/test.ts spec.rb api/a.pb.go a_pb2.py web/a.min.js dist/a.js build/a.py .eslintrc.js vendor/a.go venv/a.py; do
  write "$f";       t_eq "$f" "" "$NOTE"
done
edit pages.py '    # offset' '    # zero-based offset'; t_eq "a comment-only edit" "" "$NOTE"
edit pages.py '    # offset' '    # offset
    page = int(page)'; t_has "...but a comment plus code speaks" "$NOTE" "$ID"
repo d; g rm -rq tests; g commit -qm notests
edit pages.py;      t_eq "a repo with no tests" "" "$NOTE"
R="$T/loose"; mkdir -p "$R"; write a.py; t_eq "a file outside any repo" "" "$NOTE"
repo e
for t in Read Bash; do
  send "$(jq -nc --arg t "$t" --arg f "$R/pages.py" --arg c "$R" '{hook_event_name:"PreToolUse",tool_name:$t,session_id:("x"+$t),cwd:$c,tool_input:{file_path:$f,command:"cat pages.py"}}')"
  t_eq "$t" "" "$NOTE"
done

tp() { jq -nc --arg n "$1" --arg f "$2" '{type:"assistant",message:{content:[{type:"tool_use",name:$n,input:{file_path:$f}}]}}'; }
t_section "what counts as this repo's tests"
repo f; g rm -rq tests; mkdir -p "$R/vendor/x/tests" "$R/node_modules/y" "$R/tests/fixtures" "$R/venv/lib"
for f in vendor/x/tests/test_x.py node_modules/y/y.test.js tests/fixtures/test_z.py venv/lib/test_v.py; do printf 'x\n' > "$R/$f"; done
g add -Af; g commit -qm vendored
edit pages.py;      t_eq "only vendored, fixture and virtualenv tests: no tests" "" "$NOTE"
repo h; tp Edit "$T/other/tests/test_o.py" > "$T/tp"; TP="$T/tp"
edit pages.py;      t_has "a test edited in another repo is not a change here" "$NOTE" "$ID"
{ tp Edit "$R/tests/test_pages.py"; awk 'BEGIN { for (i = 0; i < 4100; i++) print "{\"type\":\"user\",\"message\":{\"content\":\"x\"}}" }'; } > "$T/tp"
edit pages.py;      t_eq "a test edited 4,100 lines back still counts" "" "$NOTE"; TP=''
R="$T/new"; mkdir -p "$R/tests"; g init -q; printf 'x\n' > "$R/pages.py"; printf 'x\n' > "$R/tests/test_pages.py"
tp Read "$R/pages.py" > "$T/tp"; TP="$T/tp"
edit pages.py;      t_has "no commit yet: an untracked test is a test, and unchanged" "$NOTE" "$ID"
tp Write "$R/tests/test_pages.py" > "$T/tp"
edit pages.py;      t_eq "...silent once this session wrote it" "" "$NOTE"; TP=''
edit pages.py;      t_eq "...and silent with no transcript to tell by" "" "$NOTE"

t_section "silent: git could not answer"
repo i; mkdir -p "$T/gitbin"; REAL="$(command -v git)"
for v in status ls-files; do
  printf '#!/bin/sh\nfor a in "$@"; do [ "$a" != %s ] || exit 128; done\nexec %s "$@"\n' "$v" "$REAL" > "$T/gitbin/git"; chmod +x "$T/gitbin/git"
  OP="$PATH"; PATH="$T/gitbin:$PATH"; edit pages.py; PATH="$OP"; t_eq "git $v fails" "" "$NOTE"
done

t_section "cost: a changed test is looked for once"
repo j; printf '# more\n' >> "$R/tests/test_pages.py"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexec %s "$@"\n' "$T/gitlog" "$REAL" > "$T/gitbin/git"
OP="$PATH"; PATH="$T/gitbin:$PATH"
asked() { grep -cE '(^| )(status|ls-files|check-ignore)( |$)' "$T/gitlog"; }   # this pack's git verbs; the engine asks rev-parse of its own
: > "$T/gitlog"; SID=cost; edit pages.py; t_eq "a changed test: silent" "" "$NOTE"
t_eq "...and git was asked" yes "$([ "$(asked)" -gt 0 ] && echo yes)"
t_eq "...about test-shaped paths only" "" "$(grep -E '(^| )(status|ls-files)( |$)' "$T/gitlog" | grep -v ':(glob)')"
: > "$T/gitlog"; edit util.py; t_eq "the next source edit: silent" "" "$NOTE"
t_eq "...and git is not asked again" 0 "$(asked)"
PATH="$OP"; SID=''

t_section "the off switch"
ctl shadow; edit pages.py; t_eq "shadow says nothing" "" "$NOTE"
t_done
