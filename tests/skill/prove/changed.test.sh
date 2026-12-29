#!/usr/bin/env sh
# prove (skills/test-strength/bin/prove-changed.sh), part 7: tests that can fail on the code a change touches. A fixture
# checkout with one changed shell function and one changed Python function, each under a suite that misses its boundary:
# only the changed function is mutated (exact mutant counts), the boundary flip SURVIVES, the rest are KILLED, a time
# limit leaves named COULD-NOT-LOOK lines, a file no suite names is COULD-NOT-LOOK, the checkout is never written, and
# check test.changed-mutants is born warn (block exits 1, off runs nothing). Red first, 2026-12-22: the per-mutant lines,
# the PROVE_LINES restriction and the python kind were each absent and these assertions failed.
. "$(dirname "$0")/../../lib/core.sh"; t_init
PC="$T_ROOT/skills/test-strength/bin/prove-changed.sh"
F="$T_TMP/fx"; mkdir -p "$F/bin" "$F/tests/calc" "$F/tests/py" "$F/contracts"
git init -q "$F" 2>/dev/null
printf 'tests/calc/calc.test.sh\ntests/py/py.test.sh\n' > "$F/contracts/suites.txt"
printf 'tests/calc/calc.test.sh bin/calc.sh bin/lonely.sh tests/calc/calc.test.sh\ntests/py/py.test.sh bin/pyx.py tests/py/py.test.sh\n' > "$F/contracts/suite-paths.txt"
cat > "$F/bin/calc.sh" <<'EOF'
#!/usr/bin/env sh
big() {
  if [ "$1" -gt 10 ]; then echo big; else echo small; fi
}
small_ok() {
  [ "$1" -lt 3 ] || { echo no; exit 3; }
  echo ok
}
case "${1:-}" in big) big "$2" ;; small) small_ok "$2" ;; esac
EOF
cat > "$F/tests/calc/calc.test.sh" <<'EOF'
#!/usr/bin/env sh
R="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
[ "$(sh "$R/bin/calc.sh" big 25)" = big ] || exit 1
[ "$(sh "$R/bin/calc.sh" big 5)" = small ] || exit 1
[ "$(sh "$R/bin/calc.sh" small 1)" = ok ] || exit 1
exit 0
EOF
cat > "$F/bin/pyx.py" <<'EOF'
import sys


def is_adult(age):
    return age >= 21


def other(x):
    return x == 1


print(is_adult(int(sys.argv[1])))
EOF
cat > "$F/tests/py/py.test.sh" <<'EOF'
#!/usr/bin/env sh
R="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
[ "$(python3 "$R/bin/pyx.py" 30)" = True ] || exit 1
[ "$(python3 "$R/bin/pyx.py" 5)" = False ] || exit 1
exit 0
EOF
printf '#!/usr/bin/env sh\necho lonely\n' > "$F/bin/lonely.sh"
printf '#!/usr/bin/env sh\necho same\n' > "$F/bin/same.sh"
git -C "$F" add -A >/dev/null 2>&1; git -C "$F" -c user.email=t@t -c user.name=t commit -qm base >/dev/null 2>&1
B="$(git -C "$F" rev-parse HEAD)"
# the change: one function in each file, and a new line in the file no suite names
sed 's/-gt 10/-gt 20/' "$F/bin/calc.sh" > "$F/c" && mv "$F/c" "$F/bin/calc.sh"
sed 's/>= 21/>= 18/' "$F/bin/pyx.py" > "$F/p" && mv "$F/p" "$F/bin/pyx.py"
printf 'echo more\n' >> "$F/bin/lonely.sh"
cp "$F/bin/calc.sh" "$T_TMP/calc.before"
pc() { HARBOR_SCOPE_ROOT="$F" HARBOR_TEST_CHANGED_MUTANTS="${MODE:-warn}" sh "$PC" --base "$B" "$@" 2>&1; }
pcx() { HARBOR_SCOPE_ROOT="$F" HARBOR_TEST_CHANGED_MUTANTS="${MODE:-warn}" sh "$PC" --base "$B" "$@" >/dev/null 2>&1; echo $?; }

t_section "the changed function is mutated, and only it"
O="$(pc bin/calc.sh)"
t_has "the changed shell function's lines are the sites" "$O" "lines 2-4"
t_has "three mutants, exactly: the other function is not touched" "$O" "MUTANTS    2 killed  1 survived  0 could-not-look"
t_has "the boundary flip the suite never tests survives, named" "$O" "SURVIVED        M1-1"
t_has "...as comparison-flip" "$O" "comparison-flip"
t_has "a threshold the suite does test is killed" "$O" "KILLED          M2-1"
t_hasnt "small_ok's exit is never a site" "$O" "exit-neuter          line"
t_eq "the checkout is never written" "" "$(cmp "$T_TMP/calc.before" "$F/bin/calc.sh" 2>&1)"

t_section "Python: the same engine, its own mutators"
O="$(pc bin/pyx.py)"
t_has "the changed def is the site, not the other one" "$O" "lines 4-5"
t_has "the boundary survives, the neutered return is killed" "$O" "MUTANTS    1 killed  1 survived  0 could-not-look"
t_has "...the survivor is the comparison" "$O" "py-comparison-flip"

t_section "what it cannot look at is named, never a pass"
O="$(pc --budget 0 bin/calc.sh)"
t_has "a time limit names each mutant it left unrun" "$O" "not run: the time limit came first"
t_has "...and the summary warns COULD-NOT-LOOK" "$O" "COULD-NOT-LOOK"
t_has "a file no selected suite names" "$(pc bin/lonely.sh)" "bin/lonely.sh: COULD-NOT-LOOK, no suite this file selects names it"

t_section "an interrupted run says so, and never reads as measured"
awk 'NR == 2 { print "[ -z \"${PC_SLOW:-}\" ] || sleep 4" } { print }' "$F/tests/calc/calc.test.sh" > "$F/c" && mv "$F/c" "$F/tests/calc/calc.test.sh"
_intr() { # <signal> → "rc=<exit> ok=<ok lines>" for a run signalled 3s in, as a terminal's Ctrl-C reaches its whole group
  PC_SLOW=1 HARBOR_SCOPE_ROOT="$F" HARBOR_TEST_CHANGED_MUTANTS=warn python3 -c '
import os, signal, subprocess, sys, time
# as from a terminal: a suite runner starts suites in the background, where sh is handed INT already ignored
p = subprocess.Popen(sys.argv[3:], stdout=open(sys.argv[2], "w"), stderr=subprocess.STDOUT, start_new_session=True,
                     preexec_fn=lambda: signal.signal(signal.SIGINT, signal.SIG_DFL))
time.sleep(3); sig = getattr(signal, sys.argv[1])
try: os.killpg(p.pid, sig)
except PermissionError: os.kill(p.pid, sig)   # a sandbox can refuse the group; the driver alone still gets it
print(p.wait())' "$1" "$T_TMP/intr.out" sh "$PC" --base "$B" bin/calc.sh bin/pyx.py
}
t_eq "Ctrl-C (INT) ends the run with 130" 130 "$(_intr SIGINT)"
t_hasnt "...and prints no ok line" "$(cat "$T_TMP/intr.out")" "ok:"
t_hasnt "...and goes on to no other file" "$(cat "$T_TMP/intr.out")" "=== prove-changed: bin/pyx.py"
t_eq "TERM ends it with 143" 143 "$(_intr SIGTERM)"
awk '!/PC_SLOW/' "$F/tests/calc/calc.test.sh" > "$F/c" && mv "$F/c" "$F/tests/calc/calc.test.sh"
_o="$(pc bin/same.sh)"
t_has "a file with no changed line is skipped" "$_o" "skip: bin/same.sh: no changed line"
t_hasnt "...not ok" "$_o" "ok:"

t_section "check test.changed-mutants: born warn, with its off switch"
O="$(pc)"
t_has "with no files named, the changeset is judged" "$O" "=== prove-changed: bin/pyx.py"
t_has "warn: a survivor is a WARN carrying the check id" "$O" "WARN [check:test.changed-mutants] bin/calc.sh"
t_eq "warn exits 0" 0 "$(pcx bin/calc.sh)"
t_eq "block exits 1 on a survivor" 1 "$(MODE=block pcx bin/calc.sh)"
t_has "off runs nothing" "$(MODE=off pc bin/calc.sh)" "nothing ran"
t_eq "a bad budget is a usage error" 2 "$(pcx --budget x)"
t_red test.changed-mutants
t_done
