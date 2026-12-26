#!/usr/bin/env sh
# library-git-safe.sh (harbor#1278) — git for a member hook, on a repo the agent can write. Sourced; never run.
# A managed hook runs OUTSIDE the sandbox. A repo's own `.git/config` (a filter, a textconv, diff.external, core.fsmonitor, core.hooksPath,
# core.pager, an include.path to more of the same) and its `.gitattributes` are files the agent can write, and git runs the programs they name.
# Env cannot switch repo config off, so this does not ask git to: the repo's config is never read.
#   gs_open <repo> <workdir>   builds <workdir>/gd, a git dir of our own: the repo's HEAD, index and refs, a config of one line, no hooks, no
#                              info/attributes, and sets GS_DIR. Objects are read from the repo's object store (data, never a program).
#                              Returns 1 on anything unexpected (no .git directory, a .git file or symlink, an unreadable index): the caller
#                              fails open. The repo's own index is copied, never written.
#   gs_open_at <tree> <gitdir> <commondir> <workdir>   the same for a linked worktree.
#   gs_git <args>              git against that dir and the repo's work tree, with every switch that stops a program the work tree can still
#                              name (.gitattributes names a filter, but no filter is defined, so none runs).
#   gs_env                     the same switches as a prefix for a caller that cannot use gs_open: LESS than gs_open, as the repo's config is
#                              still read, so it stops the global and system files and the flags only. Use gs_open for a repo the agent writes.
# Pass --no-ext-diff --no-textconv to diff and --no-filters to hash-object as well: each stops a program on its own if a caller ever swaps the dir.
GS_DIR=''; GS_TREE=''; GS_OBJ=''
gs_open() {
  _gr="$1"; _gw="$2"
  [ -d "$_gr/.git" ] && [ ! -L "$_gr/.git" ] && [ -r "$_gr/.git/HEAD" ] || return 1
  gs_open_at "$_gr" "$_gr/.git" "$_gr/.git" "$_gw"
}
# gs_open_at <work tree> <git dir> <common git dir> <workdir> — the same private dir for a tree whose git dir is not <tree>/.git (a linked
# worktree: its HEAD and index sit in <git dir>, its refs and objects in <common git dir>). The caller got the three paths from
# `gs_env rev-parse`, which only reads. Index is copied with -p: git's racy-entry check compares the index mtime, and a fresh one hid an edit.
gs_open_at() {
  _gr="$1"; _gg="$2"; _gc="$3"; _gw="$4"
  [ -d "$_gg" ] && [ -r "$_gg/HEAD" ] && [ -d "$_gc/objects" ] && [ -d "$_gc/refs" ] || return 1
  # One process per step, not per file: a Stop hook opens every registered project (harbor#1706).
  { [ ! -e "$_gw/gd" ] && [ ! -L "$_gw/gd" ]; } || rm -rf "$_gw/gd"
  mkdir -p "$_gw/gd/info" || return 1
  set -- "$_gg/HEAD"; [ ! -e "$_gg/index" ] || set -- "$@" "$_gg/index"
  cp -p "$@" "$_gw/gd/" 2>/dev/null || return 1
  set -- "$_gc/refs"; [ ! -e "$_gc/packed-refs" ] || set -- "$@" "$_gc/packed-refs"
  ln -s "$@" "$_gw/gd/" 2>/dev/null || return 1
  printf '[core]\n\trepositoryformatversion = 0\n' > "$_gw/gd/config" || return 1
  # Case folding is a property of the filesystem, not a program: without it a case-only rename reads as a delete plus an untracked file.
  # One read for both keys; the last value of a key wins, as with --get, and only a literal true or false is taken.
  _gic=''; _gpu=''
  while read -r _gk _gv; do
    case "$_gk" in core.ignorecase) _gic="$_gv" ;; core.precomposeunicode) _gpu="$_gv" ;; esac
  done <<GS_EOF
$(gs_env config --file "$_gc/config" --get-regexp '^core\.(ignorecase|precomposeunicode)$' 2>/dev/null)
GS_EOF
  case "$_gic" in true|false) printf '\tignorecase = %s\n' "$_gic" >> "$_gw/gd/config" ;; esac
  case "$_gpu" in true|false) printf '\tprecomposeunicode = %s\n' "$_gpu" >> "$_gw/gd/config" ;; esac
  # info/exclude is a list of patterns (data): what the repo ignores stays ignored. info/attributes is NOT copied: it can name a filter's path.
  # git init's own exclude holds comments only, which ignore nothing: it is copied only when a line is a pattern.
  if [ -f "$_gc/info/exclude" ]; then
    [ -r "$_gc/info/exclude" ] || return 1
    while IFS= read -r _gx || [ -n "$_gx" ]; do
      case "$_gx" in ''|'#'*) ;; *) cp "$_gc/info/exclude" "$_gw/gd/info/exclude" 2>/dev/null || return 1; break ;; esac
    done < "$_gc/info/exclude"
  fi
  GS_DIR="$_gw/gd"; GS_TREE="$_gr"; GS_OBJ="$_gc/objects"
  return 0
}
# gs_open_in <dir> <workdir> — gs_open_at for whatever checkout holds <dir> (a subdirectory, a linked worktree): the three paths come from
# `gs_env rev-parse`, which only reads. Sets GS_PREFIX, <dir>'s path under the tree ('' at the top, else 'sub/'), for a pathspec.
GS_PREFIX=''
gs_open_in() {
  _gi="$(gs_env -C "$1" rev-parse --show-toplevel --absolute-git-dir --git-common-dir --show-prefix 2>/dev/null)" || return 1
  { read -r _gi_t; read -r _gi_g; read -r _gi_c; read -r _gi_p; } <<GS_EOF
$_gi
GS_EOF
  [ -n "$_gi_t" ] || return 1
  case "$_gi_c" in /*) ;; *) _gi_c="$1/$_gi_c" ;; esac
  gs_open_at "$_gi_t" "$_gi_g" "$_gi_c" "$2" || return 1
  # shellcheck disable=SC2034 # GS_PREFIX: read by pack.sh and injection-rule.sh
  GS_PREFIX="$_gi_p"
}
# gs_track <dir> — after gs_open_in <dir>: copy the current branch's upstream (branch.<b>.remote, .merge and the remote's fetch refspecs) into the
# private config, so `status -b` can say ahead/behind. Values are written by `config --file` (data), never read back as a program.
gs_track() {
  _gt_b="$(gs_env -C "$1" symbolic-ref -q --short HEAD 2>/dev/null)" || return 0
  _gt_r="$(gs_env -C "$1" config --get "branch.$_gt_b.remote" 2>/dev/null)" || return 0
  _gt_m="$(gs_env -C "$1" config --get "branch.$_gt_b.merge" 2>/dev/null)" || return 0
  [ -n "$_gt_r" ] && [ -n "$_gt_m" ] || return 0
  gs_env config --file "$GS_DIR/config" "branch.$_gt_b.remote" "$_gt_r" || return 0
  gs_env config --file "$GS_DIR/config" "branch.$_gt_b.merge" "$_gt_m" || return 0
  gs_env -C "$1" config --get-all "remote.$_gt_r.fetch" 2>/dev/null | while IFS= read -r _gt_f; do
    [ -z "$_gt_f" ] || gs_env config --file "$GS_DIR/config" --add "remote.$_gt_r.fetch" "$_gt_f"
  done
  return 0
}
GS_FLAGS='-c core.attributesFile=/dev/null -c core.fsmonitor=false -c core.hooksPath=/dev/null -c diff.external= -c core.pager=cat -c core.untrackedCache=false -c core.sshCommand=false -c credential.helper= -c protocol.ext.allow=never -c core.fileMode=true'
gs_git() {
  # shellcheck disable=SC2086 # GS_FLAGS is a fixed list of words
  ( cd "$GS_TREE" 2>/dev/null || exit 1
    unset GIT_EXTERNAL_DIFF GIT_SSH GIT_SSH_COMMAND GIT_ASKPASS GIT_INDEX_FILE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
    export GIT_DIR="$GS_DIR" GIT_WORK_TREE="$GS_TREE" GIT_OBJECT_DIRECTORY="$GS_OBJ" GIT_PAGER=cat GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 \
      GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1
    exec git $GS_FLAGS "$@" )
}
gs_env() {
  # shellcheck disable=SC2086
  ( unset GIT_EXTERNAL_DIFF
    export GIT_PAGER=cat GIT_OPTIONAL_LOCKS=0 GIT_TERMINAL_PROMPT=0 GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null GIT_ATTR_NOSYSTEM=1
    exec git $GS_FLAGS "$@" )
}

# ── WHOSE WRITES (harbor#1860) ───────────────────────────────────────────────────────────────────────────────────────────────────
# A checkout may be shared, so git cannot say which session wrote a path; the session's own tool calls can. Two readers share this
# section: member-tests.sh (check member.tests) keeps a changed path only when this session's tool calls name it (own_tokens), and
# admission-stop.sh SG-4 (stop:check-before-done) takes a Bash command's write targets and runs in shell order (OWN_SEG_AWK).
# The caller sets TRANSCRIPT, JQ and W for own_tokens.
# own_tokens -> $W/own.tok: what this session's tool calls (its subagents' too) name, one per line; non-zero with no transcript to read.
# file_path and notebook_path go in whole, a command as its words, so a command naming a file with a space is not matched. What else is not
# seen is in the header (harbor#1860).
own_tokens() {
  case "$TRANSCRIPT" in /*.jsonl) ;; *) return 1 ;; esac
  [ -r "$TRANSCRIPT" ] || return 1
  { grep -h '"tool_use"' "$TRANSCRIPT" "${TRANSCRIPT%.jsonl}"/subagents/*.jsonl 2>/dev/null || :; } > "$W/own.calls"
  { echo '#'   # keeps the file non-empty for awk's FNR == NR
    "$JQ" -Rr 'fromjson? | (.message.content? // [])[]? | select(type == "object" and .type == "tool_use") | .input | objects | (.file_path?, .notebook_path?) | strings' "$W/own.calls" 2>/dev/null || :
    "$JQ" -Rr 'fromjson? | (.message.content? // [])[]? | select(type == "object" and .type == "tool_use") | .input | objects | .command? | strings' "$W/own.calls" 2>/dev/null | tr -c 'A-Za-z0-9._/+@=-' '\n' || :
  } | sort -u > "$W/own.tok" || return 1
}
# OWN_SEG_AWK: awk functions. own_segs(cmd, dir) walks one Bash command (lines joined by \036, as SG-4's stream carries them) in the
# order the shell runs it and sets OS_N, OS_K[i] and OS_V[i]: R for a segment that may be a check, W with the absolute path for a
# write target. A segment is a check UNLESS it is plainly not one (a list of checkers always misses one, so the list is of what is
# not): read-only inspection (ls, cat, head, tail, grep, rg, find, wc, echo, printf, pwd, cd, sed, awk, diff and kin), fetching
# (gh, curl, wget), a package install (npm/pnpm/yarn/bun install|add, uv add|sync, pip install), a write (tee,
# touch, cp, mv, ln, install, mkdir, rm, chmod), a git state change or read (status, log, diff, show, add, commit, stash, checkout,
# push and kin), or a bare redirect. Wrappers (timeout, nice, env, xargs, command, exec, time, nohup, sudo) are looked through.
# Write targets: a `>`, `>>`, `>|` or `&>` redirect (not /dev/*), tee's and touch's files, sed -i's file, the last word of cp, mv,
# install and ln. Words are read with quotes respected, so a `>` or `;` inside quotes is text; a heredoc body is text, never a
# segment (`<<<` is a here-string, not a heredoc); `cd <dir>` moves dir for what follows. A segment's run comes before its
# redirect, which it writes while running. Not seen: a write a program makes without naming the path on its command line.
# shellcheck disable=SC2034 # OWN_SEG_AWK: read by admission-stop.sh
OWN_SEG_AWK='
function own_abs(p, d) { if (p ~ /^\//) return p; sub(/^\.\//, "", p); return d "/" p }
function own_add(k, v) { OS_N++; OS_K[OS_N] = k; OS_V[OS_N] = v }
function own_base(w) { sub(/^.*\//, "", w); return w }
function own_word(w) { OS_CN++; OS_CW[OS_CN] = w }
# own_class: judge the words of one segment (OS_CW[1..OS_CN]); an operator word starts with \001
function own_class(    i, j, m, P, op, nx, w, sub1, nc, t, nt, last) {
  m = 0; split("", t); nt = 0
  for (i = 1; i <= OS_CN; i++) {
    w = OS_CW[i]
    if (substr(w, 1, 1) == "\001") {
      op = substr(w, 2); nx = (i < OS_CN) ? OS_CW[i + 1] : ""; i++
      if ((op == ">" || op == ">>" || op == ">|" || op == "&>" || op == "&>>") && nx != "" && nx !~ /^\/dev\// && substr(nx, 1, 1) != "\001") t[++nt] = nx
      continue
    }
    P[++m] = w
  }
  j = 1
  while (j <= m && P[j] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) j++
  while (j <= m) {
    w = own_base(P[j])
    if (w !~ /^(timeout|nice|env|xargs|command|exec|time|nohup|sudo|stdbuf|ionice)$/) break
    j++
    while (j <= m && (P[j] ~ /^-/ || (w == "env" && P[j] ~ /^[A-Za-z_][A-Za-z0-9_]*=/))) {
      if ((w == "nice" && P[j] == "-n") || (w == "env" && P[j] == "-u") || (w == "timeout" && (P[j] == "-s" || P[j] == "-k"))) j++
      j++ }
    if (w == "timeout" && j <= m && P[j] ~ /^[0-9.]+[smhd]?$/) j++
  }
  if (j > m) { for (i = 1; i <= nt; i++) own_add("W", own_abs(t[i], OS_D)); return }   # a bare redirect is no check
  w = own_base(P[j])
  if (w == "cd") { if (j + 1 <= m && P[j + 1] !~ /^-/) OS_D = own_abs(P[j + 1], OS_D); return }
  sub1 = ""; if (w == "git") { for (i = j + 1; i <= m; i++) { if (P[i] == "-C" || P[i] == "-c") { i++; continue } if (P[i] !~ /^-/) { sub1 = P[i]; break } } }
  nc = (w ~ /^(ls|cat|head|tail|grep|egrep|fgrep|rg|ag|find|fd|wc|echo|printf|pwd|sed|sort|uniq|cut|tr|jq|less|more|which|type|file|stat|basename|dirname|realpath|readlink|date|sleep|true|false|:|export|unset|tee|touch|cp|mv|ln|install|mkdir|rm|rmdir|chmod|chown|gh|curl|wget|open|awk|diff|ps|du|man|uname|tree|xxd)$/) \
    || (w ~ /^(npm|pnpm|yarn|bun)$/ && P[j + 1] ~ /^(install|i|add|ci|remove|uninstall)$/) || (w == "uv" && (P[j + 1] ~ /^(add|sync|remove|lock)$/ || (P[j + 1] == "pip" && P[j + 2] == "install"))) \
    || (w ~ /^pip3?$/ && P[j + 1] ~ /^(install|uninstall)$/) \
    || (w == "git" && sub1 ~ /^(status|log|diff|show|add|commit|stash|checkout|switch|restore|push|pull|fetch|branch|rev-parse|ls-files|reset|merge|rebase|tag|remote|config|blame|worktree|cherry-pick|mv|rm|init|clone)$/)
  if (!nc) own_add("R", "")
  last = 0; for (i = j + 1; i <= m; i++) if (P[i] !~ /^-/) last = i
  if (w == "tee" || w == "touch") { for (i = j + 1; i <= m; i++) if (P[i] !~ /^-/) own_add("W", own_abs(P[i], OS_D)) }
  else if ((w == "sed" && OS_SI) || w ~ /^(cp|mv|install|ln)$/) { if (last) own_add("W", own_abs(P[last], OS_D)) }
  for (i = 1; i <= nt; i++) own_add("W", own_abs(t[i], OS_D))
}
function own_flush() { if (OS_CN) own_class(); OS_CN = 0; OS_SI = 0 }
function own_segs(c, d,    L, nl, li, ln, hd, x, txt, n, i, ch, q, w, inw, op) {
  OS_N = 0; OS_CN = 0; OS_SI = 0; OS_D = d; hd = ""; txt = ""
  nl = split(c, L, "\036")
  for (li = 1; li <= nl; li++) {
    ln = L[li]
    if (hd != "") { x = ln; gsub(/^[ \t]+|[ \t]+$/, "", x); if (x == hd) hd = ""; continue }
    if (match(ln, /(^|[^<])<<-?[ \t]*["\047]?[A-Za-z_][A-Za-z0-9_]*/)) {
      hd = substr(ln, RSTART, RLENGTH); sub(/^[^<]*<<-?[ \t]*["\047]?/, "", hd) }
    txt = txt ln "\n"
  }
  n = length(txt); q = ""; w = ""; inw = 0
  for (i = 1; i <= n; i++) {
    ch = substr(txt, i, 1)
    if (q != "") { if (ch == q) q = ""; else if (q == "\"" && ch == "\\") { w = w substr(txt, i + 1, 1); i++ } else w = w ch; continue }
    if (ch == "\047" || ch == "\"") { q = ch; inw = 1; continue }
    if (ch == "\\") { w = w substr(txt, i + 1, 1); i++; inw = 1; continue }
    if (ch == " " || ch == "\t") { if (inw) { own_word(w); if (w == "-i" || w ~ /^-i/) OS_SI = 1 }; w = ""; inw = 0; continue }
    if (ch == ">" || ch == "<" || (ch == "&" && substr(txt, i + 1, 1) == ">")) {
      if (inw && w !~ /^[0-9]+$/) own_word(w); w = ""; inw = 0
      op = ch; while (substr(txt, i + 1, 1) ~ /[<>&|]/ && length(op) < 3) { op = op substr(txt, i + 1, 1); i++ }
      own_word("\001" op); continue }
    if (ch == "\n" || ch == ";" || ch == "|" || ch == "&" || ch == "(" || ch == ")" || ch == "`") {
      if (inw) { own_word(w); if (w ~ /^-i/) OS_SI = 1 }; w = ""; inw = 0; own_flush(); continue }
    w = w ch; inw = 1
  }
  if (inw) { own_word(w); if (w ~ /^-i/) OS_SI = 1 }
  own_flush()
}
'
