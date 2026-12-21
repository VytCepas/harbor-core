#!/usr/bin/env sh
# gate-push-by-hand.sh (harbor#1706) — a raw `git push` that bin/gate-push.sh can do instead: `git [-C d] push [-u] [<remote> [HEAD|<branch>]]` in a repo whose pre-push hook calls `gate-push check`.
# stdin is the hook payload; stdout is the note. This runs outside the sandbox on a repo the agent can write: git is read-only here (rev-parse, config,
# symbolic-ref, remote) and goes through gs_env; nothing reads the work tree. PRECISION OVER REACH (CONSTITUTION 2.11): a quoted word, a variable,
# a command that could move the directory, git dir or branch, or anything not recognised means no note.
# Known limit: a core.hooksPath in the global config or an [include] is not judged, so such a repo can get no note or a wrong one.
set -u

IN="$(head -c 65536 || true)"
CMD="$(printf '%s' "$IN" | jq -r '.tool_input.command // empty' 2>/dev/null || true)"
[ -n "$CMD" ] || exit 0
case "$CMD" in *git*push*) ;; *) exit 0 ;; esac

# A quoted string becomes the word __Q__ (an unknown operand), a heredoc body is dropped, `2>&1` is not a separator.
CMD="$(printf '%s\n' "$CMD" | awk '
  /<<-?[ ]*['\''"]?[A-Za-z_][A-Za-z0-9_]*['\''"]?/ && !skip {
    t = $0; sub(/^.*<<-?[ ]*/, "", t); gsub(/['\''"]/, "", t); sub(/[^A-Za-z0-9_].*$/, "", t)
    if (t != "") { term = t; skip = 1; print; next }
  }
  skip { s = $0; gsub(/^[ \t]+|[ \t]+$/, "", s); if (s == term) skip = 0; next }
  { print }' | sed -e "s/'[^']*'/__Q__/g" -e 's/"[^"]*"/__Q__/g' -e 's/[0-9]*>&[0-9]*//g' -e 's/&&/\
/g' -e 's/;/\
/g')"
# A quote still open on any line (a multi-line message, an apostrophe): the lines after it are not commands we can read.
case "$CMD" in *\'*|*\"*) exit 0 ;; esac

# The accept-list. Before the push only: a first-segment `cd <dir>`, and `git [-C <dir>] add|commit|status|diff|log`. The push itself:
# only -u, at most <remote> and one more word. Prints `<dir> <-u|-> <remote|-> <word|->` for the first push, nothing otherwise.
HIT="$(printf '%s\n' "$CMD" | awk '
  function plain(s) { return (s ~ /^[A-Za-z0-9_.\/:@+=,-]+$/ && index(s, "__Q__") == 0) }
  function has(s, chars,   i) { for (i = 1; i <= length(chars); i++) if (index(s, substr(chars, i, 1))) return 1; return 0 }
  function join(a, t) { if (a == "?" || !plain(t)) return "?"; if (t ~ /^\//) return t; return (a == "" ? t : a "/" t) }
  BEGIN { dir = ""; seg = 0; bad = 0; hit = "" }
  { line = $0; sub(/^[ \t]+/, "", line); sub(/[ \t]+$/, "", line)
    if (line == "") next
    seg++
    if (line ~ /^git([ \t]+-C[ \t]+[^ \t]+)*[ \t]+push([ \t]|$)/) {
      cut = line; rest = ""
      if (match(cut, /[|<>]/)) { rest = substr(cut, RSTART); cut = substr(cut, 1, RSTART - 1) }
      if (rest ~ /^[<>]/) {   # a redirect ends the push: `2>f` strips its fd; one target word may follow, then only a pipe
        sub(/[ \t]+[0-9]+$/, "", cut)
        sub(/^[<>]+[ \t]*/, "", rest); sub(/^[^ \t|]+/, "", rest); sub(/^[ \t]+/, "", rest)
        if (rest != "" && rest !~ /^\|/) { bad = 1; exit } }
      sub(/[ \t]+$/, "", cut)
      if (has(cut, "&(){}`$\\#*?!~[]")) { bad = 1; exit }
      n = split(cut, w, /[ \t]+/); d = dir; j = 2
      while (w[j] == "-C") { d = join(d, w[j + 1]); j += 2 }
      if (d == "?") { bad = 1; exit }
      u = "-"; np = 0
      for (k = j + 1; k <= n; k++) {
        x = w[k]
        if (x == "-u" || x == "--set-upstream") { u = "-u"; continue }
        if (x == "" || x ~ /^-/ || !plain(x)) { bad = 1; exit }
        pos[++np] = x }
      if (np > 2) { bad = 1; exit }
      hit = (d == "" ? "-" : d) " " u " " (np >= 1 ? pos[1] : "-") " " (np >= 2 ? pos[2] : "-")
      exit }
    if (has(line, "|&(){}`$<>\\#*?!~[]")) { bad = 1; exit }
    n = split(line, w, /[ \t]+/)
    if (w[1] == "cd") { if (seg != 1 || n != 2 || w[2] ~ /^-/) { bad = 1; exit }; dir = join("", w[2]); if (dir == "?") { bad = 1; exit }; next }
    if (w[1] != "git") { bad = 1; exit }
    j = 2
    while (w[j] == "-C") { if (!plain(w[j + 1])) { bad = 1; exit }; j += 2 }
    if (w[j] !~ /^(add|commit|status|diff|log)$/) { bad = 1; exit } }
  END { if (!bad && hit != "") print hit }')"
[ -n "$HIT" ] || exit 0
set -f; set -- $HIT; set +f
[ $# -eq 4 ] || exit 0
_d="$1"; _u="$2"; _r="$3"; _t="$4"
[ "$_u" != - ] || _u=''; [ "$_r" != - ] || _r=''; [ "$_t" != - ] || _t=''

# git, read-only and through gs_env (harbor#1278): the library sits beside the repo's bin/ or the installed one; else the same switches here.
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
if [ -f "$_H/../../bin/library-git-safe.sh" ]; then . "$_H/../../bin/library-git-safe.sh"
else
  GS_FLAGS='-c core.attributesFile=/dev/null -c core.fsmonitor=false -c core.hooksPath=/dev/null -c diff.external= -c core.pager=cat -c core.untrackedCache=false -c core.sshCommand=false -c credential.helper= -c protocol.ext.allow=never -c core.fileMode=true'
  gs_env() { env -u GIT_EXTERNAL_DIFF GIT_PAGER=cat GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1 git $GS_FLAGS "$@"; }
fi
# The hook path is read from core.hooksPath, so that one switch is dropped: rev-parse and config start no hook.
GS_FLAGS="${GS_FLAGS%%-c core.hooksPath=/dev/null*}${GS_FLAGS#*-c core.hooksPath=/dev/null}"
# gs_env ignores the user's global git config; push.default and remote.pushDefault decide what a bare push does, so those two are read from it as data.
gl() { for _f in "$HOME/.gitconfig" "${XDG_CONFIG_HOME:-$HOME/.config}/git/config"; do gs_env config --file "$_f" --get "$1" 2>/dev/null && return 0; done; return 1; }
plain() { case "$1" in ''|*[!A-Za-z0-9_./:@+=,-]*) return 1 ;; esac; }

CWD="$(printf '%s' "$IN" | jq -r '.cwd // empty' 2>/dev/null || true)"; [ -n "$CWD" ] || CWD="$(pwd -P)"
case "$_d" in -) DIR="$CWD" ;; /*) DIR="$_d" ;; *) DIR="$CWD/$_d" ;; esac
TOP="$(gs_env -C "$DIR" rev-parse --show-toplevel 2>/dev/null)" || exit 0
plain "$TOP" || exit 0
G() { gs_env -C "$TOP" "$@"; }

# gate-push helps only where the hook git resolves calls `gate-push check`: gate-push dry-runs the hook and refuses a hook that never asks it.
HK="$(G rev-parse --git-path hooks/pre-push 2>/dev/null)" || exit 0
case "$HK" in /*) ;; *) HK="$TOP/$HK" ;; esac
[ -x "$HK" ] && grep -Eq '^[^#]*gate-push(\.sh)?"? check' "$HK" 2>/dev/null || exit 0

# What gate-push does: the current branch, same name, to one remote. It refuses a detached HEAD and a dirty tree by itself.
BR="$(G symbolic-ref --short -q HEAD 2>/dev/null)" || exit 0
plain "$BR" || exit 0
case "$_t" in ''|HEAD|"$BR") ;; *) exit 0 ;; esac
GR="$(G config "branch.$BR.remote" 2>/dev/null || true)"; [ -n "$GR" ] || GR=origin
if [ -z "$_t" ]; then
  # No refspec: git decides what goes where from push.default and the branch config; gate-push must agree with it.
  _pd="$(G config push.default 2>/dev/null || gl push.default || true)"
  case "$_pd" in ''|simple|current|upstream) ;; *) exit 0 ;; esac
  _m="$(G config "branch.$BR.merge" 2>/dev/null || true)"
  case "$_m" in ''|"refs/heads/$BR") ;; *) exit 0 ;; esac
  if [ -z "$_r" ]; then
    PR="$(G config "branch.$BR.pushRemote" 2>/dev/null || G config remote.pushDefault 2>/dev/null || gl remote.pushDefault || true)"
    case "$PR" in ''|"$GR") ;; *) exit 0 ;; esac
  fi
fi
REM="${_r:-$GR}"
plain "$REM" || exit 0
G remote | awk -v r="$REM" '$0 == r { f = 1 } END { exit !f }' || exit 0
# A remote.<name>.push refspec decides what a push sends; gate-push names its own refspec.
[ -z "$(G config --get-all "remote.$REM.push" 2>/dev/null || true)" ] || exit 0

# Always harbor's own gate-push: a repo can point its .git at any git dir, so nothing it carries shows it is harbor. The PATH name works from any
# directory (contracts/shims.tsv); else harbor's checkout by path; neither resolves, no note (SPEC items 9, 11).
if command -v gate-push >/dev/null 2>&1; then RUN="gate-push${_u:+ $_u} $REM"
else
  GP="${PORT_ROOT:-$HOME/port}/harbor/bin/gate-push.sh"; [ -f "$GP" ] || exit 0
  plain "$GP" || exit 0
  RUN="sh $GP${_u:+ $_u} $REM"
fi
[ "$TOP" = "$CWD" ] || RUN="cd $TOP && $RUN"

# The exact command, for hold-push: it names this same command in its hold, so a wired repo gets ONE message (the hold's) and this note stays quiet.
if [ "${GATE_PUSH_RUN_ONLY:-}" = 1 ]; then printf '%s\n' "$RUN"; exit 0; fi
# Under the engine only (HARBOR_CONTEXT_TOUCHED is exported on every tool event, never by a hand run): when hold-push is installed and its register
# row is not shadow, it speaks for this push. Absent, or in shadow, this note speaks.
if [ -n "${HARBOR_CONTEXT_TOUCHED+x}" ]; then
  _pd="${0%/*}"
  if [ -f "$_pd/hold-push.md" ]; then
    _c="${HARBOR_CONTEXT_CONTROLS:-}"
    if [ -z "$_c" ]; then for _x in "$_pd/../../bin/controls.tsv" "$_pd/../../standards/naming/controls.tsv"; do [ -f "$_x" ] && { _c="$_x"; break; }; done; fi
    _m=''; [ -z "$_c" ] || _m="$(awk -F'\t' '$3 == "injection" && $12 == "hold-push" { print $2; exit }' "$_c" 2>/dev/null || true)"
    [ "$_m" = shadow ] || exit 0
  fi
fi

# Single-quoted format: lint admission.no-dirname reads an unquoted `sh $GP` as a hook running a script.
printf '%s\n' 'This repo'\''s pre-push hook calls `gate-push`, so push with `'"$RUN"'` instead of a raw `git push`: it runs the checks
before git connects, then pushes in seconds. A raw push takes the GitHub App token at connect and runs the hook after, so a long hook
outlives the token and ends in HTTP 401 or the 600 s tool timeout (harbor#1706: 65 of 401 raw pushes in 14 days got a 401, 77 timed out).
Run it with the sandbox disabled: the pass key sits under `secrets/`, which the sandbox cannot read. It pushes only branch `'"$BR"'` to `'"$REM"'`
(no force, tags or deletes) and needs tracked changes committed; for any other push use git.
Either way a push is outward: push on a yes to it, or where your brief or the repo'\''s written rules allow it; else ask in one line first.'
