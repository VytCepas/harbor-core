#!/usr/bin/env sh
# toolchain-match.sh (harbor#1818) — the one matcher behind context.toolchain-owner: pip, venv, pipx or npm-family commands
# written into a build surface of a repo whose dependencies uv or bun own. Run by toolchain-owner.sh and by hand (--help).
# CANONICAL COPY: yard ships this matcher and its gate into every scaffolded repo; yard's copy replaces this file and keeps
# these verbs and this output, so toolchain-owner.sh needs no change.
set -u
LC_ALL=C; export LC_ALL

usage() {
  cat <<'EOF'
sh toolchain-match.sh owners <repo>       one line per declared owner: <tool> TAB <signal>; nothing when none
sh toolchain-match.sh surface <path>      exit 0 when <path> (repo-relative) is a build surface or a lockfile it judges
sh toolchain-match.sh lines <owners> <repo> <path> [--fragment]
                                          judge stdin as the text of <path>; <owners> is uv, bun or uv,bun;
                                          --fragment: an Edit's new text, so package.json is judged whole, not by block
sh toolchain-match.sh scan <repo>         judge every tracked build surface and lockfile of <repo>
Output, one finding a line: toolchain-owner TAB <path>:<line> TAB <owner> TAB <what> TAB <use instead> TAB <text>
Exit 0 nothing found, 1 findings, 2 usage, 3 cannot judge (not a git work tree)
EOF
}
die_usage() { usage >&2; exit 2; }

# Surfaces: Dockerfile and Containerfile, workflow and action YAML, justfile, Makefile, *.mk, *.sh, *.bash, package.json's
# "scripts", and npm-family lockfiles. Comments, YAML step names, `uv pip`, `uv venv`, `bunx` and pip-audit-style names pass.
is_surface() { # <repo-relative path>
  case "$1" in node_modules/*|*/node_modules/*) return 1 ;; esac
  case "$1" in .github/workflows/*.yml|.github/workflows/*.yaml|.github/actions/*.yml|.github/actions/*.yaml) return 0 ;; esac
  case "${1##*/}" in
    Dockerfile|Dockerfile.*|*.Dockerfile|*.dockerfile|Containerfile|Containerfile.*) return 0 ;;
    justfile|Justfile|.justfile|*.just|Makefile|makefile|GNUmakefile|*.mk|*.sh|*.bash) return 0 ;;
    package.json|package-lock.json|yarn.lock|pnpm-lock.yaml) return 0 ;;
  esac
  return 1
}

# The repo declares its owner: a uv.lock or bun.lock(b) it carries (the tool writes it: the firmest signal), else the scaffold's
# AGENTS.md line "uv/bun own dependencies", which catches a repo that declared bun and then committed npm's lockfile instead.
owners() { # <repo>
  _top="$(git -C "$1" rev-parse --show-toplevel 2>/dev/null)" || return 3
  # Tracked anywhere, or written at the top and not yet committed (a fresh `uv lock` or `bun install`).
  _u="$(git -C "$_top" ls-files -- uv.lock '*/uv.lock' 2>/dev/null | head -1)"
  [ -n "$_u" ] || { [ -f "$_top/uv.lock" ] && _u=uv.lock; }
  _b="$(git -C "$_top" ls-files -- bun.lock '*/bun.lock' bun.lockb '*/bun.lockb' 2>/dev/null | head -1)"
  [ -n "$_b" ] || for _l in bun.lock bun.lockb; do [ -f "$_top/$_l" ] && { _b="$_l"; break; }; done
  _d=''
  [ -f "$_top/AGENTS.md" ] && _d="$(grep -Eo '(uv|bun)(/(uv|bun))* owns? (the )?dependencies' "$_top/AGENTS.md" 2>/dev/null | head -1)"
  if [ -n "$_u" ]; then printf 'uv\t%s\n' "$_u"
  else case "$_d" in *uv*) printf 'uv\tAGENTS.md: %s\n' "$_d" ;; esac; fi
  if [ -n "$_b" ]; then printf 'bun\t%s\n' "$_b"
  else case "$_d" in *bun*) printf 'bun\tAGENTS.md: %s\n' "$_d" ;; esac; fi
  return 0
}

# The judge. path= the reported path when the text is stdin; frag=1 for an Edit's text; root= the repo top (for a lockfile's
# sibling package.json). One finding per pattern per line.
JUDGE='
function kindof(p,  b) {
  b = p; sub(/.*\//, "", b)
  if (b == "package.json") return "json"
  if (b == "package-lock.json" || b == "yarn.lock" || b == "pnpm-lock.yaml") return "lock"
  if (p ~ /^\.github\/(workflows|actions)\//) return "yaml"
  return "sh"
}
function out(owner, what, fix, n) {
  printf "toolchain-owner\t%s:%d\t%s\t%s\t%s\t%s\n", P, n, owner, what, fix, txt
  found = 1
}
BEGIN { NEWUV = "uv sync, which installs what the lockfile names; a package it does not name (uv add, uv pip install) waits for the operator'\''s yes" }
function judge(line, n,   s, t, w, sub1) {
  t = line; sub(/^[ \t]+/, "", t)
  if (K != "json" && substr(t, 1, 1) == "#") return
  if (K == "yaml" && t ~ /^(- +)?name:/) return
  s = line; txt = line; gsub(/\t/, " ", txt); sub(/^ +/, "", txt)
  if (K != "json") sub(/[ \t]#.*$/, "", s)   # a trailing comment is prose too
  gsub(/uv[ \t]+pip/, "uv_pip", s)
  if (UV) {
    if (match(s, /-m[ \t]+pip(["\047 \t;&|)]|$)/)) out("uv", "python -m pip", NEWUV, n)
    else if (match(s, B "pip[0-9.]*[\"\047]?[ \t]+(install|uninstall|download|wheel|freeze|list|show|check|config|cache|index|inspect|hash|-)"))
      out("uv", "pip", NEWUV, n)
    if (match(s, /-m[ \t]+venv(["\047 \t;&|)]|$)/)) out("uv", "python -m venv", "uv venv", n)
    if (match(s, B "pipx([\"\047 \t;&|)]|$)")) out("uv", "pipx", "uvx / uv tool install", n)
  }
  if (BUN) {
    if (match(s, B "npm[\"\047]?([ \t]+-[-A-Za-z0-9=]*)*[ \t]+(install|i|ci|add|run|run-script|exec|x|pack|publish|test|t|start|update|up|rebuild|uninstall|remove|rm|link)([\"\047 \t;&|)]|$)")) {
      w = substr(s, RSTART, RLENGTH); sub(/[^a-z-]$/, "", w); sub(/.*[ \t]/, "", w)
      sub1 = "bun " w
      if (w == "ci") sub1 = "bun install --frozen-lockfile"
      else if (w == "i" || w == "install") sub1 = "bun install"
      else if (w == "add") sub1 = "bun add, which waits for the operator'\''s yes"
      else if (w == "exec" || w == "x") sub1 = "bunx"
      else if (w == "pack") sub1 = "bun pm pack"
      else if (w == "run-script" || w == "start" || w == "t") sub1 = "bun run"
      out("bun", "npm " w, sub1, n)
    }
    if (match(s, B "npx([\"\047 \t;&|)]|$)")) out("bun", "npx", "bunx", n)
    if (match(s, B "(yarn|pnpm|pnpx)([\"\047 \t;&|)]|$)")) {
      w = substr(s, RSTART, RLENGTH); sub(/^[^yp]*/, "", w); sub(/[^a-z].*$/, "", w)
      out("bun", w, "bun install / bun run / bunx", n)
    }
  }
}
function bare(s) { gsub(/"([^"\\]|\\.)*"/, "\"\"", s); return s }   # a brace inside a JSON string is text
function opens(s,  c) { c = bare(s); return gsub(/\{/, "{", c) }
function closes(s,  c) { c = bare(s); return gsub(/\}/, "}", c) }
# A command starts a line or follows a space, ; & ( ` a quote, / or =. Not |: in a script that is regex alternation as often as a pipe.
BEGIN { B = "(^|[ \t;&(`\"\047/=])"; root = ENVIRON["TCM_ROOT"]; path = ENVIRON["TCM_PATH"] }
FNR == 1 {
  P = (path != "" ? path : FILENAME); sub(/^\.\//, "", P); K = kindof(P); ins = 0; depth = 0
  if (K == "lock" && BUN) {
    d = P; if (d ~ /\//) sub(/\/[^\/]*$/, "", d); else d = ""
    pj = root "/" (d == "" ? "" : d "/") "package.json"
    if ((getline junk < pj) >= 0) { close(pj); txt = "(the lockfile)"; out("bun", P, "bun install (writes bun.lock); delete " P, 1) }
  }
}
K == "lock" { next }
K == "json" && !frag {
  if (!ins && $0 ~ /"scripts"[ \t]*:[ \t]*\{/) { ins = 1; depth = 0 }
  if (!ins) next
  depth += opens($0) - closes($0)
  judge($0, FNR)
  if (depth <= 0) ins = 0
  next
}
{ judge($0, FNR) }
'
# awk exits 0 whatever it finds, so a non-zero exit is always a failure to judge: findings are the output, never the status.
unjudged() { printf 'toolchain-match: not judged (context.toolchain-owner): %s\n' "$1" >&2; exit 3; }
verdict() { # <file of findings>: print them; exit 1 when there are any
  cat "$1"; [ -s "$1" ] && exit 1; exit 0
}

case "${1:-}" in
  owners) [ $# -eq 2 ] || die_usage; owners "$2" ;;
  surface) [ $# -eq 2 ] || die_usage; is_surface "$2" ;;
  lines)
    [ $# -ge 4 ] || die_usage
    _f=0; [ "${5:-}" = --fragment ] && _f=1
    _uv=0; _bun=0
    case ",$2," in *,uv,*) _uv=1 ;; esac
    case ",$2," in *,bun,*) _bun=1 ;; esac
    _o="$(mktemp "${TMPDIR:-/tmp}/toolchain-match.XXXXXX")" || unjudged "mktemp failed"
    trap 'rm -f "$_o"' EXIT
    # Paths ride in the environment: awk -v would read a backslash in them as an escape.
    TCM_ROOT="$3" TCM_PATH="$4" awk -v UV="$_uv" -v BUN="$_bun" -v frag="$_f" "$JUDGE" - > "$_o" || unjudged "awk failed on $4"
    verdict "$_o" ;;
  scan)
    [ $# -eq 2 ] || die_usage
    _top="$(git -C "$2" rev-parse --show-toplevel 2>/dev/null)" || { printf 'toolchain-match: not a git work tree: %s\n' "$2" >&2; exit 3; }
    _own="$(owners "$_top" | cut -f1 | paste -sd, -)"
    [ -n "$_own" ] || exit 0
    _uv=0; _bun=0
    case ",$_own," in *,uv,*) _uv=1 ;; esac
    case ",$_own," in *,bun,*) _bun=1 ;; esac
    _o="$(mktemp "${TMPDIR:-/tmp}/toolchain-match.XXXXXX")" || unjudged "mktemp failed"
    trap 'rm -f "$_o"' EXIT
    # Any non-zero xargs status means a batch's awk failed: findings are the output, so it never reads as a finding.
    git -C "$_top" -c core.quotePath=false ls-files | while IFS= read -r _p; do
        if is_surface "$_p" && [ -f "$_top/$_p" ]; then printf '%s\n' "$_p"; fi
      done | tr '\n' '\000' | (cd "$_top" && TCM_ROOT="$_top" TCM_PATH='' xargs -0 sh -c 'u=$1 b=$2 j=$3; shift 3; exec awk -v UV="$u" -v BUN="$b" -v frag=0 "$j" "$@"' _ \
          "$_uv" "$_bun" "$JUDGE") > "$_o" || unjudged "awk failed scanning $_top"
    verdict "$_o" ;;
  -h|--help) usage ;;
  *) die_usage ;;
esac
