#!/usr/bin/env sh
# hold-memory-delete.sh (harbor#1833) — removing a memory file (rm, rmdir, unlink, trash, mv away, a deleting find, git rm) is held on every try
# until the operator's AskUserQuestion yes to that exact command, one run per yes (harbor/D-102).
# owners: -
# Off switch: delete this pack and reinstall the rules (control row context.hold-memory-delete).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
case "${HL_CMD:-}" in *projects*|*memory*) ;; *) exit 0 ;; esac

# A memory store is <config dir>/projects/<project>/memory; the config dir is ~/.claude unless CLAUDE_CONFIG_DIR moves it.
# A target is resolved against the directory the chain has cd'd to (else the cwd); a glob under the projects dir counts as a
# hit, and so does a deleting find that starts at a store or above one.
HIT="$(hl_segs | awk -F'\t' -v home="${HOME:-}" -v cwd="${HL_CWD:-$PWD}" -v cfg="${CLAUDE_CONFIG_DIR:-}" '
  function abs(p, base) { if (p == "~") return home; if (p ~ /^~\//) return home substr(p, 2); if (p !~ /^\//) p = base "/" p; return p }
  function rel(p,   r) { r = ""   # p below a projects dir: the part after it, "" when p is not below one
    if (match(p, /(^|\/)\.claude\/projects(\/|$)/)) r = substr(p, RSTART + RLENGTH)
    else if (cfg != "" && index(p, cfg "/projects") == 1) r = substr(p, length(cfg "/projects") + 2)
    else return "-"
    return r }
  function mem(p, base,   r) { p = abs(p, base); sub(/\/+$/, "", p); r = rel(p)
    if (r == "-") return 0
    if (r ~ /[*?[]/) return 1
    return (r ~ /^[^\/]+\/memory(\/|$)/) }
  function above(p, base,   r) { p = abs(p, base); sub(/\/+$/, "", p)   # a store or a directory holding one
    if (p ~ /(^|\/)\.claude$/ || (cfg != "" && p == cfg)) return 1
    r = rel(p); if (r == "-") return 0
    return (r == "" || r ~ /^[^\/]+$/ || mem(p, base)) }
  BEGIN { dir = cwd }
  { n = split($2, a, " "); w = $1; base = dir; s = 1; e = n
    if (w == "cd") { if (n >= 1) dir = abs(a[1], dir); next }
    if (w == "git") { i = 1
      while (i <= n && a[i] ~ /^-/) { if (a[i] == "-C") { base = abs(a[i + 1], dir); i++ } else if (a[i] == "-c") i++; i++ }
      if (a[i] != "rm") next; s = i + 1 }
    else if (w == "find") { del = 0
      for (j = 1; j <= n; j++) if (a[j] == "-delete" || (a[j] ~ /^-exec/ && a[j + 1] ~ /(^|\/)(rm|unlink)$/)) del = 1
      if (!del) next
      for (j = 1; j <= n && a[j] !~ /^[-(!]/; j++) if (above(a[j], base)) { print "hit"; exit }
      next }
    else if (w == "mv") e = n - 1   # the last operand is where it goes; only a source leaves the store
    else if (w != "rm" && w != "unlink" && w != "trash" && w != "rmdir") next
    for (j = s; j <= e; j++) if (a[j] !~ /^-/ && mem(a[j], base)) { print "hit"; exit } }')"
[ -n "$HIT" ] || exit 0

if hl_no_human; then
  hl_route hold-memory-delete "hold-memory-delete: this removes a memory file, which only the operator removes, and nobody can say yes in this run. Leave it; report hold-memory-delete with the command."
else
  hl_question_yes && exit 0
  hl_route hold-memory-delete "hold-memory-delete: this removes a memory file, which only the operator removes. Ask the operator with AskUserQuestion, with exactly the whole command between backticks; a plain \"Yes\", or a picked option starting \"Yes\" with no condition (but, not, only, if), lets that exact call through once (30 min). To retire a rule, edit the file instead."
fi
