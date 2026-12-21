#!/usr/bin/env sh
# route-pr-open: the first PR opened in a session names the lint and the body shape.
# owners: tool:lint-pr.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-pr-open).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
HIT="$(hl_segs | awk -F'\t' '{ n = split($2, a, " ")
  if (($1 == "gh" && a[1] == "pr" && a[2] == "create") || ($1 == "glab" && a[1] == "mr" && a[2] == "create")) { print 1; exit } }')"
[ -n "$HIT" ] || exit 0
L="$(hl_tool lint-pr bin/lint-pr.sh)" || exit 0

if hl_no_human; then
  WHO="Opening a PR is outward: only if your brief or this repo's written rules say you may."
else
  WHO="Opening a PR is outward: only on the operator's yes, your brief or this repo's written rules."
fi
hl_route route-pr-open "Judge the PR first: \`git diff --name-only origin/main...HEAD | $L --title <t> --body-file <f> --branch <b> --files -\`. Body: short labelled lines (What / Touches / Breaks / Tested / Merge), no AI trailer. $WHO"
