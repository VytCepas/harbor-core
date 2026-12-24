#!/usr/bin/env sh
# repo-not-adopted.test.sh (harbor#1278) — the session-start finding through the real engine. A git checkout at depth 1 of
# PORT_ROOT with no registry row, or with a governed=no row, is named, with one `harbor repo adopt` template; a governed repo,
# a directory with no .git, the private layer and a dot directory are not; nothing at all is said when none is left. The list
# is bin/scope-repo-sources.sh --not-adopted's, and a copy of it with the .git test broken turns the fire case silent.
. "$(dirname "$0")/../../lib/core.sh"; t_init
unset CLAUDECODE CLAUDE_CODE_ENTRYPOINT
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"
mkdir -p "$BOX" "$CFG/bin"
cp "$U/repo-not-adopted.md" "$U/repo-not-adopted.sh" "$U/route-lib.sh" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
# The installed pack finds the harbor checkout by HARBOR_SCOPE_REPO, as on a box whose checkout is not PORT_ROOT/harbor.
HARBOR_SCOPE_REPO="$T_ROOT"; export HARBOR_SCOPE_REPO
PORT_ROOT="$HOME/port"; export PORT_ROOT
PV="$PORT_ROOT/harbor-private"; mkdir -p "$PV"
gitdir() { mkdir -p "$PORT_ROOT/$1"; git -C "$PORT_ROOT/$1" init -q . 2>/dev/null; }
# id path kind remote topology interaction note domain governed owner covers
row() { printf '%s\t%s\t%s\t-\t-\t-\t-\t-\t%s\t-\t-\n' "$1" "$1" "$2" "$3"; }
gitdir gov; gitdir newproj; gitdir legacy; gitdir harbor-private; gitdir .hidden; mkdir -p "$PORT_ROOT/notrepo/.agents"
{ printf 'id\tpath\tkind\tremote\ttopology\tinteraction\tnote\tdomain\tgoverned\towner\tcovers\n'
  row gov workload yes; row legacy data no; } > "$PV/repos.tsv"
N=0
start() { # → the engine's note for one fresh session start, in $NOTE
  N=$((N + 1))
  NOTE="$(printf '{"hook_event_name":"SessionStart","source":"startup","session_id":"rna%s"%s}' "$N" "${EXTRA:-}" \
    | CLAUDE_PROJECT_DIR="${AT:-$PORT_ROOT/gov}" /bin/sh "$CFG/bin/injection-rule.sh" 2>/dev/null \
    | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null)"
}

t_section "a repo harbor does not govern is named, with the command that adopts it"
start
t_has "the note is the pack's" "$NOTE" "[context:repo-not-adopted]"
t_has "a git dir with no registry row is named" "$NOTE" "No registry row: newproj."
t_has "a governed=no row is named with the kind the registry holds" "$NOTE" "Registered, governed=no: legacy (data)"
t_has "…and says adopt leaves its governed cell to the operator" "$NOTE" "its governed cell stays no"
t_has "one adopt template, not a command per repo" "$NOTE" "harbor repo adopt <repo> --kind <repo-kind>"
t_eq "the template is said once" 1 "$(printf '%s' "$NOTE" | grep -o 'harbor repo adopt' | wc -l | tr -d ' ')"
t_has "the kinds are the register's" "$NOTE" "(kinds: control-plane data fleet-controller scaffolder workload)"
t_has "the workspace root is shown as ~, never an absolute home" "$NOTE" "2 repo(s) under ~/port are not governed by harbor"
t_has "the run is left to the operator" "$NOTE" "leave the run to them"
t_has "the detail keeps its route" "$NOTE" "harbor repo list"
# The note is paid at every session start, so its size is held: two repos once cost ~400 B, a dozen ~1.7 KB.
t_eq "two repos fit in 600 B" yes "$([ "$(printf '%s' "$NOTE" | wc -c)" -le 600 ] && echo yes || echo "no, $(printf '%s' "$NOTE" | wc -c)")"

t_section "the shipped register keeps it out of the model's context (harbor#1706): the operator reads harbor status --observed"
cp "$T_ROOT/standards/naming/controls.tsv" "$CFG/bin/controls.tsv"
_shipped="$NOTE"; start; t_eq "no note for the model" "" "$NOTE"
rm "$CFG/bin/controls.tsv"; NOTE="$_shipped"

t_section "what is governed, not a repo, or never a registry row stays silent"
t_eq "a governed repo" no "$(printf '%s' "$NOTE" | grep -Eq '(^|[ ,:])gov([ ,.(]|$)' && echo yes || echo no)"
t_hasnt "a directory with no .git" "$NOTE" "notrepo"
t_hasnt "the private layer (a reserved id, never a repos.tsv row)" "$NOTE" "harbor-private"
t_hasnt "a dot directory (.worktrees, .hidden)" "$NOTE" ".hidden"

t_section "it speaks to an operator at the workspace, and to nobody else (harbor#1801, DE-46)"
AT="$PORT_ROOT"; start; t_has "a session at the workspace root" "$NOTE" "[context:repo-not-adopted]"
AT="$HOME"; start; t_has "a session above it (the home folder)" "$NOTE" "[context:repo-not-adopted]"
mkdir -p "$T/elsewhere" "$HOME/portable"
AT="$T/elsewhere"; start; t_eq "a session in a tree outside the workspace root is silent" "" "$NOTE"
AT="$HOME/portable"; start; t_eq "  and so is a sibling whose name begins like the root's" "" "$NOTE"
AT=''
EXTRA=',"permission_mode":"bypassPermissions"'; start; t_eq "a run no human can answer (floor_no_human) is silent" "" "$NOTE"; EXTRA=''
CLAUDE_CODE_ENTRYPOINT=sdk-cli; export CLAUDE_CODE_ENTRYPOINT; start; t_eq "a headless entrypoint is silent" "" "$NOTE"
CLAUDE_CODE_ENTRYPOINT=cli; start; t_has "  and an interactive one is not" "$NOTE" "[context:repo-not-adopted]"
unset CLAUDE_CODE_ENTRYPOINT

t_section "nothing is said when every repo is governed, or when nothing can be compared"
{ printf 'id\tpath\tkind\tremote\ttopology\tinteraction\tnote\tdomain\tgoverned\towner\tcovers\n'
  row gov workload yes; row legacy data yes; row newproj workload yes; } > "$PV/repos.tsv"
start
t_eq "every repo governed: no note" "" "$NOTE"
rm "$PV/repos.tsv"
start
t_eq "no registry (scope-repo-sources exits 3): no note" "" "$NOTE"
printf 'id\tpath\tkind\tremote\ttopology\tinteraction\tnote\tdomain\tgoverned\towner\tcovers\n' > "$PV/repos.tsv"
start
t_has "a registry with a header and no row (a fresh box) names every git dir, as the disk is all there is to compare" "$NOTE" "No registry row: "
rm "$PV/repos.tsv"
{ printf 'id\tpath\tkind\tremote\ttopology\tinteraction\tnote\tdomain\tgoverned\towner\tcovers\n'
  row gov workload yes; row legacy data no; } > "$PV/repos.tsv"
HARBOR_SCOPE_REPO="$T/no-such-checkout"
start
t_eq "no harbor checkout to read: no note" "" "$NOTE"
HARBOR_SCOPE_REPO="$T_ROOT"

t_section "the finding rests on the disk scan: a scan with its .git test broken goes silent"
M="$T/mini"; mkdir -p "$M/bin" "$M/contracts" "$M/standards/naming"
cp "$T_ROOT"/bin/*.sh "$M/bin/"; cp "$T_ROOT/contracts/roots.tsv" "$M/contracts/"; cp "$T_ROOT"/standards/naming/*.tsv "$M/standards/naming/"
sed 's|\[ -e "\$_d.git" \]|[ -e "$_d.no-such-git" ]|' "$T_ROOT/bin/scope-repo-sources.sh" > "$M/bin/scope-repo-sources.sh"
t_eq "the mutant differs from the shipped script (the sed hit)" "yes" \
  "$(cmp -s "$T_ROOT/bin/scope-repo-sources.sh" "$M/bin/scope-repo-sources.sh" && echo no || echo yes)"
HARBOR_SCOPE_REPO="$M"
start
t_eq "the broken scan finds no git dir, so the whole note goes silent" "" "$NOTE"
HARBOR_SCOPE_REPO="$T_ROOT"
start
t_has "restored, it is named again" "$NOTE" "No registry row: newproj."

t_done
