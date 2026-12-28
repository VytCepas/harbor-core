#!/usr/bin/env sh
# route-design.test.sh (harbor#1833) — context.route-module-shape and context.route-check-before-done through the real engine.
# module-shape: a write to an existing source file of 400+ lines names lint-module-shape; silent for a short file, a test, a new file,
# a non-source file. check-before-done: a commit/push/PR open names the check not run since the last edit and the review not run;
# silent when a check ran after the last edit, when a review is on record, for dry runs, quoted mentions, no transcript.
# Red-proofs seen: the line floor raised to 4000 (the 450-line case goes silent); the `$e > $k` comparison flipped (the
# "edit after the check" case goes silent and the clean case speaks).
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"
mkdir -p "$BOX" "$CFG/bin" "$T/home/port/harbor/bin"
cp "$U"/route-module-shape.* "$U"/route-check-before-done.* "$U/route-lib.sh" "$U/bash-writes.awk" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$T_ROOT/bin/admission-normalize.awk" "$CFG/bin/" 2>/dev/null
: > "$T/home/port/harbor/bin/lint-module-shape.sh"; : > "$T/home/port/harbor/bin/gate-review.sh"
R="$T/repo"; mkdir -p "$R/src" "$R/tests"; git -C "$R" init -q . 2>/dev/null
awk 'BEGIN { for (i = 1; i <= 450; i++) print "x" i " = " i }' > "$R/src/big.py"
awk 'BEGIN { for (i = 1; i <= 50; i++) print "x" i " = " i }' > "$R/src/small.py"
cp "$R/src/big.py" "$R/tests/test_big.py"; cp "$R/src/big.py" "$R/src/big.md"
for m in module-shape check-before-done; do
  printf 'context.route-%s\twarn\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\troute-%s\tx\n' "$m" "$m"
done > "$T/controls.tsv"
HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS

N=0
run() { # <payload file>
  OUT="$(HOME="$T/home" PORT_ROOT="$T/home/port" CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" < "$1" 2>/dev/null)"
  NOTE="$(printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
}
write() { N=$((N + 1)); jq -nc --arg f "$R/$1" --arg s "ds$N" '{hook_event_name:"PreToolUse",tool_name:"Edit",session_id:$s,cwd:"'"$R"'",tool_input:{file_path:$f,old_string:"a",new_string:"b"}}' > "$T/in.json"; run "$T/in.json"; }
bash_() { # <command> <transcript>; a fresh session unless SID is set
  N=$((N + 1)); jq -nc --arg c "$1" --arg tp "$2" --arg s "${SID:-ds$N}" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,cwd:"'"$R"'",transcript_path:$tp,tool_input:{command:$c}}' > "$T/in.json"; run "$T/in.json"; }
tool() { jq -nc --arg n "$1" --arg k "$2" --arg v "$3" '{type:"assistant",message:{content:[{type:"tool_use",name:$n,input:{($k):$v}}]}}'; }

t_section "route-module-shape"
write src/big.py;       t_has "a 450-line module draws the seam note" "$NOTE" '[context:route-module-shape]'
t_has "...naming lint-module-shape and the owner search" "$NOTE" 'lint-module-shape'
write src/small.py;     t_eq "a 50-line module is silent" "" "$NOTE"
t_red context.route-module-shape   # the long file above fired it
write tests/test_big.py; t_eq "a long test is silent" "" "$NOTE"
write src/new.py;       t_eq "a new file is silent (route-new-script owns it)" "" "$NOTE"
write src/big.md;       t_eq "a long markdown file is silent" "" "$NOTE"
# The same files through Bash (harbor#1801), in the shapes the bench logs hold.
bash_ "cat >> src/big.py <<'EOF'
def total(rows):
    return sum(rows)
EOF" ''; t_has "a heredoc appended to the long module draws the note" "$NOTE" '[context:route-module-shape]'
bash_ "sed -i '' 's/^x1 = 1\$/x1 = 2/' src/big.py" ''; t_has "sed -i on it draws the note" "$NOTE" '[context:route-module-shape]'
bash_ "python3 - <<'E'
p='src/big.py'
s=open(p).read()
s=s.replace('x1 = 1','x1 = 2')
open(p,'w').write(s)
E" ''; t_has "a Python heredoc that rewrites it draws the note" "$NOTE" '[context:route-module-shape]'
cp "$R/src/big.py" "$R/src/big2.py"; SID=once-m
bash_ "echo 'a = 1' >> src/big.py" '';    t_has "one session: the first Bash write of big.py speaks" "$NOTE" '[context:route-module-shape]'
bash_ "echo 'b = 2' >> src/big.py" '';    t_eq "  a second one, by another command, is silent" "" "$NOTE"
bash_ "echo 'b = 2' >> src/big.py; echo 'c = 3' >> src/big2.py" ''; t_has "  another long file in the same session speaks" "$NOTE" 'big2.py is already'
unset SID
bash_ "cat src/big.py; sed -n '1,40p' src/big.py 2>/dev/null" ''; t_eq "reading it is silent" "" "$NOTE"
bash_ "python3 src/big.py > out.txt" '';  t_eq "running it into a text file is silent" "" "$NOTE"
bash_ "cat >> notes.md <<'E'
src/big.py > src/big.py
E" '';                                    t_eq "a markdown heredoc that names it is silent" "" "$NOTE"
bash_ "echo 'x' >> src/small.py" '';      t_eq "a short module is silent" "" "$NOTE"
bash_ "echo 'x' >> tests/test_big.py" ''; t_eq "a long test is silent" "" "$NOTE"

t_section "route-check-before-done"
{ tool Read file_path a.py; tool Edit file_path a.py; tool Bash command 'ls'; } > "$T/tp-unchecked"
{ tool Edit file_path a.py; tool Bash command 'python -m pytest -q'; } > "$T/tp-checked"
{ tool Edit file_path a.py; tool Bash command 'python -m pytest -q'; tool Write file_path b.py; } > "$T/tp-stale"
{ tool Edit file_path a.py; tool Bash command 'pytest'; tool Skill skill audit-review-fanout; } > "$T/tp-reviewed"
{ tool Edit file_path a.py; tool Bash command 'python -m pip install x'; } > "$T/tp-pip"
{ tool Read file_path a.py; } > "$T/tp-noedit"
{ tool Edit file_path a.py; tool Bash command 'pytest'; tool Write file_path /private/tmp/x/scratchpad/pr-body.py; } > "$T/tp-scratch"
{ tool Edit file_path /private/var/folders/x/T/ws/a.py; tool Bash command 'ls'; } > "$T/tp-tmpws"
bash_ 'git commit -m x' "$T/tp-unchecked"; t_has "commit after an edit with no check names the check" "$NOTE" '[context:route-check-before-done]'
t_has "...and audit-claims" "$NOTE" 'audit-claims'
t_has "...the repo's own test command, where Harbor's runner is not" "$NOTE" "this repo's own test command"
t_hasnt "  and never Harbor's runner" "$NOTE" 'test-suite-run'
t_red context.route-check-before-done   # the unchecked edit above fired it
t_hasnt "...but not the review (a commit is not leaving)" "$NOTE" 'audit-review-fanout'
bash_ 'git commit -m x' "$T/tp-checked";   t_eq "commit after a check is silent" "" "$NOTE"
bash_ 'git commit -m x' "$T/tp-stale";     t_has "an edit after the check fires again" "$NOTE" 'No test or check'
bash_ 'git commit -m x' "$T/tp-scratch";   t_eq "a scratch note written after the check is no edit" "" "$NOTE"
bash_ 'git commit -m x' "$T/tp-pip";       t_has "installing a package is no check" "$NOTE" 'No test or check'
bash_ 'git commit -m x' "$T/tp-tmpws";     t_has "an edit in a temp-dir workspace counts" "$NOTE" 'No test or check'
bash_ 'git commit -m x' "$T/tp-noedit";    t_eq "commit with no edit is silent" "" "$NOTE"
bash_ 'git push -u origin feat' "$T/tp-checked"; t_has "push with no review names audit-review-fanout" "$NOTE" 'audit-review-fanout'
HERE_PY="cat > a.py <<'EOT'
x = 1
EOT"; : > "$R/a.py"
{ tool Bash command "$HERE_PY"; tool Bash command 'ls'; } > "$T/tp-shell"
{ tool Bash command "$HERE_PY"; tool Bash command 'pytest -q'; } > "$T/tp-shell-checked"
{ tool Edit file_path a.py; tool Bash command 'pytest -q'; tool Bash command "sed -i '' 's/1/2/' a.py"; } > "$T/tp-shell-stale"
: > "$R/notes.md"; : > "$TMPDIR/elsewhere.py"   # both are there, so only what they are and where they lie can keep the note silent
{ tool Bash command 'pytest -q'; tool Bash command "echo 'x > a.py'; echo z > gone.py"; } > "$T/tp-shell-none"
{ tool Bash command 'pytest -q'; tool Bash command 'echo x > notes.md'; } > "$T/tp-shell-text"
{ tool Bash command 'pytest -q'; tool Bash command "echo y > $TMPDIR/elsewhere.py"; } > "$T/tp-shell-elsewhere"
bash_ 'git commit -m x' "$T/tp-shell";         t_has "an edit through the shell counts" "$NOTE" 'No test or check'
bash_ 'git commit -m x' "$T/tp-shell-checked"; t_eq "  and a check after it ends that" "" "$NOTE"
bash_ 'git commit -m x' "$T/tp-shell-stale";   t_has "  an in-place sed after the check fires again" "$NOTE" 'No test or check'
bash_ 'git commit -m x' "$T/tp-shell-none";    t_eq "  a quoted mention or a file that is gone is no edit" "" "$NOTE"
bash_ 'git commit -m x' "$T/tp-shell-text";    t_eq "  nor is a text file" "" "$NOTE"
bash_ 'git commit -m x' "$T/tp-shell-elsewhere"; t_eq "  nor is code outside the repo" "" "$NOTE"
bash_ 'git push -u origin feat' "$T/tp-reviewed"; t_eq "push after check and review is silent" "" "$NOTE"
bash_ 'gh pr create --title x' "$T/tp-checked";  t_has "gh pr create with no review names it" "$NOTE" 'audit-review-fanout'
bash_ 'git push --dry-run origin feat' "$T/tp-unchecked"; t_eq "a dry run is silent" "" "$NOTE"
bash_ 'echo "git commit"' "$T/tp-unchecked";     t_eq "a quoted mention is silent" "" "$NOTE"
bash_ 'git commit -m x' "$T/none";               t_eq "no transcript is silent" "" "$NOTE"
bash_ 'git status' "$T/tp-unchecked";            t_eq "an unrelated git command is silent" "" "$NOTE"
mkdir -p "$R/bin" "$R/contracts"; : > "$R/bin/test-suite-run.sh"; : > "$R/contracts/suites.txt"
bash_ 'git commit -m x' "$T/tp-unchecked";       t_has "a Harbor checkout gets its runner by name" "$NOTE" 'test-suite-run --select'
t_done
