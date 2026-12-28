#!/usr/bin/env sh
# project-pointer.sh (harbor#173 · A6) — buy back the reach repo-scoping costs.
# Run by hooks/injection-rule/injection-rule.sh at SessionStart with cwd = the session's repo.
#
# THE TRADE THIS IMPLEMENTS, MEASURED (docs/reports/evals.md E7). Skill descriptions stack
# with projects: twelve ambient skills cost 5,710 B of every session, and at ten
# projects a box-level layout costs 35,770 B in descriptions alone — 149% of the
# whole context ceiling before CLAUDE.md exists. Repo-scoping makes that slope
# flat, and it is not free: from OUTSIDE the repo a session scored 1/4 at 17.5
# turns, because it no longer knew the capability existed. A pointer of about 230
# bytes restored 4/4 at 3.0 turns. So the pointer is not a nicety on top of
# repo-scoping — it is the half that makes repo-scoping affordable.
#
# NAMES ONLY (harbor#1706): one line per project cost about 2.6 KB a session and the list was rarely used. The paths and
# what each covers stay in the registry, which the line names. Run the script to see the size.
#
# A REGISTRY, NOT A HARDCODED LIST. `projects.tsv` sits next to this file and the
# operator edits it; a new project is one line. Hardcoding the three that exist
# today would make the fourth an edit to a shell script inside an installed
# floor, which is the shape nobody performs and everybody works around.
#
# THE CURRENT REPO IS OMITTED. Its own skills are already loaded, and pack 40
# names the hidden ones. Telling a session where it already is, is the kind of
# always-true line that trains a reader to skim the whole channel.
set -eu

# harbor#813: no dirname fork. A failed or unresolvable $(dirname) left SELF_DIR at the cwd, reading ./projects.tsv from it.
case "$0" in */*) SELF_DIR="${0%/*}" ;; *) SELF_DIR=. ;; esac
REG="$SELF_DIR/projects.tsv"
[ -f "$REG" ] && [ -f "$SELF_DIR/route-lib.sh" ] || exit 0
. "$SELF_DIR/route-lib.sh"
hl_operator_here || exit 0   # silent where nobody attends, and in a tree outside the workspace root (harbor#1801)

# PHYSICAL PATHS ON BOTH SIDES, and this was a real defect before the suite found
# it. `git rev-parse --show-toplevel` resolves symlinks; the registry's row for the measurement repo (resolved through the repo registry)
# does not. On any box where the home or the project sits behind a link — which
# on macOS includes every temp dir, `/tmp` being a symlink to `/private/tmp` —
# the two spellings of one directory compared unequal and the pointer told a
# session, at length, about the repo it was already standing in. Lint D2 exists
# because the identical string-vs-physical mistake let an installer past a live
# gate; it is the same bug wearing different clothes.
_phys() { CDPATH='' cd -P -- "$1" 2>/dev/null && pwd -P || printf '%s' "$1"; }
HERE="$(_phys "$(git rev-parse --show-toplevel 2>/dev/null || pwd)")"

# A LINKED WORKTREE IS THE SAME PROJECT, AND THE WORKING-TREE PATH SAYS IT IS
# NOT. This is the third spelling of one directory to fool this comparison —
# after the /tmp symlink above, and lint D2's trailing slash — and it is the one
# that had teeth, because the whole of this box's harbor work happens in
# worktrees. Measured 2026-08-28: five harbor worktrees on this box, and every
# session in the four linked ones was told it was in no registered project, then
# handed `harbor` in the list of projects it does NOT carry. The session
# governing harbor was told to go and read harbor.
#
# `--git-common-dir` IS THE IDENTITY. It resolves to the SAME `<main>/.git` from
# every worktree of a repository, which is precisely the equivalence wanted:
# `.git` (relative) in the main checkout, an absolute `<main>/.git` in a linked
# one. Empty for a non-repo directory, which stays its own identity.
_repo_root() {
  _c="$(cd "$1" 2>/dev/null && git rev-parse --git-common-dir 2>/dev/null)" || return 1
  [ -n "$_c" ] || return 1
  case "$_c" in /*) : ;; *) _c="$1/$_c" ;; esac
  _phys "$(dirname -- "$_c")"
}
HERE_ID="$(_repo_root "$(pwd)" || printf '%s' "$HERE")"

out=''
n=0
while IFS='	' read -r name path _covers; do
  case "$name" in ''|'#'*) continue ;; esac
  [ -n "$path" ] || continue
  # ~ is expanded here rather than in the file, so the registry stays readable
  # and carries no absolute home path (CONSTITUTION §3).
  case "$path" in '~/'*) path="$HOME/${path#'~/'}" ;; esac
  [ -d "$path" ] || continue
  # TWO WAYS TO BE THE CURRENT PROJECT: the working tree IS the registered path,
  # or both resolve to one repository. The second is guarded by requiring the
  # registered path to be its own repo root — without that, registering a
  # SUBDIRECTORY of a repo would silently claim every session anywhere in it.
  _pid="$(_repo_root "$path" 2>/dev/null || true)"
  if [ "$(_phys "$path")" = "$HERE" ] || \
     { [ -n "$_pid" ] && [ "$_pid" = "$HERE_ID" ] && [ "$_pid" = "$(_phys "$path")" ]; }
  then continue; fi
  out="${out:+$out, }$name"
  n=$(( n + 1 ))
done < "$REG"

[ "$n" -gt 0 ] || exit 0

# `~` and never an absolute home, same §3 reason as above.
case "$REG" in "$HOME"/*) reg_shown="~/${REG#"$HOME"/}" ;; *) reg_shown="$REG" ;; esac

# "REGISTERED", AND THE WORD IS THE FIX (harbor#181). This said "%d project(s) on
# this box", which counts the REGISTRY and reads as a count of the ESTATE. On
# 2026-08-21 the box carried ELEVEN governed repositories and the registry named
# four, so the line stated "4 projects on this box" to every session while seven
# went unmentioned — six of them carrying `.claude/skills` nobody outside could
# see. A number that is a copy of one list, presented as a fact about another, is
# T2's defect delivered into every session's prefix.
#
# The count is not hedged, because a hedge ("there may be others") is a sentence
# that never becomes false and so never gets fixed. It states what it counted;
# lint IJ3 states what is missing, and that one CAN go quiet.
printf '%d REGISTERED project(s) hold skills not in your listing: %s.\nPaths and what each covers: %s; read a project'"'"'s .claude/skills/ before you rebuild one or call it absent.\n' \
  "$n" "$out" "$reg_shown"
