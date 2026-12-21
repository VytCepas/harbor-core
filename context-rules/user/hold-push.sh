#!/usr/bin/env sh
# hold-push: a raw git push is held once per exact command, with the licence test and the route.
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

# The written rules this repo has, found by walking up to its .git (files only, no git run).
d="${HL_CWD:-$PWD}"; RULES=''
while [ -n "$d" ] && [ "$d" != / ]; do
  if [ -e "$d/.git" ]; then
    for f in .agents/ship.config AGENTS.md CLAUDE.md README.md; do [ -f "$d/$f" ] && RULES="$RULES $f"; done
    break
  fi
  d="${d%/*}"
done
if [ -n "$RULES" ]; then WR="the repo's written rules (${RULES# })"; else WR="the repo's written rules (none found here)"; fi

if [ -n "$RUNCMD" ]; then
  ROUTE="Push with \`$RUNCMD\` (it runs the repo's pre-push checks first; run it with the sandbox disabled)."
elif G="$(hl_tool gate-push bin/gate-push.sh)"; then
  ROUTE="Push with \`$G -u <remote> <branch>\` (it runs the repo's pre-push checks first; if it says not wired, re-run your exact command)."
else
  ROUTE="Then re-run your exact command."
fi
if hl_no_human; then
  hl_route hold-push "hold-push: pushing is outward and nobody can say yes in this run. Push only if your brief or $WR say you may. $ROUTE If neither does, do not push: report hold-push with the command and carry on."
else
  hl_route hold-push "hold-push: pushing is outward. You may push on a yes to this push in this conversation, or if your brief or $WR say so. $ROUTE No licence: ask in one line (what, why, effect), push after the yes."
fi
