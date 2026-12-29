#!/usr/bin/env sh
# library-first.sh (harbor#1809) — a Write, Edit or Bash file write (harbor#1801) that adds a hand-rolled answer to a solved problem (a retry loop, date parsing,
# a validation chain) to source code names the vetted library or the existing controller first. The problems are rows of
# library-first.tsv beside this file; this reads the call, keeps what the call adds, and words the note or hold.
# Off switch: the controls.tsv row's mode to shadow, or delete this pack and reinstall the rules (control row context.library-first).
# By hand: sh library-first.sh --judge <path> < text   judges the text as if written fresh to <path>, one finding a line:
# problem TAB line TAB libraries TAB what. Exit 0 judged, 2 usage, 3 awk failed.
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
R="$_H/library-first.tsv"
# A check that cannot run says so in a plain note, whatever the row's mode: never silence, never a refusal of the write.
alarm() {
  printf 'library-first: not judged (context.library-first): %s. Nothing was refused; the library-first check did not run on this call.\n' "$1"
  exit 0
}

# The judge. Rows from $LF_ROWS; the file as it stands ($LF_FILE) and the written text decide `quiet`; lines of $LF_OLD (the text
# the call replaces) are not added by it; stdin is the text the call writes. One finding per row, on its first added anchor.
JUDGE='
function trim(s) { gsub(/\t/, " ", s); sub(/^ +/, "", s); sub(/ +$/, "", s); return s }
function code(s,  t) {   # the code part of a line, or "" for a comment, docstring or block comment line
  t = s; sub(/^[ \t]+/, "", t)
  if (L == "js") {
    if (inblk) { if (index(t, "*/")) inblk = 0; return "" }
    if (substr(t, 1, 2) == "/*") { if (!index(substr(t, 3), "*/")) inblk = 1; return "" }
    if (substr(t, 1, 2) == "//" || substr(t, 1, 1) == "*") return ""
    sub(/[ \t]\/\/.*$/, "", s); return s
  }
  if (L == "py") {   # a docstring or a triple-quoted string is text: its lines are no code
    q = t; nq = gsub("\"\"\"|\047\047\047", "", q)
    if (indoc) { if (nq % 2) indoc = 0; return "" }
    if (t ~ "^[rRbBuUfF]*(\"\"\"|\047\047\047)") { if (nq % 2) indoc = 1; return "" }
    if (nq % 2) indoc = 1
  }
  if (substr(t, 1, 1) == "#") return ""
  sub(/[ \t]#.*$/, "", s); return s
}
BEGIN {
  FS = "\t"
  while ((getline row < ENVIRON["LF_ROWS"]) > 0) {
    if (row ~ /^#/ || row ~ /^problem\t/ || row !~ /\t/) continue
    n = split(row, c, "\t"); if (n < 9 || c[2] != L) continue
    R++; P[R] = c[1]; A[R] = c[3]; N[R] = c[4]; M[R] = c[5] + 0; Wd[R] = c[6] + 0; Q[R] = c[7]; LB[R] = c[8]; WH[R] = c[9]
  }
  if (ENVIRON["LF_FILE"] != "") while ((getline ln < ENVIRON["LF_FILE"]) > 0) for (r = 1; r <= R; r++) if (Q[r] != "-" && ln ~ Q[r]) quiet[r] = 1
  if (ENVIRON["LF_OLD"] != "") while ((getline ln < ENVIRON["LF_OLD"]) > 0) { t = trim(ln); if (t != "") old[t] = 1 }
}
{ T[NR] = $0; C[NR] = code($0); for (r = 1; r <= R; r++) if (Q[r] != "-" && $0 ~ Q[r]) quiet[r] = 1 }
# A hand-roll does not cross into another function: the window stops at the next def, function or class line, and takes the
# enclosing one (its name is part of the hand-roll) but nothing above it.
function head(s) {
  if (L == "py") return s ~ /^[ \t]*(async[ \t]+)?(def|class)[ \t]/
  if (L == "js") return s ~ /^[ \t]*(export[ \t]+)?(default[ \t]+)?(async[ \t]+)?(function|class)[ \t*]/
  return s ~ /^[ \t]*(function[ \t]+)?[A-Za-z_][A-Za-z0-9_]*[ \t]*[(][)]/
}
# `near` is one or more alternatives joined by " || "; "N:<ERE>" counts only within N lines of the anchor, before or after.
function nearby(r, i, lo, hi,   na, nn, a, d, e, j) {
  if (N[r] == "-") return 1
  na = split(N[r], nn, / [|][|] /)
  for (a = 1; a <= na; a++) {
    d = hi - lo; e = nn[a]
    if (match(e, /^[0-9]+:/)) { d = substr(e, 1, RLENGTH - 1) + 0; e = substr(e, RLENGTH + 1) }
    for (j = lo; j <= hi; j++) if (C[j] != "" && (j - i <= d && i - j <= d) && C[j] ~ e) return 1
  }
  return 0
}
END {
  for (r = 1; r <= R; r++) {   # rows of one problem are ways to see it: the first that matches names it, once
    if (quiet[r] || (P[r] in said)) continue
    for (i = 1; i <= NR; i++) {
      if (C[i] == "" || C[i] !~ A[r]) continue
      tt = trim(T[i]); if (tt in old) continue
      lo = i; while (lo > 1 && lo > i - Wd[r] && !head(C[lo])) lo--
      hi = i; while (hi < NR && hi < i + Wd[r] && !head(C[hi + 1])) hi++
      k = 0
      for (j = lo; j <= hi; j++) if (C[j] != "" && C[j] ~ A[r]) k++
      if (k >= M[r] && nearby(r, i, lo, hi)) { printf "%s\t%d\t%s\t%s\n", P[r], i, LB[r], WH[r]; said[P[r]] = 1; break }
    }
  }
}'

# The language a path is judged in, or nothing: tests, fixtures and type stubs are where a hand-roll is the point, so they are silent.
lang_of() { # <path>
  case "/$1" in */tests/*|*/test/*|*/__tests__/*|*/fixtures/*|*/testdata/*|*/node_modules/*|*/.venv/*|*/site-packages/*) return 0 ;; esac
  case "${1##*/}" in test_*.py|*_test.py|conftest.py|*.test.*|*.spec.*|*.d.ts) return 0 ;; esac
  case "${1##*/}" in
    *.py|*.pyi) printf py ;;
    *.js|*.jsx|*.mjs|*.cjs|*.ts|*.tsx|*.mts|*.cts) printf js ;;
    *.sh|*.bash) printf sh ;;
  esac
}

judge() { # <lang> <path of the file on disk, or ''> <old text file, or ''>; stdin the written text
  LF_ROWS="$R" LF_FILE="$2" LF_OLD="$3" awk -v L="$1" "$JUDGE"
}

[ -f "$R" ] || alarm "library-first.tsv is missing beside the pack: reinstall the rules (harbor inject --live --apply)"
if [ "${1:-}" = --judge ]; then
  [ $# -eq 2 ] || { printf 'usage: sh library-first.sh --judge <path> < text\n' >&2; exit 2; }
  _l="$(lang_of "$2")"; [ -n "$_l" ] || exit 0
  _f=''; [ -f "$2" ] && _f="$2"
  judge "$_l" "$_f" '' || exit 3
  exit 0
fi

[ -f "$_H/route-lib.sh" ] || alarm "route-lib.sh is missing beside the pack: reinstall the rules (harbor inject --live --apply)"
command -v jq >/dev/null 2>&1 || alarm "jq is not on PATH"
. "$_H/route-lib.sh" || alarm "route-lib.sh failed to load"
hl_init
case "${HL_TOOL:-}" in Write|Edit|MultiEdit|Bash) ;; *) exit 0 ;; esac

workdir() { W="$(mktemp -d "${TMPDIR:-/tmp}/library-first.XXXXXX")" || alarm "mktemp failed"; trap 'rm -rf "$W"' EXIT INT TERM; }
# The note names the problem, its line and the libraries from the row: the written text is never echoed.
speak() { # <path>; the findings are in $W/hits
  N="$(wc -l < "$W/hits" | tr -d ' ')"
  IFS="$(printf '\t')" read -r _p LN LIBS WHAT < "$W/hits"
  MORE=''
  [ "$N" -le 1 ] || MORE=" It also adds $(sed 1d "$W/hits" | cut -f4 | paste -sd';' - | sed 's/;/; /g')."
  hl_route library-first "This $HL_TOOL adds $WHAT to ${1##*/} (line $LN of the text it writes), a solved problem.$MORE Library first: use $LIBS, or the controller this repo already has for it, and write only the thin adapter; the skill-catalog skill lists what this box has. If the hand-roll must stay, say why in the commit."
}

if [ "$HL_TOOL" = Bash ]; then
  workdir
  hl_writes "$W" > "$W/paths" || alarm "bash-writes.awk is missing beside the pack, or failed"
  while IFS="$(printf '\t')" read -r _n F; do
    LANG_="$(lang_of "$F")"
    [ -n "$LANG_" ] && [ -s "$HL_WD/$_n" ] || continue
    DISK=''; [ -f "$F" ] && DISK="$F"   # lines the file already holds are not added by this call
    judge "$LANG_" "$DISK" "$DISK" < "$HL_WD/$_n" > "$W/hits" 2>/dev/null || alarm "awk failed judging ${F##*/}"
    [ -s "$W/hits" ] && hl_once library-first "$F" || continue
    speak "$F"; break
  done < "$W/paths"
  exit 0
fi

hl_more
F="${HL_FP:-}"
[ -n "$F" ] || exit 0
case "$F" in /*) ;; *) F="${HL_CWD:-$PWD}/$F" ;; esac
LANG_="$(lang_of "$F")"
[ -n "$LANG_" ] || exit 0

workdir
: > "$W/old"
case "$HL_TOOL" in
  Write) printf '%s' "$HL_P" | jq -r '.tool_input.content // "" | strings' > "$W/new" 2>/dev/null || alarm "jq could not read the written content"
         if [ -f "$F" ]; then cp "$F" "$W/old" 2>/dev/null || : ; fi ;;
  Edit)  printf '%s' "$HL_P" | jq -r '.tool_input.new_string // "" | strings' > "$W/new" 2>/dev/null || alarm "jq could not read the edit"
         printf '%s' "$HL_P" | jq -r '.tool_input.old_string // "" | strings' > "$W/old" 2>/dev/null || alarm "jq could not read the edit" ;;
  MultiEdit)
         printf '%s' "$HL_P" | jq -r '[.tool_input.edits[]?.new_string // empty | strings] | join("\n")' > "$W/new" 2>/dev/null || alarm "jq could not read the edits"
         printf '%s' "$HL_P" | jq -r '[.tool_input.edits[]?.old_string // empty | strings] | join("\n")' > "$W/old" 2>/dev/null || alarm "jq could not read the edits" ;;
esac
DISK=''; [ -f "$F" ] && DISK="$F"
judge "$LANG_" "$DISK" "$W/old" < "$W/new" > "$W/hits" 2>/dev/null || alarm "awk failed judging ${F##*/}"
[ ! -s "$W/hits" ] || speak "$F"
