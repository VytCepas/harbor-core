#!/usr/bin/env sh
# ci-governor.sh listen with one events folder per runner container (harbor#1895): every trigger file is
# followed, one made after the listener started too, and a link a job planted is never read.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../ci-governor-fixture.sh"
OWN="$FX.d"   # beside the trigger folder, as events.d is beside events
export HARBOR_EVENT_DIR="$FX/bus"
listen_up() {
  printf 'sample_interval=0.2\n' >> "$CLAUDE_CONFIG_DIR/.harbor-ci-governor"
  rm -f "$FX/notify.waiting"
  HARBOR_TEST_NOW="$AT" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_CI_RUNNERS_DIR="$RUNNERS" sh "$GOV" listen >/dev/null 2>&1 & LST=$!
  _i=0; while [ ! -f "$SD/state" ] && [ "$_i" -lt 50 ]; do sleep 0.1; _i=$((_i + 1)); done
  _i=0; while [ ! -f "$FX/notify.waiting" ] && [ "$_i" -lt 100 ]; do sleep 0.1; _i=$((_i + 1)); done   # it is LISTENING
}
listen_down() { kill -TERM "$LST" 2>/dev/null; wait "$LST" 2>/dev/null; }   # the listener alone, as its own exit must clean up
sampler_down() { _sp="$(awk '{print $1}' "$SD/sampler" 2>/dev/null)"; [ -z "$_sp" ] || kill "$_sp" 2>/dev/null; }
until_eq() { # <want> <cmd…> — up to 30s (each wake is one whole tick) for <cmd> to print <want>; prints what it last printed
  _w="$1"; shift; _i=0
  while [ "$("$@")" != "$_w" ] && [ "$_i" -lt 150 ]; do sleep 0.2; _i=$((_i + 1)); done; "$@"
}
sampler_alive() { _sp="$(awk '{print $1}' "$SD/sampler" 2>/dev/null)"; [ -n "$_sp" ] && kill -0 "$_sp" 2>/dev/null && echo yes || echo no; }
busn() { cat "$FX/bus"/*.jsonl 2>/dev/null | grep -c "\"subject\":\"$1\""; }

t_section "events: each runner's own trigger file is followed"
reset; mkdir -p "$OWN/a-linux"; : > "$OWN/a-linux/trigger"; listen_up; sleep 1
echo "1790000002 41 test start acme/a" >> "$OWN/a-linux/trigger"
t_eq "a line in a runner's own folder is published" 1 "$(until_eq 1 busn acme/a:41:test)"
mkdir -p "$OWN/b-linux"; : > "$OWN/b-linux/trigger"; echo "1790000003 up" >> "$FX/trigger"; sleep 1
echo "1790000004 42 test start acme/b" >> "$OWN/b-linux/trigger"
t_eq "a folder made after the listener started is followed from the next wake" 1 "$(until_eq 1 busn acme/b:42:test)"
rm "$OWN/a-linux/trigger"; : > "$OWN/a-linux/trigger"; echo "1790000005 up" >> "$FX/trigger"; sleep 1
echo "1790000006 43 test start acme/a" >> "$OWN/a-linux/trigger"
t_eq "a trigger file that was replaced is followed again" 1 "$(until_eq 1 busn acme/a:43:test)"

t_section "events: the folders are hostile input"
mkdir -p "$OWN/c-linux"; : > "$T_TMP/outside"; ln -s "$T_TMP/outside" "$OWN/c-linux/trigger"; echo "1790000007 up" >> "$FX/trigger"; sleep 1
echo "1790000008 44 test start acme/outside" >> "$T_TMP/outside"
long="$(printf '%0600d' 0)"; echo "1790000009 45 $long start acme/long" >> "$OWN/b-linux/trigger"
echo "1790000010 46 test start acme/after" >> "$OWN/b-linux/trigger"
t_eq "(sync) a later honest line arrives" 1 "$(until_eq 1 busn acme/after:46:test)"
t_eq "a linked trigger is not read" 0 "$(busn acme/outside:44:test)"
t_eq "an over-long line publishes nothing" 0 "$(cat "$FX/bus"/*.jsonl | grep -c 'acme/long')"
listen_down; sampler_down

t_section "events: an unreadable inode is skipped, a dead tail is followed again from the end"
# a fake ls that fails on a marked file: its inode cannot be read
printf '#!/bin/sh\nif [ "$1" = -i ] && [ -f "$2.noino" ]; then exit 1; fi\nexec /bin/ls "$@"\n' > "$T_BIN/ls"; chmod +x "$T_BIN/ls"
tailpid() { awk -F'\t' -v f="$OWN/d-linux/trigger" '$3 == f { print $1 }' "$SD/tails"; }
changed() { [ -n "$(tailpid)" ] && [ "$(tailpid)" != "$1" ] && echo yes || echo no; }
reset; rm -rf "$OWN" "$FX/bus"; mkdir -p "$OWN/d-linux"; : > "$OWN/d-linux/trigger"; listen_up; sleep 1
echo "1790000020 50 test start acme/d" >> "$OWN/d-linux/trigger"
t_eq "(setup) followed" 1 "$(until_eq 1 busn acme/d:50:test)"
: > "$OWN/d-linux/trigger.noino"; echo "1790000021 up" >> "$FX/trigger"
echo "1790000022 51 test start acme/d" >> "$OWN/d-linux/trigger"
t_eq "(sync)" 1 "$(until_eq 1 busn acme/d:51:test)"
sleep 3
t_eq "an unreadable inode replays nothing" 1 "$(busn acme/d:50:test)"
rm "$OWN/d-linux/trigger.noino"; old="$(tailpid)"; kill "$old"; sleep 1; echo "1790000023 up" >> "$FX/trigger"
t_eq "a tail that died is started again" yes "$(until_eq yes changed "$old")"
sleep 1; echo "1790000024 52 test start acme/d" >> "$OWN/d-linux/trigger"
t_eq "...and hears the next line" 1 "$(until_eq 1 busn acme/d:52:test)"
t_eq "...without replaying the file" 1 "$(busn acme/d:50:test)"
listen_down; sampler_down

t_section "events: a pipe at the old trigger path does not block listen"
reset; rm -rf "$OWN" "$FX/bus"; rm -f "$FX/trigger"; mkfifo "$FX/trigger"; listen_up; sleep 1
t_eq "the pipe is replaced by a plain file" yes "$([ -f "$FX/trigger" ] && echo yes || echo no)"
echo "1790000030 60 test start acme/p" >> "$FX/trigger" 2>/dev/null &
t_eq "...and listen hears it" 1 "$(until_eq 1 busn acme/p:60:test)"
kill $! 2>/dev/null; listen_down; sampler_down
t_done
