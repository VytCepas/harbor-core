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
