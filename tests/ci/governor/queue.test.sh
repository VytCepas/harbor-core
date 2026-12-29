#!/usr/bin/env sh
# queue.test.sh (harbor#1877) — ci-governor.sh run, the queue for a local slot: a small command waits a short time only, a push goes
# ahead of suites, the waiting message says what to do and who holds the slot, and a dead holder's slot is freed.
# Shims and helpers in ../ci-governor-fixture.sh; taking and giving back a slot is governor.test.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../ci-governor-fixture.sh"

runq() { HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_GOVERNOR_POLL="${POLL:-0.2}" sh "$GOV" run "$@"; }
start() { HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_GOVERNOR_POLL="${POLL:-0.2}" sh "$GOV" run "$@" & }   # $! is the run itself
conf() { printf '%s\n' "$@" >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"; }
slot() { printf '%s\n%s\n%s\n' "$1" "$(LC_ALL=C ps -o lstart= -p "$1" 2>/dev/null | tr -s ' ')" "$2" > "$SD/slots/$1"; }
# box <slots> [held] — a fresh state with that many slots; held: a live process has one of them.
box() { reset; gov tick >/dev/null; printf 'slots=%s\n' "$1" >> "$SD/state"; HOLDER=""
  [ -z "${2:-}" ] || { sleep 120 > /dev/null 2>&1 & HOLDER=$!; slot "$HOLDER" "a long suite"; }; }
free() { kill "$HOLDER" 2>/dev/null; wait "$HOLDER" 2>/dev/null; }
until_has() { _i=0; while ! grep -q -- "$2" "$1" 2>/dev/null && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done; }   # <file> <text>, 10 s
backdate() { touch -t "$(date -r "$2" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$2" +%Y%m%d%H%M.%S)" "$1"; }   # <file> <epoch>
# timed <run args…> → O, its output, and TOOK, whole seconds
timed() { S0="$(date +%s)"; O="$(runq "$@" 2>&1)"; TOOK=$(( $(date +%s) - S0 )); }
upto() { [ "$TOOK" -le "$1" ] && echo yes || echo "no: ${TOOK}s"; }

t_section "a command hinted as small waits its short bound only, then runs"
box 1 held; conf small_wait=1 run_deadline=25
timed --cost 3 -- echo ran
t_has "the only slot held, --cost 3: it ran" "$O" "ran"
t_eq "...inside the short bound (1 s), not at the 25 s deadline" yes "$(upto 15)"
t_has "...and says it runs over budget" "$O" "running over budget"
t_eq "...the holder keeps its slot" yes "$([ -f "$SD/slots/$HOLDER" ] && echo yes || echo no)"
free

t_section "every other command waits as before"
box 1 held; conf small_wait=1 run_deadline=4
timed -- echo ran;            t_eq "no hint: the whole deadline (4 s)" "yes ran" "$([ "$TOOK" -ge 4 ] && echo yes || echo "no: ${TOOK}s") $(printf '%s\n' "$O" | tail -1)"
timed --cost 30 -- echo ran;  t_eq "--cost 30, not under small_cost 30: the whole deadline" yes "$([ "$TOOK" -ge 4 ] && echo yes || echo "no: ${TOOK}s")"
timed --cost soon -- echo ran; t_eq "a cost that is not a number is no hint" "yes ran" "$([ "$TOOK" -ge 4 ] && echo yes || echo "no: ${TOOK}s") $(printf '%s\n' "$O" | tail -1)"
conf small_cost=0
timed --cost 3 -- echo ran;   t_eq "small_cost=0 turns the short wait off" yes "$([ "$TOOK" -ge 4 ] && echo yes || echo "no: ${TOOK}s")"
free
box 1; timed --cost 3 -- echo ran
t_eq "control: a free slot, no wait and no word" ran "$O"
t_eq "with nothing to govern the options are still read, never run as the command" "hi" \
  "$(GITHUB_ACTIONS=true runq --cost 3 --first --out "$T_TMP/plain" -- echo hi 2>&1; cat "$T_TMP/plain")"

t_section "a lock that never comes free does not outlast the deadline"
box 1; conf small_wait=1 run_deadline=8; sleep 120 > /dev/null 2>&1 & LK=$!; echo "$LK" > "$SD/slots.lock"
start --cost 3 -- echo ran > "$T_TMP/lk.out" 2>&1; W=$!
until_has "$T_TMP/lk.out" '^ran'
t_has "the slots lock held by a live process: it runs at its bound" "$(cat "$T_TMP/lk.out")" "ran"
t_eq "...and leaves the lock to its holder" "$LK" "$(cat "$SD/slots.lock" 2>/dev/null)"
kill "$W" "$LK" 2>/dev/null; wait 2>/dev/null

t_section "the waiting message: the holder, the longest wait, and what to do"
box 1 held; backdate "$SD/slots/$HOLDER" $(( $(date +%s) - 790 ))
start --cost 29 -- echo ran > "$T_TMP/m.out" 2>&1; W=$!
until_has "$T_TMP/m.out" 'waiting for a CPU slot'; free; wait "$W"
O="$(cat "$T_TMP/m.out")"
t_has "how many slots are in use" "$O" "waiting for a CPU slot: 1 of 1 in use"
t_has "who holds it and for how long" "$O" "held by pid $HOLDER for 13m: a long suite"
L="$(printf '%s\n' "$O" | sed -n 's/.*starts by itself when a slot is free, in \([0-9]*\)s at the latest.*/\1/p')"   # a loaded box may lose seconds first
t_eq "how long it can last, at the default small_wait (20 s, less the time gone)" yes "$([ -n "$L" ] && [ "$L" -le 20 ] && [ "$L" -ge 5 ] && echo yes || echo "no: $L")"
t_has "what to do meanwhile" "$O" "go on with other work, do not poll"
box 1 held; conf say_every=1 run_deadline=4
timed -- echo ran
t_eq "the advice is printed once" 1 "$(printf '%s\n' "$O" | grep -c 'do not poll')"
t_has "...a repeat is the short form" "$O" "ci-governor: still waiting: 1 of 1 in use"
free
box 1 held; conf run_deadline=0; printf '%s\n\nsuite \033[31mred\001 %0200d\n' "$HOLDER" 7 > "$SD/slots/$HOLDER"
timed -- echo ran
t_hasnt "a slot's text reaches the reader with no control character" "$O" "$(printf '\033')"
t_eq "...and cut short" yes "$([ "$(printf '%s\n' "$O" | awk '/held by/ { print length($0) }')" -le 160 ] && echo yes || echo no)"
free

t_section "a small job over budget is on record but takes no slot, so a push never waits for it"
box 1 held; conf small_wait=1 run_deadline=60
start --cost 3 -- sh -c 'echo "slot=$HARBOR_CI_GOVERNOR_SLOT"; exec sleep 30' > "$T_TMP/o.out" 2>&1; W1=$!
until_has "$T_TMP/o.out" '^slot='
t_eq "(setup) the small job runs over budget" 1 "$(grep -c 'running over budget' "$T_TMP/o.out")"
t_eq "it is on record, for the emergency stop and the sampler to find" "$W1 over" "$W1 $(sed -n 4p "$SD/slots/$W1" 2>/dev/null)"
t_has "...and status counts the holder alone" "$(gov status 2>&1)" "slots     1 in use of 1"
t_eq "...and a run nested in the small job still does not queue again" "slot=$W1" "$(grep '^slot=' "$T_TMP/o.out")"
free; conf run_deadline=8; timed --first -- echo ran
t_eq "the holder gone, a push starts at once, the small job still running" "ran yes" "$O $(kill -0 "$W1" 2>/dev/null && echo yes || echo no)"
kill "$W1" 2>/dev/null

t_section "a waiting push starts before a waiting suite"
# The suite polls ten times as often, so without the priority it wins every time.
box 1 held; ORD="$T_TMP/order"; : > "$ORD"
POLL=0.1; start -- sh -c 'echo suite >> "$1"' _ "$ORD" > "$T_TMP/s.out" 2>&1; W1=$!
until_has "$T_TMP/s.out" 'waiting for a CPU slot'
POLL=1; start --first -- sh -c 'echo push >> "$1"; sleep 1' _ "$ORD" > "$T_TMP/p.out" 2>&1; W2=$!; POLL=""
until_has "$T_TMP/p.out" 'waiting for a CPU slot'; free; wait "$W1" "$W2"
t_eq "the suite queued first, the push ran first" "push suite" "$(tr '\n' ' ' < "$ORD" | sed 's/ $//')"
t_eq "...and its marker is gone" 0 "$(find "$SD" -name 'first.*' | wc -l | tr -d ' ')"

# A marker removed and made again on each refresh let a suite in between the two (seen once, at load 100).
box 1 held; POLL=0; start --first -- true > "$T_TMP/g.out" 2>&1; W=$!; POLL=""
until_has "$T_TMP/g.out" 'waiting for a CPU slot'
_i=0; GAP=0; while [ "$_i" -lt 3000 ]; do [ -e "$SD/first.$W" ] || GAP=$((GAP + 1)); _i=$((_i + 1)); done
t_eq "the marker is there at every look while the push waits (3000 looks)" 0 "$GAP"
free; wait "$W"

mkdir -p "$T_TMP/victim"; box 1 held; start --first -- true > "$T_TMP/l.out" 2>&1; W=$!
until_has "$T_TMP/l.out" 'waiting for a CPU slot'; rm -f "$SD/first.$W"; ln -s "$T_TMP/victim" "$SD/first.$W"
_i=0; while [ -L "$SD/first.$W" ] && [ "$_i" -lt 50 ]; do sleep 0.1; _i=$((_i + 1)); done
t_eq "a link to a directory planted at the marker's name: nothing is written into the directory" "" "$(ls "$T_TMP/victim")"
t_eq "...and the marker is a plain file again" yes "$([ -f "$SD/first.$W" ] && [ ! -L "$SD/first.$W" ] && echo yes || echo no)"
free; wait "$W"

t_section "...and starves nothing"
mark() { rm -f "$SD/first.$1"; echo "$1" > "$SD/first.$1"; }
box 2; sleep 120 > /dev/null 2>&1 & PU=$!; mark "$PU"
timed -- echo ran; t_eq "two free slots and one waiting push: a suite takes the other at once" ran "$O"
box 1; mark "$PU"; conf first_yield=2 run_deadline=30
timed -- echo ran
t_has "the only free slot is left to the push, and the message says so" "$O" "a push goes first"
t_eq "...for first_yield (2 s), not the 30 s deadline" yes "$([ "$TOOK" -ge 2 ] && [ "$TOOK" -le 20 ] && echo yes || echo "no: ${TOOK}s")"
box 1; mark "$PU"; backdate "$SD/first.$PU" $(( $(date +%s) - 60 )); conf run_deadline=8
timed -- echo ran; t_eq "a marker its process stopped refreshing (60 s old) holds nobody" ran "$O"
sh -c 'exit 0' & DEAD=$!; wait "$DEAD"; box 1; mark "$DEAD"; conf run_deadline=8
timed -- echo ran; t_eq "a dead process's marker holds nobody" ran "$O"
t_eq "...and is removed" no "$([ -e "$SD/first.$DEAD" ] && echo yes || echo no)"
box 1; ln -s "$SD/state" "$SD/first.$PU"; conf run_deadline=8
timed -- echo ran; t_eq "a planted symlink is no marker" ran "$O"
kill "$PU" 2>/dev/null; wait "$PU" 2>/dev/null

t_section "a killed holder's slot is freed"
box 1; start -- sleep 5 > /dev/null 2>&1; W=$!
_i=0; while [ ! -f "$SD/slots/$W" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
t_eq "(setup) the run holds the slot" yes "$([ -f "$SD/slots/$W" ] && echo yes || echo no)"
kill -9 "$W" 2>/dev/null; wait "$W" 2>/dev/null
t_eq "(setup) kill -9 leaves its slot file" yes "$([ -f "$SD/slots/$W" ] && echo yes || echo no)"
conf run_deadline=8; timed -- echo ran; t_eq "the next run takes it at once" ran "$O"

# The owner gives its slot back between the listing and the read: this sed does it, on the read of the start time.
t_section "a slot that vanishes while it is read is simply gone"
RS="$(command -v sed)"
printf '#!/bin/sh\ncase "$*" in "-n 2p "*/slots/*) rm -f "$3" ;; esac\nexec %s "$@"\n' "$RS" > "$T_BIN/sed"; chmod +x "$T_BIN/sed"
sleep 60 > /dev/null 2>&1 & PU=$!
box 1; slot "$PU" "a suite"; gov tick > /dev/null; RC=$?
t_eq "a tick ends well and gives its lock back" "0 no" "$RC $([ -e "$SD/tick.lock" ] && echo yes || echo no)"
box 1; slot "$PU" "a suite"; conf run_deadline=8; O="$(runq -- echo ran 2>/dev/null)"
t_eq "...and a run takes its slot and gives the lock back" "ran no" "$O $([ -e "$SD/slots.lock" ] && echo yes || echo no)"
rm -f "$T_BIN/sed"; kill "$PU" 2>/dev/null; wait "$PU" 2>/dev/null

# A slot taken inside the sandbox records no start time (ps is refused there), so a reused pid passed for its holder.
t_section "a slot with no start time whose pid now belongs to a younger process is freed (harbor#1877)"
cat > "$T_BIN/ps" <<'EOF'
#!/bin/sh
[ ! -f "$FX/ps.refused" ] || { echo "ps: operation not permitted" >&2; exit 1; }
case "$*" in *lstart=*) echo "Tue Dec 22 10:00:00 2026" ;; *etime=*) cat "$FX/etime" ;; esac
EOF
chmod +x "$T_BIN/ps"
sleep 120 > /dev/null 2>&1 & PU=$!
blank() { box 1; conf run_deadline=0; printf '%s\n\na dead suite\n' "$PU" > "$SD/slots/$PU"; backdate "$SD/slots/$PU" $(( $(date +%s) - 7200 )); echo "$1" > "$FX/etime"; }
held() { [ -f "$SD/slots/$PU" ] && echo held || echo freed; }
blank 10:00;      timed -- echo ran; t_eq "slot 2 h old, process 10 min old: freed, no wait" "freed ran" "$(held) $O"
blank 01-00:00:00; timed -- echo ran; t_eq "control: a process older than the slot is its holder" held "$(held)"
blank 02:00:20;   timed -- echo ran; t_eq "control: started just before it took the slot: held" held "$(held)"
blank 10:00; : > "$FX/ps.refused"; timed -- echo ran
t_eq "a waiter that may not ask (the sandbox) leaves it" held "$(held)"
rm -f "$FX/ps.refused"; tick
t_eq "...and the governor's own tick, outside the sandbox, frees it" freed "$(held)"
blank 10:00; gov tick --dry-run >/dev/null; t_eq "...but a dry run frees nothing" held "$(held)"
rm -f "$T_BIN/ps"; kill "$PU" 2>/dev/null; wait "$PU" 2>/dev/null

t_section "test-suite-run passes the cost it knows"
FR="$T_TMP/fr"; mkdir -p "$FR/bin" "$FR/tests/x" "$FR/contracts"
cp "$T_ROOT/bin/test-suite-run.sh" "$T_ROOT/bin/library-log.sh" "$FR/bin/"
printf '#!/bin/sh\necho "$*" >> "%s"\nwhile [ "$1" != -- ]; do [ "$1" != --out ] || o="$2"; shift; done; shift; exec "$@" > "$o" 2>&1\n' "$T_TMP/args" > "$FR/bin/ci-governor.sh"
for s in known unknown; do printf '#!/bin/sh\necho "%s: 1 passed, 0 failed"\n' "$s" > "$FR/tests/x/$s.test.sh"; echo "tests/x/$s.test.sh" >> "$FR/contracts/suites.txt"; done
printf '# seconds\n7\ttests/x/known.test.sh\n' > "$FR/tests/suite-durations.tsv"
O="$(HARBOR_SCOPE_ROOT="$FR" sh "$FR/bin/test-suite-run.sh" -j 1 tests/x/known.test.sh tests/x/unknown.test.sh 2>&1)"; RC=$?
t_eq "(setup) both suites passed" 0 "$RC"
t_has "a suite in suite-durations.tsv: its seconds" "$(grep 'x/known' "$T_TMP/args")" " --cost 7 -- "
t_hasnt "one it does not know: no hint" "$(grep 'x/unknown' "$T_TMP/args")" "--cost"

t_done
