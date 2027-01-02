#!/usr/bin/env sh
# status-tasks.sh (harbor#1648) — task plans: one PLAN.md checklist per deep task, read by `harbor ui` and the statusline.
#
#   sh status-tasks.sh new <slug> <title>     create <root>/<today>-<slug>/PLAN.md (contracts/task-plan.md) stamped with this
#                                             session, print its path; an existing plan is left untouched and its path printed
#   sh status-tasks.sh list [--json] [--all]  the active plans (--all: every status), newest first: done/total, status, title, path
#   sh status-tasks.sh token <session-id>     one line for the statusline: `task <slug> d/t` for that session's newest active
#                                             plan, nothing when it has none
#   sh status-tasks.sh plan <session-id>      the path of that session's newest active plan, nothing when it has none: where
#                                             gate-review's plan check (gate.review-plan) finds the plan a record should name
#   sh status-tasks.sh validation <PLAN.md>   the plan's `## Validation` rows, one `command<TAB>expected` line each: what the
#                                             audit role runs and `gate-review record --plan` holds the evidence to
#   Exit: 0 done · 1 a plan is malformed (list names it, never as 0/0; validation: no rows) · 2 usage or the root is unreadable
#
# Why (operator decision 2026-11-29): deep work had no "where are we" surface. The plan file is the one source; the console panel and
# the statusline token only read it, so neither can disagree with it. A PLAN.md that does not declare `kind: task-plan` is someone
# else's file and is skipped, not reported.
# Root: HARBOR_STATUS_TASKS_ROOT (default ~/Deliverables). Session: CLAUDE_CODE_SESSION_ID, which Claude Code sets in every Bash call.
# HARBOR_TEST_NOW pins the date for a suite. Removed notes: none.
# VALIDATION (harbor#1833, D-104): a plan created on or after VALIDATION_FROM must carry `## Validation` rows written at scope time,
# `- \`<command>\` → <expected outcome>` (`->` too), so "done" is judged against what was agreed before the work, not the author's
# summary. A plan without one is malformed. Older plans are not refused for it: the contract did not exist when they were written.
# platform: macOS and Linux (mtime through library-fs.sh).
set -eu
case "${1:-}" in
  -h|--help|'') awk 'NR<2{next} /^#/{ sub(/^# ?/,""); if ($0=="") exit; print; next } {exit}' "$0"
                [ -n "${1:-}" ] && exit 0; exit 2 ;;
esac
. "${0%/*}/library-log.sh"; . "${0%/*}/library-fs.sh"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2; log_init status-tasks
ROOT="${HARBOR_STATUS_TASKS_ROOT:-$HOME/Deliverables}"
CMD="$1"; shift
usage() { log_fail "$1"; log_fix "sh $0 --help"; log_end || :; exit 2; }

VALIDATION_FROM=2026-12-21
mtime() { _mt="$(fs_mtime "$1")"; echo "${_mt:-0}"; }

# VALROW: the one definition of a Validation row, shared by parse and validation. valrow(l) is true when l is a list item holding a
# backticked command, then → or ->, then a non-empty expected outcome, neither of them the template's placeholder; vcmd/vexp take it apart.
VALROW='
  function vcmd(l) { if (!match(l, /`[^`]+`/)) return ""; return substr(l, RSTART + 1, RLENGTH - 2) }
  function vexp(l,   i) { i = index(l, "→"); if (i) l = substr(l, i + length("→")); else { i = index(l, "->"); if (!i) return ""; l = substr(l, i + 2) }
                          sub(/^[ \t]+/, "", l); sub(/[ \t\r]+$/, "", l); return l }
  function valrow(l,   c, e) { if (l !~ /^[ \t]*[-*] /) return 0; c = vcmd(l); e = vexp(l)
                               return c != "" && c != "<command>" && e != "" && e != "<expected outcome>" }'

# parse <file>: one TSV line — state, done, total, status, session, title, reason. state is ok | malformed | foreign.
# Tabs and control characters in the title are folded to spaces, so the line stays one row of seven fields.
parse() {
  awk -v vfrom="$VALIDATION_FROM" "$VALROW"'
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
    NR == 1 { if ($0 !~ /^---[ \t\r]*$/) { fm = -1 } else { fm = 1; next } }
    fm == 1 && /^---[ \t\r]*$/ { fm = 2; next }
    fm == 1 {
      k = $0; sub(/:.*/, "", k); k = trim(k); v = $0; sub(/^[^:]*:/, "", v); v = trim(v)
      if (k == "kind") kind = v; else if (k == "title") title = v; else if (k == "status") status = v; else if (k == "session") sess = v
      else if (k == "created") created = v
      next
    }
    /^#/ { inval = ($0 ~ /^##[ \t]+Validation[ \t\r]*$/) }
    /^[ \t]*[-*] \[[ xX]\] / { total++; if ($0 ~ /\[[xX]\]/) done++ }
    inval && valrow($0) { vrows++ }
    END {
      if (kind != "task-plan") { print "foreign"; exit }
      gsub(/[[:cntrl:]]/, " ", title)
      r = ""
      if (fm != 2) r = "the frontmatter is not closed by ---"
      else if (title == "") r = "no title"
      else if (status != "active" && status != "done" && status != "parked") r = "status is \"" status "\", not active, done or parked"
      else if (total + 0 == 0) r = "no checklist items (- [ ] lines)"
      else if (vrows + 0 == 0 && !(created ~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && created < vfrom)) r = "no Validation rows (## Validation, - `<command>` → <expected outcome>)"
      printf "%s\t%d\t%d\t%s\t%s\t%s\t%s\n", (r == "" ? "ok" : "malformed"), done, total, (status == "" ? "-" : status), (sess == "" ? "-" : sess), (title == "" ? "-" : title), (r == "" ? "-" : r)
    }' "$1"
}

# rows: every task plan under ROOT as TSV, newest first — mtime, state, done, total, status, session, title, reason, path
rows() {
  [ -d "$ROOT" ] || return 0
  for f in "$ROOT"/*/PLAN.md; do
    [ -f "$f" ] || continue
    _p="$(parse "$f")"
    case "$_p" in foreign*) continue ;; esac
    printf '%s\t%s\t%s\n' "$(mtime "$f")" "$_p" "$f"
  done | sort -t "$(printf '\t')" -k1,1nr
}

case "$CMD" in
  new)
    [ $# -eq 2 ] || usage "new takes <slug> <title>"
    SLUG="$1"; TITLE="$(printf '%s' "$2" | tr -d '\000-\037')"
    printf '%s' "$SLUG" | grep -Eq '^[a-z0-9][a-z0-9-]{0,47}$' || usage "slug '$SLUG' is not lowercase letters, digits and hyphens (max 48)"
    [ -n "$TITLE" ] || usage "the title is empty"
    if [ -n "${HARBOR_TEST_NOW:-}" ]; then
      DAY="$(date -u -r "$HARBOR_TEST_NOW" +%Y-%m-%d 2>/dev/null || date -u -d "@$HARBOR_TEST_NOW" +%Y-%m-%d)"
    else DAY="$(date +%Y-%m-%d)"; fi
    SESS="${CLAUDE_CODE_SESSION_ID:--}"
    printf '%s' "$SESS" | grep -Eq '^[A-Za-z0-9-]+$' || SESS="-"
    DIR="$ROOT/$DAY-$SLUG"; F="$DIR/PLAN.md"
    if [ -f "$F" ]; then printf '%s\n' "$F"; exit 0; fi
    mkdir -p "$DIR"
    cat > "$F.tmp.$$" <<EOF
---
kind: task-plan
title: $TITLE
status: active
session: $SESS
created: $DAY
---

# $TITLE

## Scope

- Purpose (the decision this feeds):
- Audience:
- In scope (layers, levels):
- Out of scope:
- Sources of truth:
- Live spend approved:

## Validation

One row per outcome, written now, before the work: the command that shows it and what it must print. The audit role runs these
rows and gate-review holds the evidence to them; the author's summary is not the check.

- \`<command>\` → <expected outcome>

## Checklist

- [ ] Scope round answered and recorded above
- [ ] Validation rows written above, before any work
- [ ] Deliverable written beside this file
- [ ] Second reader (audit-claims) passed
- [ ] Every Validation row run by someone who did not write the work
EOF
    mv "$F.tmp.$$" "$F"
    printf '%s\n' "$F" ;;

  list)
    JSON=0; ALL=0
    for a in "$@"; do case "$a" in --json) JSON=1 ;; --all) ALL=1 ;; *) usage "unknown flag '$a'" ;; esac; done
    [ ! -e "$ROOT" ] || [ -r "$ROOT" ] || usage "the root $ROOT is not readable"
    R="$(rows)"
    BAD="$(printf '%s\n' "$R" | awk -F '\t' '$2 == "malformed"' | grep -c . || true)"
    SEL="$(printf '%s\n' "$R" | awk -F '\t' -v all="$ALL" 'NF >= 9 && (all == 1 || $2 == "malformed" || $5 == "active")')"
    if [ "$JSON" = 1 ]; then
      command -v jq >/dev/null 2>&1 || { log_fail "jq is required for --json"; log_fix "$(pkg_hint jq)"; log_end || :; exit 2; }
      printf '%s\n' "$SEL" | jq -R -s -c '[split("\n")[] | select(length > 0) | split("\t")
        | {updated: (.[0] | tonumber), state: .[1], done: (.[2] | tonumber), total: (.[3] | tonumber), status: .[4],
           session: .[5], title: .[6], problem: (if .[7] == "-" then null else .[7] end), path: .[8],
           slug: (.[8] | split("/") | .[-2] | sub("^[0-9]{4}-[0-9]{2}-[0-9]{2}-"; ""))}]'
    elif [ -z "$SEL" ]; then
      printf 'no %stask plans under %s\n' "$([ "$ALL" = 1 ] || echo 'active ')" "$ROOT"
    else
      printf '%s\n' "$SEL" | awk -F '\t' '{
        p = ($2 == "malformed") ? "MALFORMED: " $8 : $3 "/" $4
        printf "%-12s %-7s %s\n             %s\n", p, $5, $7, $9 }'
    fi
    [ "${BAD:-0}" -eq 0 ] || exit 1 ;;

  token)
    [ $# -eq 1 ] || usage "token takes <session-id>"
    printf '%s' "$1" | grep -Eq '^[A-Za-z0-9-]+$' || exit 0
    rows | awk -F '\t' -v s="$1" '$2 == "ok" && $5 == "active" && $6 == s {
      n = split($9, a, "/"); slug = a[n - 1]; sub(/^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]-/, "", slug)
      if (length(slug) > 24) slug = substr(slug, 1, 23) "…"
      printf "task %s %d/%d\n", slug, $3, $4; exit }' ;;

  plan)
    [ $# -eq 1 ] || usage "plan takes <session-id>"
    printf '%s' "$1" | grep -Eq '^[A-Za-z0-9-]+$' || exit 0
    rows | awk -F '\t' -v s="$1" '$2 == "ok" && $5 == "active" && $6 == s { print $9; exit }' ;;

  validation)
    [ $# -eq 1 ] || usage "validation takes <PLAN.md>"
    [ -f "$1" ] && [ -r "$1" ] || usage "no readable plan at $1"
    _rows="$(awk "$VALROW"'
      /^#/ { inval = ($0 ~ /^##[ \t]+Validation[ \t\r]*$/); next }
      inval && valrow($0) { c = vcmd($0); e = vexp($0); gsub(/\t/, " ", c); gsub(/\t/, " ", e); print c "\t" e }' "$1")"
    [ -n "$_rows" ] || { log_fail "no Validation rows in $1"; log_fix "add - \`<command>\` → <expected outcome> lines under ## Validation (contracts/task-plan.md)"; log_end || :; exit 1; }
    printf '%s\n' "$_rows" ;;

  *) usage "unknown command '$CMD'" ;;
esac
