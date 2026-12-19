#!/usr/bin/env sh
# route-ci-wait: the first CI status read of a session names the event-bus wait.
# owners: tool:ci-wait.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-ci-wait).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
case "$HL_CMD" in *ci-wait*|*'event ci'*) exit 0 ;; esac

HIT="$(hl_segs | awk -F'\t' '
  { n = split($2, a, " "); f = (n >= 1) ? a[1] : ""; g = (n >= 2) ? a[2] : ""
    if ($1 == "gh" && f == "pr" && g == "checks") { print "x"; exit }
    if ($1 == "gh" && f == "run" && g == "watch") { print "x"; exit } }')"
[ -n "$HIT" ] || exit 0
# The loop-shaped poll is ci-wait-on-the-bus's: one note per call.
hl_other ci-wait-on-the-bus.sh && exit 0
W="$(hl_tool ci-wait bin/ci-wait.sh)" || exit 0

hl_route route-ci-wait "Waiting on a PR's CI? Run \`$W <owner/repo>#<n> --timeout 1800\` in the background and you are woken at the verdict (0 green, 1 red, 3 running); do not re-read it. One read to see the state now is fine: say so."
