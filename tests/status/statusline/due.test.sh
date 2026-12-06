#!/usr/bin/env sh
# due.test.sh — the statusline's DUE token: the most overdue manual job and its age, `+N` for the rest, on the YOU row.
# Registry: tests/status/due/fixtures/manual-jobs.tsv (fleet-watch 2d, usage-aggregate 12h, weekly-standards 7d); stamps are written
# per case under the fixture's cache; the clock is pinned (NOW). `--dash`: under dash.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../../hooks/statusline-fixture.sh"
REGF="$T_ROOT/tests/status/due/fixtures/manual-jobs.tsv"
RUNS="$CFG/cache/manual-runs"
fresh() { rm -rf "$RUNS"; mkdir -p "$RUNS"; }
stamp() { printf '{"id":"%s","at":%s,"rc":%s}\n' "$1" "$2" "$3" > "$RUNS/$1.json"; }   # <id> <epoch> <rc>
ok_all() { stamp fleet-watch $((NOW - 3600)) 0; stamp usage-aggregate $((NOW - 3600)) 0; stamp weekly-standards $((NOW - 3600)) 0; }
# The statusline with the registry on, at NOW, at <cols> (default 200); colour stripped / kept.
shown() { printf '%s' "{$WS}" | HARBOR_STATUS_DUE_REGISTRY="${REG:-$REGF}" HARBOR_STATUS_GLYPH_COLS="${COLS:-200}" CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" "$SH" "$SRC/status-fleet-glyph.sh" 2>&1; }
tok() { shown | plain | sed -n 's/.*\(DUE [^│]*\).*/\1/p' | sed 's/ *$//'; }   # the token alone, '' when absent
pin "$CFG"
printf '%s\n' '[{"status":{"dirty":false},"drift":{"status":"clean","total":0}}]' > "$CFG/cache/fleet-snapshot.json"

t_section "due: the most overdue job, its age, a count for the rest"
fresh
t_eq "no stamp is never run; two more are behind it" "DUE fleet-watch ·never +2" "$(tok)"
ok_all; stamp fleet-watch $((NOW - 5 * 86400)) 0
t_eq "ran 5d ago on a 2d cadence: overdue 3d, alone" "DUE fleet-watch ·3d" "$(tok)"
stamp usage-aggregate $((NOW - 20 * 3600)) 0
t_eq "a second due job is a count, not a second name" "DUE fleet-watch ·3d +1" "$(tok)"
stamp fleet-watch $((NOW - 2 * 86400 - 5400)) 0
t_eq "an age under a day is in hours: 8h beats 1h" "DUE usage-aggregate ·8h +1" "$(tok)"
stamp usage-aggregate $((NOW - 12 * 3600 - 600)) 0; stamp fleet-watch $((NOW - 3600)) 0
t_eq "an age under an hour is in minutes" "DUE usage-aggregate ·10m" "$(tok)"
t_eq "the token is on the YOU row, after PLACE and before BOX" "DUE usage-aggregate ·10m" "$(shown | plain | sed -n 3p)"
t_eq "one token, one occurrence" 1 "$(shown | plain | grep -o 'DUE ' | wc -l | tr -d ' ')"
t_eq "never run outranks any overdue age (the 90d-overdue job is the +1)" "DUE weekly-standards ·never +1" "$(stamp usage-aggregate $((NOW - 90 * 86400)) 0; rm -f "$RUNS/weekly-standards.json"; tok)"

fresh
printf 'zebra\t1d\tharbor run zebra\tz\nalpha\t1d\tharbor run alpha\ta\n' > "$T_TMP/order.tsv"
REG="$T_TMP/order.tsv"
t_eq "ties keep registry order, as harbor due does" "DUE zebra ·never +1" "$(tok)"
REG=""

t_section "yellow when due, and for exit 1; red only for a rc that cannot be a finding"
fresh; ok_all; stamp fleet-watch $((NOW - 5 * 86400)) 0
t_has "a due job is yellow" "$(shown)" "${ESC}[33mDUE fleet-watch ·3d"
ok_all; stamp weekly-standards $((NOW - 2 * 3600)) 1
t_eq "rc 1 is a run that reported findings: exit 1, and when" "DUE weekly-standards exit 1 ·2h" "$(tok)"
t_has "exit 1 is yellow" "$(shown)" "${ESC}[33mDUE weekly-standards exit 1 ·2h"
t_hasnt "exit 1 is not red" "$(shown)" "${ESC}[31mDUE"
for r in 2 126 127; do
  stamp weekly-standards $((NOW - 2 * 3600)) "$r"
  t_eq "rc $r cannot be a finding: failed and when" "DUE weekly-standards failed ·2h" "$(tok)"
  t_has "rc $r is red" "$(shown)" "${ESC}[31mDUE weekly-standards failed ·2h"
done
stamp weekly-standards $((NOW - 2 * 3600)) -1
t_has "a negative rc (a signal) is red" "$(shown)" "${ESC}[31mDUE weekly-standards failed ·2h"
stamp usage-aggregate $((NOW - 3 * 3600)) 1; stamp weekly-standards $((NOW - 2 * 3600)) 2
t_eq "the yellow exit 1 is shown by its age, the red failed counts in +N" "DUE usage-aggregate exit 1 ·3h +1" "$(tok)"
t_has "...and keeps its own yellow" "$(shown)" "${ESC}[33mDUE usage-aggregate exit 1"
ok_all; stamp weekly-standards $((NOW - 2 * 3600)) 2
stamp weekly-standards $((NOW - 2 * 3600)) 0
t_eq "the same stamp with rc 0 is quiet" "" "$(tok)"

t_section "not due: nothing at all"
fresh; ok_all
O="$(shown | plain)"
t_eq "no token" "" "$(tok)"
t_hasnt "no DUE anywhere" "$O" "DUE"
t_eq "and no YOU row: SESSION, PLACE and BOX are the three rows" 3 "$(printf '%s\n' "$O" | grep -c .)"
stamp fleet-watch $((NOW - 172800 + 60)) 0
t_eq "a minute short of the cadence is not due" "" "$(tok)"

t_section "missing registry or stamps: nothing, never an error"
fresh
REG="$T_TMP/absent.tsv"
t_eq "no registry file: no token" "" "$(tok)"
t_hasnt "...and no shell error on the row" "$(shown)" "line"
t_exit "...exit 0" 0 sh -c 'printf "{}" | HARBOR_STATUS_DUE_REGISTRY="$1" CLAUDE_CONFIG_DIR="$2" HARBOR_SCOPE_CACHE_DIR="$2/cache" HARBOR_TEST_NOW=1 "$3" "$4"' _ "$REG" "$CFG" "$SH" "$SRC/status-fleet-glyph.sh"
REG=""
rm -rf "$CFG/cache/manual-runs"
t_eq "the stamp directory is missing: every job is never run, still no error" "DUE fleet-watch ·never +2" "$(tok)"
: > "$T_TMP/empty.tsv"; REG="$T_TMP/empty.tsv"
t_eq "an empty registry: no token" "" "$(tok)"
printf '# only a comment\n\n   \nnot a row\nbad\t7x\tharbor run bad\twhy\nzero\t0h\tharbor run zero\twhy\nbad id\t1d\tx\ty\n' > "$T_TMP/junk.tsv"; REG="$T_TMP/junk.tsv"
t_eq "a registry of damaged rows: no token" "" "$(tok)"
printf 'only-cadence-row\t1d' > "$T_TMP/short.tsv"; REG="$T_TMP/short.tsv"
t_eq "a short row with no newline still reads" "DUE only-cadence-row ·never" "$(tok)"
REG=""

t_section "a stamp that does not parse is skipped here (harbor due lists it)"
fresh; ok_all
for bad in 'not json' '' '{"id":"fleet-watch","at":"x","rc":0}' '{"id":"fleet-watch","at":1785596400}' '{"id":"fleet-watch","at":1785596400,"rc":"1"}' '{"id":"fleet-watch","at":99999999999999,"rc":0}' '{"id":"fleet-watch","at":17856' '[1,2,3]'; do
  printf '%s\n' "$bad" > "$RUNS/fleet-watch.json"
  t_eq "malformed stamp, no token: $bad" "" "$(tok)"
done
# These two would raise a token if believed, so a quiet row proves they were refused.
printf '{"id":"other","at":%s,"rc":0}\n' $((NOW - 9 * 86400)) > "$RUNS/fleet-watch.json"
t_eq "a stamp naming another job is not believed" "" "$(tok)"
printf '{"id":"fleet-watch","at":%s,"rc":1}\n' $((NOW + 900)) > "$RUNS/fleet-watch.json"
t_eq "a stamp from the future is not believed" "" "$(tok)"
printf 'garbage' > "$RUNS/fleet-watch.json"; stamp usage-aggregate $((NOW - 20 * 3600)) 0
t_eq "a malformed stamp does not hide the others" "DUE usage-aggregate ·8h" "$(tok)"
printf '{ "id" : "fleet-watch", "at" : %s, "rc" : 0 }\n' $((NOW - 5 * 86400)) > "$RUNS/fleet-watch.json"
t_eq "a pretty-printed stamp reads (spaces dropped)" "DUE fleet-watch ·3d +1" "$(tok)"
rm -f "$RUNS/fleet-watch.json"; mkdir "$RUNS/fleet-watch.json"
t_eq "a stamp that is a directory is skipped" "DUE usage-aggregate ·8h" "$(tok)"
rmdir "$RUNS/fleet-watch.json"

t_section "tiers: it is on the YOU row, which every tier keeps"
fresh; ok_all; stamp fleet-watch $((NOW - 5 * 86400)) 0; stamp usage-aggregate $((NOW - 20 * 3600)) 0
for c in 200 110 90 60; do
  COLS=$c; t_eq "$c columns" "DUE fleet-watch ·3d +1" "$(tok)"
done
COLS=60
t_eq "narrow: the YOU row is the token alone, so it fits" "DUE fleet-watch ·3d +1" "$(shown | plain | sed -n 3p)"
COLS=""
t_hasnt "no doubled space on any row (the separator grammar)" "$(shown | plain | sed 's/^ *//')" "  "
t_eq "agrees with harbor due: same top job" "fleet-watch" "$(HARBOR_STATUS_DUE_REGISTRY="$REGF" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" sh "$SRC/status-due.sh" --json | jq -r '.[0].id')"
t_eq "...and the same count" 2 "$(HARBOR_STATUS_DUE_REGISTRY="$REGF" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" sh "$SRC/status-due.sh" --json | jq 'length')"

t_section "RUNNERS: the runners suggestion, from ci-runners-suggest.json"
REG="$T_TMP/none.tsv"
SUGF="$CFG/cache/ci-runners-suggest.json"
rm -f "$CFG/cache/ci-runner-alarm.json"
rtok() { shown | plain | grep -o 'RUNNERS [^│]*' | sed 's/ *$//'; }          # the token alone, '' when absent
dueagrees() { HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" sh "$SRC/status-due.sh" --json 2>/dev/null | jq -r '[.[] | select(.state == "suggest") | .id] | join(",")'; }
sug() { # <at> <state> <unread> <suggest-json> — the file as ci-runners-suggest.json writes it
  printf '{"at":%s,"state":"%s","off_since":null,"unread":%s,"waiting":null,"suggest":%s,"command":"harbor runners up --apply","text":"2 CI job(s) wait: a b"}\n' "$1" "$2" "$3" "$4" > "$SUGF"
}
sug $((NOW - 60)) off false '"up"'
t_eq "up: the word, alone" "RUNNERS up" "$(rtok)"
t_has "up is yellow" "$(shown)" "${ESC}[33mRUNNERS up"
t_eq "up is on the YOU row" "RUNNERS up" "$(shown | plain | sed -n 3p)"
t_eq "harbor due lists the same suggestion" "runners-up" "$(dueagrees)"
COLS=60; t_eq "up survives the narrow tier" "RUNNERS up" "$(rtok)"; COLS=""
cat > "$CFG/cache/ci-runner-alarm.json" <<EOF
{"at":$NOW,"unread":false,"docker_down":false,"offline":[],"wedged":[],"stuck":{"jobs":2,"oldest":$((NOW - 600))}}
EOF
t_has "the existing alarm is on the same render" "$(shown | plain)" "CI NO RUNNER 2 ·10m"
t_eq "...so up is not said twice" "" "$(rtok)"
rm -f "$CFG/cache/ci-runner-alarm.json"
t_eq "without the alarm it is back" "RUNNERS up" "$(rtok)"

sug $((NOW - 60)) on false '"down"'
t_eq "a down suggestion (removed, harbor#1630) renders nothing" "" "$(rtok)"
t_eq "...and harbor due lists nothing" "" "$(dueagrees)"

t_section "RUNNERS: nothing for a file that says nothing, is stale, unread or damaged"
sug $((NOW - 60)) off false null
t_eq "suggest null" "" "$(rtok)"
t_eq "...and harbor due agrees" "" "$(dueagrees)"
sug $((NOW - 60)) off true '"up"'
t_eq "unread: the answer is not today's" "" "$(rtok)"
t_eq "...harbor due agrees" "" "$(dueagrees)"
sug $((NOW - 900)) off false '"up"'
t_eq "exactly 900s old still counts" "RUNNERS up" "$(rtok)"
t_eq "...harbor due agrees" "runners-up" "$(dueagrees)"
sug $((NOW - 901)) off false '"up"'
t_eq "901s old is stale" "" "$(rtok)"
t_eq "...harbor due agrees" "" "$(dueagrees)"
sug $((NOW + 5)) off false '"up"'
t_eq "a file from the future is not believed" "" "$(rtok)"
t_eq "...harbor due agrees" "" "$(dueagrees)"
sug $((NOW - 60)) off false '"sideways"'
t_eq "an unknown suggestion word" "" "$(rtok)"
t_eq "...harbor due agrees" "" "$(dueagrees)"
rm -f "$SUGF"
t_eq "no file" "" "$(rtok)"
t_hasnt "...and no shell error on the row" "$(shown)" "line "
for bad in '' 'garbage' '{"at":' '[1,2]' '{"at":"x","unread":false,"suggest":"up"}' '{"at":1785599940,"suggest":"up"}' '{"at":1785599940,"unread":false}' '{"at":1785599940,"unread":"false","suggest":"up"}' '{"at":99999999999999,"unread":false,"suggest":"up"}'; do
  printf '%s\n' "$bad" > "$SUGF"
  t_eq "damaged file, no token: $bad" "" "$(rtok)"
  t_eq "...and nothing on stderr" "" "$(printf '%s' "{$WS}" | HARBOR_STATUS_DUE_REGISTRY="$T_TMP/none.tsv" HARBOR_STATUS_GLYPH_COLS=200 CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" "$SH" "$SRC/status-fleet-glyph.sh" 2>&1 >/dev/null)"
  t_eq "...harbor due agrees" "" "$(dueagrees)"
done
rm -f "$SUGF"; mkdir "$SUGF"
t_eq "a suggestion file that is a directory" "" "$(rtok)"
rmdir "$SUGF"
printf '{ "at" : %s, "state" : "off", "unread" : false, "suggest" : "up", "text" : "x y" }\n' $((NOW - 60)) > "$SUGF"
t_eq "a pretty-printed file reads" "RUNNERS up" "$(rtok)"
t_eq "...harbor due agrees" "runners-up" "$(dueagrees)"
rm -f "$SUGF"
REG=""

t_section "the private layer's manual jobs join the token, by the same rules (harbor#1630)"
# the installed layout: the glyph, core's registry and the private copy deploy made, in one bin/; no override, so the copy beside the script is read
GI="$T_TMP/ginst/bin"; mkdir -p "$GI"; cp "$SRC/status-fleet-glyph.sh" "$GI/"; cp "$REGF" "$GI/manual-jobs.tsv"
printf '# private\ncu-doctor\t1d\tcu-doctor-run.sh\tnot measured\n' > "$GI/manual-jobs-private.tsv"
gtok() { printf '%s' "{$WS}" | env -u HARBOR_STATUS_DUE_REGISTRY HARBOR_STATUS_GLYPH_COLS=200 CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" "$@" "$SH" "${GL:-$GI/status-fleet-glyph.sh}" 2>/dev/null | plain | sed -n 's/.*\(DUE [^│]*\).*/\1/p' | sed 's/ *$//'; }
fresh; ok_all
t_eq "a private job with no stamp is a never-run token" "DUE cu-doctor ·never" "$(gtok)"
stamp cu-doctor $((NOW - 3600)) 0
t_eq "stamped inside its cadence: no token" "" "$(gtok)"
stamp cu-doctor $((NOW - 86400 - 7200)) 0
t_eq "overdue by 2h: the token names it and the age" "DUE cu-doctor ·2h" "$(gtok)"
stamp fleet-watch $((NOW - 5 * 86400)) 0
t_eq "a core job more overdue leads, the private one is the +1" "DUE fleet-watch ·3d +1" "$(gtok)"
stamp fleet-watch $((NOW - 3600)) 0; stamp cu-doctor $((NOW - 600)) 3
t_eq "a failed private run is failed, and red" "DUE cu-doctor failed ·10m" "$(gtok)"
printf '%s' "{$WS}" | env -u HARBOR_STATUS_DUE_REGISTRY HARBOR_STATUS_GLYPH_COLS=200 CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" "$SH" "$GI/status-fleet-glyph.sh" 2>/dev/null | grep -q "${ESC}\[31mDUE cu-doctor failed" && _r=yes || _r=no
t_eq "...red" yes "$_r"
fresh; ok_all; stamp weekly-standards $((NOW - 7200)) 0
printf 'weekly-standards\t1h\tpriv.sh\ta private row with a core registry id, due on its own cadence\ncu-doctor\t1d\n' > "$GI/manual-jobs-private.tsv"
t_eq "a private id the core registry has is skipped, and a row with no command or why is skipped" "" "$(gtok)"
printf 'cu-doctor\t1d\tcu-doctor-run.sh\tnot measured\n' > "$GI/manual-jobs-private.tsv"
t_eq "HARBOR_STATUS_DUE_REGISTRY names the only registry: the private copy is not read" "" "$(printf '%s' "{$WS}" | HARBOR_STATUS_DUE_REGISTRY="$GI/manual-jobs.tsv" HARBOR_STATUS_GLYPH_COLS=200 CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_TEST_NOW="$NOW" "$SH" "$GI/status-fleet-glyph.sh" 2>/dev/null | plain | sed -n 's/.*\(DUE [^│]*\).*/\1/p')"
rm -rf "$T_TMP/glive"; mkdir -p "$T_TMP/glive"; printf 'live-only\t1d\tpriv.sh\tonly the live checkout has it\n' > "$T_TMP/glive/manual-jobs.tsv"
t_eq "an installed glyph ignores HARBOR_SCOPE_PRIVATE" "DUE cu-doctor ·never" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/glive" gtok)"
GC="$T_TMP/gco"; rm -rf "$GC"; mkdir -p "$GC/bin" "$GC/contracts"; cp "$SRC/status-fleet-glyph.sh" "$GC/bin/"; cp "$REGF" "$GC/contracts/manual-jobs.tsv"
GL="$GC/bin/status-fleet-glyph.sh"
t_eq "a checkout glyph reads the live layer" "DUE live-only ·never" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/glive" gtok)"
t_eq "...and a layer with no file adds nothing" "" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/nolayer" gtok)"
mkdir -p "$T_TMP/gcfgi/bin"; printf 'inst-job\t1d\tx.sh\tin the installed copy\n' > "$T_TMP/gcfgi/bin/manual-jobs-private.tsv"
t_eq "a checkout glyph with an installed copy in the config dir reads it, not the live layer" "DUE inst-job ·never" "$(HARBOR_SCOPE_PRIVATE="$T_TMP/glive" gtok CLAUDE_CONFIG_DIR="$T_TMP/gcfgi")"
GL=""; rm -rf "$T_TMP/glive" "$T_TMP/gcfgi"

t_section "DUE and RUNNERS together"
fresh; ok_all; stamp fleet-watch $((NOW - 5 * 86400)) 0
sug $((NOW - 60)) off false '"up"'
t_eq "both tokens, jobs first" "DUE fleet-watch ·3d │ RUNNERS up" "$(shown | plain | sed -n 3p)"
rm -f "$SUGF"

t_section "cost: files only"
t_eq "the RUNNERS block starts no process" "" "$(sed -n '/^# ── RUNNERS/,/^# ── the alarm zone/p' "$SRC/status-fleet-glyph.sh" | grep -vE '^[[:space:]]*#' | grep -E '\$\([^(]|`| \| [a-z]' || true)"
t_eq "the DUE block starts no process" "" "$(sed -n '/^# ── ▶ due/,/^# ── ⧗ obligations/p' "$SRC/status-fleet-glyph.sh" | grep -vE '^[[:space:]]*#' | grep -E '\$\([^(]|`| \| [a-z]' || true)"

t_done
