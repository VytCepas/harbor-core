#!/usr/bin/env sh
# worktree.sh keeps the repo's name out of the worktree it is run from, lists the old sibling layout and the
# new one side by side, and takes the emptied <repo>/ directory with the last tree (harbor#1149).
. "$(dirname "$0")/../../lib/core.sh"; t_init
WT="$T_ROOT/bin/worktree.sh"
P="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"
mkdir -p "$P/sessions" "$P/peers" "$P/cfg" "$P/port"
g() { _d="$1"; shift; git -C "$_d" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
yn() { if "$@"; then echo yes; else echo no; fi; }
REPO="$P/port/repo"; mkdir -p "$REPO"; git init -q "$REPO"; git -C "$REPO" symbolic-ref HEAD refs/heads/main
: > "$REPO/seed"; g "$REPO" add seed; g "$REPO" commit -qm seed
SEED="$(git -C "$REPO" rev-parse HEAD)"; git -C "$REPO" update-ref refs/remotes/origin/main "$SEED"
# $1 is the checkout worktree.sh runs from: the main one, or a linked tree of it.
wtf() { _r="$1"; shift
  HOME="$P" PORT_ROOT="$P/port" HARBOR_SCOPE_ROOT="$_r" HARBOR_CI_BASE=origin/main CLAUDE_CONFIG_DIR="$P/cfg" \
    HARBOR_SESSION_REGISTRY_DIR="$P/sessions" HARBOR_CONTEXT_PEERS_DIR="$P/peers" sh "$WT" "$@" 2>&1; }
verdict() { wtf "$REPO" list | awk -v p="$1" '$2 == p { print $1; exit }'; }  # <path> → verdict

t_section "new, run from inside a linked worktree, names the repo and not the worktree"
g "$REPO" worktree add -q -b b-host "$P/port/repo-wt-host" "$SEED" >/dev/null 2>&1
wtf "$P/port/repo-wt-host" new feat/inner >/dev/null
t_eq "the tree is under .worktrees/repo/" yes "$(yn [ -d "$P/port/.worktrees/repo/feat-inner" ])"
t_eq "…and nothing is nested under the host worktree's own name" no "$(yn [ -e "$P/port/.worktrees/repo-wt-host" ])"

t_section "both layouts in one listing, the old one untouched"
t_eq "the new tree is listed" COLLECT "$(verdict "$P/port/.worktrees/repo/feat-inner")"
t_eq "the legacy sibling is listed" COLLECT "$(verdict "$P/port/repo-wt-host")"
wtf "$REPO" gc >/dev/null
t_eq "a dry-run gc moved neither" yesyes "$(yn [ -d "$P/port/repo-wt-host" ])$(yn [ -d "$P/port/.worktrees/repo/feat-inner" ])"

t_section "the last tree takes its emptied <repo>/ directory with it, and only then"
wtf "$REPO" new feat/second >/dev/null
wtf "$REPO" retire feat-inner >/dev/null
t_eq "a sibling tree keeps the directory" yes "$(yn [ -d "$P/port/.worktrees/repo" ])"
wtf "$REPO" retire feat-second >/dev/null
t_eq "the emptied directory goes" no "$(yn [ -d "$P/port/.worktrees/repo" ])"
t_eq ".worktrees itself stays" yes "$(yn [ -d "$P/port/.worktrees" ])"
wtf "$REPO" new feat/third >/dev/null; : > "$P/port/.worktrees/repo/stray-file"
wtf "$REPO" retire feat-third >/dev/null
t_eq "a directory holding anything else is not removed" yes "$(yn [ -e "$P/port/.worktrees/repo/stray-file" ])"
wtf "$REPO" gc --apply >/dev/null
t_eq "gc --apply collected the legacy sibling" no "$(yn [ -d "$P/port/repo-wt-host" ])"

t_section "harbor/D-100: the deployed copy acts on the working directory's repo and starts only from what origin serves"
# The config-dir copy is what confinement_strict runs outside the sandbox. A confined command can rewrite a local ref,
# so the copy reads the base from the remote and never from refs/remotes/origin/main.
REM="$P/remote.git"; git init -q --bare "$REM"; git -C "$REPO" remote add origin "$REM" 2>/dev/null || git -C "$REPO" remote set-url origin "$REM"
g "$REPO" push -q origin "$SEED:refs/heads/main" >/dev/null 2>&1
: > "$REPO/planted"; g "$REPO" add planted; g "$REPO" commit -qm planted; PLANT="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" update-ref refs/remotes/origin/main "$PLANT"   # the forged base a confined command could write
CD="$P/cfgdir"; mkdir -p "$CD/bin"; : > "$CD/.harbor-manifest"
for _f in worktree.sh library-log.sh scope-roots.sh context-peers.sh memory-route.sh library-fs.sh; do cp "$T_ROOT/bin/$_f" "$CD/bin/"; done
cp "$T_ROOT/contracts/roots.tsv" "$CD/bin/roots.tsv"   # installed beside scope-roots.sh, as the deploy ships it
wti() { (cd "$REPO" && HOME="$P" PORT_ROOT="$P/port" HARBOR_CI_BASE=origin/main CLAUDE_CONFIG_DIR="$P/cfg" \
  HARBOR_SESSION_REGISTRY_DIR="$P/sessions" HARBOR_CONTEXT_PEERS_DIR="$P/peers" sh "$CD/bin/worktree.sh" "$@" 2>&1); }
mkdir -p "$P/hooks"; printf '#!/bin/sh\n: > "%s/hook-ran"\n' "$P" > "$P/hooks/post-checkout"; chmod +x "$P/hooks/post-checkout"
git -C "$REPO" config core.hooksPath "$P/hooks"   # stands in for a global post-checkout that points into the write zone
wtf "$REPO" new feat/unrouted >/dev/null
t_eq "CONTROL: the checkout's own copy runs the post-checkout hook" yes "$(yn [ -f "$P/hook-ran" ])"; rm -f "$P/hook-ran"
t_eq "CONTROL: the checkout's own copy starts from the local ref, which a confined command can rewrite" "$PLANT" "$(git -C "$P/port/.worktrees/repo/feat-unrouted" rev-parse HEAD 2>/dev/null)"
wti new feat/routed >/dev/null
t_eq "the deployed copy made the tree in the working directory's repo" yes "$(yn [ -d "$P/port/.worktrees/repo/feat-routed" ])"
t_eq "...at the commit origin serves, not the rewritten local ref" "$SEED" "$(git -C "$P/port/.worktrees/repo/feat-routed" rev-parse HEAD 2>/dev/null)"
t_eq "...with no upstream written into the repo's config" "" "$(git -C "$REPO" config --get branch.feat/routed.merge || :)"
t_eq "...its files checked out" yes "$(yn [ -f "$P/port/.worktrees/repo/feat-routed/seed" ])"
t_eq "...and no git hook ran: this run is outside the sandbox" no "$(yn [ -f "$P/hook-ran" ])"
git -C "$REPO" config --unset core.hooksPath
git -C "$REPO" remote set-url origin "$P/no-such-remote.git"
t_has "an origin it cannot read is a refusal, never the local ref" "$(wti new feat/blind)" "origin serves no main"
t_eq "...and no tree is made" no "$(yn [ -d "$P/port/.worktrees/repo/feat-blind" ])"
git -C "$REPO" remote remove origin; git -C "$REPO" update-ref refs/remotes/origin/main "$SEED"
t_has "a repo with no origin is refused: every local ref is writable from inside the sandbox" "$(wti new feat/local)" "has no origin, so there is no base to verify"
t_eq "...and no tree is made" no "$(yn [ -d "$P/port/.worktrees/repo/feat-local" ])"
t_has "a second name is refused, never silently taken" "$(wti new feat/a feat/b; echo "rc=$?")" "rc=2"
t_done
