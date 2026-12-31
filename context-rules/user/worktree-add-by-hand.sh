#!/usr/bin/env sh
# A worktree added by hand (harbor#1706): `git [-C d] worktree add ...` as a command word. The path is derived; `<harbor checkout>` when none is found.
# PRECISION OVER REACH (CONSTITUTION 2.11): quoted text and heredocs are data. stdin is the hook payload; stdout is the note.
set -u

CMD="$(jq -r '.tool_input.command // empty' 2>/dev/null | head -c 65536 || true)"
[ -n "$CMD" ] || exit 0
CMD="$(printf '%s\n' "$CMD" | awk '
  /<<-?[ ]*['\''"]?[A-Za-z_][A-Za-z0-9_]*['\''"]?/ && !skip {
    t = $0; sub(/^.*<<-?[ ]*/, "", t); gsub(/['\''"]/, "", t); sub(/[^A-Za-z0-9_].*$/, "", t)
    if (t != "") { term = t; skip = 1; print; next }
  }
  skip { s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == term) skip = 0; next }
  { print }' | sed -e "s/'[^']*'//g" -e 's/"[^"]*"//g')"
case "$CMD" in *worktree*add*) ;; *) exit 0 ;; esac

HIT="$(printf '%s\n' "$CMD" | tr ';&|(){}' '\n\n\n\n\n\n\n' | awk '
  { n = split($0, w, /[ \t]+/); i = 1
    while (i <= n && (w[i] == "" || w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w[i] == "time" || w[i] == "nohup" || w[i] == "env")) i++
    if (i > n) next
    b = w[i]; sub(/^.*\//, "", b)
    if (b != "git") next
    for (j = i + 1; j <= n; j++) {
      if (w[j] == "-C" || w[j] == "-c") { j++; continue }
      if (w[j] == "" || w[j] ~ /^-/) continue
      if (w[j] == "worktree" && w[j + 1] == "add") print "hit"
      break } }')"
[ -n "$HIT" ] || exit 0

# The main checkout is the common git dir's parent: derived, never a path written here.
GC="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
WT=''; [ -z "$GC" ] || WT="${GC%/.git}/bin/worktree.sh"
[ -f "$WT" ] || WT="${PORT_ROOT:-$HOME/port}/harbor/bin/worktree.sh"
# The PATH name works from any directory (contracts/shims.tsv, SPEC item 9); the checkout's script is the fallback, and with neither there is no command to name.
# The deployed copy by its path comes first: it is the one row outside the sandbox (contracts/confinement-excluded.txt); the PATH name is confined.
_dc="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/bin/worktree.sh"
if [ -f "$_dc" ] && [ -f "${_dc%/*}/../.harbor-manifest" ]; then WTC="$_dc"
elif command -v worktree >/dev/null 2>&1; then WTC='worktree'
else [ -f "$WT" ] || exit 0; WTC="sh $WT"; fi

# A single-quoted format: lint admission.no-dirname reads an unquoted `sh $WT` as a hook running worktree.sh.
printf '%s\n' 'Add a worktree with `'"$WTC"' new <branch>`, not by hand: it branches off origin/main, puts the tree under
$PORT_ROOT/.worktrees/<repo>/, links the memory store of the new tree and checks the branch name. A bare `git worktree add`
inside the Claude sandbox fails halfway (`.git/config` and `.git/worktrees` are read-only there), leaving a branch
with no upstream and no tree, and was the common way to start one here (1,059 direct calls, 113 failed halfway, in 14 days).
`new` writes the same paths, so it runs outside the sandbox only as the deployed copy named by its path, alone as the whole
command (`<config dir>/bin/worktree.sh new <branch>`: no `sh` prefix, chain, pipe or redirect, and the `worktree` PATH name
is not that row; harbor/D-100, needs confinement_strict). It works on the repo you stand in: for another one, `cd` there in a
call of its own first, because a variable before the command keeps it inside the sandbox. It never touches the main checkout.'
