#!/usr/bin/env sh
# route-wait-sleep: the first fixed sleep >= 20 s outside a loop names the bounded waits.
# owners: tool:wait-for
# Off switch: delete this pack and reinstall the rules (control row context.route-wait-sleep).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
SEGS="$(hl_segs)"
[ -n "$SEGS" ] || exit 0
# Loops belong to unbounded-wait-loop; a wait-for is already bounded.
printf '%s\n' "$SEGS" | awk -F'\t' '$1 ~ /^(while|until|for|wait-for|watch)$/ { f = 1 } END { exit !f }' && exit 0
case "$HL_CMD" in *'while '*|*'until '*|*'for '*' in '*|*'; do '*) exit 0 ;; esac
N="$(printf '%s\n' "$SEGS" | awk -F'\t' '
  function secs(s,  n, u) { n = s; sub(/[smhd]$/, "", n); if (n !~ /^[0-9]+(\.[0-9]+)?$/) return 0
    u = substr(s, length(s)); return (u == "m") ? n * 60 : (u == "h") ? n * 3600 : (u == "d") ? n * 86400 : n + 0 }
  $1 == "sleep" { k = split($2, a, " "); t = 0; for (i = 1; i <= k; i++) t += secs(a[i]); if (t >= 20) { print t; exit } }')"
[ -n "$N" ] || exit 0
hl_other long-wait-process-exists.sh && exit 0
W="$(hl_tool wait-for bin/wait-for)" || exit 0

hl_route route-wait-sleep "A fixed sleep of ${N}s guesses the wait. For an external condition: \`$W -t <deadline-s> -i 30 -n <label> -- <check>\` (exit 0 met, 3 gave up). For your own background work wait for nothing: you are re-invoked when it ends. A short settle pause is fine: say so."
