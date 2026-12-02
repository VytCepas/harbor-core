#!/usr/bin/env sh
# monitors.test.sh (harbor#738) — bin/status-monitors.sh, the rows of the console's Monitoring and Schedules tabs: each check
# joined to its receipt and its job, the verdicts and their order, the exit that colours the tile, and an unreadable source
# saying so instead of printing an empty table. A fixture tree stands in for the checkout; launchctl is a stub and
# the LaunchAgents directory is the suite's own HOME's, so nothing reads the operator's box.
. "$(dirname "$0")/../../lib/core.sh"; t_init
BIN="$T_ROOT/bin/status-monitors.sh"
R="$T_TMP/root"; RC="$T_TMP/receipts"; AG="$HOME/Library/LaunchAgents"; PRIV="$T_TMP/priv"
mkdir -p "$R/bin" "$R/docs/reference" "$R/launchd" "$RC" "$AG" "$PRIV" "$CLAUDE_CONFIG_DIR/checks.d"
cp "$T_ROOT/bin/check-registry-generate.sh" "$T_ROOT/bin/library-log.sh" "$R/bin/"
for f in "$T_ROOT"/bin/library-*.sh; do cp "$f" "$R/bin/"; done
cat > "$R/docs/reference/checks.md" <<'EOF'
## Register

| id | watches | schedule | notifies | red means |
|---|---|---|---|---|
| `alpha.weekly` | a | **weekly, Monday** | n | r |
| `beta.daily` | b | daily | n | r |
| `gamma.commit` | c | **every commit** \| push | n | r |
| `delta.red` | d | daily | n | r |
| `eps.down` | e | daily | n | r |
<!-- private:register -->

## Platforms

| id | platforms | schedule | disable |
|---|---|---|---|
| alpha.weekly | macOS | launchd | x |
| beta.daily | macOS | launchd | x |
| gamma.commit | any | commit | x |
| delta.red | any | x | x |
| eps.down | any | x | x |
<!-- private:platforms -->
EOF
cat > "$CLAUDE_CONFIG_DIR/checks.d/acme.md" <<'EOF'
## Register

| `pack-check` | p | a terminal in acme | n | r |

## Platforms

| pack-check | inherits | none | x |
EOF
plist() { # <dir> <label> <schedule-xml>
  cat > "$1/$2.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>Label</key><string>$2</string>
<key>ProgramArguments</key><array><string>/bin/true</string></array>
$3
</dict></plist>
EOF
}
WEEKLY='<key>StartCalendarInterval</key><dict><key>Weekday</key><integer>1</integer><key>Hour</key><integer>8</integer><key>Minute</key><integer>0</integer></dict>'
plist "$R/launchd" com.harbor.alpha.weekly "$WEEKLY"
plist "$R/launchd" com.harbor.beta.daily '<key>StartInterval</key><integer>3600</integer>'
plist "$R/launchd" com.harbor.never.installed '<key>KeepAlive</key><true/>'
mkdir -p "$PRIV/jobs"; plist "$PRIV/jobs" com.harbor.private.job '<key>RunAtLoad</key><true/>'
plist "$R/launchd" com.harbor.denied.job '<key>StartInterval</key><integer>90</integer>'
plist "$R/launchd" com.harbor.cal.monthly '<key>StartCalendarInterval</key><dict><key>Day</key><integer>3</integer><key>Hour</key><integer>4</integer></dict>'
plist "$R/launchd" com.harbor.cal.hourly '<key>StartCalendarInterval</key><dict><key>Minute</key><integer>20</integer></dict>'
plist "$R/launchd" com.harbor.cal.minute '<key>StartCalendarInterval</key><dict/>'
plist "$R/launchd" com.harbor.on.watch '<key>WatchPaths</key><array><string>/tmp/x</string></array>'
plist "$R/launchd" com.harbor.on.demand ''
# a governed repo keeps its own job: scope-roots.sh --repos names it
mkdir -p "$T_TMP/repo1/launchd"; plist "$T_TMP/repo1/launchd" com.repo1.check.daily '<key>StartCalendarInterval</key><dict><key>Hour</key><integer>5</integer><key>Minute</key><integer>23</integer></dict>'
printf '#!/bin/sh\n[ -f "%s/repos.fail" ] && { echo "roots table unreadable" >&2; exit 2; }\nprintf "repo1\\t%s/repo1\\n"\n' "$T_TMP" "$T_TMP" > "$R/bin/scope-roots.sh"
cp "$R/launchd/com.harbor.alpha.weekly.plist" "$R/launchd/com.harbor.beta.daily.plist" "$R/launchd/com.harbor.denied.job.plist" "$AG/"
# launchctl: alpha is loaded and exited 0; beta is installed and launchd does not know it; denied cannot be asked
cat > "$T_BIN/launchctl" <<'EOF'
#!/bin/sh
case "$2" in
  */com.harbor.alpha.weekly) printf '\tstate = not running\n\truns = 3\n\tlast exit code = 0\n' ;;
  */com.harbor.denied.job) echo 'Could not print domain: 1: Operation not permitted'; exit 1 ;;
  *) echo 'Bad request.'; echo "Could not find service \"${2##*/}\" in domain for user gui: 501"; exit 113 ;;
esac
EOF
chmod +x "$T_BIN/launchctl"
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
NOW="$(date -u +%s)"
printf '{"id":"alpha.weekly","ran_at":"%s","status":"green","subjects":[]}\n' "$(iso $((NOW - 5 * 86400)))" > "$RC/alpha.weekly.json"
printf '{"id":"beta.daily","ran_at":"%s","status":"green","subjects":[]}\n' "$(iso $((NOW - 5 * 86400)))" > "$RC/beta.daily.json"
printf '{"id":"delta.red","ran_at":"%s","status":"red","subjects":["a","b"]}\n' "$(iso $((NOW - 3600)))" > "$RC/delta.red.json"
mkdir -p "$RC/packs/acme"; printf '{"id":"pack-check","ran_at":"%s","status":"red","subjects":["c1"]}\n' "$(iso $((NOW - 3600)))" > "$RC/packs/acme/pack-check.json"
printf '{"id":"eps.down","ran_at":"%s","status":"stood-down","subjects":[]}\n' "$(iso $((NOW - 3600)))" > "$RC/eps.down.json"
run() { HARBOR_SCOPE_ROOT="$R" HARBOR_CHECK_RECEIPTS="$RC" HARBOR_SCOPE_PRIVATE="$PRIV" sh "$BIN" "$@"; }
row() { printf '%s' "$1" | jq -r --arg id "$2" --arg k "$3" '.[] | select(.id == $id or .label == $id) | .[$k] | tostring'; }

t_section "checks: every register row, core and pack, joined to its receipt"
C="$(run checks --json)"; CE=$?
t_eq "it exits 1: a check is red" 1 "$CE"
t_eq "six checks: five core and one from the pack" 6 "$(printf '%s' "$C" | jq length)"
t_eq "the pack's check names its pack" acme "$(row "$C" pack-check origin)"
t_eq "a pack check's receipt is read from packs/<pack>/" red "$(row "$C" pack-check verdict)"
t_eq "a core check says core" core "$(row "$C" gamma.commit origin)"
t_eq "red is red" red "$(row "$C" delta.red verdict)"
t_eq "and counts its subjects" 2 "$(row "$C" delta.red subjects)"
t_eq "stood-down is its own verdict" stood-down "$(row "$C" eps.down verdict)"
t_eq "a check with no receipt says so, not green" "no receipt" "$(row "$C" gamma.commit verdict)"
t_eq "five days old is current for a weekly job" green "$(row "$C" alpha.weekly verdict)"
t_eq "five days old is stale for a check that is not weekly" stale "$(row "$C" beta.daily verdict)"
t_eq "a check with a job takes the job's schedule" "Mon 08:00" "$(row "$C" alpha.weekly schedule)"
t_eq "and names the job" com.harbor.alpha.weekly "$(row "$C" alpha.weekly job)"
t_eq "a check with no job keeps the register's schedule, markup stripped and an escaped bar kept inside its cell" "every commit | push" "$(row "$C" gamma.commit schedule)"

t_eq "rows come worst first" "delta.red,pack-check,eps.down,beta.daily,alpha.weekly,gamma.commit" "$(printf '%s' "$C" | jq -r 'map(.id) | join(",")')"

t_section "jobs: the repo's templates and what is installed, one row a label"
J="$(run jobs --json)"; JE=$?
t_eq "it exits 1: an installed job is not loaded" 1 "$JE"
t_eq "eleven jobs: nine in the repo, one in the private layer's jobs/, one in a governed repo's launchd/" 11 "$(printf '%s' "$J" | jq length)"
t_eq "the governed repo's job is listed" "daily 05:23" "$(row "$J" com.repo1.check.daily schedule)"
t_eq "a weekly calendar reads as a day and a time" "Mon 08:00" "$(row "$J" com.harbor.alpha.weekly schedule)"
t_eq "an interval reads as one" "every 1h" "$(row "$J" com.harbor.beta.daily schedule)"
t_eq "KeepAlive reads as always on" "always on" "$(row "$J" com.harbor.never.installed schedule)"
t_eq "a loaded job says so" true "$(row "$J" com.harbor.alpha.weekly loaded)"
t_eq "with its runs" 3 "$(row "$J" com.harbor.alpha.weekly runs)"
t_eq "and its last exit" 0 "$(row "$J" com.harbor.alpha.weekly last_exit)"
t_eq "an installed job launchctl does not know is not loaded" false "$(row "$J" com.harbor.beta.daily loaded)"
t_eq "a template that is not installed says so" false "$(row "$J" com.harbor.never.installed installed)"
t_eq "the private layer's job is listed, at login" "at login" "$(row "$J" com.harbor.private.job schedule)"
t_eq "a monthly calendar" "monthly day 3 04:00" "$(row "$J" com.harbor.cal.monthly schedule)"
t_eq "an hourly calendar" "hourly at :20" "$(row "$J" com.harbor.cal.hourly schedule)"
t_eq "an empty calendar fires every minute" "every minute" "$(row "$J" com.harbor.cal.minute schedule)"
t_eq "WatchPaths reads as on file change" "on file change" "$(row "$J" com.harbor.on.watch schedule)"
t_eq "no trigger at all is on demand" "on demand" "$(row "$J" com.harbor.on.demand schedule)"
t_eq "an interval that is not whole minutes reads in seconds" "every 90s" "$(row "$J" com.harbor.denied.job schedule)"
t_eq "launchctl refusing to answer is unknown, not 'not loaded'" null "$(row "$J" com.harbor.denied.job loaded)"

t_section "all clear exits 0"
rm -f "$AG/com.harbor.beta.daily.plist" "$RC/delta.red.json" "$RC/packs/acme/pack-check.json"
t_exit "checks with nothing red" 0 run checks --json
t_exit "jobs with every installed one loaded and exited 0, and one launchctl would not answer for" 0 run jobs --json

t_section "a receipt that cannot be judged is unreadable: one row says so, the rest still print"
CASES='not json|[1,2]|{"status":"green"}|{"status":"green","ran_at":"yesterday"}|{"status":"green","ran_at":"2026-11-22 22:31:44"}|{"status":"purple","ran_at":"2026-11-22T00:00:00Z"}'
IFS='|'; set -- $CASES; unset IFS
for body in "$@"; do
  printf '%s\n' "$body" > "$RC/gamma.commit.json"
  out="$(run checks --json)"; rc=$?
  t_eq "receipt $body: exit 1" 1 "$rc"
  t_eq "receipt $body: unreadable" unreadable "$(row "$out" gamma.commit verdict)"
  t_eq "receipt $body: the other rows still print" 6 "$(printf '%s' "$out" | jq length)"
done
rm -f "$RC/gamma.commit.json"
printf '{"id":"beta.daily","ran_at":"%s","status":"green","subjects":[],"fresh_days":9}\n' "$(iso $((NOW - 5 * 86400)))" > "$RC/beta.daily.json"
t_eq "a receipt's own fresh_days outranks the 2-day default" green "$(row "$(run checks --json)" beta.daily verdict)"

t_section "a governed-repo list that cannot be read is said, never a quiet shorter table"
: > "$T_TMP/repos.fail"
J2="$(run jobs --json 2> "$T_TMP/j2.err")"; J2E=$?
t_eq "it exits 1" 1 "$J2E"
t_has "and warns, naming the failure" "$(cat "$T_TMP/j2.err")" "governed repos could not be listed"
t_eq "the rows it could read still print" 10 "$(printf '%s' "$J2" | jq length)"
rm -f "$T_TMP/repos.fail"

t_section "a check's origin is the first pack file (in glob order) that names it, a pack before core"
# a Notes-only fragment composes no rows; it only mentions ids, which is all the origin lookup reads
printf '## Notes\n\nsee | `pack-check` | and | `gamma.commit` | here\n' > "$CLAUDE_CONFIG_DIR/checks.d/aaa.md"
printf '## Notes\n\nalso | `pack-check` | there\n' > "$CLAUDE_CONFIG_DIR/checks.d/zzz.md"
O="$(run checks --json)"
t_eq "an id in two pack files: the first in glob order wins, not the later one or the file that registers it" aaa "$(row "$O" pack-check origin)"
t_eq "a pack file that names a core id beats core" aaa "$(row "$O" gamma.commit origin)"
t_eq "an id no pack names stays core" core "$(row "$O" beta.daily origin)"
rm -f "$CLAUDE_CONFIG_DIR/checks.d/aaa.md" "$CLAUDE_CONFIG_DIR/checks.d/zzz.md"
t_eq "without those fragments the registering pack is the origin again" acme "$(row "$(run checks --json)" pack-check origin)"

t_section "a receipt that is a bare scalar, or empty, is unreadable and never moves to the next check"
# a scalar with no trailing newline is the case jq's input_filename gets wrong: it names the NEXT receipt's file
for body in 5 '"s"' true null; do
  printf '%s' "$body" > "$RC/gamma.commit.json"
  out="$(run checks --json)"; rc=$?
  t_eq "scalar receipt $body: exit 1, a broken check is never all-clear" 1 "$rc"
  t_eq "scalar receipt $body: unreadable" unreadable "$(row "$out" gamma.commit verdict)"
  t_eq "scalar receipt $body: the next receipt (eps.down) still reads as its own" stood-down "$(row "$out" eps.down verdict)"
done
for body in '' '
 '; do
  printf '%s' "$body" > "$RC/gamma.commit.json"
  out="$(run checks --json)"; rc=$?
  t_eq "empty or blank receipt: exit 1 (it was an abort, exit 2)" 1 "$rc"
  t_eq "empty or blank receipt: unreadable, not 'no receipt'" unreadable "$(row "$out" gamma.commit verdict)"
  t_eq "empty or blank receipt: the other rows still print" 6 "$(printf '%s' "$out" | jq length)"
done
rm -f "$RC/gamma.commit.json"

t_section "labels that differ only by a regex wildcard are two jobs"
plist "$R/launchd" com.harbor.wild-b ''; plist "$R/launchd" com.harbor.wild.b ''
W="$(run jobs --json)"
t_eq "com.harbor.wild-b is listed" 1 "$(printf '%s' "$W" | jq '[.[] | select(.label == "com.harbor.wild-b")] | length')"
t_eq "and so is com.harbor.wild.b, not dropped as a repeat of the first" 1 "$(printf '%s' "$W" | jq '[.[] | select(.label == "com.harbor.wild.b")] | length')"
rm -f "$R/launchd/com.harbor.wild-b.plist" "$R/launchd/com.harbor.wild.b.plist"

t_section "a source that cannot be read is exit 3 and no rows, never an empty table"
printf 'not a plist\n' > "$R/launchd/com.harbor.broken.plist"
t_exit "a plist that does not parse" 3 run jobs --json
t_eq "and it prints no rows" "" "$(run jobs --json 2>/dev/null)"
rm -f "$R/launchd/com.harbor.broken.plist"
printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><array><string>x</string></array></plist>\n' > "$R/launchd/com.harbor.arrayroot.plist"
t_exit "a plist whose root is an array, not a dictionary" 3 run jobs --json
t_eq "and it prints no rows" "" "$(run jobs --json 2>/dev/null)"
rm -f "$R/launchd/com.harbor.arrayroot.plist"
printf '| `pack-check` | dup | x | n | r |\n' >> "$CLAUDE_CONFIG_DIR/checks.d/acme.md"
t_exit "a register that does not compose" 3 run checks --json
t_exit "usage is exit 2" 2 run checks
mv "$R/launchd" "$T_TMP/launchd.away"; mv "$PRIV/jobs" "$T_TMP/jobs.away"; mv "$AG" "$T_TMP/agents.away"; mv "$T_TMP/repo1/launchd" "$T_TMP/repo1.away"
t_exit "no job anywhere is exit 3, never an empty all-clear" 3 run jobs --json

t_done
