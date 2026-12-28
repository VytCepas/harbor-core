#!/usr/bin/env sh
# The habit packs (index-first, route-*, hold-*) through the real engine, against a throwaway config dir: the holds as a note at warn
# and as a deny at block, with `once: match` letting the identical retry through (hold-push, hold-branch-delete; the asked holds are
# `once: never`, held in asked-holds.test.sh); ownership derived from the transcript;
# unattended wording; one note per call where an older pack already speaks; the owner each note names, and silence where it does not
# resolve; the credential patterns read from contracts/credential-patterns.tsv, never copied, with the secret shapes built here at run time
# and never written to a file; and a check that fails when a route's owner has left contracts/agent-tools.tsv.
# Red-proofs seen: hold-push's `once: match` set to `session` (the "a different push is held again" assert fails); the registry read
# replaced by a literal in route-credential (the "reads the registry" asserts fail); the owner row deleted (the owners assert fails).
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$T/cfg"; REPO="$T/repo"; HOME="$T/home"; export HOME
PK="$T_ROOT/context-rules/user"
mkdir -p "$CFG/context-rules/user" "$CFG/bin" "$CFG/skills/skill-catalog" "$REPO" "$HOME/port/harbor" "$HOME/port/demo" "$T/stub"
cp "$PK"/* "$CFG/context-rules/user/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/"
printf 'harbor\t~/port/harbor\tthe fixture control plane\ndemo\t~/port/demo\ta fixture project\n' > "$CFG/context-rules/user/projects.tsv"
printf '# catalog\n' > "$CFG/skills/skill-catalog/SKILL.md"
( cd "$REPO" && git init -q . && git config user.email t@t && git config user.name t ) >/dev/null 2>&1
# Harbor-shaped owners under PORT_ROOT=$T, so a note can name a checkout path; PATH is controlled, so a host's own shims never decide a row.
HB="$T/harbor"; mkdir -p "$HB/bin" "$HB/contracts"
for _s in ci-wait.sh lint-pr.sh access-browser.sh harbor wait-for gate-push.sh worktree.sh; do printf ':\n' > "$HB/bin/$_s"; done
cp "$T_ROOT/contracts/credential-patterns.tsv" "$HB/contracts/"; cp "$T_ROOT/bin/gate-push.sh" "$T_ROOT/bin/library-log.sh" "$HB/bin/"
BASEP="/usr/bin:/bin"; case "$(command -v jq)" in /usr/bin/*|/bin/*) ;; *) BASEP="$BASEP:$(dirname "$(command -v jq)")" ;; esac
# Block-mode controls: the shipped register with the three holds promoted, as the operator's PR would.
awk -F'\t' -v OFS='\t' '$1 ~ /^context\.hold-/ { $2 = "block" } { print }' "$T_ROOT/standards/naming/controls.tsv" > "$T/ctl-block.tsv"
CTL_WARN="$T_ROOT/standards/naming/controls.tsv"
# Every hold at warn, the asked ones too (harbor/D-102 ships hold-draft-discard and hold-memory-delete at block).
awk -F'\t' -v OFS='\t' '$1 ~ /^context\.hold-/ { $2 = "warn" } { print }' "$T_ROOT/standards/naming/controls.tsv" > "$T/ctl-warn.tsv"
printf '{}\n' > "$T/tp-none.jsonl"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git switch -c main-fix"}}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","content":"NOT SENT. Discard with: gmail-write discard r-555"}]}}' > "$T/tp-own.jsonl"

OUT=''; CTX=''; REASON=''; DEC=''
eng() { # <payload> [KEY=VAL ...] -> OUT CTX REASON DEC
  _pl="$1"; shift
  OUT="$(printf '%s' "$_pl" | env CLAUDE_CONFIG_DIR="$CFG" CLAUDE_PROJECT_DIR="${PROJ:-$REPO}" PORT_ROOT="${PR:-$T}" PATH="$T/stub:$BASEP" \
        HARBOR_CONTEXT_CONTROLS="${CTL:-$CTL_WARN}" "$@" sh "$CFG/bin/injection-rule.sh" 2>/dev/null || true)"
  CTX="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null || true)"
  REASON="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null || true)"
  DEC="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null || true)"
}
bash_pl() { # '{j}' splits a credential shape so no scanner reads one here (.gitleaks.toml); removed below. <session> <command> [transcript] [permission_mode] [cwd]
  jq -cn --arg s "$1" --arg c "$2" --arg tp "${3:-$T/tp-none.jsonl}" --arg pm "${4:-}" --arg d "${5:-$REPO}" \
    '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,cwd:$d,transcript_path:$tp,permission_mode:$pm,tool_input:{command:($c|gsub("[{]j[}]";""))}}'
}
write_pl() { jq -cn --arg s "$1" --arg f "$2" --arg d "${3:-$REPO}" '{hook_event_name:"PreToolUse",tool_name:"Write",session_id:$s,cwd:$d,tool_input:{file_path:$f,content:"x"}}'; }
read_pl() { jq -cn --arg s "$1" --arg f "$2" '{hook_event_name:"PreToolUse",tool_name:"Read",session_id:$s,cwd:"'"$REPO"'",transcript_path:"'"$T"'/tp-none.jsonl",tool_input:{file_path:$f}}'; }
spoke() { case "$CTX$REASON" in *"$1"*) return 0 ;; esac; return 1; }   # a note [context:<id>] or a deny reason led by <id>:
ctxid() { spoke "[context:$1]"; }
nospeak() { t_eq "$1" 0 "$(printf '%s' "$2" | grep -cF -- "$3")"; }   # <label> <text> <needle>: absent, and empty text is a pass (t_hasnt refuses it)
yes() { if "$@"; then t_pass; else t_fail "expected: $*"; fi; }

t_section "the holds at warn: a note, and the identical retry is silent"
PUSH='git push -u origin feat'
eng "$(bash_pl hw1 "$PUSH")"
t_has "hold-push speaks as a note" "$CTX" '[context:hold-push]'
t_eq "...never as a deny while its row is warn" "" "$DEC"
t_has "...the note says a feature-branch push needs no yes (D-102)" "$CTX" 'needs no yes'; nospeak "...and asks nobody" "$CTX" 'ask in one line'
eng "$(bash_pl hw1 "$PUSH")"; nospeak "the identical retry draws nothing" "$OUT$CTX" 'hold-push'

t_section "the holds at block: a deny, the identical retry passes, a different act is held again"
CTL="$T/ctl-block.tsv"
eng "$(bash_pl hb1 "$PUSH")"
t_eq "hold-push denies at block" deny "$DEC"
t_has "...the reason names the rule and the route" "$REASON" 'hold-push: push with'
t_eq "...and no note rides beside the deny" "" "$CTX"
eng "$(bash_pl hb1 "$PUSH")"
t_eq "the identical retry in the same session passes" "" "$DEC"; t_eq "...and carries nothing" "" "$OUT"
eng "$(bash_pl hb1 'git push -u origin other')"; t_eq "a different push is held again" deny "$DEC"
eng "$(bash_pl hb2 "$PUSH")"; t_eq "the same push in a new session is held" deny "$DEC"
eng "$(bash_pl hb1 'ls -la')"; t_eq "an unrelated command is not held" "" "$OUT"
eng "$(bash_pl hb1 'git push --dry-run origin feat')"; t_eq "a dry run is not held" "" "$OUT"
eng "$(bash_pl hb3 'git push --force origin feat')"; nospeak "a forced push is the floor's, not the hold's" "$OUT" 'hold-push'

t_section "hold-branch-delete: ownership derived from this session's transcript, a failed derivation holds"
for _m in warn block; do
  if [ "$_m" = block ]; then CTL="$T/ctl-block.tsv"; else CTL="$T/ctl-warn.tsv"; fi
  DEL='git push origin --delete main-fix'
  eng "$(bash_pl bd-$_m "$DEL")"; yes spoke 'hold-branch-delete'
  t_has "[$_m] the note asks for the tip sha that restores it (D-102)" "$CTX$REASON" 'tip sha'; nospeak "[$_m] ...and asks nobody" "$CTX$REASON" 'ask in one line'
  if [ "$_m" = block ]; then t_eq "[$_m] a branch the session did not create is denied" deny "$DEC"; else t_eq "[$_m] a branch the session did not create is a note" "" "$DEC"; fi
  eng "$(bash_pl bd-$_m "$DEL")"; nospeak "[$_m] the identical retry passes" "$OUT" 'hold-branch-delete'
  eng "$(bash_pl bd-$_m 'git branch -D other-work')"; yes spoke 'hold-branch-delete'
  eng "$(bash_pl bd2-$_m "$DEL" "$T/tp-own.jsonl")"; nospeak "[$_m] a branch the session created is its own" "$OUT" 'hold-branch-delete'
  eng "$(bash_pl bd3-$_m "$DEL" "$T/no-such-transcript.jsonl")"; yes spoke 'hold-branch-delete'
  eng "$(bash_pl bd4-$_m 'git branch -d other-work')"; nospeak "[$_m] git branch -d (git refuses unmerged itself) is silent" "$OUT" 'hold-branch-delete'
  eng "$(bash_pl bd5-$_m 'git branch -D main-fix' "$T/tp-own.jsonl")"; nospeak "[$_m] -D of an own branch is silent" "$OUT" 'hold-branch-delete'
  eng "$(bash_pl bd6-$_m 'git branch -D main-fixx' "$T/tp-own.jsonl")"; yes spoke 'hold-branch-delete'
done
CTL=''

t_section "hold-draft-discard: a draft printed by this session's gmail-write is its own"
for _m in warn block; do
  if [ "$_m" = block ]; then CTL="$T/ctl-block.tsv"; else CTL="$T/ctl-warn.tsv"; fi
  eng "$(bash_pl dd-$_m 'gmail-write discard r-123')"; yes spoke 'hold-draft-discard'
  if [ "$_m" = block ]; then t_eq "[$_m] another draft is denied" deny "$DEC"; else t_eq "[$_m] another draft is a note" "" "$DEC"; fi
  eng "$(bash_pl dd-$_m 'gmail-write discard r-123')"; yes spoke 'hold-draft-discard'   # once: never (D-102): asked-holds.test.sh owns the yes
  eng "$(bash_pl dd2-$_m 'gmail-write discard r-555' "$T/tp-own.jsonl")"; nospeak "[$_m] an own draft is not held" "$OUT" 'hold-draft-discard'
  eng "$(bash_pl dd3-$_m 'gmail-write discard r-5' "$T/tp-own.jsonl")"; yes spoke 'hold-draft-discard'
  eng "$(bash_pl dd4-$_m 'gmail-write drafts')"; nospeak "[$_m] reading drafts is silent" "$OUT" 'hold-draft-discard'
done
CTL=''

t_section "unattended wording: nobody can answer, so no note asks anyone (the engine reads permission_mode, the transcript path and the agent type)"
eng "$(bash_pl un1 "$PUSH" "$T/tp-none.jsonl" bypassPermissions)"
t_has "hold-push, engine says no human: the same route" "$CTX" 'needs no yes'; nospeak "...and asks nothing" "$CTX" 'ask in one line'
eng "$(bash_pl un2 "$PUSH" "$T/tp-none.jsonl" default)"
t_has "hold-push, engine says a human is there: still no yes needed (D-102)" "$CTX" 'needs no yes'; nospeak "...and asks nobody" "$CTX" 'ask in one line'
mkdir -p "$T/x/subagents"; printf '{}\n' > "$T/x/subagents/t.jsonl"
eng "$(bash_pl un4 'gmail-write discard r-9' "$T/x/subagents/t.jsonl")"
t_has "a subagent transcript reads as unattended" "$CTX$REASON" 'nobody can say'
eng "$(bash_pl un5 'gmail-write discard r-9')"; t_has "no sign of automation: a human is assumed" "$CTX$REASON" 'AskUserQuestion'
eng "$(bash_pl un6 'git push origin --delete zz' "$T/tp-none.jsonl" bypassPermissions)"
t_has "hold-branch-delete unattended" "$CTX" 'tip sha'; nospeak "...asks nothing" "$CTX" 'ask in one line'
eng "$(bash_pl un7 'gmail-write discard r-9' "$T/tp-none.jsonl" bypassPermissions)"
t_has "hold-draft-discard unattended" "$CTX$REASON" 'nobody can say'; nospeak "...asks nothing" "$CTX$REASON" 'AskUserQuestion'
eng "$(bash_pl un8 'gh pr create --title x' "$T/tp-none.jsonl" bypassPermissions)"
t_has "route-pr-open unattended: a feature branch's PR needs no yes (D-102)" "$CTX" "needs no yes"; nospeak "...and not the operator's yes" "$CTX" "operator's yes"
eng "$(bash_pl un9 'gh pr create --title x' "$T/tp-none.jsonl" default)"
t_has "route-pr-open attended: the same" "$CTX" "needs no yes"; nospeak "...and not the operator's yes" "$CTX" "operator's yes"
t_has "route-pr-open hands lint-pr the diff, so Touches and Tested are judged (harbor#1847)" "$CTX" "--files -"
_labs="$(sed -n 's/^  for _lab in \(.*\); do$/\1/p' "$T_ROOT/bin/lint-pr.sh" | sed 's, , / ,g')"
t_has "route-pr-open names every body line lint-pr asks for, read from lint-pr" "$CTX" "(${_labs:-no labels found in lint-pr.sh})"

t_section "a note names a command that resolves here: the PATH name when there is one, the checkout path when not, silence when neither"
CMDI='gh pr checks 12 -R a/b'
eng "$(bash_pl rn1 "$CMDI")"; t_has "no PATH name: the checkout's script, as printed" "$CTX" "sh $HB/bin/ci-wait.sh"
printf '#!/bin/sh\n:\n' > "$T/stub/ci-wait"; chmod +x "$T/stub/ci-wait"
eng "$(bash_pl rn2 "$CMDI")"; t_has "ci-wait on PATH: the PATH name" "$CTX" '`ci-wait <owner/repo>#<n>'; nospeak "...not the path" "$CTX" 'ci-wait.sh'
rm -f "$T/stub/ci-wait"
PR="$T/empty"; mkdir -p "$PR"
eng "$(bash_pl rn3 "$CMDI")"; t_eq "no PATH name and no checkout: silent" "" "$OUT"
for _c in 'sleep 90 && true' 'gh pr create --title x' 'curl -sL https://shop.example.com/'; do
  eng "$(bash_pl rn4 "$_c")"; nospeak "owner absent, silent: $_c" "$CTX" 'route-'
done
PR=''
printf '#!/bin/sh\n:\n' > "$T/stub/wait-for"; chmod +x "$T/stub/wait-for"
eng "$(bash_pl rn5 'sleep 90 && true')"; t_has "wait-for on PATH: named by its PATH name" "$CTX" '`wait-for -t'; rm -f "$T/stub/wait-for"
eng "$(bash_pl rn6 'sleep 90 && true')"; t_has "wait-for off PATH: the checkout script" "$CTX" "sh $HB/bin/wait-for -t"
eng "$(bash_pl rn7 'gh pr create --title x')"; t_has "lint-pr: the checkout script" "$CTX" "sh $HB/bin/lint-pr.sh --title"
eng "$(bash_pl rn8 'curl -sL https://shop.example.com/')"; t_has "browser probe: harbor named" "$CTX" 'browser probe <url>'
eng "$(bash_pl rn9 'git mv a.txt b.txt')"; t_has "a plain repo: git grep" "$CTX" 'git grep -n'
eng "$(write_pl rn10 "$REPO/scripts/new_helper.sh")"; t_has "a new script names the catalog" "$CTX" 'skill-catalog/SKILL.md'
printf 'x\n' > "$REPO/scripts-existing.sh"
eng "$(write_pl rn11 "$REPO/scripts-existing.sh")"; nospeak "an existing file is an edit, not a new script" "$CTX" 'route-new-script'

t_section "the test runner: the governor on a Mac where it is installed, the runner in the Harbor checkout, nothing otherwise"
printf '#!/bin/sh\n:\n' > "$CFG/bin/ci-governor.sh"
printf '#!/bin/sh\necho Darwin\n' > "$T/stub/uname"; chmod +x "$T/stub/uname"
eng "$(bash_pl tr1 'cd x && pytest -q tests/')"; t_has "pytest in a plain repo names the governor" "$CTX" 'ci-governor.sh run --'; t_has "...and the hint a short run gives" "$CTX" 'run --cost <seconds> --'
eng "$(bash_pl tr2 'npm run test:unit')"; t_has "npm run test:unit too" "$CTX" 'ci-governor.sh run --'
eng "$(bash_pl tr3 'grep -rn pytest . ; echo "npm test"')"; nospeak "grep pytest and an echoed npm test are silent" "$CTX" 'route-test-run'
eng "$(bash_pl tr4 'pytest --help')"; t_eq "pytest --help is silent" "" "$OUT"
eng "$(bash_pl tr5 "$(printf 'cat <<EOF\npytest -q\nEOF')")"; t_eq "pytest in a heredoc body is silent" "" "$OUT"
eng "$(bash_pl tr6 'sh ~/.claude/bin/ci-governor.sh run -- pytest -q')"; t_eq "already inside the governor: silent" "" "$OUT"
printf '#!/bin/sh\necho Linux\n' > "$T/stub/uname"
eng "$(bash_pl tr7 'pytest -q')"; t_eq "off macOS the governor is not named: silent" "" "$OUT"
rm -f "$T/stub/uname"
mkdir -p "$T/hc/bin" "$T/hc/contracts"; : > "$T/hc/bin/test-suite-run.sh"; : > "$T/hc/contracts/suites.txt"
eng "$(bash_pl tr8 'make test' "$T/tp-none.jsonl" '' "$T/hc")"; t_has "the Harbor checkout names its runner, from the root" "$CTX" 'sh bin/test-suite-run.sh --select'
printf '#!/bin/sh\n:\n' > "$T/stub/test-suite-run"; chmod +x "$T/stub/test-suite-run"
eng "$(bash_pl tr9 'make test' "$T/tp-none.jsonl" '' "$T/hc")"; t_has "...by its PATH name when it has one" "$CTX" '`test-suite-run --select'; rm -f "$T/stub/test-suite-run"

t_section "one note per call where an older pack already speaks"
eng "$(bash_pl ow1 'while true; do gh pr checks 1; sleep 30; done')"
yes ctxid ci-wait-on-the-bus; nospeak "a polling loop: ci-wait-on-the-bus speaks, route-ci-wait does not" "$CTX" '[context:route-ci-wait]'
eng "$(bash_pl ow2 'sh tests/x.test.sh' "$T/tp-none.jsonl" '' "$T/hc")"
yes ctxid suite-run-through-runner; nospeak "a hand-run suite: the runner pack speaks, route-test-run does not" "$CTX" '[context:route-test-run]'
eng "$(bash_pl ow3 'sleep 400')"
yes ctxid long-wait-process-exists; nospeak "a sleep of 400: long-wait speaks, route-wait-sleep does not" "$CTX" '[context:route-wait-sleep]'
eng "$(bash_pl ow4 'sleep 60')"; yes ctxid route-wait-sleep; nospeak "(control) a sleep of 60: only route-wait-sleep" "$CTX" '[context:long-wait-process-exists]'
# gate-push-by-hand: a repo whose pre-push hook calls gate-push, with an origin.
GP="$T/gp"; mkdir -p "$GP"; ( cd "$GP" && git init -q . && git config user.email t@t && git config user.name t && printf x > f && git add -A && git commit -q -m f && git remote add origin "$GP.git" ) >/dev/null 2>&1
printf '#!/bin/sh\nsh "$(dirname "$0")/../../bin/gate-push.sh" check "$@" || exit 0\n' > "$GP/.git/hooks/pre-push"; chmod +x "$GP/.git/hooks/pre-push"
GP="$(cd "$GP" && pwd -P)"
mkdir -p "$T/gpport"; cp -R "$HB" "$T/gpport/harbor"
( cd "$T/gpport/harbor" && git init -q . && git config user.email t@t && git config user.name t && git add -A && git commit -q -m f && git remote add origin "$T/gpport/h.git" ) >/dev/null 2>&1
printf '#!/bin/sh\nsh "$(dirname "$0")/../../bin/gate-push.sh" check "$@" || exit 0\n' > "$T/gpport/harbor/.git/hooks/pre-push"; chmod +x "$T/gpport/harbor/.git/hooks/pre-push"
GPH="$(cd "$T/gpport/harbor" && pwd -P)"
PR="$T/gpport"; PROJ="$GPH"
eng "$(bash_pl ow5 'git push -u origin' "$T/tp-none.jsonl" '' "$GPH")"
yes ctxid hold-push; nospeak "a wired repo: hold-push speaks, gate-push-by-hand stays quiet (one message)" "$CTX" '[context:gate-push-by-hand]'
t_has "a wired repo: the hold names gate-push-by-hand's own exact command" "$CTX" "sh $T/gpport/harbor/bin/gate-push.sh -u origin"
t_has "...and says no yes is needed" "$CTX" 'needs no yes'
# At block, through the engine, in the wired repo: first raw push denied, identical retry passes, a different push denied again.
CTL="$T/ctl-block.tsv"
eng "$(bash_pl ow5b 'git push -u origin' "$T/tp-none.jsonl" '' "$GPH")"
t_eq "wired repo, block: the first raw push is denied" deny "$DEC"
t_has "...with the gate-push command in the reason" "$REASON" 'gate-push.sh -u origin'
eng "$(bash_pl ow5b 'git push -u origin' "$T/tp-none.jsonl" '' "$GPH")"
t_eq "wired repo, block: the identical retry passes" "" "$DEC"
eng "$(bash_pl ow5b 'git push origin' "$T/tp-none.jsonl" '' "$GPH")"
t_eq "wired repo, block: a second, different push is denied again" deny "$DEC"
CTL=''
# Shadow, or hold-push gone: gate-push-by-hand speaks again, with its own route.
awk -F'\t' -v OFS='\t' '$3 == "injection" && $12 == "hold-push" { $2 = "shadow" } { print }' "$CTL_WARN" > "$T/ctl-shadow.tsv"
CTL="$T/ctl-shadow.tsv"; eng "$(bash_pl ow5c 'git push -u origin' "$T/tp-none.jsonl" '' "$GPH")"
yes ctxid gate-push-by-hand; nospeak "hold-push in shadow: it is recorded, not spoken" "$CTX" '[context:hold-push]'
t_has "...and gate-push-by-hand says no yes is needed" "$CTX" "needs no yes"; nospeak "...and asks nobody" "$CTX" 'ask in one line'
CTL=''
mv "$CFG/context-rules/user/hold-push.md" "$T/hold-push.md.off"
eng "$(bash_pl ow5d 'git push -u origin' "$T/tp-none.jsonl" '' "$GPH")"
yes ctxid gate-push-by-hand; nospeak "hold-push not installed: gate-push-by-hand speaks" "$CTX" '[context:hold-push]'
mv "$T/hold-push.md.off" "$CFG/context-rules/user/hold-push.md"
PR=''; PROJ=''
# name-note: a repo carrying the naming standard.
NR="$T/nr"; mkdir -p "$NR/bin" "$NR/standards"; ( cd "$NR" && git init -q . ) >/dev/null 2>&1
cp "$T_ROOT/bin/lint-name.sh" "$T_ROOT/bin/library-log.sh" "$NR/bin/"; cp -R "$T_ROOT/standards/naming" "$NR/standards/"; printf 'x\n' > "$NR/README.md"
PROJ="$NR"
eng "$(write_pl ow6 "$NR/bin/Foo_bar.sh" "$NR")"
yes ctxid name-note; nospeak "a new script with a bad name: name-note speaks, route-new-script does not" "$CTX" '[context:route-new-script]'
eng "$(write_pl ow7 "$NR/bin/gate-thing.sh" "$NR")"
yes ctxid route-new-script; nospeak "(control) a well-named new script: only route-new-script" "$CTX" '[context:name-note]'
PROJ=''

t_section "route-credential: the shapes come from contracts/credential-patterns.tsv; the value is never echoed"
TOK="ghp_$(printf '%036d' 0 | tr 0 a)"
eng "$(bash_pl cr1 "echo $TOK")"
yes ctxid route-credential; t_has "a secret-shaped literal names harbor access get" "$CTX" 'access get'
nospeak "the note never repeats the secret" "$OUT" "$TOK"; nospeak "...nor its prefix shape" "$OUT" 'ghp_'
eng "$(bash_pl cr2 'curl -{j}u bob:pw-literal-xyz https://reports.example.com/x')"; yes ctxid route-credential
nospeak "...nor a typed password" "$OUT" 'pw-literal-xyz'
eng "$(bash_pl cr3 'curl -{j}u "bob:$PW" https://reports.example.com/x')"; nospeak "a $PW credential is silent" "$CTX" 'route-credential'
eng "$(bash_pl cr4 'curl -H "Authorization: Bear{j}er $TOKEN" https://reports.example.com/x')"; nospeak "a $TOKEN header is silent" "$CTX" 'route-credential'
eng "$(bash_pl cr5 'curl -H "Authorization: Bear{j}er $(secret get x)" https://h.example.com/x')"; nospeak "a command-substituted header is silent" "$CTX" 'route-credential'
eng "$(bash_pl cr6 "curl -H 'Authorization: Bear{j}er abcdef0123456789abcdef' https://h.example.com/x")"; yes ctxid route-credential
eng "$(bash_pl cr7 "curl 'https://h.example.com/x?api{j}_key=abcdef{j}0123456789'")"; yes ctxid route-credential
eng "$(bash_pl cr8 'grep -rn ghp_ src/')"; nospeak "a grep for a prefix is silent" "$CTX" 'route-credential'
# Read from the registry, not copied: a shape that exists only in a fixture registry fires, and goes silent when the row is gone.
PRC="$T/prc"; mkdir -p "$PRC/harbor/contracts" "$PRC/harbor/bin"; printf ':\n' > "$PRC/harbor/bin/harbor"
printf 'id\tere\tnote\nfixture-shape\tzzq_[a-z]{20}\ta fixture shape\n' > "$PRC/harbor/contracts/credential-patterns.tsv"
FAKE="zzq_$(printf '%020d' 0 | tr 0 b)"
PR="$PRC"; eng "$(bash_pl cr9 "echo $FAKE")"; yes ctxid route-credential
eng "$(bash_pl cr10 "echo $TOK")"; nospeak "reads the registry: a shape the fixture registry lacks is silent there" "$CTX" 'route-credential'
printf 'id\tere\tnote\n' > "$PRC/harbor/contracts/credential-patterns.tsv"
eng "$(bash_pl cr11 "echo $FAKE")"; nospeak "reads the registry: with the row removed the shape no longer fires" "$CTX" 'route-credential'
PR=''
t_eq "no secret literal sits in the pack or its fixture rows" 0 "$(cat "$PK"/route-credential.* "$PK"/route-lib.sh "$T_ROOT/fixtures/injection-rule/notes.tsv" | grep -Ec '(^|[^A-Za-z0-9_])((ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{30,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9_-]{32,})')"

t_section "second review: no register denies nothing, a long command is read whole, a mention is no ownership, no credential is echoed"
eng "$(bash_pl r2a "$(printf 'echo hi\ngit push origin feat\n# %09000d' 0)")"; yes ctxid hold-push
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git log --oneline | grep \"git switch -c theirs-x\""}}]}}' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git fetch && git switch -c mine-a"}}]}}' > "$T/tp-own.jsonl"
eng "$(bash_pl r2b 'git branch -D theirs-x' "$T/tp-own.jsonl")"; yes ctxid hold-branch-delete
eng "$(bash_pl r2c 'git branch -D mine-a' "$T/tp-own.jsonl")"; nospeak "(control) a branch created after && is the session's own" "$CTX" '[context:hold-branch-delete]'
_dw() { jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:($c|gsub("[{]j[}]";""))}}' | sh "$T_ROOT/context-rules/user/default-way-route.sh"; }
_sx="pw$$zz"; for _c in "git clone https://u:$_sx/w@h.example/o/r" "git clone https://h.example/o/r?to{j}ken=$_sx" "git clone -c http.extraHeader=\"Authorization: Bear{j}er $_sx\" https://h.example/o/r"; do
  t_has "(control) the clone draws the note" "$(_dw "$_c")" '`git clone`'; t_hasnt "...and it repeats no operand" "$(_dw "$_c")" "$_sx"; done
t_hasnt "with no mode from the register the hold is text, never a deny" "$(bash_pl r2d 'git push origin feat' | env -u HARBOR_CONTEXT_MODE sh "$T_ROOT/context-rules/user/hold-push.sh")" 'HARBOR-DECISION'
t_has "(control) under block it is a deny" "$(bash_pl r2d 'git push origin feat' | HARBOR_CONTEXT_MODE=block sh "$T_ROOT/context-rules/user/hold-push.sh")" 'HARBOR-DECISION deny'

t_section "index-first: the index named once, silent once read and when none resolves"
printf '# index\n' > "$CFG/INDEX.md"
eng "$(bash_pl if1 'ls')"; yes ctxid index-first; t_has "the first call names the index" "$CTX" 'INDEX.md'
eng "$(bash_pl if1 'ls')"; nospeak "the second call is silent" "$CTX" 'index-first'
eng "$(read_pl if2 "$CFG/INDEX.md")"; nospeak "a first call that reads the index is silent" "$CTX" 'index-first'
eng "$(bash_pl if2 'ls')"; nospeak "...and so is the next call (the read spent the pack's key), with no transcript to show the read" "$CTX" 'index-first'
mv "$CFG/INDEX.md" "$T/INDEX.md.off"
eng "$(bash_pl if3 'ls')"; nospeak "no index resolves: silent" "$CTX" 'index-first'
mkdir -p "$REPO/docs/agent/sub"; printf '# i\n' > "$REPO/docs/agent/INDEX.md"
eng "$(bash_pl if4 'ls' "$T/tp-none.jsonl" '' "$REPO/docs/agent/sub")"; yes ctxid index-first; t_has "the repo's own index, found up the tree from the cwd" "$CTX" 'docs/agent/INDEX.md'
rm -rf "$REPO/docs"; mv "$T/INDEX.md.off" "$CFG/INDEX.md"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"%s"}}]}}\n' "$CFG/INDEX.md" > "$T/tp-read.jsonl"
eng "$(bash_pl if5 'ls' "$T/tp-read.jsonl")"; nospeak "a transcript that shows the read: silent" "$CTX" 'index-first'
printf '{"type":"user","message":"please read INDEX.md"}\n' > "$T/tp-mention.jsonl"
eng "$(bash_pl if6 'ls' "$T/tp-mention.jsonl")"; yes ctxid index-first

t_section "review findings: word edge, more credential forms, narrower families"
SK="sk-$(printf '%032d' 0 | tr 0 c)"
n=0
for _c in 'git checkout -b feat/risk-assessment-for-the-new-onboarding-flow' 'cat docs/task-management-and-prioritisation-framework.md' 'cat disk-usage-report-for-the-quarterly-capacity-review-meeting.md'; do
  n=$((n + 1)); eng "$(bash_pl rv1-$n "$_c")"; nospeak "sk- inside a word is not a key: $_c" "$CTX" 'route-credential'
done
for _pre in ' ' '"' '=' ':' "'"; do
  n=$((n + 1)); eng "$(bash_pl rv2-$n "echo ${_pre}${SK}")"; yes ctxid route-credential
done
eng "$(bash_pl rv3 'curl -s https://bob:pw-literal-xyz@h.example.com/x')"; yes ctxid route-credential; nospeak "a URL login is never echoed" "$OUT" 'pw-literal-xyz'
eng "$(bash_pl rv4 'wget --user=bob --pass{j}word=literal123 https://h.example.com/x')"; yes ctxid route-credential
eng "$(bash_pl rv5 'http --auth bob:literal9 https://h.example.com/x')"; yes ctxid route-credential
eng "$(bash_pl rv6 'git clone https://bob:$PW@h.example.com/a/b.git')"; nospeak "a URL login from a variable is silent" "$CTX" 'route-credential'
eng "$(bash_pl rv7 'pip install --index-url "https://h.example.com/simple?to{j}ken=abcdef0123456789xyz" pkg')"; yes ctxid route-credential
printf '#!/bin/sh\necho Darwin\n' > "$T/stub/uname"; chmod +x "$T/stub/uname"
for _c in 'uv run pytest -q' 'uv run --frozen pytest' 'python3 -m pytest tests/' 'npm test' 'npm run test' 'npm run test:unit' 'poetry run pytest'; do
  n=$((n + 1)); eng "$(bash_pl rv8-$n "$_c")"; yes ctxid route-test-run
done
t_has "the test route asks for a call of its own: beside other python the floor refuses it (harbor#1850)" "$CTX" 'a Bash call of its own'
for _c in 'uv add --dev pytest' 'uv pip install pytest' 'poetry add pytest' 'pipenv install pytest' "python3 -c 'import pytest'" 'python script.py pytest' 'npm run testimonials'; do
  n=$((n + 1)); eng "$(bash_pl rv9-$n "$_c")"; nospeak "not a test run: $_c" "$CTX" 'route-test-run'
done
rm -f "$T/stub/uname"
for _c in 'gh run view 123 --log' 'gh run list'; do n=$((n + 1)); eng "$(bash_pl rv10-$n "$_c")"; nospeak "a read, not a wait: $_c" "$CTX" 'route-ci-wait'; done
eng "$(bash_pl rv11 'gh run watch 123')"; yes ctxid ci-wait-on-the-bus; nospeak "gh run watch: ci-wait-on-the-bus owns it, one note" "$CTX" '[context:route-ci-wait]'
t_has "...and it leaves opening the PR to the repo's own script (harbor#1936)" "$CTX" 'the repo has its own script for opening a PR, use the script'
eng "$(bash_pl rv11w 'git worktree add ../x -b y origin/main')"; yes ctxid worktree-add-by-hand
t_has "...and it reaches another repo without leaving the one form that runs (harbor#1936)" "$CTX" 'for another one, `cd` there in a'
OWNS="$T_TMP/own-script"; mkdir -p "$OWNS/.agents/scripts" "$OWNS/stub"; printf '#!/bin/sh\n:\n' > "$OWNS/stub/ci-wait"; chmod +x "$OWNS/stub/ci-wait"; git init -q "$OWNS"; : > "$OWNS/.agents/scripts/watch-pr.sh"; git -C "$OWNS" add .agents
own_note() { jq -nc --arg c "gh pr checks 12 --watch${1:-}" '{tool_input:{command:$c}}' | HARBOR_CONTEXT_CWD="$OWNS" PATH="$OWNS/stub:$PATH" sh "$T_ROOT/context-rules/user/ci-wait-on-the-bus.sh"; }
t_has "a repo with its own wait gets that one" "$(own_note)" '.agents/scripts/watch-pr.sh'; t_hasnt "  and no second one beside it" "$(own_note)" '--timeout 1800'
for x in ' -R o/r' ' -R=o/r' ' --repo o/r'; do t_hasnt "  a wait on another repo ($x) keeps the bus" "$(own_note "$x")" 'watch-pr.sh'; done
: > "$OWNS/.agents/ship.config"; git -C "$OWNS" add .agents; t_hasnt "  a repo on Harbor's gate keeps the bus" "$(own_note)" 'watch-pr.sh'
eng "$(bash_pl rv12 'git mv "my file.txt" other.txt')"; yes ctxid route-rename-delete
nospeak "a quoted path with a space: no path is named" "$CTX" 'renaming or deleting my'; t_has "...it says this path" "$CTX" 'this path'
eng "$(bash_pl rv13 "git -C $REPO mv a.txt b.txt" "$T/tp-none.jsonl" '' "$T")"; yes ctxid route-rename-delete
eng "$(bash_pl rv14 'git -C / mv a.txt b.txt')"; nospeak "git -C into a directory that is no git tree is judged there" "$CTX" 'route-rename-delete'
# index-first: a missing ledger directory is not an error, and only a reader counts.
_er="$(printf '%s' "$(read_pl rv15 "$CFG/INDEX.md")" | env CLAUDE_CONFIG_DIR="$CFG" HARBOR_CONTEXT_LEDGER="$T/no/such/dir/x.seen" sh "$CFG/context-rules/user/index-first.sh" 2>&1 >/dev/null; echo "rc=$?")"
t_eq "index-first: a missing ledger directory is guarded (no stderr, exit 0)" "rc=0" "$_er"
for _c in 'echo see INDEX.md' 'rm INDEX.md'; do n=$((n + 1)); eng "$(bash_pl rv16-$n "$_c")"; yes ctxid index-first; done
for _c in "cat $CFG/INDEX.md" "head -20 $CFG/INDEX.md" "tail -5 $CFG/INDEX.md" "sed -n 1,40p $CFG/INDEX.md" "grep -n push $CFG/INDEX.md" "less $CFG/INDEX.md" "bat $CFG/INDEX.md"; do
  n=$((n + 1)); eng "$(bash_pl rv17-$n "$_c")"; nospeak "a reader of the index counts as a read: $_c" "$CTX" 'index-first'
done
eng "$(write_pl rv18 "$CFG/INDEX.md")"; yes ctxid index-first
t_has "(a Write of the index is not a read)" "$CTX" 'INDEX.md'

t_section "index-first: only the index its note names counts as read (harbor#1906)"
# The named index is $CFG/INDEX.md: a read counts when its path ends in cfg/INDEX.md, a `/` or the word's start before them.
for _c in "cat $T/foreign/docs/agent/INDEX.md" "cat $CFG/NOTINDEX.md" "cat docs/INDEX.md" "cat $T/xcfg/INDEX.md" "cd $CFG && cat INDEX.md"; do
  n=$((n + 1)); eng "$(bash_pl ix-$n "$_c")"; t_has "not a read of the named index: $_c" "$CTX" '[context:index-first]'
done
for _f in "$T/foreign/docs/agent/INDEX.md" "$CFG/NOTINDEX.md" "$T/xcfg/INDEX.md"; do
  n=$((n + 1)); eng "$(read_pl ix-$n "$_f")"; t_has "not a Read of the named index: $_f" "$CTX" '[context:index-first]'
done
for _c in "cat cfg/INDEX.md" "cat ../cfg/INDEX.md" "cd .. && sed -n 1,40p cfg/INDEX.md | head" "cat ~/cfg/INDEX.md" 'cat "$HOME/cfg/INDEX.md"' 'head ${HOME}/cfg/INDEX.md'; do
  n=$((n + 1)); eng "$(bash_pl ix-$n "$_c")"; nospeak "a read of the named index counts: $_c" "$CTX" 'index-first'
done
tp_line() { jq -cn --arg t "$1" --arg k "$2" --arg v "$3" '{type:"assistant",message:{content:[{type:"tool_use",name:$t,input:{($k):$v}}]}}'; }
for _c in "Read|file_path|$T/foreign/docs/agent/INDEX.md" "Read|file_path|$CFG/NOTINDEX.md" "Bash|command|git log; cat $T/foreign/docs/agent/INDEX.md" "Bash|command|git log; cat $T/xcfg/INDEX.md"; do
  n=$((n + 1)); _t="${_c%%|*}"; _r="${_c#*|}"; tp_line "$_t" "${_r%%|*}" "${_r#*|}" > "$T/tp-ix.jsonl"
  eng "$(bash_pl ix-$n ls "$T/tp-ix.jsonl")"; t_has "no transcript read of the named index: $_r" "$CTX" '[context:index-first]'
done
for _c in "Bash|command|cat $CFG/INDEX.md" "Bash|command|git log; head ~/cfg/INDEX.md" "Bash|command|git log
cat cfg/INDEX.md"; do
  n=$((n + 1)); _t="${_c%%|*}"; _r="${_c#*|}"; tp_line "$_t" "${_r%%|*}" "${_r#*|}" > "$T/tp-ix.jsonl"
  eng "$(bash_pl ix-$n ls "$T/tp-ix.jsonl")"; nospeak "a transcript read of the named index counts: $_r" "$CTX" 'index-first'
done

t_section "every note stays under about 400 bytes, in both wordings"
big=0
chk() { # <id> <payload>: the bytes of that pack's own text, its [context:] and [route] marks aside; the box's temp dir counts as a short path
  eng "$2"
  _t="$CTX$REASON"
  _n="$(printf '%s' "$_t" | sed "s/.*\[context:$1\] //; s/ \[context:.*//; s/^\(\[[^]]*\] \)*//; s|$T|/tmp/t|g; s|$(cd "$T" && pwd -P)|/tmp/t|g" | wc -c | tr -d ' ')"
  [ -z "${DBG:-}" ] || printf '%s %s\n' "$_n" "$_t" >&2
  if [ "$_n" -le 420 ] && [ "$_n" -gt 8 ]; then t_pass; else t_fail "$1: $_n bytes"; fi
}
CTL="$T/ctl-block.tsv"
for _pm in default bypassPermissions; do
  chk hold-push "$(bash_pl sz-a$_pm "$PUSH" "$T/tp-none.jsonl" "$_pm")" "$_pm"
  chk hold-branch-delete "$(bash_pl sz-b$_pm 'git branch -D some-old-branch' "$T/tp-none.jsonl" "$_pm")" "$_pm"
  chk hold-draft-discard "$(bash_pl sz-c$_pm 'gmail-write discard r-99' "$T/tp-none.jsonl" "$_pm")" "$_pm"
  chk route-pr-open "$(bash_pl sz-d$_pm 'gh pr create --title x' "$T/tp-none.jsonl" "$_pm")" "$_pm"
done
CTL=''
chk route-ci-wait "$(bash_pl sz-e 'gh pr checks 9')"
chk route-wait-sleep "$(bash_pl sz-f 'sleep 90')"
chk route-site-fetch "$(bash_pl sz-g 'curl -sL https://shop.example.com/')"
chk route-credential "$(bash_pl sz-h 'curl -{j}u bob:pw-literal-xyz https://h.example.com/x')"
chk route-rename-delete "$(bash_pl sz-i 'git mv a b')"
chk route-new-script "$(write_pl sz-j "$REPO/scripts/new_one.sh")"
chk route-test-run "$(bash_pl sz-k 'make test' "$T/tp-none.jsonl" '' "$T/hc")"
printf '#!/bin/sh\necho Darwin\n' > "$T/stub/uname"; chk route-test-run "$(bash_pl sz-l 'pytest -q')"; rm -f "$T/stub/uname"
chk index-first "$(bash_pl sz-m 'ls')"

t_section "a route's owner has not left contracts/agent-tools.tsv"
# Each pack declares the catalog rows it names on a `# owners:` line (tool:<name> or verb:<name>, comma-separated, or - for none); a family whose owner is gone from
# the catalog would name a command nobody maintains. The families are not derived from the catalog's "never X" cells: those are prose
# for a reader, and parsing them at hook speed in sh would be a second parser that drifts; this check is what fails instead.
owner_files() { ls "$PK"/route-*.sh "$PK"/hold-*.sh "$PK"/index-first.sh | grep -v route-lib.sh; }
owners_missing() { # <tsv> -> the owners the packs declare that the tsv does not list
  for _f in $(owner_files); do
    _o="$(sed -n 's/^# owners: *//p' "$_f" | head -1)"
    [ -n "$_o" ] || { printf 'no-owners-line:%s\n' "${_f##*/}"; continue; }
    [ "$_o" = - ] && continue
    printf '%s\n' "$_o" | tr ',' '\n' | sed 's/^ *//; s/ *$//' | while IFS= read -r _w; do
      _k="${_w%%:*}"; _n="${_w#*:}"
      awk -F'\t' -v k="$_k" -v n="$_n" '$1 == k && $2 == n { f = 1 } END { exit !f }' "$1" || printf '%s:%s\n' "${_f##*/}" "$_w"
    done
  done
}
for _f in $(owner_files); do
  t_has "${_f##*/} declares an owners line" "$(sed -n 's/^# owners:.*/ok/p' "$_f")" ok
done
t_eq "every declared owner is a row of contracts/agent-tools.tsv" "" "$(owners_missing "$T_ROOT/contracts/agent-tools.tsv")"
grep -v "^tool	ci-wait.sh	" "$T_ROOT/contracts/agent-tools.tsv" > "$T/tools-gone.tsv"
t_has "(red) with the ci-wait.sh row gone the check names route-ci-wait" "$(owners_missing "$T/tools-gone.tsv")" 'route-ci-wait.sh:tool:ci-wait.sh'
grep -v "^verb	access get	" "$T_ROOT/contracts/agent-tools.tsv" > "$T/tools-gone2.tsv"
t_has "(red) with the access get row gone the check names route-credential" "$(owners_missing "$T/tools-gone2.tsv")" 'route-credential.sh:verb:access get'

t_done
