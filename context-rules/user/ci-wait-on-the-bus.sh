#!/usr/bin/env sh
# A session polling CI (harbor#1367): `gh pr checks` or `gh run` inside a wait, or a `--watch`.
#
# Every runner this box hosts puts ci.job.done on the event bus, and `harbor event ci <owner/repo>#<n>`
# (bin/ci-wait.sh) sleeps on it and reads the checks once per finished job. A poll costs a GitHub read every
# interval and, measured 2026-10-25, waited 31 minutes on review/decision, a status that is not CI.
#
# PRECISION OVER REACH (CONSTITUTION §2.11). It fires only on a read that is being REPEATED:
#   · `gh run watch`, or `gh pr checks … --watch`;
#   · `gh pr checks`, `gh pr view` or `gh run view|list` inside `wait-for`, `watch`, a `while`/`until` loop (not
#     `while read`), or a `for` loop that sleeps (harbor#1010).
# A single `gh pr checks <n>` is a read, not a wait, and never fires; nor does a command already using
# `harbor event ci` or `ci-wait.sh`. A heredoc body is documentation and is stripped first.
#
# stdin is the hook payload; stdout is the note (empty = no note).
set -u

CMD="$(jq -r '.tool_input.command // empty' 2>/dev/null | head -c 65536 || true)"
[ -n "$CMD" ] || exit 0
CMD="$(printf '%s\n' "$CMD" | awk '
  /<<-?[ ]*['\''"]?[A-Za-z_][A-Za-z0-9_]*['\''"]?/ && !skip {
    t = $0; sub(/^.*<<-?[ ]*/, "", t); gsub(/['\''"]/, "", t); sub(/[^A-Za-z0-9_].*$/, "", t)
    if (t != "") { term = t; skip = 1; print; next }
  }
  skip { s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == term) skip = 0; next }
  { print }')"
[ -n "$CMD" ] || exit 0

case "$CMD" in *'event ci '*|*ci-wait.sh*) exit 0 ;; esac
# A hand-rolled repeat, by construction: while/until (never `while read`, which EOF bounds), `watch`, or a `for` that
# sleeps between reads. `gh pr view` is a read people also loop on, so it needs the sleep too (harbor#1010).
_loop() {
  printf '%s\n' "$CMD" | awk '
    /(^|[;&|(){}[:space:]])(until|watch)[[:space:]]/ { f = 1 }
    match($0, /(^|[;&|(){}[:space:]])while[[:space:]]/) {
      r = substr($0, RSTART + RLENGTH); sub(/^[[:space:]]+/, "", r)
      if (r !~ /^(IFS=[^[:space:]]*[[:space:]]+)?read([[:space:]]|$)/) f = 1 }
    /(^|[;&|(){}[:space:]])for[[:space:]]/ { fr = 1 }
    /sleep/ { sl = 1 }
    END { exit !((f && (sl || !need)) || (fr && sl)) }' need="$1"
}
case "$CMD" in *'gh run watch'*) ;; *'gh pr checks'*'--watch'*) ;;
  *'gh pr checks'*|*'gh run view'*|*'gh run list'*)
    case "$CMD" in *wait-for*) ;; *) _loop 0 || exit 0 ;; esac ;;
  *'gh pr view'*)
    case "$CMD" in *wait-for*) ;; *) _loop 1 || exit 0 ;; esac ;;
  *) exit 0 ;;
esac

# A repo that ships its own wait gets that one: its guard names it too, and two orders are none (harbor#1935).
# Not where the command names a repo itself: the script waits on this one's pull requests only.
case "$CMD" in *' -R'*|*' --repo'*|*'://'*) _own='' ;;
  *) _own="$(git -C "${HARBOR_CONTEXT_CWD:-.}" ls-files --full-name -- :/.agents/scripts/watch-pr.sh :/.agents/ship.config 2>/dev/null)" || _own='' ;;
esac
if [ "$_own" = .agents/scripts/watch-pr.sh ]; then
  echo 'This polls CI by hand. Wait with this repo'"'"'s own script instead, in the background (run_in_background) so you are re-invoked when it returns: `.agents/scripts/watch-pr.sh <n>`.'
  exit 0
fi

# The note names a command that runs HERE (SPEC items 9, 11): the PATH name, else `harbor event ci`, else the checkout's script; none resolves, no note.
if command -v ci-wait >/dev/null 2>&1; then R='ci-wait'
elif command -v harbor >/dev/null 2>&1; then R='harbor event ci'
else
  _g="${PORT_ROOT:-$HOME/port}/harbor/bin/ci-wait.sh"
  [ -f "$_g" ] || exit 0
  R="sh $_g"
fi

cat <<EOF
This polls CI by hand. Wait on the event bus instead, in the background so you are re-invoked when it returns:
\`$R <owner/repo>#<n> --timeout 1800\` (run_in_background). It sleeps until a runner this box hosts reports ci.job.done, reads the checks once, and prints one
line: exit 0 green, 1 red, 3 still running at --timeout. It never waits on \`review/decision\`: that status is a person's
review, pending until approved, and a poll for "nothing pending" sat 31 minutes on it with CI green. Where a session opens
its PR with a bare \`gh pr create\` (no pipe after it), that starts the same wait and a banner (event.session-ci-watch); where
the repo has its own script for opening a PR, use the script and the wait above.
Other kinds on the bus, and their emitters: contracts/event-kinds.tsv; any of them can be waited on with
\`harbor event wait '<pattern>' --timeout N\`.
EOF
