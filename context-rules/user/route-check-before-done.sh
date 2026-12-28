#!/usr/bin/env sh
# route-check-before-done.sh (harbor#1833) — a commit, push or PR open names the check or the review the session has not done yet.
# owners: tool:gate-review.sh
# Off switch: delete this pack and reinstall the rules (control row context.route-check-before-done).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
KIND="$(hl_segs | awk -F'\t' '
  { n = split($2, a, " ")
    if ($1 == "gh" && a[1] == "pr" && a[2] == "create") { print "ship"; exit }
    if ($1 != "git") next
    i = 1; while (i <= n && a[i] ~ /^-/) { if (a[i] == "-C" || a[i] == "-c") i++; i++ }
    if (a[i] == "commit") { print "commit"; exit }
    if (a[i] == "push") { for (j = i + 1; j <= n; j++) if (a[j] ~ /^(-n|--dry-run|-d|--delete)$/) next; print "ship"; exit } }')"
[ -n "$KIND" ] || exit 0
hl_tool gate-review bin/gate-review.sh >/dev/null || exit 0  # the review record it points at; silent where that tool does not resolve
hl_more
[ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0

# The session's tool calls, in order: when the last edit came, when the last test or check ran, and whether a review ran.
STATE="$(tail -n 4000 "$HL_TP" | jq -rs '
  [ .[] | (.message? // empty) | select(type == "object") | (.content? // empty) | select(type == "array") | .[] | select(.type == "tool_use") ] as $c
  | ($c | to_entries | map(select((.value.name | test("^(Write|Edit|MultiEdit|NotebookEdit)$")) and ((.value.input.file_path // "") | test("scratchpad|\\.(md|txt|json)$") | not)) | .key) | last // -1) as $e
  | ($c | to_entries | map(select(.value.name == "Bash" and ((.value.input.command // "") | test("pytest|unittest|\\b(ruff|mypy|pyright|flake8|tox|nox)\\b|test-suite-run|(npm|yarn|pnpm|bun) (run )?test|cargo test|go test|(make|just) test|\\.test\\.sh|vitest|jest|playwright|bats|lint|ci-wait|terraform (plan|validate)|python3? +(-m +(pytest|unittest|doctest|mypy|ruff|pyflakes|compileall)|-c|[^ ]+\\.py)"))) | .key) | last // -1) as $k
  | ($c | map(select((.input | tostring) | test("audit-review-fanout|gate-review"))) | length) as $r
  | "\(if $e > $k then "unchecked" else "ok" end) \(if $r > 0 then "reviewed" else "unreviewed" end)"' 2>/dev/null)" || exit 0
MSG=''
case "$STATE" in
  unchecked*) R="this repo's own test command"; ! hl_harbor_tree || R='`test-suite-run --select <paths>`, or the script itself'
    MSG="No test or check has run since your last edit: run it now ($R) and say what ran. Anything this session reports as done, a number or an exists-or-absent goes through the audit-claims skill first." ;;
esac
if [ "$KIND" = ship ]; then
  case "$STATE" in
    *unreviewed) MSG="${MSG:+$MSG }This change has no review yet in this session: run the audit-review-fanout skill on the diff before it leaves (read ~/.claude/skills/audit-review-fanout/SKILL.md)." ;;
  esac
fi
[ -n "$MSG" ] || exit 0
hl_route route-check-before-done "$MSG"
