#!/usr/bin/env sh
# toolchain-owner.sh (harbor#1818) — a Write, Edit or Bash file write (harbor#1934) that adds pip, venv, pipx or an npm-family command to a build surface of a repo whose
# dependencies uv or bun own, or writes npm's lockfile beside a bun-owned package.json. The judging is toolchain-match.sh's
# (one matcher; yard's copy replaces it); this reads the call, keeps only what the call adds, and words the note or hold.
# Off switch: the controls.tsv row's mode to shadow, or delete this pack and reinstall the rules (control row context.toolchain-owner).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
M="$_H/toolchain-match.sh"
# A check that cannot run says so in a plain note, whatever the row's mode: never silence, never a refusal of the write.
alarm() {
  printf 'toolchain-owner: not judged (context.toolchain-owner): %s. Nothing was refused; the uv/bun owner check did not run on this call.\n' "$1"
  exit 0
}
[ -f "$M" ] || alarm "toolchain-match.sh is missing beside the pack: reinstall the rules (harbor inject --live --apply)"
[ -f "$_H/route-lib.sh" ] || alarm "route-lib.sh is missing beside the pack: reinstall the rules (harbor inject --live --apply)"
command -v jq >/dev/null 2>&1 || alarm "jq is not on PATH"
command -v git >/dev/null 2>&1 || alarm "git is not on PATH"
. "$_H/route-lib.sh" || alarm "route-lib.sh failed to load"
hl_init
case "${HL_TOOL:-}" in Write|Edit|MultiEdit|Bash) ;; *) exit 0 ;; esac

surface() { # <absolute path> -> F, TOP, REL, OWN, OWNERS; 1 when it is no build surface of a repo with an owner
  F="$1"
  # The repo the FILE is in, not the session's: a worktree or a second checkout is judged by its own declaration.
  d="${F%/*}"
  while [ -n "$d" ] && [ ! -d "$d" ]; do d="${d%/*}"; done
  # Outside any repo is silence; any other git failure (dubious ownership, a broken .git) is said.
  if ! TOP="$(LC_ALL=C git -C "${d:-/}" rev-parse --show-toplevel 2>&1)"; then
    case "$TOP" in *"not a git repository"*) return 1 ;; esac
    alarm "git could not read the repo of $F ($(printf '%s' "$TOP" | head -1))"
  fi
  # git answers with the physical path (/tmp is /private/tmp on a Mac), so the file's path is made physical the same way.
  DP="$(cd "${d:-/}" 2>/dev/null && pwd -P)" || alarm "cannot resolve the directory of $F"
  REL="${DP}${F#"$d"}"; REL="${REL#"$TOP"/}"
  case "$REL" in /*) return 1 ;; esac
  # Test fixtures hold sample build files on purpose, not this repo's build (operator decision, harbor#1818 follow-up): a fixtures/
  # dir under tests/ or test/, a testdata/ dir anywhere. No bare fixtures/ (real files in some repos) and no filename pattern:
  # a case `*` crosses `/`, so *.fixture.* also exempted real workflows like .github/workflows/x.fixture.yml.
  case "$REL" in tests/fixtures/*|tests/*/fixtures/*|test/fixtures/*|test/*/fixtures/*|testdata/*|*/testdata/*) return 1 ;; esac
  sh "$M" surface "$REL"; _rc=$?
  case "$_rc" in 0) ;; 1) return 1 ;; *) alarm "the matcher's surface verb failed (exit $_rc)" ;; esac
  OWN="$(sh "$M" owners "$TOP" 2>/dev/null)" || alarm "the matcher could not read the owners of $TOP"
  [ -n "$OWN" ] || return 1
  OWNERS="$(printf '%s\n' "$OWN" | cut -f1 | paste -sd, -)"
}

W="$(mktemp -d "${TMPDIR:-/tmp}/toolchain-owner.XXXXXX")" || alarm "mktemp failed"
trap 'rm -rf "$W"' EXIT INT TERM
judge() { # <written text> <the text it replaces> [--fragment]: $W/added holds what the call adds; 1 when nothing
  # A lockfile is judged by its existence, so only its birth is news; a line already there before the call is not added by it.
  case "${REL##*/}" in package-lock.json|yarn.lock|pnpm-lock.yaml) [ ! -f "$F" ] || return 1 ;; esac
  sh "$M" lines "$OWNERS" "$TOP" "$REL" ${3:-} < "$1" > "$W/hits" 2>/dev/null; _rc=$?
  case "$_rc" in 0) return 1 ;; 1) ;; *) alarm "the matcher failed on $REL (exit $_rc)" ;; esac
  awk -F'\t' 'FILENAME == ARGV[1] { t = $0; gsub(/\t/, " ", t); sub(/^ +/, "", t); old[t] = 1; next }
              $6 == "(the lockfile)" || !($6 in old)' "$2" "$W/hits" > "$W/added" 2>/dev/null || alarm "awk failed filtering the findings"
  [ -s "$W/added" ]
}
if [ "$HL_TOOL" = Bash ]; then
  hl_writes "$W" > "$W/paths" || alarm "bash-writes.awk is missing beside the pack, or failed"
  : > "$W/none"; : > "$W/added"
  while IFS="$(printf '\t')" read -r _n _p; do
    [ -f "$HL_WD/$_n" ] && surface "$_p" || continue
    OLD="$W/none"; [ ! -f "$F" ] || OLD="$F"
    # A whole package.json opens with its brace and is judged by its scripts block; anything else is a piece of the file.
    FRAG=--fragment; case "$(head -c 64 "$HL_WD/$_n" | tr -d ' \t\n')" in '{'*) FRAG='' ;; esac
    judge "$HL_WD/$_n" "$OLD" $FRAG && break
  done < "$W/paths"
else
  hl_more
  [ -n "${HL_FP:-}" ] || exit 0
  case "$HL_FP" in /*) surface "$HL_FP" ;; *) surface "${HL_CWD:-$PWD}/$HL_FP" ;; esac || exit 0
  FRAG=''
  case "$HL_TOOL" in
    Write) printf '%s' "$HL_P" | jq -r '.tool_input.content // "" | strings' > "$W/new" 2>/dev/null || alarm "jq could not read the written content"
           if [ -f "$F" ]; then cp "$F" "$W/old" 2>/dev/null || : > "$W/old"; else : > "$W/old"; fi ;;
    Edit)  FRAG=--fragment
           printf '%s' "$HL_P" | jq -r '.tool_input.new_string // "" | strings' > "$W/new" 2>/dev/null || alarm "jq could not read the edit"
           printf '%s' "$HL_P" | jq -r '.tool_input.old_string // "" | strings' > "$W/old" 2>/dev/null || alarm "jq could not read the edit" ;;
    MultiEdit) FRAG=--fragment
           printf '%s' "$HL_P" | jq -r '[.tool_input.edits[]?.new_string // empty | strings] | join("\n")' > "$W/new" 2>/dev/null || alarm "jq could not read the edits"
           printf '%s' "$HL_P" | jq -r '[.tool_input.edits[]?.old_string // empty | strings] | join("\n")' > "$W/old" 2>/dev/null || alarm "jq could not read the edits" ;;
  esac
  judge "$W/new" "$W/old" $FRAG
fi
[ -s "$W/added" ] || exit 0

# The note names the command, its line and the fix, all from the matcher's own vocabulary: the written text is never echoed.
N="$(wc -l < "$W/added" | tr -d ' ')"
FIRST="$(head -1 "$W/added")"
OWNER="$(printf '%s' "$FIRST" | cut -f3)"; WHAT="$(printf '%s' "$FIRST" | cut -f4)"; FIX="$(printf '%s' "$FIRST" | cut -f5)"
LN="$(printf '%s' "$FIRST" | cut -f2)"; LN="${LN##*:}"
SIG=''
while IFS="$(printf '\t')" read -r _t _s; do [ "$_t" = "$OWNER" ] && { SIG="$_s"; break; }; done <<EOF
$OWN
EOF
MORE=''; [ "$N" -le 1 ] || MORE=" ($N such lines in this call; the rest: sh $(printf '%s' "$M" | sed "s#^$HOME#~#") scan $(printf '%s' "$TOP" | sed "s#^$HOME#~#"))"
if [ "$WHAT" = "$REL" ]; then
  hl_route toolchain-owner "$REL is npm-family's lockfile, and $OWNER owns this repo's JavaScript ($SIG). Use: $FIX.$MORE"
else
  hl_route toolchain-owner "This $HL_TOOL adds \`$WHAT\` to $REL (line $LN of the text it writes), and $OWNER owns this repo's dependencies ($SIG). Use: $FIX.$MORE If it must stay, say why in the commit."
fi
