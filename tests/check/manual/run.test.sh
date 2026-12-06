#!/usr/bin/env sh
# run.test.sh (harbor#1437) — harbor run / bin/check-manual-run.sh and contracts/manual-jobs.tsv (operator decision 2026-12-05: nothing costly runs by itself).
# Proves: a manual job is NOT scheduled (no plist, no systemd unit, no tick of the snapshot refresh calls it, nothing but `harbor run`
# names its script in a scheduled surface); the register and the runner's table name the same jobs; the register has the shape the UI
# reads; `harbor run <id>` runs the job's own command, then writes {"id","at","rc"} atomically under manual-runs/; the job's own exit
# code is the verb's and is stamped; an unknown id exits 2 and stamps nothing.
. "$(dirname "$0")/../../lib/core.sh"; t_init
REG="$T_ROOT/contracts/manual-jobs.tsv"; RUN="$T_ROOT/bin/check-manual-run.sh"
ids="$(awk -F'\t' '!/^#/ && NF >= 4 { print $1 }' "$REG" | sort)"
tbl="$(awk '/^JOBS="/ { f = 1; next } f && /^"$/ { f = 0 } f && NF { split($0, a, "\t"); print a[1] }' "$RUN" | sort)"

t_section "the register has the shape the UI reads"
t_eq "the register parsed" yes "$([ "$(printf '%s\n' "$ids" | grep -c .)" -ge 20 ] && echo yes || echo no)"
t_eq "every data row has four tab-separated columns" "" "$(awk -F'\t' '!/^#/ && NF && NF != 4 { print $1 ": " NF }' "$REG")"
t_eq "the command of every row is exactly 'harbor run <id>'" "" "$(awk -F'\t' '!/^#/ && NF >= 4 && $3 != "harbor run " $1 { print $1 ": " $3 }' "$REG")"
t_eq "the cadence of every row is <N>h or <N>d" "" "$(awk -F'\t' '!/^#/ && NF >= 4 && $2 !~ /^[1-9][0-9]*[hd]$/ { print $1 ": " $2 }' "$REG")"
t_eq "every row has a one-line why" "" "$(awk -F'\t' '!/^#/ && NF >= 4 && $4 == "" { print $1 }' "$REG")"
t_eq "no id is listed twice" "" "$(printf '%s\n' "$ids" | uniq -d)"
t_eq "the file opens with a header comment" '#' "$(head -c 1 "$REG")"

t_section "the register and the runner's table name the same jobs, both ways"
t_eq "every register id is a runner id, and the reverse" "$ids" "$tbl"
for id in $ids; do
  t_has "$id: it is a row of docs/reference/checks.md" "$(cat "$T_ROOT/docs/reference/checks.md")" "| \`$id\` |"
  t_eq "$id: the register row's schedule cell says it is manual" 1 "$(awk -F'|' -v id=" \`$id\` " '$2 == id && $4 ~ /\*\*manual: / { n++ } END { print n + 0 }' "$T_ROOT/docs/reference/checks.md")"
done

t_section "a manual job is not scheduled"
for id in $ids; do
  u="$(printf '%s' "$id" | tr . -)"
  t_eq "$id: no launchd plist" no "$([ -f "$T_ROOT/launchd/com.harbor.$id.plist" ] && echo yes || echo no)"
  t_eq "$id: no systemd unit" "no no" "$([ -f "$T_ROOT/systemd/harbor-$u.service" ] && echo yes || echo no) $([ -f "$T_ROOT/systemd/harbor-$u.timer" ] && echo yes || echo no)"
done
# the plists that are left: none names a manual job's script, and none that is not a daemon fires at load while being heavy
_manual_scripts="$(awk '/^JOBS="/ { f = 1; next } f && /^"$/ { f = 0 } f && NF { split($0, a, "\t"); split(a[2], w, " "); print w[1] }' "$RUN" | grep -v '^check-run.sh$' | sort -u)"
for p in "$T_ROOT"/launchd/com.harbor.*.plist; do
  [ -f "$p" ] || continue
  for s in $_manual_scripts; do
    # status-fleet-snapshot-refresh.sh is the one script with an automatic tick AND a manual pass: the plist passes no flag
    [ "$s" != status-fleet-snapshot-refresh.sh ] || continue
    t_eq "${p##*/}: does not run the manual script $s" 0 "$(grep -c "$s" "$p")"
  done
done
t_eq "the snapshot refresh's plist passes no --fleet" 0 "$(grep -c -e '--fleet' "$T_ROOT/launchd/com.harbor.status.fleet-snapshot.plist")"
# an event rule fires on its own: the presets a deploy installs (#default) must not run a manual job's script. The refresh script is the
# one exception, because its automatic tick (no flag) is the cheap part and the event rule passes no flag.
_defaults="$(awk -F'\t' '$1 == "#default" { print $2 }' "$T_ROOT/contracts/event-rules.tsv")"
t_eq "the presets were read" yes "$([ -n "$_defaults" ] && echo yes || echo no)"
t_eq "no default event rule runs a manual job's script" "" "$(for id in $_defaults; do for s in $_manual_scripts; do
  [ "$s" = status-fleet-snapshot-refresh.sh ] && continue
  awk -F'\t' -v id="$id" -v s="$s" '$1 == id && index($0, s) { print id " runs " s }' "$T_ROOT/contracts/event-rules.tsv"; done; done)"
t_eq "...and the one that runs the refresh passes no --fleet" "" "$(awk -F'\t' '!/^#/ && index($0, "status-fleet-snapshot-refresh.sh") && index($0, "--fleet") { print $1 }' "$T_ROOT/contracts/event-rules.tsv")"

t_section "harbor run <id> runs the job's command, then stamps it"
CFG="$T_TMP/cfg"; CACHE="$T_TMP/cache"; mkdir -p "$CFG/bin" "$CACHE"
cp "$T_ROOT/bin/library-log.sh" "$RUN" "$CFG/bin/"
# every script the table names, stubbed in the installed bin: it records its argv and exits as `rc` says
for s in $_manual_scripts check-run.sh; do
  printf '#!/bin/sh\nprintf "%%s\\n" "$0 $*" >> "%s/calls"\nexit "$(cat "%s/rc" 2>/dev/null || echo 0)"\n' "$T_TMP" "$T_TMP" > "$CFG/bin/$s"
done
run() { CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$CFG/bin/check-manual-run.sh" "$@" 2>"$T_TMP/err"; }
st() { jq -c "$2" "$CACHE/manual-runs/$1.json" 2>/dev/null || echo none; }
echo 0 > "$T_TMP/rc"; : > "$T_TMP/calls"
_before="$(date +%s)"; run lint.rule-health; _rc=$?; _after="$(date +%s)"
t_eq "a job that succeeds exits 0" 0 "$_rc"
t_has "...and its real command ran: check-run.sh with the id" "$(cat "$T_TMP/calls")" "check-run.sh lint.rule-health"
t_eq "the stamp has exactly the keys id, at, rc" '["at","id","rc"]' "$(st lint.rule-health 'keys | sort')"
t_eq "...the id" '"lint.rule-health"' "$(st lint.rule-health .id)"
t_eq "...rc 0" 0 "$(st lint.rule-health .rc)"
t_eq "...at is a number between the start and the end of the run" yes "$(jq -r --argjson a "$_before" --argjson b "$_after" '(.at | type == "number") and .at >= $a and .at <= $b | if . then "yes" else "no" end' "$CACHE/manual-runs/lint.rule-health.json")"
t_eq "...a single line, valid JSON, ending in a newline" 1 "$(wc -l < "$CACHE/manual-runs/lint.rule-health.json" | tr -d ' ')"
t_eq "...and no temp file is left behind (written by rename)" "lint.rule-health.json" "$(ls -A "$CACHE/manual-runs")"
echo 3 > "$T_TMP/rc"
run status.fleet-pass; _rc=$?
t_eq "a job that fails exits with its own code" 3 "$_rc"
t_eq "...and the stamp records it" 3 "$(st status.fleet-pass .rc)"
t_has "...running the manual pass of the refresh, not the tick" "$(cat "$T_TMP/calls")" "status-fleet-snapshot-refresh.sh --fleet"
t_has "housekeeping runs without --if-due (the operator asked)" "$( echo 0 > "$T_TMP/rc"; run housekeeping.clean; tail -n 1 "$T_TMP/calls")" "housekeeping-clean.sh --record --live"
run lint.rule-health
t_eq "a second run replaces the stamp, it does not append" 1 "$(grep -c . "$CACHE/manual-runs/lint.rule-health.json")"

t_section "the stamp goes where the readers look: HARBOR_SCOPE_CACHE_DIR, else the config dir's cache"
# the statusline and the UI read the stamp from the cache of the config dir they run under; a stamp under the real home is invisible to a box whose config dir is elsewhere
rm -rf "$CFG/cache" "$CACHE/manual-runs"; echo 0 > "$T_TMP/rc"
( unset HARBOR_SCOPE_CACHE_DIR; CLAUDE_CONFIG_DIR="$CFG" sh "$CFG/bin/check-manual-run.sh" lint.rule-health ) >/dev/null 2>&1
t_eq "with no HARBOR_SCOPE_CACHE_DIR the stamp is under <config dir>/cache" yes "$([ -f "$CFG/cache/manual-runs/lint.rule-health.json" ] && echo yes || echo no)"
t_eq "...and not under the scope cache dir" no "$([ -e "$CACHE/manual-runs" ] && echo yes || echo no)"
run lint.rule-health
t_eq "with HARBOR_SCOPE_CACHE_DIR set it wins" yes "$([ -f "$CACHE/manual-runs/lint.rule-health.json" ] && echo yes || echo no)"

t_section "a job whose script is installed nowhere exits 2 and stamps nothing (nothing ran)"
# a copy of the runner in a directory that holds no scripts, under a config dir with no bin: neither lookup finds ci-queue.sh
mkdir -p "$T_TMP/alone" "$T_TMP/emptycfg"; cp "$RUN" "$T_ROOT/bin/library-log.sh" "$T_TMP/alone/"; rm -rf "$CACHE/manual-runs"
CLAUDE_CONFIG_DIR="$T_TMP/emptycfg" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_TMP/alone/check-manual-run.sh" ci.queue >/dev/null 2>"$T_TMP/err"; _rc=$?
t_eq "exit 2, not 127 (a refusal, as for an unknown id)" 2 "$_rc"
t_eq "nothing was stamped" no "$([ -e "$CACHE/manual-runs" ] && echo yes || echo no)"
t_has "the refusal says nothing ran" "$(cat "$T_TMP/err")" "nothing ran"

t_section "an unknown id exits 2 and stamps nothing"
: > "$T_TMP/calls"; rm -rf "$CACHE/manual-runs"
run no.such.job; _rc=$?
t_eq "exit 2" 2 "$_rc"
t_eq "nothing ran" "" "$(cat "$T_TMP/calls")"
t_eq "nothing was stamped" no "$([ -e "$CACHE/manual-runs" ] && echo yes || echo no)"
t_has "the refusal says what to do" "$(cat "$T_TMP/err")" "--list"
run '../../etc/passwd'; _rc=$?
t_eq "an id that is a path is refused the same way" 2 "$_rc"
run; _rc=$?
t_eq "no id at all exits 2" 2 "$_rc"
run lint.rule-health extra; _rc=$?
t_eq "an extra argument exits 2" 2 "$_rc"
t_eq "...and ran nothing" "" "$(cat "$T_TMP/calls")"
out="$(run --list)"
t_has "--list names a job that never ran" "$out" "never run"
echo 0 > "$T_TMP/rc"; run ci.queue
t_has "--list shows a stamped job's exit" "$(run --list | grep '^ci.queue ')" "exit 0"

t_section "the private layer's jobs: a row of its manual-jobs.tsv runs only a script installed in the config dir (harbor#1630)"
# the installed layout: the runner reads the copy deploy made, bin/manual-jobs-private.tsv beside itself
TAB="$(printf '\t')"
printf '#!/bin/sh\nprintf "%%s\\n" "$0 $*" >> "%s/calls"\nexit "$(cat "%s/rc" 2>/dev/null || echo 0)"\n' "$T_TMP" "$T_TMP" > "$CFG/bin/priv-script.sh"
{ printf '# the private layer: id cadence command why\n'
  printf 'priv.job\t1d\tpriv-script.sh --live x=1\ta private job\n'
  printf 'priv.second\t2h\tpriv-script.sh\tthe second private job\n'
  printf 'ci.queue\t1h\tpriv-script.sh\ta row that shadows a core id\n'
  printf 'bad.path\t1d\t../escape.sh\ta path is not a script name\n'
  printf 'bad.cadence\t0d\tpriv-script.sh\ta cadence of zero\n'
  printf 'bad.columns\t1d\tpriv-script.sh\n'; } > "$CFG/bin/manual-jobs-private.tsv"
rm -rf "$CACHE/manual-runs"; : > "$T_TMP/calls"; echo 0 > "$T_TMP/rc"
run priv.job; _rc=$?
t_eq "a private job runs" 0 "$_rc"
t_has "...its installed script, with the row's arguments" "$(cat "$T_TMP/calls")" "$CFG/bin/priv-script.sh --live x=1"
t_eq "...and is stamped under its id" '"priv.job"' "$(st priv.job .id)"
echo 4 > "$T_TMP/rc"; run priv.second; _rc=$?
t_eq "a private job's exit code is the verb's" 4 "$_rc"
t_eq "...and is stamped" 4 "$(st priv.second .rc)"
echo 0 > "$T_TMP/rc"
out="$(run --list)"
t_has "--list names a private job, marked" "$(printf '%s\n' "$out" | grep '^priv.job ')" "(private layer)"
t_has "...with its last run, from the stamp" "$(printf '%s\n' "$out" | grep '^priv.job ')" "exit 0"
t_has "...a failed one shows its exit" "$(printf '%s\n' "$out" | grep '^priv.second ')" "exit 4"
t_has "...and core's jobs are still there" "$out" "ci.queue"
t_eq "...a shadowing row is listed once, as core's" 1 "$(printf '%s\n' "$out" | grep -c '^ci.queue ')"
t_eq "...a refused row is not listed" 0 "$(printf '%s\n' "$out" | grep -c '^bad\.')"

t_section "a private id that shadows a core id is refused, and core's row runs"
: > "$T_TMP/calls"; run ci.queue; _rc=$?
t_eq "the core job runs" 0 "$_rc"
t_has "...core's script" "$(cat "$T_TMP/calls")" "ci-queue.sh"
t_hasnt "...never the private row's" "$(cat "$T_TMP/calls")" "priv-script.sh"
t_has "...and the refusal is said" "$(cat "$T_TMP/err")" "ci.queue is a core manual job"

t_section "a private row that does not parse is dropped and said, every run"
: > "$T_TMP/calls"; run bad.path; _rc=$?
t_eq "a row with a path for a script is no job: exit 2" 2 "$_rc"
t_eq "...nothing ran" "" "$(cat "$T_TMP/calls")"
t_has "...and the row is named" "$(cat "$T_TMP/err")" "line 5"
run bad.cadence; _rc=$?
t_eq "a zero cadence is no job either" 2 "$_rc"
run priv.job >/dev/null; _e="$(cat "$T_TMP/err")"
t_has "a good private job still runs, and the bad rows are still said (path)" "$_e" "bare script name"
t_has "...(cadence)" "$_e" "the cadence is <N>h or <N>d, not 0d"
t_has "...(columns)" "$_e" "wants 4 tab-separated columns"
run lint.rule-health >/dev/null; _e="$(cat "$T_TMP/err")"
t_has "a CORE job run says it too" "$_e" "private manual-jobs.tsv"

t_section "the validator: --private-rows judges each shape"
pv() { printf '%s\n' "$1" > "$T_TMP/pv.tsv"; sh "$RUN" --private-rows --file "$T_TMP/pv.tsv" 2>/dev/null | cut -f1; }
t_eq "a good row" ok "$(pv 'a.b-c_1	3h	x.sh --live --n=2 -v a,b	why')"
t_eq "a comment and a blank line are free" "" "$(printf '# c\n\n' > "$T_TMP/pv.tsv"; sh "$RUN" --private-rows --file "$T_TMP/pv.tsv")"
t_eq "an id with a slash" bad "$(pv 'a/b	1d	x.sh	why')"
t_eq "an id that starts with a dash" bad "$(pv '-a	1d	x.sh	why')"
t_eq "a cadence in minutes" bad "$(pv 'a	5m	x.sh	why')"
t_eq "a script with a path" bad "$(pv 'a	1d	/bin/x.sh	why')"
t_eq "a script in the layer's own tree" bad "$(pv 'a	1d	bin/x.sh	why')"
t_eq "a glob in an argument" bad "$(pv 'a	1d	x.sh *	why')"
t_eq "a quote in an argument" bad "$(pv "a	1d	x.sh 'a b'	why")"
t_eq "a shell metacharacter in an argument" bad "$(pv 'a	1d	x.sh ;rm	why')"
t_eq "two spaces make an empty argument" bad "$(pv 'a	1d	x.sh  a	why')"
t_eq "an empty why" bad "$(pv 'a	1d	x.sh	')"
t_eq "a fifth column" bad "$(pv 'a	1d	x.sh	why	extra')"
t_eq "a core id" bad "$(pv 'status.usage	1d	x.sh	why')"
t_eq "an id twice: the first stands, the second is refused" "ok bad" "$(printf 'a\t1d\tx.sh\tw\na\t1d\ty.sh\tw\n' > "$T_TMP/pv.tsv"; sh "$RUN" --private-rows --file "$T_TMP/pv.tsv" 2>/dev/null | cut -f1 | paste -sd' ' -)"
t_eq "a directory for the file is said, not read as none" bad "$(mkdir -p "$T_TMP/pvd"; sh "$RUN" --private-rows --file "$T_TMP/pvd" 2>/dev/null | cut -f1)"
t_eq "a file that is not there is nothing, silently" "" "$(sh "$RUN" --private-rows --file "$T_TMP/pv.none" 2>&1)"

t_section "a private job's script is installed in the config dir, never beside the runner, never in the layer"
# the runner's own directory holds the script and the table; the config dir has no bin: nothing but the config dir's bin may supply a private job's script
rm -rf "$T_TMP/co2" "$T_TMP/emptycfg2" "$CACHE/manual-runs"; mkdir -p "$T_TMP/co2" "$T_TMP/emptycfg2"
cp "$RUN" "$T_ROOT/bin/library-log.sh" "$T_TMP/co2/"
printf '#!/bin/sh\necho ran >> "%s/calls"\n' "$T_TMP" > "$T_TMP/co2/only-beside.sh"
printf 'priv.beside\t1d\tonly-beside.sh\tits script is beside the runner, not installed\n' > "$T_TMP/co2/manual-jobs-private.tsv"
: > "$T_TMP/calls"
CLAUDE_CONFIG_DIR="$T_TMP/emptycfg2" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_TMP/co2/check-manual-run.sh" priv.beside >/dev/null 2>"$T_TMP/err"; _rc=$?
t_eq "exit 2: a refusal" 2 "$_rc"
t_eq "...nothing ran" "" "$(cat "$T_TMP/calls")"
t_eq "...nothing was stamped" no "$([ -e "$CACHE/manual-runs" ] && echo yes || echo no)"
t_has "...and it says why" "$(cat "$T_TMP/err")" "a private job runs only an installed script"

t_section "the installed runner reads the installed copy and never the live layer"
rm -rf "$T_TMP/live" "$CACHE/manual-runs"; mkdir -p "$T_TMP/live"
printf 'live.job\t1d\tpriv-script.sh\ta row only the live checkout has\n' > "$T_TMP/live/manual-jobs.tsv"
: > "$T_TMP/calls"
CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$CFG/bin/check-manual-run.sh" live.job >/dev/null 2>&1; _rc=$?
t_eq "a row only the live checkout has is an unknown job: exit 2" 2 "$_rc"
t_eq "...and nothing ran" "" "$(cat "$T_TMP/calls")"
t_eq "...and --list does not show it" 0 "$(CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$CFG/bin/check-manual-run.sh" --list 2>/dev/null | grep -c live.job)"
# harbor itself runs from a checkout: a checkout run takes the config dir's installed copy when there is one, so the live layer cannot add a job after a deploy
rm -rf "$T_TMP/co/bin" "$T_TMP/co/contracts"; mkdir -p "$T_TMP/co/bin" "$T_TMP/co/contracts"; cp "$RUN" "$T_ROOT/bin/library-log.sh" "$T_TMP/co/bin/"; : > "$T_TMP/co/contracts/manual-jobs.tsv"
: > "$T_TMP/calls"
CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$T_TMP/co/bin/check-manual-run.sh" live.job >/dev/null 2>&1; _rc=$?
t_eq "a checkout run with an installed copy ignores a row only the live layer has: exit 2" 2 "$_rc"
t_eq "...and nothing ran" "" "$(cat "$T_TMP/calls")"
t_has "...while the installed copy's rows resolve" "$(CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$T_TMP/co/bin/check-manual-run.sh" --list 2>/dev/null)" "priv.second"
mv "$CFG/bin/manual-jobs-private.tsv" "$T_TMP/installed-copy.tsv"
# a checkout with no installed copy is the one place the live layer is read
rm -rf "$T_TMP/co/bin" "$T_TMP/co/contracts"; mkdir -p "$T_TMP/co/bin" "$T_TMP/co/contracts"; cp "$RUN" "$T_ROOT/bin/library-log.sh" "$T_TMP/co/bin/"; : > "$T_TMP/co/contracts/manual-jobs.tsv"
CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$T_TMP/co/bin/check-manual-run.sh" live.job >/dev/null 2>&1; _rc=$?
t_eq "a checkout run reads the live layer: the row runs" 0 "$_rc"
t_has "...its script from the config dir's bin" "$(cat "$T_TMP/calls")" "$CFG/bin/priv-script.sh"
t_has "...and --list shows it" "$(CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$T_TMP/co/bin/check-manual-run.sh" --list 2>/dev/null)" "live.job"
rm -rf "$T_TMP/live"
CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_SCOPE_PRIVATE="$T_TMP/live" sh "$T_TMP/co/bin/check-manual-run.sh" --list >"$T_TMP/out" 2>"$T_TMP/err"; _rc=$?
t_eq "a layer with no manual-jobs.tsv is no private jobs: exit 0" 0 "$_rc"
t_eq "...said nowhere" "" "$(cat "$T_TMP/err")"
rm -f "$CFG/bin/manual-jobs-private.tsv"
run lint.rule-health >/dev/null
t_eq "no installed copy is no private jobs, said nowhere" "" "$(grep -i 'private' "$T_TMP/err")"

t_section "the dispatcher: harbor run is a verb, and its unknown-id refusal is exit 2"
HARBOR_SCOPE_CACHE_DIR="$CACHE" CLAUDE_CONFIG_DIR="$CFG" sh "$T_ROOT/bin/harbor" run no.such.job >/dev/null 2>&1; _rc=$?
t_eq "harbor run <unknown> exits 2" 2 "$_rc"
t_has "harbor help lists the verb" "$(sh "$T_ROOT/bin/harbor" help 2>&1)" "run "

t_section "the snapshot refresh no longer calls a manual job"
# comments stripped: the header names the steps that left
_code="$(grep -v '^[[:space:]]*#' "$T_ROOT/bin/status-fleet-snapshot-refresh.sh")"
for s in housekeeping-clean ci-queue ci-main-tip-verdict status-obligations ci-github-plan status-fleet-watch; do
  t_hasnt "the refresh does not call $s" "$_code" "$s"
done
# ci-runners.sh and ci-runner-switch.sh stay, each in its one cheap form (the cases are in manual.test.sh): the standby `tick`, the per-org `--org`
t_eq "ci-runners.sh is called only as tick" 'ci-runners.sh" tick' "$(printf '%s\n' "$_code" | grep -o 'ci-runners\.sh" [a-z-][a-z-]*' | sort -u)"
t_eq "ci-runner-switch.sh is called only as --org" 'ci-runner-switch.sh" --org' "$(printf '%s\n' "$_code" | grep -o 'ci-runner-switch\.sh" [a-z-][a-z-]*' | sort -u)"
t_done
