#!/usr/bin/env sh
# ci-suite-durations.sh against recorded-shape API JSON and leg logs served by a fake gh, into a fake repo (harbor#1706 item 13).
# No network. Every median is worked by hand below; a cancelled run, a non-leg job and two decoy lines must not count.
. "$(dirname "$0")/../../lib/core.sh"; t_init
unset RUNNER_TEMP
FX="$T_TMP/fx"; GH="$T_TMP/gh"; CALLS="$T_TMP/calls"; R="$T_TMP/repo"; CORE=VytCepas/harbor-core
mkdir -p "$FX" "$R/contracts" "$R/tests/x"
cat > "$GH" <<'EOS'
#!/bin/sh
for a; do ep="$a"; done
printf '%s\n' "$ep" >> "$CALLS"
key="$(printf '%s' "${ep%%\?*}" | tr '/.' '__')"
if [ -f "$FX/$key" ]; then cat "$FX/$key"; else exit 1; fi
EOS
chmod +x "$GH"
export CALLS FX
ep() { printf '%s/%s' "$FX" "$(printf '%s' "$1" | tr '/.' '__')"; }
for s in a b c new; do printf '#!/bin/sh\necho "%s: 1 passed, 0 failed"\n' "$s" > "$R/tests/x/$s.sh"; done
printf 'tests/x/%s.sh\n' a b c new > "$R/contracts/suites.txt"
table() { printf '# generated\n40\tbin/lint-conventions.sh\n30\ttests/x/c.sh\n20\ttests/x/b.sh\n10\ttests/x/a.sh\n5\ttests/x/old.sh\n' > "$R/tests/suite-durations.tsv"; }
table
cp "$R/tests/suite-durations.tsv" "$T_TMP/table.before"
dur() { awk -F '\t' -v s="$1" '$2 == s { print $1 }' "$R/tests/suite-durations.tsv"; }
cds() { HARBOR_TEST_GH="$GH" HARBOR_SCOPE_ROOT="$R" sh "$T_ROOT/bin/ci-suite-durations.sh" "$@" 2>&1; }
plan() { HARBOR_SCOPE_ROOT="$R" sh "$T_ROOT/bin/test-suite-run.sh" --plan --shard "$1" 2>/dev/null | tr '\n' ' ' | sed 's/ $//'; }

# Runs, newest first: 3, 2, 1 completed; 4 cancelled (its 9000 s must not count). Run 3's leg 2 log is not served.
printf '{"workflow_runs":[{"id":4,"conclusion":"cancelled"},{"id":3,"conclusion":"success"},{"id":2,"conclusion":"failure"},{"id":1,"conclusion":"success"}]}\n' \
  > "$(ep "repos/$CORE/actions/workflows/governance.yml/runs")"
# <run> <leg-1 linter secs>: legs 1/2 and 2/2 (jobs <run>1, <run>2), and the combine job `suites` that is no leg
jobs() {
  printf '{"jobs":[{"id":%s1,"name":"suites 1/2","conclusion":"success","steps":[{"name":"Set up job","conclusion":"success","started_at":"2026-12-06T10:00:00Z","completed_at":"2026-12-06T10:00:05Z"},{"name":"Enforce contracts/naming.md + house style","conclusion":"success","started_at":"2026-12-06T10:01:00Z","completed_at":"2026-12-06T10:0%s:%sZ"}]},{"id":%s2,"name":"suites 2/2","conclusion":"success","steps":[]},{"id":%s9,"name":"suites","conclusion":"success","steps":[]}]}\n' \
    "$1" "$(( 1 + $2 / 60 ))" "$(printf '%02d' $(( $2 % 60 )))" "$1" "$1" > "$(ep "repos/$CORE/actions/runs/$1/jobs")"
}
log() { # <job id> <line>... — each line gets a CI timestamp
  for l in "$@"; do printf '2026-12-06T10:20:00.1234567Z %s\r\n' "$l"; done > "$(ep "repos/$CORE/actions/jobs/$1/logs")"
}
jobs 1 60; jobs 2 80; jobs 3 70; jobs 4 99
log 11 "  ok: 100s tests/x/a.sh" "  ok: 900s tests/x/new.sh" "  note: 2 suite(s), 4 at a time"
log 12 "  ok: 50s tests/x/b.sh" "      ok: 9999s tests/x/c.sh" "  ok: cached tests/x/c.sh — passed at abc"
log 21 "  ok: 300s tests/x/a.sh" "  ok: 700s tests/x/new.sh" "  FAIL: 5s tests/x/c.sh exit 1"
log 22 "  ok: 70s tests/x/b.sh"
log 31 "  ok: 200s tests/x/a.sh"
log 41 "  ok: 9000s tests/x/a.sh"
log 49 "  ok: 9000s tests/x/b.sh"

t_section "before: the new suite is unknown, weighs the table's mean, and lands on shard 1 beside the linter"
t_eq "shard 1 carries new.sh" "tests/x/new.sh" "$(plan 1/2)"

t_section "the table becomes the median of CI's own timings"
O="$(cds)"; rc=$?
t_eq "exit 0" 0 "$rc"
t_eq "a: median of 100 300 200 (the cancelled run's 9000 ignored)" 200 "$(dur tests/x/a.sh)"
t_eq "b: median of 50 70 (run 3's leg 2 unreadable, the combine job no leg)" 60 "$(dur tests/x/b.sh)"
t_eq "new: median of 900 700, now in the table" 800 "$(dur tests/x/new.sh)"
t_eq "c: no ok line (failed; an indented tail and a cached line are not timings), keeps 30" 30 "$(dur tests/x/c.sh)"
t_eq "the linter row is never written from here (item 2 moves it out of shard 1): 40 stays, whatever leg 1 took" 40 "$(dur bin/lint-conventions.sh)"
t_eq "old: gone from the manifest, gone from the table" "" "$(dur tests/x/old.sh)"
t_eq "longest first" "800 200 60 40 30" "$(awk -F '\t' '!/^#/ { printf "%s ", $1 }' "$R/tests/suite-durations.tsv" | sed 's/ $//')"
t_has "says what is new" "$O" "new in the table: 800s tests/x/new.sh"
t_has "counts the leg it could not read" "$O" "1 leg log(s) could not be read"
t_has "and what it read" "$O" "3 run(s), 5 of 6 leg log(s) read, 3 suite(s) timed"

t_section "after: the new suite is placed by its CI time, alone on shard 2"
t_eq "shard 2 is new.sh alone" "tests/x/new.sh" "$(plan 2/2)"
t_eq "shard 1 the rest" "tests/x/a.sh tests/x/b.sh tests/x/c.sh" "$(plan 1/2)"

t_section "--runs and --since narrow the read"
table; : > "$CALLS"
cds --runs 1 > /dev/null
t_eq "--runs 1: run 3 only, a = 200" 200 "$(dur tests/x/a.sh)"
t_hasnt "and run 2's jobs are never read" "$(cat "$CALLS")" "runs/2/jobs"
: > "$CALLS"; cds --since 2026-12-01 > /dev/null
t_has "--since filters the run list by creation date" "$(cat "$CALLS")" "created=%3E%3D2026-12-01"

t_section "nothing to read leaves the table as it was, exit 2"
table
mv "$(ep "repos/$CORE/actions/workflows/governance.yml/runs")" "$T_TMP/runs.keep"
printf '{"workflow_runs":[{"id":4,"conclusion":"cancelled"}]}\n' > "$(ep "repos/$CORE/actions/workflows/governance.yml/runs")"
t_exit "no completed run" 2 cds
t_eq "table untouched" "$(cat "$T_TMP/table.before")" "$(cat "$R/tests/suite-durations.tsv")"
printf '{"workflow_runs":[{"id":5,"conclusion":"success"}]}\n' > "$(ep "repos/$CORE/actions/workflows/governance.yml/runs")"
jobs 5 60
t_exit "a run whose leg logs are all unreadable" 2 cds
t_eq "table untouched" "$(cat "$T_TMP/table.before")" "$(cat "$R/tests/suite-durations.tsv")"
mv "$T_TMP/runs.keep" "$(ep "repos/$CORE/actions/workflows/governance.yml/runs")"
t_exit "a run list that cannot be read" 2 env HARBOR_TEST_GH=false HARBOR_SCOPE_ROOT="$R" sh "$T_ROOT/bin/ci-suite-durations.sh"
t_exit "--runs 0 is refused" 2 cds --runs 0
t_exit "a malformed --since is refused" 2 cds --since 12/01
t_exit "an unknown flag is refused" 2 cds --bogus
t_done
