#!/usr/bin/env sh
# hold-branch-delete: deleting a branch this session did not create gets the restore note once per exact command; cleanup needs
# no yes (harbor/D-102).
# owners: -
# Off switch: delete this pack and reinstall the rules (control row context.hold-branch-delete).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0

BR="$(hl_segs | awk -F'\t' '
  $1 != "git" { next }
  { n = split($2, a, " "); i = 1
    while (i <= n && a[i] ~ /^-/) { if (a[i] == "-C" || a[i] == "-c") i++; i++ }
    sub_ = a[i]; force = 0; del = 0
    if (sub_ == "branch") {
      for (j = i + 1; j <= n; j++) {
        if (a[j] ~ /^-[A-Za-z]+$/) { if (a[j] ~ /D/) { force = 1; del = 1 } if (a[j] ~ /d/) del = 1; if (a[j] ~ /f/) force = 1 }
        else if (a[j] == "--delete") del = 1
        else if (a[j] == "--force") force = 1 }
      if (!(del && force)) next
      for (j = i + 1; j <= n; j++) if (a[j] !~ /^-/) print a[j]
      next }
    if (sub_ == "push") {
      for (j = i + 1; j <= n; j++) if (a[j] ~ /^(--delete|-d)$/) del = 1
      rem = 0; skip = 0
      for (j = i + 1; j <= n; j++) { if (a[j] ~ /^-/) continue
        if (!rem) { rem = 1; continue }
        if (skip) { skip = 0; continue }
        # A tag is not a branch: `--delete tag v1`, a refs/tags/ name, `:refs/tags/v1`.
        if (a[j] == "tag") { skip = 1; continue }
        if (a[j] ~ /^(:)?refs\/tags\//) continue
        if (del) { b = a[j]; sub(/^refs\/heads\//, "", b); print b }
        else if (a[j] ~ /^:/) { b = substr(a[j], 2); sub(/^refs\/heads\//, "", b); print b } } } }')"
[ -n "$BR" ] || exit 0
hl_more

THEIRS=''
for b in $BR; do
  case "$b" in *[!A-Za-z0-9._/-]*|'') THEIRS="$THEIRS $b"; continue ;; esac
  # Escape the dots so a name is not a pattern; a creation line is a tool call's command, not prose.
  eb="$(printf '%s' "$b" | sed 's/[.]/[.]/g')"
  # Creation forms: checkout -b/-B, switch -c/-C/--create, worktree add [<path>] -b/-B <b>, worktree.sh new, git branch <b>, push <remote> HEAD:<b>.
  PRE='(git ([-]C [^ ]+ |-c [^ ]+ )*|(sh )?([^ "]*/)?)'
  CRE='(checkout -[bB] |switch -[cC] |switch --create |worktree add -[bB] |worktree add [^ ]+ -[bB] |worktree\.sh new |branch |push ([^ ]+ )*[^ ]+ HEAD:(refs/heads/)?)'
  if [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ] && grep -Eq "\"command\": *\"(([^\"\\\\]|\\\\.)*(&& *|\\|\\| *|; *|\\\\n *))?$PRE$CRE$eb([^A-Za-z0-9._/-]|\\\\|\")" "$HL_TP" 2>/dev/null; then continue; fi
  THEIRS="$THEIRS $b"
done
[ -n "$THEIRS" ] || exit 0

# harbor/D-102: cleanup needs no yes, attended or not; what makes it safe is a sha to restore from.
hl_route hold-branch-delete "hold-branch-delete: this session did not create${THEIRS}. Cleaning up a merged or abandoned branch needs no yes (harbor/D-102): first print its tip sha (git rev-parse, or git ls-remote for a remote) and put it in your report, so git branch <name> <sha> restores it. Deleting a remote branch closes its open PR."
