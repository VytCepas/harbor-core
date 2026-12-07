#!/usr/bin/env sh
# manual.test.sh (harbor#1437) — status-fleet-snapshot-refresh.sh after the operator's decision of 2026-12-05: its automatic tick runs only the cheap steps
# (renew-check, disk, the loaded-job count); every step that measured over 1 CPU-second or 64 MB, or fans out over the fleet, is a
# manual job, and the fleet snapshot with the guard counts is the manual `--fleet` pass. Every sibling script is a stub that records
# that it ran, so the suite sees exactly which steps a tick reaches: none of the manual ones, and never the orchestrator.
. "$(dirname "$0")/../../lib/core.sh"; t_init
W="$T_TMP/w"; mkdir -p "$W/bin" "$W/cfg" "$W/cache"
cp "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/status-fleet-snapshot-refresh.sh" "$W/bin/"
CHEAP="drift-renew-check.sh status-disk.sh audit-collector-check.sh"
MANUAL="housekeeping-clean.sh ci-queue.sh ci-main-tip-verdict.sh status-obligations.sh ci-github-plan.sh ci-runner-switch.sh ci-runners.sh status-fleet-watch.sh"
for s in $CHEAP $MANUAL ci-governor.sh; do
  printf '#!/bin/sh\necho "%s $*" >> "%s/calls"\n' "$s" "$W" > "$W/bin/$s"
done
printf '#!/bin/sh\necho "admission-observe-report.sh $*" >> "%s/calls"\nprintf "{\\"verdicts\\":{\\"block\\":2,\\"override\\":1}}"\n' "$W" > "$W/bin/admission-observe-report.sh"
printf '#!/bin/sh\necho "orchestrator $*" >> "%s/calls"\nprintf "[{\\"id\\":1}]"\n' "$W" > "$W/orch"; chmod +x "$W/orch"
printf 'fleet: []\n' > "$W/fleet.yaml"
printf '#!/bin/sh\n[ ! -f "%s/docker.down" ]\n' "$W" > "$W/docker"; chmod +x "$W/docker"   # docker answers unless docker.down exists
run() { # <args...>
  rm -f "$W/calls"
  CLAUDE_CONFIG_DIR="$W/cfg" HARBOR_SCOPE_CACHE_DIR="$W/cache" HARBOR_SCOPE_FLEET_CONTROLLER_BIN="$W/orch" HARBOR_SCOPE_FLEET_FILE="$W/fleet.yaml" \
    HARBOR_CI_GOVERNOR_ADMITTED=1 HARBOR_CI_DOCKER="$W/docker" sh "$W/bin/status-fleet-snapshot-refresh.sh" "$@" >/dev/null 2>&1
  _rc=$?; [ -f "$W/calls" ] || : > "$W/calls"; return $_rc
}
ran() { grep -c "^$1 " "$W/calls"; }

t_section "the automatic tick (no flag) runs only the cheap steps"
run; _rc=$?
t_eq "it exits 0" 0 "$_rc"
for s in $CHEAP; do t_eq "it ran $s" 1 "$(ran "$s")"; done
for s in $MANUAL; do t_eq "it did not run $s" 0 "$(ran "$s")"; done
t_eq "it did not read the guard ledger" 0 "$(ran admission-observe-report.sh)"
t_eq "it did not call the fleet controller" 0 "$(ran orchestrator)"
t_eq "it wrote no fleet snapshot and no guard counts" "no no" "$([ -e "$W/cache/fleet-snapshot.json" ] && echo yes || echo no) $([ -e "$W/cache/guard-decisions.json" ] && echo yes || echo no)"

t_section "--fleet is the manual pass: the snapshot and the guard counts, none of the other manual jobs"
run --fleet; _rc=$?
t_eq "it exits 0" 0 "$_rc"
t_eq "it asked the controller for the snapshot, once" 1 "$(ran orchestrator)"
t_has "...with --fleet and --json" "$(grep '^orchestrator ' "$W/calls")" "snapshot --fleet $W/fleet.yaml --json"
t_eq "it wrote the snapshot" '[{"id":1}]' "$(cat "$W/cache/fleet-snapshot.json" 2>/dev/null)"
t_eq "it read the guard ledger once" 1 "$(ran admission-observe-report.sh)"
t_eq "...and wrote its counts" '{"blocks":2,"overrides":1}' "$(jq -c . "$W/cache/guard-decisions.json" 2>/dev/null)"
for s in $MANUAL; do t_eq "it did not run $s" 0 "$(ran "$s")"; done
t_eq "the governor was not asked to defer a manual pass" 0 "$(ran ci-governor.sh)"
t_eq "a manual pass with a controller that fails exits 1 and keeps the previous cache" "1 [{\"id\":1}]" \
  "$(printf '#!/bin/sh\nexit 1\n' > "$W/orch"; run --fleet; echo "$? $(cat "$W/cache/fleet-snapshot.json")")"

t_section "ci-runners.sh runs in the tick only while the runners are off (the stamp), and only as tick"
printf '#!/bin/sh\nprintf "[{\\"id\\":1}]"\n' > "$W/orch"
run; t_eq "no stamp: ci-runners.sh was not forked" 0 "$(ran ci-runners.sh)"
: > "$W/cache/ci-runners-off.stamp"
run; _rc=$?
t_eq "stamp present: the tick exits 0" 0 "$_rc"
t_eq "...and ci-runners.sh ran once" 1 "$(ran ci-runners.sh)"
t_has "...as tick" "$(grep '^ci-runners.sh ' "$W/calls")" "ci-runners.sh tick"
run --fleet; t_eq "the manual pass runs the cheap steps too, so it runs it once" 1 "$(ran ci-runners.sh)"
rm -f "$W/cache/ci-runners-off.stamp"

t_section "ci-runners.sh also runs when docker does not answer and there is no stamp (on demand, 2026-12-07), unless auto-up is off"
: > "$W/docker.down"; run
t_eq "no stamp, docker silent: ci-runners.sh tick ran once" 1 "$(ran ci-runners.sh)"
printf 'idle-down 30\nauto-up 0\n' > "$W/cfg/.harbor-ci-runners"; run
t_eq "auto-up 0: the old rule, not forked" 0 "$(ran ci-runners.sh)"
rm -f "$W/cfg/.harbor-ci-runners" "$W/docker.down"; run
t_eq "docker answering, no stamp: not forked" 0 "$(ran ci-runners.sh)"

t_section "the per-org verdict stays in the tick: one ci-runner-switch.sh --org ORG a valid org line, never bare"
printf '# comment\norg Alpha-Org\norg Beta 3000\norg bad;name\nrepo Gamma\n' > "$W/cfg/.harbor-ci-runners"
run; _rc=$?
t_eq "it exits 0" 0 "$_rc"
t_eq "ci-runner-switch.sh ran twice" 2 "$(ran ci-runner-switch.sh)"
t_has "...for the first org" "$(cat "$W/calls")" "ci-runner-switch.sh --org Alpha-Org"
t_has "...for the second, the cap on the line not passed on" "$(cat "$W/calls")" "ci-runner-switch.sh --org Beta"
t_eq "...and every call is --org with a valid name (never bare, never the malformed or non-org line)" 0 \
  "$(awk '$1 == "ci-runner-switch.sh" && !($2 == "--org" && NF == 3 && ($3 == "Alpha-Org" || $3 == "Beta")) { n++ } END { print n + 0 }' "$W/calls")"
rm -f "$W/cfg/.harbor-ci-runners"; run
t_eq "with no org line it does not run at all" 0 "$(ran ci-runner-switch.sh)"

t_section "a held single-flight lock: the tick is answered (0), a manual pass that did nothing is not (75)"
sleep 30 & _hold=$!
printf '%s\n' "$_hold" > "$W/cache/fleet-snapshot-refresh.lock"
run; _rc=$?
t_eq "the tick exits 0 and did nothing" "0 0" "$_rc $(wc -l < "$W/calls" | tr -d ' ')"
run --fleet; _rc=$?
t_eq "--fleet exits 75, so harbor run does not stamp it as done" 75 "$_rc"
t_eq "...and did nothing" 0 "$(wc -l < "$W/calls" | tr -d ' ')"
kill "$_hold" 2>/dev/null; wait "$_hold" 2>/dev/null
run --fleet; _rc=$?
t_eq "the holder gone (a stale lock), --fleet runs and exits 0" 0 "$_rc"
t_eq "...and the lock is released" no "$([ -e "$W/cache/fleet-snapshot-refresh.lock" ] && echo yes || echo no)"
printf '#!/bin/sh\nexit 0\n' > "$W/orch"

t_section "an unknown flag is refused before anything runs"
run --everything; _rc=$?
t_eq "exit 2" 2 "$_rc"
t_eq "nothing ran" "" "$(cat "$W/calls")"

t_section "red-proof: a tick that calls a manual step again is caught"
# put one manual step back into the tick, as an old merge would: the same assertions go red
sed 's#^if \[ -f "\$SRC_DIR/status-disk.sh" \]; then#sh "$SRC_DIR/status-fleet-watch.sh" --if-due >/dev/null 2>\&1 || true\nif [ -f "$SRC_DIR/status-disk.sh" ]; then#' \
  "$W/bin/status-fleet-snapshot-refresh.sh" > "$W/bin/mutant.sh" && t_pass || t_fail "the mutation did not apply"
cp "$W/bin/status-fleet-snapshot-refresh.sh" "$W/bin/real.sh"; cp "$W/bin/mutant.sh" "$W/bin/status-fleet-snapshot-refresh.sh"
printf '#!/bin/sh\nexit 0\n' > "$W/orch"
run
t_eq "with the old call back, the tick reaches the watch (so the assertion above would have failed)" 1 "$(ran status-fleet-watch.sh)"
cp "$W/bin/real.sh" "$W/bin/status-fleet-snapshot-refresh.sh"
run
t_eq "restored, it does not" 0 "$(ran status-fleet-watch.sh)"
t_red check.fleet-pass check.fleet-snapshot   # the mutant above is the planted defect
t_done
