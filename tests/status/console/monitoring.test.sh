#!/usr/bin/env sh
# harbor ui's Monitoring and Schedules tabs (harbor#738): the rows status-monitors.sh prints as tables, worst first, the
# ages and counts as a person reads them, and Run now offered only on a job that is installed, loaded and not always on.
# Split from panels.test.sh, which holds every panel's shared contract (test.file-budget). Skips where bun is absent, as it does.
REAL_HOME="$HOME"; UI_BUN="${HARBOR_STATUS_CONSOLE_BUN:-}"; REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears them
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/lib/linux-sim.sh"; . "$T_ROOT/tests/cli/console-fixture.sh"
[ -n "$UI_BUN" ] || UI_BUN="$(command -v bun 2>/dev/null || true)"
[ -n "$UI_BUN" ] || { [ ! -x "$REAL_HOME/.bun/bin/bun" ] || UI_BUN="$REAL_HOME/.bun/bin/bun"; }
if [ -z "$UI_BUN" ]; then
  echo "  SKIP the monitoring tabs: no bun on PATH (the runner image carries it once rebuilt)"
  t_section "bun is absent: only an image that does not promise it may skip"
  t_eq "HARBOR_TEST_REQUIRE_BUN is off where bun is absent" 0 "$REQ_BUN"
  t_done
fi
ui_require_listen "the monitoring tabs"
ui_tree 0; ui_start mon --idle 300
PAGE="$(ui_get /)"

t_section "Monitoring and Schedules: tables, ages and counts as read, Run now only where a job can start"
t_has "monitoring: the checks are a table" "$(ui_panel "$PAGE" monitors)" "<td>alpha-check</td>"
t_has "monitoring: the headline counts results by verdict, no receipt included" "$PAGE" 'class="value">1 red · 2 green · 1 no receipt<'
t_has "monitoring: a run's age reads as an age" "$(ui_panel "$PAGE" monitors)" "<td>3h ago</td>"
t_has "schedules: the jobs are a table" "$(ui_panel "$PAGE" jobs)" "<td>com.harbor.alpha-check</td>"
t_has "schedules: the headline says how many are loaded" "$PAGE" 'class="value">2 of 4 loaded<'
t_has "schedules: a loaded job offers Run now, by its label" "$(ui_panel "$PAGE" jobs)" 'data-kick="com.harbor.alpha-check"'
t_hasnt "monitoring offers no Run now: a check is not a job" "$(ui_panel "$PAGE" monitors)" 'data-kick='
t_hasnt "schedules: no Run now on a job that is not loaded" "$(ui_panel "$PAGE" jobs)" 'data-kick="com.harbor.beta-job"'
t_hasnt "schedules: no Run now on a job that is always on" "$(ui_panel "$PAGE" jobs)" 'data-kick="com.harbor.gamma-job"'
t_hasnt "schedules: no Run now when launchctl did not answer" "$(ui_panel "$PAGE" jobs)" 'data-kick="com.harbor.delta-job"'
t_has "schedules: a job launchctl did not answer for says so, not 'not loaded'" "$(ui_panel "$PAGE" jobs)" "<td>installed, launchctl did not answer</td>"
t_has "monitoring: no receipt shows no age, never 'never'" "$(ui_panel "$PAGE" monitors)" "<td>no receipt</td><td>beta-check</td><td>core</td><td>x</td><td>—</td>"
t_has "monitoring: 72 hours reads as days" "$(ui_panel "$PAGE" monitors)" "<td>3d ago</td>"
t_has "monitoring: under an hour reads as such" "$(ui_panel "$PAGE" monitors)" "<td>&lt;1h ago</td>"
t_has "monitoring: zero subjects is 0, not blank" "$(ui_panel "$PAGE" monitors)" "<td>3d ago</td><td>0</td>"
t_has "the Monitoring tab is there" "$PAGE" 'data-tab-btn="monitoring"'
t_has "and it is the first tab" "$(printf '%s' "$PAGE" | grep -o 'data-tab-btn="[a-z]*"' | head -1)" 'data-tab-btn="monitoring"'
ui_stop
t_done
