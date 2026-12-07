#!/usr/bin/env sh
# due.test.sh — bin/status-due.sh, `harbor due`: which manual jobs are due, most overdue first, with the exact command.
# The registry is a fixture (tests/status/due/fixtures/manual-jobs.tsv: fleet-watch 2d, usage-aggregate 12h, weekly-standards 7d), the
# stamps are written per case under a temp cache, and the clock is pinned. Nothing under the real ~/.claude is read.
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/status-due.sh"
FIX="$T_ROOT/tests/status/due/fixtures/manual-jobs.tsv"
NOW=1785600000
CACHE="$T_TMP/cache"; RUNS="$CACHE/manual-runs"
fresh() { rm -rf "$RUNS"; mkdir -p "$RUNS"; }
stamp() { printf '{"id":"%s","at":%s,"rc":%s}\n' "$1" "$2" "$3" > "$RUNS/$1.json"; }   # <id> <epoch> <rc>
due() { HARBOR_STATUS_DUE_REGISTRY="${REG:-$FIX}" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$TOOL" "$@" 2>&1; }
ids() { due --json | jq -r '[.[].id] | join(" ")'; }
state0() { due --json | jq -r '.[0].state'; }
nofile() { HARBOR_TEST_NOW="$NOW" HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL" "$@" 2>&1; }
nofilej() { HARBOR_TEST_NOW="$NOW" HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL" --json 2>/dev/null; }   # stdout alone

t_section "nothing due prints one short line"
fresh; stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 3600)) 0
t_eq "all three ran inside their cadence: one line" "nothing due" "$(due)"
t_eq "--json is an empty array" "[]" "$(due --json | jq -c .)"
stamp fleet-watch $((NOW - 172800 + 1)) 0
t_eq "a stamp one second short of its cadence is not due" "nothing due" "$(due)"
stamp fleet-watch $((NOW - 172800)) 0
t_eq "exactly at its cadence it is due" "fleet-watch" "$(ids)"

t_section "no stamp is never run, and it leads"
fresh
O="$(due)"
t_has "the count line" "$O" "3 manual jobs due, most overdue first"
t_has "never run" "$O" "never run"
t_has "the exact command is there" "$O" "run: harbor run fleet-watch"
t_has "the why rides on the command line" "$O" "harbor run fleet-watch    # lint the fleet"
t_eq "never-run jobs keep registry order" "fleet-watch usage-aggregate weekly-standards" "$(ids)"

printf 'zebra\t1d\tharbor run zebra\tz\nalpha\t1d\tharbor run alpha\ta\n' > "$T_TMP/order.tsv"
REG="$T_TMP/order.tsv"
t_eq "ties keep registry order, not alphabetical" "zebra alpha" "$(ids)"
i=1; : > "$T_TMP/many.tsv"; while [ "$i" -le 11 ]; do printf 'zj%s\t1d\tharbor run zj%s\tw\n' "$i" "$i" >> "$T_TMP/many.tsv"; i=$((i + 1)); done
REG="$T_TMP/many.tsv"
t_eq "eleven never-run jobs stay in registry order (line 10 after line 9, not after line 1)" "zj1 zj2 zj3 zj4 zj5 zj6 zj7 zj8 zj9 zj10 zj11" "$(ids)"
REG=""

t_section "overdue: how long, last result, order"
fresh; stamp fleet-watch $((NOW - 5 * 86400)) 0; stamp usage-aggregate $((NOW - 20 * 3600)) 0; stamp weekly-standards $((NOW - 86400)) 0
O="$(due)"
t_has "fleet-watch ran 5d ago on a 2d cadence: overdue 3d" "$O" "fleet-watch            overdue 3d"
t_has "usage-aggregate ran 20h ago on 12h: overdue 8h" "$O" "usage-aggregate        overdue 8h"
t_has "the last result is named" "$O" "last: ok 5d ago"
t_hasnt "weekly-standards (1d of 7d) is not listed" "$O" "weekly-standards"
t_eq "most overdue first" "fleet-watch usage-aggregate" "$(ids)"
stamp usage-aggregate $((NOW - 12 * 3600 - 10 * 86400)) 0
t_eq "order follows seconds overdue, not the registry" "usage-aggregate fleet-watch" "$(ids)"

t_section "a failed run is due at once and says so"
fresh; stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 2 * 3600)) 3
O="$(due)"
t_has "failed with its exit code and age" "$O" "last: failed (exit 3) 2h ago"
t_has "shown as failed, counted from the failure" "$O" "weekly-standards       failed 2h ago"
t_eq "only the failed one" "weekly-standards" "$(ids)"
t_eq "--json carries rc, state and age" '["failed",3,7200]' "$(due --json | jq -c '[.[0].state, .[0].last_rc, .[0].overdue_s]')"
rm -f "$RUNS/fleet-watch.json"
t_eq "a failed run sorts after a never-run job" "fleet-watch weekly-standards" "$(ids)"

t_section "rc 1 is a run that reported something (check-run.sh exits 1 for findings), not a failure"
fresh; stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 2 * 3600)) 1
O="$(due)"
t_has "shown as exit 1, with its age" "$O" "weekly-standards       exit 1 2h ago"
t_has "last result says exit 1, not failed" "$O" "last: exit 1 2h ago"
t_hasnt "never the word failed" "$O" "failed"
t_eq "still due at once" "weekly-standards" "$(ids)"
t_eq "--json: state exit, rc 1" '["exit",1,7200]' "$(due --json | jq -c '[.[0].state, .[0].last_rc, .[0].overdue_s]')"
for r in 2 126 127 -1; do
  stamp weekly-standards $((NOW - 2 * 3600)) "$r"
  t_eq "rc $r cannot be a finding: failed" "failed" "$(state0)"
done

t_section "--json is a stable shape"
fresh; stamp usage-aggregate $((NOW - 20 * 3600)) 0; stamp weekly-standards $((NOW - 3600)) 1
t_eq "the keys, in order" "id command why cadence state due last overdue_s last_at last_rc" "$(due --json | jq -r '.[0] | keys_unsorted | join(" ")')"
t_eq "a never-run row: nulls for the unknown" '{"id":"fleet-watch","command":"harbor run fleet-watch","why":"lint the fleet","cadence":"2d","state":"never","due":"never run","last":"no run yet","overdue_s":null,"last_at":null,"last_rc":null}' "$(due --json | jq -c '.[0]')"
t_eq "an overdue row" '{"id":"usage-aggregate","command":"harbor run usage-aggregate","why":"aggregate usage","cadence":"12h","state":"overdue","due":"overdue 8h","last":"ok 20h ago","overdue_s":28800,"last_at":1785528000,"last_rc":0}' "$(due --json | jq -c '.[1]')"
t_eq "json and text list the same jobs in the same order" "$(due --json | jq -r '.[].id' | tr '\n' ' ')" "$(due | sed -n 's/^  \([a-z][a-z-]*\) .*/\1/p' | tr '\n' ' ')"

t_section "a stamp that does not parse is listed as unreadable, not trusted"
fresh; stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 3600)) 0
printf 'not json at all' > "$RUNS/fleet-watch.json"
t_eq "garbage is due" "fleet-watch" "$(ids)"
t_has "and says why" "$(due)" "stamp unreadable"
t_eq "state is unreadable in json" "unreadable" "$(state0)"
for bad in '{"id":"fleet-watch","at":"x","rc":0}' '{"id":"other","at":1785596400,"rc":0}' '{"id":"fleet-watch","at":1785596400}' '{"id":"fleet-watch","at":1785596400,"rc":"1"}' '' '{"id":"fleet-watch","at":99999999999999,"rc":0}' "{\"id\":\"fleet-watch\",\"at\":$((NOW + 500)),\"rc\":0}" '{"id":"fleet-watch","at":17856'; do
  printf '%s\n' "$bad" > "$RUNS/fleet-watch.json"
  t_eq "unreadable: $bad" "unreadable" "$(state0)"
done
printf '{ "id" : "fleet-watch", "at" : %s, "rc" : 0 }\n' $((NOW - 3600)) > "$RUNS/fleet-watch.json"
t_eq "a pretty-printed stamp still reads" "nothing due" "$(due)"
rm -f "$RUNS/fleet-watch.json"; mkdir "$RUNS/fleet-watch.json"
t_eq "a stamp that is a directory is unreadable, not a crash" "unreadable" "$(state0)"
rmdir "$RUNS/fleet-watch.json"

t_section "the registry may be missing or damaged: nothing, never an error"
fresh
t_has "a registry that does not exist says so, never nothing due" "$(nofile)" "registry unreadable: $T_TMP/none.tsv is missing or unreadable"
t_hasnt "...and does not claim a clean box" "$(nofile)" "nothing due"
t_eq "...json carries the signal as its first row" "registry-unreadable" "$(nofilej | jq -r '.[0].state')"
t_eq "...with the path in why" "$T_TMP/none.tsv is missing or unreadable" "$(nofilej | jq -r '.[0].why')"
t_exit "...and exit 3, in text and json" 3 env HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL"
t_exit "...json too" 3 env HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL" --json
: > "$T_TMP/empty.tsv"
mkdir -p "$T_TMP/regdir.tsv"
t_has "a directory where the registry should be" "$(HARBOR_STATUS_DUE_REGISTRY="$T_TMP/regdir.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL" 2>&1)" "registry unreadable"
: > "$T_TMP/unread.tsv"; chmod 000 "$T_TMP/unread.tsv"
if [ -r "$T_TMP/unread.tsv" ]; then : # root reads anything: this case cannot be set up here
else t_has "a registry that exists but cannot be read" "$(HARBOR_STATUS_DUE_REGISTRY="$T_TMP/unread.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL" 2>&1)" "registry unreadable"; fi
mkdir -p "$T_TMP/inst"; cp "$TOOL" "$T_TMP/inst/status-due.sh"; cp "$T_ROOT/bin/library-log.sh" "$T_TMP/inst/library-log.sh"
t_has "no env and no registry beside the script: unreadable, naming where it looked" "$(HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_TMP/inst/status-due.sh" 2>&1)" "registry unreadable: no manual-jobs.tsv found beside this script"
cp "$FIX" "$T_TMP/inst/manual-jobs.tsv"
t_eq "the installed copy beside the script is found" "fleet-watch usage-aggregate weekly-standards" "$(fresh; HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW=$NOW sh "$T_TMP/inst/status-due.sh" --json | jq -r '[.[].id] | join(" ")')"
t_eq "...and then it is exit 0" 0 "$(HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW=$NOW sh "$T_TMP/inst/status-due.sh" >/dev/null 2>&1; echo $?)"
t_has "an unreadable registry does not hide the runners suggestion" "yes" "$(printf '{"at":%s,"unread":false,"suggest":"up","text":"x"}\n' $((NOW - 60)) > "$CACHE/ci-runners-suggest.json"; nofilej | jq -r '[.[].state] | if . == ["registry-unreadable","suggest"] then "yes" else "no" end'; rm -f "$CACHE/ci-runners-suggest.json")"
printf '# header\n\nbroken line with no tabs\nbadcad\t7x\tharbor run badcad\twhy\nzero\t0d\tharbor run zero\twhy\nneg\t-1d\tharbor run neg\twhy\nbad id\t1d\tharbor run x\twhy\nok-job\t1d\tharbor run ok-job\tsurvives\n' > "$T_TMP/damaged.tsv"
REG="$T_TMP/damaged.tsv"
t_eq "damaged rows are skipped, the good row survives" "ok-job" "$(ids)"
t_exit "a damaged registry is not an error" 0 env HARBOR_STATUS_DUE_REGISTRY="$T_TMP/damaged.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$TOOL"
printf 'last-row-no-newline\t1d\tharbor run last-row-no-newline\tx' > "$T_TMP/nonl.tsv"
REG="$T_TMP/nonl.tsv"
t_eq "a last line with no newline is read" "last-row-no-newline" "$(ids)"
printf 'solo\t1d\t\t\n' > "$T_TMP/nocmd.tsv"
REG="$T_TMP/nocmd.tsv"
t_eq "an empty command column falls back to harbor run <id>" "harbor run solo" "$(due --json | jq -r '.[0].command')"
REG=""

t_section "the runners suggestion is one extra row, state suggest"
SUGF="$CACHE/ci-runners-suggest.json"
sug() { printf '{"at":%s,"state":"off","off_since":null,"unread":%s,"waiting":null,"suggest":"%s","command":"harbor runners up --apply","text":"2 CI job(s) wait: a b"}\n' "$1" "$2" "$3" > "$SUGF"; }
fresh; stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 3600)) 0
sug $((NOW - 60)) false up
O="$(due)"
t_has "nothing due, then the suggestion" "$O" "nothing due"
t_has "the suggestion row names its command" "$O" "run: harbor runners up --apply    # 2 CI job(s) wait: a b"
t_eq "--json carries it" '{"id":"runners-up","command":"harbor runners up --apply","why":"2 CI job(s) wait: a b","cadence":null,"state":"suggest","due":"suggested","last":"n/a","overdue_s":null,"last_at":null,"last_rc":null}' "$(due --json | jq -c '.[0]')"
sug $((NOW - 60)) false down
t_eq "a down suggestion (removed, harbor#1630) adds nothing" "" "$(due --json | jq -r '.[0].id // ""')"
sug $((NOW - 60)) false up
rm -f "$RUNS/fleet-watch.json"
t_eq "jobs come first, the suggestion last" "fleet-watch runners-up" "$(ids)"
t_has "the count line counts jobs only" "$(due)" "1 manual job due, most overdue first"
sug $((NOW - 901)) false up
t_eq "a stale file adds nothing" "fleet-watch" "$(ids)"
sug $((NOW - 60)) true up
t_eq "an unread file adds nothing" "fleet-watch" "$(ids)"
sug $((NOW + 60)) false up
t_eq "a file from the future adds nothing" "fleet-watch" "$(ids)"
printf 'garbage' > "$SUGF"
t_eq "a damaged file adds nothing and is no error" "fleet-watch" "$(ids)"
printf '{"at":%s,"unread":false,"suggest":"up","text":"a\\tb\\nc"}\n' $((NOW - 60)) > "$SUGF"
t_eq "tab and newline in the text cannot break the row" "a b c" "$(due --json | jq -r '.[-1].why')"
printf '{"at":%s,"unread":false,"suggest":"up","command":"rm -rf /"}\n' $((NOW - 60)) > "$SUGF"
t_eq "the command is spelled from the verb, never taken from the file" "harbor runners up --apply" "$(due --json | jq -r '.[-1].command')"
rm -f "$SUGF"

t_section "the private layer's manual jobs are listed beside core's (harbor#1630)"
# the installed layout: status-due.sh, the runner that judges the rows, core's registry and the private copy deploy made, all in one bin/
IB="$T_TMP/inst/bin"; mkdir -p "$IB"
cp "$TOOL" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/check-manual-run.sh" "$IB/"; cp "$FIX" "$IB/manual-jobs.tsv"
printf '# private\ncu-doctor\t1d\tcu-doctor-run.sh\tnot measured\nweekly-private\t7d\tpriv.sh --live\tweekly\n' > "$IB/manual-jobs-private.tsv"
idue() { HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$IB/status-due.sh" "$@" 2>&1; }
ijson() { HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$IB/status-due.sh" --json 2>/dev/null; }   # stdout alone
iids() { ijson | jq -r '[.[].id] | join(" ")'; }
fresh
t_eq "a private job with no stamp is never run, after core's rows" "fleet-watch usage-aggregate weekly-standards cu-doctor weekly-private" "$(iids)"
O="$(idue)"
t_has "the count includes it" "$O" "5 manual jobs due, most overdue first"
t_has "its command is spelled from the verb, whatever the script is" "$O" "run: harbor run cu-doctor    # not measured"
t_eq "--json carries id, cadence and state" '{"id":"cu-doctor","cadence":"1d","state":"never","command":"harbor run cu-doctor"}' "$(ijson | jq -c '.[] | select(.id == "cu-doctor") | {id, cadence, state, command}')"
stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 3600)) 0; stamp cu-doctor $((NOW - 3600)) 0; stamp weekly-private $((NOW - 3600)) 0
t_eq "stamped inside its cadence it is not due" "nothing due" "$(idue)"
stamp cu-doctor $((NOW - 86400 - 7200)) 0
t_has "past its cadence it is overdue by the difference" "$(idue)" "cu-doctor              overdue 2h"
stamp cu-doctor $((NOW - 600)) 3
t_has "a failed run is failed, as for a core job" "$(idue)" "cu-doctor              failed 10m ago"
t_eq "the private layer's stamp is the same cache/manual-runs/<id>.json" 3 "$(jq -r .rc "$RUNS/cu-doctor.json")"

t_section "a private row core refuses is not listed, and it is said out loud"
printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\nstatus.usage\t1d\tpriv.sh\ta core id\nbad.path\t1d\t../x.sh\ta path\n' > "$IB/manual-jobs-private.tsv"
fresh
O="$(idue)"; _rc=0; idue >/dev/null || _rc=$?
t_has "the shadowing row is named" "$O" "status.usage is a core manual job"
t_has "...and the path row" "$O" "bare script name"
t_has "...under the private file's name" "$O" "registry unreadable: private manual-jobs.tsv: line 2"
t_eq "the exit is the registry-unreadable exit, 3" 3 "$_rc"
t_eq "the good private row and core's are still listed" "fleet-watch usage-aggregate weekly-standards cu-doctor" "$(ijson | jq -r '[.[] | select(.state != "registry-unreadable") | .id] | join(" ")')"
t_eq "--json leads with a registry-unreadable row" registry-unreadable "$(ijson | jq -r '.[0].state')"
t_eq "core's own id is listed once (the refused row is not a second row)" 0 "$(ijson | jq -r '[.[] | select(.id == "status.usage")] | length')"

t_section "no private file is no private jobs, said nowhere"
rm -f "$IB/manual-jobs-private.tsv"; fresh
t_eq "exactly core's rows" "fleet-watch usage-aggregate weekly-standards" "$(iids)"
_rc=0; idue >/dev/null || _rc=$?
t_eq "exit 0" 0 "$_rc"
t_hasnt "nothing about the private layer" "$(idue)" "private"

t_section "HARBOR_STATUS_DUE_REGISTRY names the only registry read"
printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\n' > "$IB/manual-jobs-private.tsv"
t_eq "with it set the private copy beside the script is not looked at" "fleet-watch usage-aggregate weekly-standards" "$(HARBOR_STATUS_DUE_REGISTRY="$FIX" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$IB/status-due.sh" --json 2>&1 | jq -r '[.[].id] | join(" ")')"

t_section "an installed run reads the installed copy, a checkout run reads the live layer"
rm -rf "$T_TMP/live"; mkdir -p "$T_TMP/live"; printf 'live-only\t1d\tpriv.sh\tonly the live checkout has it\n' > "$T_TMP/live/manual-jobs.tsv"
t_eq "an installed run ignores HARBOR_SCOPE_PRIVATE" "fleet-watch usage-aggregate weekly-standards cu-doctor" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/live" ijson | jq -r '[.[].id] | join(" ")')"
CB="$T_TMP/co"; rm -rf "$CB"; mkdir -p "$CB/bin" "$CB/contracts"
cp "$TOOL" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/check-manual-run.sh" "$CB/bin/"; cp "$FIX" "$CB/contracts/manual-jobs.tsv"
t_eq "a checkout run reads the live layer's file" "fleet-watch usage-aggregate weekly-standards live-only" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/live" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$CB/bin/status-due.sh" --json 2>&1 | jq -r '[.[].id] | join(" ")')"
t_eq "...and a layer with no file adds nothing" "fleet-watch usage-aggregate weekly-standards" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/nolayer" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$CB/bin/status-due.sh" --json 2>&1 | jq -r '[.[].id] | join(" ")')"
# harbor runs from a checkout: an installed copy in the config dir wins over the live layer, which is read only when none was installed
mkdir -p "$T_TMP/cfgi/bin"; printf 'inst-job\t1d\tx.sh\tin the installed copy\n' > "$T_TMP/cfgi/bin/manual-jobs-private.tsv"; mkdir -p "$T_TMP/live"; printf 'live-only\t1d\tpriv.sh\tonly the live checkout has it\n' > "$T_TMP/live/manual-jobs.tsv"
t_eq "a checkout run with an installed copy lists it and not the live layer's row" "fleet-watch usage-aggregate weekly-standards inst-job" "$(CLAUDE_CONFIG_DIR="$T_TMP/cfgi" HARBOR_SCOPE_PRIVATE="$T_TMP/live" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW="$NOW" sh "$CB/bin/status-due.sh" --json 2>/dev/null | jq -r '[.[].id] | join(" ")')"
rm -rf "$T_TMP/live" "$T_TMP/cfgi"

t_section "it reads files and starts nothing else"
t_eq "no network or service client in the script" "" "$(grep -vE '^[[:space:]]*#' "$TOOL" | grep -E '(^|[^a-z-])(curl|wget|gh|ssh|launchctl|docker|git) ' || true)"
t_exit "an unknown option is a usage error" 2 sh "$TOOL" --frobnicate
t_exit "--help prints the header" 0 sh "$TOOL" --help

t_section "through the front door: harbor due"
t_eq "harbor due --json is the script's json" "[]" "$(HARBOR_SCOPE_BIN="$T_ROOT/bin" HARBOR_STATUS_DUE_REGISTRY="$T_TMP/empty.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_ROOT/bin/harbor" due --json 2>&1)"
t_exit "harbor due passes the registry-unreadable exit through" 3 env HARBOR_SCOPE_BIN="$T_ROOT/bin" HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CACHE" sh "$T_ROOT/bin/harbor" due
fresh
t_has "harbor due lists the command" "$(HARBOR_SCOPE_BIN="$T_ROOT/bin" HARBOR_STATUS_DUE_REGISTRY="$FIX" HARBOR_SCOPE_CACHE_DIR="$CACHE" HARBOR_TEST_NOW=$NOW sh "$T_ROOT/bin/harbor" due 2>&1)" "run: harbor run fleet-watch"

t_done
