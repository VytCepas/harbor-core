#!/usr/bin/env sh
# gate-push-by-hand.sh (harbor#1706) — a raw `git push` where bin/gate-push.sh can push the same thing: `git [-C d] push [-u] [<remote> [HEAD|<branch>]]` as a command word,
# in a work tree whose pre-push hook calls `gate-push check`. Silent for every push gate-push cannot do. stdin is the hook payload; stdout is the note.
# PRECISION OVER REACH (CONSTITUTION 2.11): quoted text and heredocs are data; a path or remote that cannot be derived means no note.
set -u

IN="$(head -c 65536 || true)"
CMD="$(printf '%s' "$IN" | jq -r '.tool_input.command // empty' 2>/dev/null || true)"
[ -n "$CMD" ] || exit 0
CMD="$(printf '%s\n' "$CMD" | awk '
  /<<-?[ ]*['\''"]?[A-Za-z_][A-Za-z0-9_]*['\''"]?/ && !skip {
    t = $0; sub(/^.*<<-?[ ]*/, "", t); gsub(/['\''"]/, "", t); sub(/[^A-Za-z0-9_].*$/, "", t)
    if (t != "") { term = t; skip = 1; print; next }
  }
  skip { s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == term) skip = 0; next }
  { print }' | sed -e "s/'[^']*'//g" -e 's/"[^"]*"//g')"
case "$CMD" in *git*push*) ;; *) exit 0 ;; esac

# The first push that gate-push can carry: only -u as an option, at most <remote> and HEAD-or-branch. `cd X` and `-C X` build the directory
# ('?' when it holds a variable); a `git commit` earlier in the command means the tree will be clean by the time the push runs.
HIT="$(printf '%s\n' "$CMD" | tr ';&|(){}' '\n\n\n\n\n\n\n' | awk -v home="$HOME" '
  function join(a, t) {
    if (t ~ /[$`]/ || a == "?") return "?"
    if (t ~ /^~/) t = home substr(t, 2)
    if (t ~ /^\//) return t
    return (a == "" ? t : a "/" t)
  }
  BEGIN { dir = ""; cm = 0 }
  { n = split($0, w, /[ \t]+/); i = 1
    while (i <= n && (w[i] == "" || w[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ || w[i] == "time" || w[i] == "nohup" || w[i] == "env")) i++
    if (i > n) next
    b = w[i]; sub(/^.*\//, "", b)
    if (b == "cd") { if (w[i + 1] == "" || w[i + 1] ~ /^-/) dir = "?"; else dir = join(dir, w[i + 1]); next }
    if (b != "git") next
    d = dir
    for (j = i + 1; j <= n; j++) {
      if (w[j] == "-C") { d = join(d, w[j + 1]); j++; continue }
      if (w[j] == "-c") { j++; continue }
      if (w[j] == "" || w[j] ~ /^-/) continue
      break }
    if (w[j] == "commit") { cm = 1; next }
    if (w[j] != "push") next
    u = "-"; np = 0; bad = 0
    for (k = j + 1; k <= n; k++) {
      x = w[k]
      if (x == "") continue
      if (x ~ /^#/) break
      if (x ~ /^[0-9]*[<>]/) { if (x ~ /^[0-9]*>>?$/ || x ~ /^[0-9]*<$/) k++; continue }
      if (x == "-u" || x == "--set-upstream") { u = "-u"; continue }
      if (x ~ /^-/) { bad = 1; break }
      pos[++np] = x }
    if (bad || np > 2) next
    print (d == "" ? "-" : d), u, (np >= 1 ? pos[1] : "-"), (np >= 2 ? pos[2] : "-"), cm
    exit }' || true)"
[ -n "$HIT" ] || exit 0
set -f; set -- $HIT; set +f
[ $# -eq 5 ] || exit 0
_d="$1"; _u="$2"; _r="$3"; _t="$4"; _c="$5"
[ "$_u" != - ] || _u=''; [ "$_r" != - ] || _r=''; [ "$_t" != - ] || _t=''
[ "$_d" != '?' ] || exit 0

CWD="$(printf '%s' "$IN" | jq -r '.cwd // empty' 2>/dev/null || true)"; [ -n "$CWD" ] || CWD="$(pwd -P)"
case "$_d" in -) DIR="$CWD" ;; /*) DIR="$_d" ;; *) DIR="$CWD/$_d" ;; esac
TOP="$(git -C "$DIR" rev-parse --show-toplevel 2>/dev/null)" || exit 0
G() { git -C "$TOP" "$@"; }

# gate-push helps only where the hook git resolves calls `gate-push check`: gate-push dry-runs the hook and refuses a hook that never asks it.
HK="$(G rev-parse --git-path hooks/pre-push 2>/dev/null)" || exit 0
case "$HK" in /*) ;; *) HK="$TOP/$HK" ;; esac
[ -x "$HK" ] && grep -Eq '^[^#]*gate-push(\.sh)?"? check' "$HK" 2>/dev/null || exit 0

# What gate-push does: the current branch, same name, to one remote; it refuses a detached HEAD and uncommitted tracked changes.
BR="$(G symbolic-ref --short -q HEAD 2>/dev/null)" || exit 0
case "$_t" in ''|HEAD|"$BR") ;; *) exit 0 ;; esac
[ "$_c" = 1 ] || G diff --quiet HEAD -- 2>/dev/null || exit 0
GR="$(G config "branch.$BR.remote" 2>/dev/null || true)"; [ -n "$GR" ] || GR=origin
if [ -z "$_t" ]; then
  # No refspec: git decides what goes where from push.default and the branch config; gate-push must agree with it.
  case "$(G config push.default 2>/dev/null || true)" in ''|simple|current|upstream) ;; *) exit 0 ;; esac
  _m="$(G config "branch.$BR.merge" 2>/dev/null || true)"
  case "$_m" in ''|"refs/heads/$BR") ;; *) exit 0 ;; esac
  if [ -z "$_r" ]; then
    PR="$(G config "branch.$BR.pushRemote" 2>/dev/null || G config remote.pushDefault 2>/dev/null || true)"
    case "$PR" in ''|"$GR") ;; *) exit 0 ;; esac
  fi
fi
REM="${_r:-$GR}"
G remote | awk -v r="$REM" '$0 == r { f = 1 } END { exit !f }' || exit 0

# gate-push is the checkout's own when the repo carries one (harbor and its worktrees), else harbor's, else a placeholder.
GP="$TOP/bin/gate-push.sh"
[ -f "$GP" ] || GP="${PORT_ROOT:-$HOME/port}/harbor/bin/gate-push.sh"
[ -f "$GP" ] || GP='<harbor checkout>/bin/gate-push.sh'
q() { case "$1" in *[!A-Za-z0-9_./:@+=,-]*) printf "'%s'" "$1" ;; *) printf '%s' "$1" ;; esac; }
RUN="sh $(q "$GP")${_u:+ $_u} $(q "$REM")"
[ "$TOP" = "$CWD" ] || RUN="cd $(q "$TOP") && $RUN"

# Single-quoted format: lint admission.no-dirname reads an unquoted `sh $GP` as a hook running a script.
printf '%s\n' 'This repo'\''s pre-push hook calls `gate-push`, so push with `'"$RUN"'` instead of a raw `git push`: it runs the checks
before git connects, then pushes in seconds. A raw push takes the GitHub App token at connect and runs the hook after, so a long hook
outlives the token and ends in HTTP 401 or the 600 s tool timeout (harbor#1706: 65 of 401 raw pushes in 14 days got a 401, 77 timed out).
Run it with the sandbox disabled: the pass key sits under `secrets/`, which the sandbox cannot read. It pushes only branch `'"$BR"'` to `'"$REM"'`
(no force, tags or deletes) and needs tracked changes committed; for any other push use git.'
