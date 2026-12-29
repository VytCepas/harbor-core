#!/usr/bin/env sh
# library-first-bash.test.sh (harbor#1801) — context.library-first for a file written through Bash: the shapes are the bench logs' own
# (heredoc, append, Python heredoc, sed -i), what cannot be read is silent, and the reader's work is bounded.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/library-first-fixture.sh"

t_section "a Bash call that writes the same text is the same write (harbor#1801)"
bfires()  { bcall "$2" "${3:-}"; t_has "fires: $1" "$(note)" '[context:library-first]'; }
bsilent() { bcall "$2" "${3:-}"; t_eq "silent: $1" "" "$(note)$(decision)"; }
printf 'import urllib.request\n' > "$R/src/api.py"
bfires "cat > file <<'EOF'" "ls -la; cat > src/client.py <<'EOF'
$RETRY
EOF
python3 -m pytest -q 2>&1 | tail -5"
t_has "  it names the problem, the file and the line" "$(note)" 'adds a retry loop that sleeps between attempts to client.py (line 11'
t_has "  and which tool wrote it" "$(note)" 'This Bash adds'
t_eq "  and refuses nothing" "" "$(decision)"
bfires ">file with no space" "echo 'import time
for attempt in range(3):
    time.sleep(attempt)' >src/client.py"
bfires "sed -i .bak (BSD)" "sed -i .bak 's/^import urllib.request\$/import time\\nfor attempt in range(3):\\n    time.sleep(attempt)/' src/api.py"
mkdir -p "$R/other"; printf 'import tenacity\n' > "$R/other/lib.py"
for _cd in "cd -- other" "cd -P other" "cd -L -- other"; do   # other/lib.py takes the library route, which only the right path can show
  bsilent "$_cd: the file judged is the one under it" "$_cd && cat >> lib.py <<'E'
$RETRY
E"
done
bfires "cat >> file, after a cd" "cd $R && cat >> src/dates.py <<'E'
$DATES
E" /
bfires "the second file of two" "cat > tests/test_a.py <<'E'
$RETRY
E
cat > src/settings.py <<'E'
$VALID
E"
t_has "  settings.py, not the test" "$(note)" 'settings.py'
bfires "a heredoc piped to tee" "cat <<'E' | tee src/client.py >/dev/null
$RETRY
E"
bfires "python3 - <<'E': p.write_text(s)" "python3 - <<'E'
from pathlib import Path
p=Path('src/api.py'); s=p.read_text()
s=s.replace('import urllib.request\\n','import time\\nimport urllib.request\\n')
s+='''

$RETRY
'''
p.write_text(s)
E"
bfires "python3 - <<'E': open(p,'w').write(s)" "python3 - <<'E'
import re
p='src/api.py'
s=open(p).read()
s+='''
$DATES
'''
open(p,'w').write(s)
E"
bfires "a Python helper that is given the path" "python3 - <<'E'
from pathlib import Path
def sub(f, old, new):
    p = Path(f); s = p.read_text(); assert old in s; p.write_text(s.replace(old, new))

sub('src/api.py', 'import urllib.request\\n', '''$RETRY
''')
E"
bfires "sed -i" "sed -i '' 's/^import urllib.request\$/import time\\nfor attempt in range(3):\\n    time.sleep(attempt)/' src/api.py"
BIG="$(awk 'BEGIN { for (i = 0; i < 900; i++) print "x" i " = " i }')"
bfires "a payload past the 8 KB the engine splits itself" "cat > src/client.py <<'EOF'
$BIG
$RETRY
EOF"

bsilent "a heredoc to a .md that shows the loop" "cat > notes.md <<'EOF'
$RETRY
see client.py
EOF"
bsilent "cat of a source file" "cat src/api.py; sleep 1"
bsilent "a commit message that mentions sleep and a redirect to a .py" "git commit -q -m \"\$(cat <<'EOF'
fix: for attempt in range(3): time.sleep(1) > src/client.py
EOF
)\""
bsilent "a heredoc that is run, not written" "python3 - <<'E'
$RETRY
print(open('src/api.py').read())
E"
bsilent "the library route" "cat > src/client.py <<'EOF'
import tenacity
$RETRY
EOF"
bsilent "a test" "cat > tests/test_client.py <<'EOF'
$RETRY
EOF"
bsilent "a path in a variable" "cat > \"\$OUT/client.py\" <<'EOF'
$RETRY
EOF"
bsilent "a relative path after an unreadable cd" "cd \"\$W\" && cat > client.py <<'EOF'
$RETRY
EOF"
bsilent "a relative path after cd -" "cd - && cat > client.py <<'EOF'
$RETRY
EOF"
bsilent "a path Python computes" "python3 - <<'E'
import sys
new = '''$RETRY'''
open(sys.argv[1] + '.py', 'w').write(new)
E"
bsilent "quotes that do not close" "cat > src/client.py <<'EOF'
$RETRY
EOF
echo \"unclosed"
printf '%s\n' "$RETRY" > "$R/src/kept.py"
bsilent "the text a replacement takes out" "python3 - <<'E'
p='src/kept.py'
s=open(p).read()
s=s.replace('''            time.sleep(base_delay * 2 ** attempt)''','''            pass''')
open(p,'w').write(s)
E"
# Two files read together and written later: whose text is whose is not known, so nothing is guessed about either.
bsilent "two files interleaved in one program" "python3 - <<'E'
a=open('src/api.py').read()
b=open('src/kept.py').read()
a+='''
$DATES
'''
open('src/api.py','w').write(a)
open('src/kept.py','w').write(b)
E"
# The gate, not the script, answers a call that writes no source: a stand-in that records its start shows which ran.
printf '#!/bin/sh\n: > "%s/ran"\n' "$T" > "$BOX/library-first.sh"
ran() { [ -e "$T/ran" ] && echo yes || echo no; }
bcall "cat src/api.py 2>/dev/null; python3 src/api.py 2>&1 >/dev/null; sleep 1"
t_eq "the gate keeps a reading call from starting the script" no "$(ran)"
bcall "node -e 1 > out.txt; sleep 1"
t_eq "  nor does the .js in the transcript's own .jsonl path open it" no "$(ran)"
bcall "cat > src/a.py <<'E'
sleep
E"
t_eq "  and starts it for a write (so the probe can see a start)" yes "$(ran)"
cp "$U/library-first.sh" "$BOX/"

t_section "the reader's work is bounded, and a bound keeps what was read before it"
bw() { rm -rf "$T/bw"; mkdir "$T/bw"; LC_ALL=C BW_CWD="$R" BW_DIR="$T/bw" awk -f "$U/bash-writes.awk"; }
prose() { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) print "a line of a long commit message, number " i }'; }
printf '%s\n' "printf '%s\\n' 'x = \"100\"' 'y = \"10\" 1' >> src/a.py" 'echo "a 1 0 '"'b'"' \$1" > src/b.py' > "$T/digits"
t_eq "quoted text with digits and the other quote in it is read whole" "1	$R/src/a.py:2	$R/src/b.py:" "$(bw < "$T/digits" | tr '\n' ':')"
t_eq "  byte for byte" 'x = "100":y = "10" 1:' "$(tr '\n' ':' < "$T/bw/1")"
t_eq "a file under /dev/shm is a file, a device is not" "1	/dev/shm/r/a.py" "$(printf 'echo x > /dev/shm/r/a.py\necho y > /dev/null\necho z > /dev/shm/../null\n' | bw)"
# times is POSIX, ulimit -t is not: its last line is what the subshell's children used, user then system
cpu() { ("$1" < "$T/long" > "$T/long.out" 2>/dev/null; times) | awk 'END { split($1, u, "m"); split($2, k, "m"); print (NF == 2 && (u[1] + k[1]) * 60 + u[2] + k[2] < 2) ? "yes" : "no" }'; }
{ printf 'echo x > src/a.py\ngit commit -m "'; prose 5000; printf '"\n'; } > "$T/long"
t_eq "a 240 KB quoted text is read in under 2 s of CPU" yes "$(cpu bw)"
t_eq "  the write before it is kept" "1	$R/src/a.py" "$(grep '^1' "$T/long.out")"
t_eq "  and the bound is said" "0	a quoted text past 64 KB" "$(grep '^0' "$T/long.out")"
BIGQ="$(prose 2500)"; N=$((N + 1))
jq -nc --arg c "cat > $R/src/client.py <<'E'
$RETRY
E
git commit -m '$BIGQ'" --arg s "b$N" '{hook_event_name:"PreToolUse",tool_name:"Bash",session_id:$s,tool_input:{command:$c}}' > "$T/in.json"
OUT="$(CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
t_has "through the engine the note still comes" "$(note)" '[context:library-first]'
t_eq "  with nothing on stderr" "" "$(cat "$T/err")"
t_has "  and --explain says where the reading stopped" "$(CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" --explain < "$T/in.json" 2>&1)" 'bash-writes: stopped at a quoted text past 64 KB'

t_done
