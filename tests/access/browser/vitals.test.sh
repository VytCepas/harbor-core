#!/usr/bin/env sh
# `harbor chrome vitals` on the shell route, and its fixed row of browser-script.tsv run on a fake performance timeline
# (harbor#1778). Split from chrome.test.sh for its 500-line budget.
. "$(dirname "$0")/../../lib/core.sh"; t_init
AGENT="$T_ROOT/bin/access-browser-agent.sh"; unset HARBOR_ACCESS_CHROME
HARBOR_ACCESS_BROWSER_SETTLE=0; export HARBOR_ACCESS_BROWSER_SETTLE
. "$(dirname "$0")/../../cli/browser/agent-stub.sh"

t_section "vitals, the performance read (harbor#1778)"
t_eq "vitals passes (harbor#1778)" "exit 0" "$(ag vitals)"
t_eq "...running its own fixed row, not timing's" 1 "$(called "--raw eval async () => { const ms = .*'long-animation-frame'")"
t_eq "CONTROL: that row reads paint, LCP, layout shifts, long tasks, frames and events" 1 "$(grep -c "^vitals	.*'paint'.*'largest-contentful-paint'.*'layout-shift'.*'longtask'.*'long-animation-frame'.*'event'" "$T_ROOT/contracts/browser-script.tsv")"
t_eq "...and names no script of another origin" 1 "$(grep -c "^vitals	.*x.origin === location.origin ? x.pathname : 'another origin'" "$T_ROOT/contracts/browser-script.tsv")"
# The row itself, run under bun on a fake timeline: what each metric counts, and null where the browser buffers nothing.
awk -F '\t' '$1 == "vitals" { print "globalThis.VITALS = " substr($0, 8) ";" }' "$T_ROOT/contracts/browser-script.tsv" > "$T_TMP/vitals.js"
cat >> "$T_TMP/vitals.js" <<'JS'
const T = JSON.parse(process.argv[2]);
globalThis.location = { href: 'https://app.example/x', origin: 'https://app.example' };
globalThis.performance = { now: () => 5000 };
globalThis.PerformanceObserver = class { constructor(cb) { this.cb = cb; } observe(o) { if (!(o.type in T)) throw new Error('unsupported'); this.cb({ getEntries: () => T[o.type] }); } disconnect() {} };
VITALS().then((r) => console.log(JSON.stringify(r)));
JS
_vt='{"paint":[{"name":"first-contentful-paint","startTime":1000}],"largest-contentful-paint":[{"startTime":1200,"element":{"tagName":"P","id":"user-4417-token"}}],"layout-shift":[{"value":0.1,"hadRecentInput":false},{"value":0.5,"hadRecentInput":true}],"longtask":[{"startTime":900,"duration":200},{"startTime":2000,"duration":120},{"startTime":3000,"duration":40}],"event":[{"name":"pointerover","startTime":10,"duration":300,"interactionId":0},{"name":"click","startTime":20,"duration":80,"interactionId":7}]}'
_vr="$(bun "$T_TMP/vitals.js" "$_vt" 2>&1)"
t_eq "vitals: blocking time clips a task at first paint (100 - 50 = 50) and adds the rest over 50 ms (70)" 120 "$(printf '%s' "$_vr" | jq -r .blockingAfterFcp)"
t_eq "...CLS leaves out a shift just after input" 0.1 "$(printf '%s' "$_vr" | jq -r .cls)"
t_eq "...the LCP element is its tag, never the id the page gave it" p "$(printf '%s' "$_vr" | jq -r .lcpElement)"
t_eq "...the slowest interactions are interactions, not a hover" click "$(printf '%s' "$_vr" | jq -r '[.slowestEvents[].type] | join(",")')"
t_eq "...and a type the browser does not buffer reads null, not an empty list" "null null" "$(printf '%s' "$_vr" | jq -r '"\(.longestFrames) \(.fcp == 1000 and .longestFrames == null | if . then "null" else "x" end)"')"
_vr="$(bun "$T_TMP/vitals.js" '{"longtask":[{"startTime":10,"duration":300}]}' 2>&1)"
t_eq "...with no first paint, blocking time is null, not every task" null "$(printf '%s' "$_vr" | jq -r .blockingAfterFcp)"
t_eq "vitals with an argument is refused" "exit 1" "$(ag vitals 'document.cookie')"
t_has "...as fixed" "$(out)" "vitals takes no arguments"
t_done
