#!/usr/bin/env sh
# fleet_list (harbor#1425): the project list is current, or there is a reason and no file.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/bin/library-hub.sh"
. "$T_ROOT/bin/library-fs.sh"
C="$T_TMP/snap.json"; O="$T_TMP/out.json"
ask() { LIST_WHY=''; _rc=0; fleet_list "$C" "$1" "$2" "$O" || _rc=$?; }  # <fleet-bin> <fleet-file>
there() { [ -e "$O" ] && echo present || echo absent; }

t_section "a cache dated in the future is not current"
printf '[]\n' > "$C"; touch -t 203501010000 "$C"; ask /nonexistent /nonexistent
t_eq "no list is handed back" "1 absent" "$_rc $(there)"
t_has "...and the reason says so" "$LIST_WHY" "dated in the future"

t_section "the age limit is one hour"
ago() { python3 -c 'import os,sys,time; t=time.time()-int(sys.argv[2]); os.utime(sys.argv[1],(t,t))' "$C" "$1"; }
ago 1800; ask /nonexistent /nonexistent; t_eq "30 min old is current" "0 present" "$_rc $(there)"; rm -f "$O"
ago 7300; ask /nonexistent /nonexistent; t_eq "2 h old is not" "1 absent" "$_rc $(there)"
t_has "...and the reason says 2 h" "$LIST_WHY" "is 2 h old (limit 1 h)"

t_section "a Fleet answer that is no project list is refused"
for _a in '{}' '[1]' 'oops'; do
  printf '#!/bin/sh\necho "%s"\n' "$_a" > "$T_TMP/odd"; chmod +x "$T_TMP/odd"; ask "$T_TMP/odd" /nonexistent
  t_eq "the answer $_a" "1 absent" "$_rc $(there)"
done

t_section "a copy that fails leaves no partial file and names itself"
touch "$C"; cp() { printf part > "$2"; return 1; }; ask /nonexistent /nonexistent; unset -f cp
t_eq "exit 1, no file" "1 absent" "$_rc $(there)"
t_has "...with a reason" "$LIST_WHY" "could not be copied"

t_section "a Fleet that does not answer is cut at 60 s"
REALSLEEP="$(command -v sleep)"; BOUNDS="$T_TMP/bounds"; export REALSLEEP BOUNDS; mkdir -p "$T_TMP/stub"
# the stub notes a 60 s bound and shortens it to 1 s
printf '#!/bin/sh\nif [ "$1" = 60 ]; then echo 60 >> "$BOUNDS"; exec "$REALSLEEP" 1; fi\nexec "$REALSLEEP" "$@"\n' > "$T_TMP/stub/sleep"
printf '#!/bin/sh\nsleep 4\necho "[]"\n' > "$T_TMP/slow"; chmod +x "$T_TMP/stub/sleep" "$T_TMP/slow"
rm -f "$C" "$O"; _p="$PATH"; PATH="$T_TMP/stub:$PATH"; ask "$T_TMP/slow" /nonexistent; PATH="$_p"
t_eq "exit 1, no file" "1 absent" "$_rc $(there)"
t_has "...it did not answer, and why" "$LIST_WHY" "did not answer: timeout after 60 s"
t_eq "...on a 60 s bound" 60 "$(cat "$BOUNDS" 2>/dev/null)"

t_section "a program cut at its bound cannot report success after its child died"
# pgrep is told the child, and each signal is slow, so the gap between the child's end and the parent's is certain
B="$T_TMP/bound"; mkdir -p "$B"
printf '#!/bin/sh\n[ "$2" = "$(cat "%s/ppid")" ] && cat "%s/cpid"\n' "$B" "$B" > "$B/pgrep"
printf '#!/bin/sh\necho $$ > "%s/ppid"; sleep 4 & echo $! > "%s/cpid"; wait; echo "[]"\n' "$B" "$B" > "$B/slow"; chmod +x "$B/pgrep" "$B/slow"
kill() { command kill "$@"; _k=$?; sleep 0.3; return $_k; }
_p="$PATH"; PATH="$B:$PATH"; _r=0; hub_bounded 1 "$B/slow" > "$B/out" 2>/dev/null || _r=$?; PATH="$_p"; unset -f kill
t_eq "124, and nothing said" "124 " "$_r $(cat "$B/out")"
t_eq "...its child is gone too" gone "$(kill -0 "$(cat "$B/cpid")" 2>/dev/null && echo alive || echo gone)"

t_section "a caller's own signal during the cut leaves no program held"
# pgrep says it is inside the cut, then takes 1 s; a TERM to the caller lands there. The caller's trap does not exit.
printf '#!/bin/sh\n: > "%s/in"; sleep 1\n[ "$2" = "$(cat "%s/ppid")" ] && cat "%s/cpid"\n' "$B" "$B" "$B" > "$B/pgrep"
rm -f "$B/ppid"; printf 'trap : TERM\n. "%s/bin/library-hub.sh"\nPATH="%s:$PATH"; r=0; hub_bounded 1 "%s/slow" >/dev/null || r=$?; echo "$r" > "%s/rc"\n' "$T_ROOT" "$B" "$B" "$B" > "$B/caller"
sh "$B/caller" 2>/dev/null & _c=$!
_i=0; while [ ! -e "$B/in" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done
kill "$_c"; wait "$_c" 2>/dev/null || :
t_eq "124, and the program is gone" "124 gone" "$(cat "$B/rc" 2>/dev/null) $(kill -0 "$(cat "$B/ppid")" 2>/dev/null && echo held || echo gone)"

t_section "a program that ends at once never waits out its bound"
# dash lost the watcher's TERM in 1 of 6 runs where the caller has a TERM trap, as this suite has
_i=0; _late=0
while [ "$_i" -lt 40 ] && [ "$_late" = 0 ]; do _s="$(date +%s)"; hub_bounded 4 true; [ $(($(date +%s) - _s)) -lt 4 ] || _late=1; _i=$((_i + 1)); done
t_eq "40 runs, none late" "40 0" "$_i $_late"

t_section "neither cache nor Fleet: 2 only where no Fleet is configured"
ask /nonexistent /nonexistent; t_eq "nothing names a Fleet" 2 "$_rc"
: > "$T_TMP/fleet.yaml"; ask /nonexistent "$T_TMP/fleet.yaml"; t_eq "its fleet file exists" 1 "$_rc"
HARBOR_SCOPE_FLEET_CONTROLLER_BIN=/nonexistent; ask /nonexistent /nonexistent; t_eq "its binary is named" 1 "$_rc"
unset HARBOR_SCOPE_FLEET_CONTROLLER_BIN

t_done
