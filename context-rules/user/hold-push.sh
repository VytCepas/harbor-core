#!/usr/bin/env sh
# hold-push: a raw git push is pointed at gate-push once per exact command; a feature-branch push needs no yes (harbor/D-102).
# owners: tool:gate-push.sh
# Off switch: delete this pack and reinstall the rules (control row context.hold-push).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0

HIT="$(hl_segs | awk -F'\t' '
  $1 != "git" { next }
  { n = split($2, a, " "); i = 1
    while (i <= n && a[i] ~ /^-/) { if (a[i] == "-C" || a[i] == "-c") i++; i++ }
    if (a[i] != "push") next
    for (j = i + 1; j <= n; j++) {
      if (a[j] ~ /^(-n|--dry-run|-f|--force|--force-with-lease.*|--force-if-includes|-d|--delete|--mirror|--prune)$/) next
      if (a[j] ~ /^\+/ || a[j] ~ /^:/) next }
    print "push"; exit }')"
[ -n "$HIT" ] || exit 0
# A wired repo (pre-push hook calls gate-push): the exact command gate-push-by-hand names; that pack stays quiet while this one speaks.
RUNCMD=''
if [ -f "$HL_DIR/gate-push-by-hand.sh" ]; then
  RUNCMD="$(printf '%s' "$HL_P" | GATE_PUSH_RUN_ONLY=1 sh "$HL_DIR/gate-push-by-hand.sh" 2>/dev/null | head -1 || true)"
fi

if [ -n "$RUNCMD" ]; then
  ROUTE="push with the route, not a raw push: \`$RUNCMD\` (it runs the repo's pre-push checks first, and refuses a head no review covers)."
elif G="$(hl_tool gate-push bin/gate-push.sh)"; then
  ROUTE="push with the route, not a raw push: \`$G -u <remote> <branch>\` (it runs the repo's pre-push checks first, and refuses a head no review covers; if it says not wired, re-run your exact command)."
else
  ROUTE="no gate-push resolves here, so nothing checks that a review covers this head: review the change first, then re-run your exact command."
fi
# harbor/D-102: the review gate gate-push runs (gate.push-review) stands where the operator's yes did, attended or not.
hl_route hold-push "hold-push: $ROUTE A feature branch's push needs no yes (harbor/D-102); the floor refuses a push to the default branch and a force push."
