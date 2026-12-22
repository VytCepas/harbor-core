#!/usr/bin/env sh
# member-tests.sh (harbor#1278) — check `member.tests`, holds contracts/member-law.md §8: a code change in a registered project comes with a test.
#   <hook json> | sh member-tests.sh snap     UserPromptSubmit: remembers each registered project's git state; prints nothing
#   <hook json> | sh member-tests.sh          Stop: prints {"decision":"block","reason":…} or nothing; exit 0 on every path
#   <hook json> | sh member-tests.sh event    snap or Stop by the payload's hook_event_name, nothing on any other event (hooks/box-tests)
#
# THE SIGNAL is git, not the transcript: the project's state at prompt submit against its state at Stop, so a write made by a subagent or by
# Bash is seen as well as an Edit. State = HEAD plus every dirty path with the hash of its content. A path is CHANGED in the turn when its
# line differs between the two, when it was dirty at the prompt and is not now, or when HEAD moved and the commits touched it.
# A turn is sent back once when a path of the code class changed and no path of the test class did. stop_hook_active stands it down, so it
# can never block twice. The reason names the architecture (contracts/agent-architectures.tsv): `test-writing-trivial` for one code file and
# under 20 changed lines, `test-writing` for the rest.
#
# PATH CLASSES (a case on the path, class_of below). TEST: tests/, test/, spec/, __tests__/ at any depth, *.test.*, *.spec.*, *_test.*,
# test_*, conftest.py, and only a file with a code extension: a README or a data file in tests/ is OTHER. OTHER, never asked for a test: docs/, doc/, .github/, .claude/, .agents/, dependency and build
# folders, and every extension that is not logic (md, txt, json, yaml, yml, toml, ini, cfg, env, csv, tsv, svg, png, lock, a dotfile). Why:
# a words-only or settings-only change has nothing a test can fail on, and asking for one teaches the person to ignore the check.
# CODE: a script or source file (sh py js ts go rs rb java php sql c cpp cs ps1 gs ipynb and kin). A .yml under models/ is a TEST (a SQL model's
# schema tests live there). Only a path that is PRESENT counts: a deleted test is not a test written, a deleted code file is not a code change,
# and a pure rename (the same bytes under a new name, in the work tree or committed) is neither.
# GIT SAFETY: the hook runs outside the sandbox on a repo the agent can write, so every git call goes through library-git-safe.sh, which never reads
# the repo's config or attributes (a filter, textconv, fsmonitor, hooksPath, pager or include.path there would run a program) and hashes bytes only.
# WHOSE WRITES (harbor#1860): the checkout may be shared, so git alone cannot say which session wrote a path. A changed path is judged only when
# the Stop payload's transcript (and its subagents/) names it, as the absolute path or the path under the project, in a tool call. Not seen: a
# file a script or formatter writes without naming it, and one a command names with a space or a non-ASCII letter in it (an Edit or Write names it whole); so such a turn is
# not sent back; no readable transcript keeps the git-only verdict.
# FAILS OPEN: a linked worktree, a .git file or symlink, a split-index repo (unchecked, see library-git-safe.sh), no jq or git, no hook input, a project not in the registry, no snapshot for it, a repo of the floor itself, a state it cannot
# read, a bound passed (snap 5 s, stop 8 s), any error: nothing is printed and the exit is 0. Registered = a row of the private layer's
# repos.tsv (scope-roots.sh --repos); with no repos.tsv nothing is registered.
# Measured on a labelled corpus: tests/member/tests/measure.sh. Off: the hub policy drops this hook from the managed settings
# (bin/member-managed.sh); the member has no switch, by design. On the operator's box hooks/box-tests wires it (runtime-install); off there: <config dir>/box-tests.off.
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)" || exit 0
. "$HERE/library-log.sh"
[ -r "$HERE/library-git-safe.sh" ] || exit 0
. "$HERE/library-git-safe.sh"
log_init member-tests

MODE=stop
case "${1:-}" in
  -h|--help) sed -n '2,4p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  snap) MODE=snap ;;
  event) MODE=event ;;
  '') ;;
  *) exit 0 ;;
esac
JQ=/usr/bin/jq
[ -x "$JQ" ] || JQ="$(command -v jq 2>/dev/null || printf '')"
[ -n "$JQ" ] || exit 0
command -v git >/dev/null 2>&1 || exit 0
# The payload is parsed once (harbor#1706); the last field carries a leading T so an empty path is not eaten by the substitution. The session id comes first, so a newline inside it stays in SID and is refused below.
NL='
'
IN="$("$JQ" -r '(.session_id // ""), (.hook_event_name // "" | tostring), (.stop_hook_active // false | tostring), "T" + (.transcript_path // "" | tostring)' 2>/dev/null)" || exit 0
TRANSCRIPT="${IN##*"$NL"}"; TRANSCRIPT="${TRANSCRIPT#T}"; IN="${IN%"$NL"*}"; ACTIVE="${IN##*"$NL"}"; IN="${IN%"$NL"*}"; EVENT="${IN##*"$NL"}"; SID="${IN%"$NL"*}"
case "$SID" in ''|*[!A-Za-z0-9._-]*) exit 0 ;; esac
if [ "$MODE" = event ]; then
  case "$EVENT" in UserPromptSubmit) MODE=snap ;; Stop) MODE=stop ;; *) exit 0 ;; esac
fi
[ "$MODE" = stop ] && [ "$ACTIVE" = true ] && exit 0
[ -n "${HOME:-}" ] || exit 0
STATE="${XDG_STATE_HOME:-$HOME/.local/state}/harbor/member-tests"
LC_ALL=C; export LC_ALL
TAB="$(printf '\t')"

W="$(mktemp -d "${TMPDIR:-/tmp}/member-tests.XXXXXX" 2>/dev/null)" || exit 0
trap 'rm -rf "$W"' EXIT
trap 'exit 0' HUP INT TERM

kill_tree() { for _k in $(pgrep -P "$1" 2>/dev/null); do kill_tree "$_k"; done; kill "$1" 2>/dev/null || :; }
# bounded <seconds> <function>: runs it in the background, ends it and what it started past the bound; the exit is then 124.
bounded() {
  "$2" & _bp=$!
  ( sleep "$1"; kill_tree "$_bp" ) >/dev/null 2>&1 </dev/null & _bw=$!
  _brc=0; wait "$_bp" 2>/dev/null || _brc=$?
  kill "$_bw" 2>/dev/null || :
  wait "$_bw" 2>/dev/null || :
  [ "$_brc" -lt 128 ] || return 124
  return "$_brc"
}

# registered_projects -> <name> TAB <checkout> for each registered project that is a git checkout and not the floor's own repo.
registered_projects() {
  _pv="$(sh "$HERE/scope-roots.sh" --private 2>/dev/null)" || return 0
  [ -f "$_pv/repos.tsv" ] || return 0
  sh "$HERE/scope-roots.sh" --repos 2>/dev/null | head -n 24 | while IFS="$TAB" read -r _n _p; do
    case "$_n" in ''|*[!A-Za-z0-9._-]*) continue ;; esac
    case "$_p" in /*) ;; *) continue ;; esac
    [ -e "$_p/.git" ] || continue
    { [ -f "$_p/bin/harbor" ] && [ -f "$_p/contracts/roots.tsv" ]; } && continue
    printf '%s\t%s\n' "$_n" "$_p"
  done
}

# state_of <checkout> -> the state on stdout: "HEAD <sha|none>", then "<path> TAB <content hash|gone>" per dirty path, sorted. Non-zero on any doubt.
# Every git call goes through library-git-safe.sh (gs_open, gs_git): the repo's own config and attributes are never read, and the hash is of the
# bytes (--no-filters), so nothing the agent wrote into the repo makes git run a program on this hook's behalf.
# A second argument is the work dir for its scratch files (default $W), so states_of can run several at once.
# One status call gives HEAD and the dirty paths (porcelain v2), so a clean project, the usual one, costs two git calls, the open's
# config read included (harbor#1706; ceiling: suite section 10). A status ended by a signal (the bound) is no state at all.
state_of() {
  _sw="${2:-$W}"
  gs_open "$1" "$_sw/g" || return 1
  [ -d "$_sw" ] || mkdir -p "$_sw" 2>/dev/null || return 1   # gs_open made it, so no process here
  _src=0; gs_git status --porcelain=v2 --branch -z -uall > "$_sw/raw" 2>/dev/null || _src=$?
  [ "$_src" -le 128 ] || return 1
  tr '\0' '\n' < "$_sw/raw" > "$_sw/lines" || return 1
  _l1=''; _l3=''
  { IFS= read -r _l1; IFS= read -r _l3; IFS= read -r _l3; } < "$_sw/lines" || :
  case "$_l1" in
    '# branch.oid (initial)') _head=none ;;
    '# branch.oid '*) _head="${_l1#\# branch.oid }" ;;
    *) _head="$(gs_git rev-parse -q --verify HEAD 2>/dev/null)" || _head=none   # status could not read the repo
       gs_git hash-object --no-filters --stdin-paths < /dev/null > /dev/null 2>&1 || return 1 ;;
  esac
  if [ -z "$_l3" ]; then printf 'HEAD %s\n' "$_head"; return 0; fi
  # Entry kinds: 1 changed, 2 renamed (its old path is the next record), u unmerged, ? untracked; else the tail of a path with a newline.
  awk '
    function tail(n,   s) { s = $0; while (n-- > 0) s = substr(s, index(s, " ") + 1); return s }
    NR <= 2 && /^# / { next }
    skip { skip = 0; print; next }
    /^1 / { print tail(8); next }
    /^2 / { print tail(9); skip = 1; next }
    /^u / { print tail(10); next }
    /^[?] / { print substr($0, 3); next }
    length($0) >= 4 { print substr($0, 4) }' "$_sw/lines" | sort -u > "$_sw/dirty" || return 1
  [ $(($(wc -l < "$_sw/dirty"))) -le 600 ] || return 1
  printf 'HEAD %s\n' "$_head"
  : > "$_sw/exist"; : > "$_sw/state"
  while IFS= read -r _f; do
    if [ -f "$1/$_f" ] && [ ! -L "$1/$_f" ]; then printf '%s\n' "$_f" >&3; else printf '%s\tgone\n' "$_f" >&4; fi
  done < "$_sw/dirty" 3>> "$_sw/exist" 4>> "$_sw/state"
  if [ -s "$_sw/exist" ]; then
    gs_git hash-object --no-filters --stdin-paths < "$_sw/exist" > "$_sw/hashes" 2>/dev/null || return 1
    paste "$_sw/exist" "$_sw/hashes" >> "$_sw/state" || return 1
  fi
  sort -u "$_sw/state"
}

# states_of <projects file> <out dir> -> <out dir>/<name> holds each project's state_of, only when it succeeded. PAR at a time (124ey1kjcu0
# P2): one after another, 17 projects took ~0.45 s each, so the 5 s snapshot bound cut the snapshot to the first few and the rest went
# unchecked. Every project is still read, at the prompt and at Stop; only the order changes, so no verdict does. Each of PAR workers takes
# every PAR-th project, so a slow project holds up its own worker's later ones and no one else's (harbor#1706).
# Each lands in <out dir> by rename as it finishes, so a bound that ends the pass keeps every project already read.
PAR=6
states_of() {
  mkdir -p "$2" 2>/dev/null || return 1
  _sk=0
  while [ "$_sk" -lt "$PAR" ]; do
    # No worker holds the hook's stdout: a subshell forked as the bound kills its parent outlived it and kept Stop open 40 s.
    ( _si=0
      while IFS="$TAB" read -r _n _p; do
        [ -n "$_n" ] || continue
        _si=$((_si + 1)); [ $((_si % PAR)) -eq "$_sk" ] || continue
        state_of "$_p" "$W/j.$_n" < /dev/null > "$2/.$_n.part" && mv -f "$2/.$_n.part" "$2/$_n" || rm -f "$2/.$_n.part"
      done < "$1" ) </dev/null >/dev/null 2>&1 &
    _sk=$((_sk + 1))
  done
  wait
  return 0
}

# same_state <file> <file> -> 0 when both hold the same bytes. Two clean projects (one line each) are compared without a process.
same_state() {
  [ -s "$1" ] && [ -s "$2" ] || return 1
  _a1=''; _a2=''; _b1=''; _b2=''
  { IFS= read -r _a1; IFS= read -r _a2; } < "$1" || :
  { IFS= read -r _b1; IFS= read -r _b2; } < "$2" || :
  [ "$_a1" = "$_b1" ] || return 1
  [ -n "$_a2$_b2" ] || return 0
  cmp -s "$1" "$2" 2>/dev/null
}

class_of() { # <path> -> CLASS is test, code or other; a variable, not stdout: a turn that pulls commits has thousands of paths (harbor#1706)
  case "$1" in *[ABCDEFGHIJKLMNOPQRSTUVWXYZ]*) _lp="$(printf '%s' "$1" | tr 'A-Z' 'a-z')" ;; *) _lp="$1" ;; esac
  case "$_lp" in
    .git/*|.github/*|.claude/*|.agents/*|docs/*|doc/*|node_modules/*|*/node_modules/*|vendor/*|dist/*|build/*|.venv/*|venv/*|__pycache__/*|*/__pycache__/*|.idea/*|.vscode/*) CLASS=other; return ;;
    tests/*|test/*|spec/*|specs/*|__tests__/*|*/tests/*|*/test/*|*/__tests__/*|*/spec/*|*.test.*|*.spec.*|*_test.*|*_spec.*|test_*|*/test_*|conftest.py|*/conftest.py)
      # a test path counts only as a file with a code extension: a README or a data file inside tests/ is not a test written
      case "${_lp##*/}" in
        *.sh|*.bash|*.zsh|*.py|*.js|*.mjs|*.cjs|*.jsx|*.ts|*.tsx|*.go|*.rs|*.rb|*.java|*.kt|*.php|*.sql|*.c|*.cc|*.cpp|*.h|*.hpp|*.cs|*.swift|*.lua|*.r|*.pl|*.ps1|*.gs|*.vue|*.svelte|*.ipynb) CLASS=test ;;
        *) CLASS=other ;;
      esac
      return ;;
    models/*.yml|models/*.yaml|*/models/*.yml|*/models/*.yaml) CLASS=test; return ;;
  esac
  case "${_lp##*/}" in
    *.sh|*.bash|*.zsh|*.py|*.js|*.mjs|*.cjs|*.jsx|*.ts|*.tsx|*.go|*.rs|*.rb|*.java|*.kt|*.php|*.sql|*.c|*.cc|*.cpp|*.h|*.hpp|*.cs|*.swift|*.lua|*.r|*.pl|*.ps1|*.gs|*.vue|*.svelte|*.ipynb) CLASS=code ;;
    *) CLASS=other ;;
  esac
}

snap_work() {
  mkdir -p "$STATE/$SID" 2>/dev/null || return 0
  find "$STATE" -mindepth 1 -maxdepth 1 -type d -mtime +2 -exec rm -rf {} + 2>/dev/null || :
  registered_projects > "$W/projects"
  states_of "$W/projects" "$STATE/$SID"
  return 0
}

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

# changed_paths <checkout> <snapshot file> -> "present <path>" or "gone <path>" per path changed in the turn, a pure rename (same bytes, new name) left out.
# A path is changed when its line is new or different since the prompt, or when commits made in the turn touched it. A path that was dirty at the
# prompt and is clean now was committed (the commit diff names it) or reverted (not a change).
changed_paths() { # <checkout> <snapshot file> <state now, from states_of>
  [ -f "$3" ] && cp "$3" "$W/now" 2>/dev/null || return 1
  gs_open "$1" "$W/g" || return 1
  _h0="$(sed -n '1s/^HEAD //p' "$2")"; _h1="$(sed -n '1s/^HEAD //p' "$W/now")"
  sed '1d' "$2" > "$W/a"; sed '1d' "$W/now" > "$W/b"
  comm -13 "$W/a" "$W/b" | awk -F'\t' '{ print ($2 == "gone" ? "gone" : "present") "\t" $1 }' > "$W/c0"
  if [ -n "$_h0" ] && [ "$_h0" != none ] && [ "$_h1" != "$_h0" ] && [ "$_h1" != none ]; then
    gs_git diff --name-status -M100% --no-ext-diff --no-textconv "$_h0" "$_h1" 2>/dev/null | awk -F'\t' '
      $1 == "D" { print "gone\t" $2; next }
      $1 ~ /^R100/ { print "gone\t" $2; print "renamed\t" $3; next }
      $1 ~ /^R/ { print "gone\t" $2; print "present\t" $3; next }
      { print "present\t" $2 }' >> "$W/c0"
  fi
  # a pure rename in the work tree: a present path whose bytes are a deleted path's bytes at the prompt's HEAD
  : > "$W/gone_blobs"
  if [ -n "$_h0" ] && [ "$_h0" != none ]; then   # one cat-file for every deleted path, not a git each (harbor#1706)
    awk -F'\t' -v h="$_h0" '$1 == "gone" { print h ":" $2 }' "$W/c0" > "$W/gone"
    [ ! -s "$W/gone" ] || gs_git cat-file --batch-check='%(objectname) %(objecttype)' < "$W/gone" 2>/dev/null | awk '$2 == "blob" && NF == 2 { print $1 }' > "$W/gone_blobs"
  fi
  # A name with a backslash is never taken for a rename: it stays a change, as it always was here.
  sort -u "$W/c0" > "$W/c1"
  awk -F'\t' -v blobs="$W/gone_blobs" -v now="$W/now" '
    BEGIN { while ((getline l < blobs) > 0) gone[l] = 1
            while ((getline l < now) > 0) { split(l, f, "\t"); hash[f[1]] = f[2] } }
    $1 == "renamed" || ($1 == "present" && !index($2, "\\") && ($2 in hash) && (hash[$2] in gone)) { next }
    { print $1 "\t" $2 }' "$W/c1"
}

# size_of <checkout> <snapshot file> <code paths file> -> changed lines over those paths, about (a path dirty at the prompt counts from HEAD at the prompt)
size_of() {
  _h0="$(sed -n '1s/^HEAD //p' "$2")"; _n=0
  while IFS= read -r _f; do
    if [ -n "$_h0" ] && [ "$_h0" != none ] && gs_git cat-file -e "$_h0:$_f" 2>/dev/null; then
      _c="$(gs_git diff --numstat --no-ext-diff --no-textconv "$_h0" -- "$_f" 2>/dev/null | awk '{ s += $1 + $2 } END { print s + 0 }')"
      [ "$_c" -gt 0 ] || _c="$(gs_git diff --numstat --no-ext-diff --no-textconv "$_h0" HEAD -- "$_f" 2>/dev/null | awk '{ s += $1 + $2 } END { print s + 0 }')"
    else _c="$(wc -l < "$1/$_f" 2>/dev/null | tr -d ' ')"; fi
    _n=$((_n + ${_c:-0}))
  done < "$3"
  echo "$_n"
}

# architecture <trivial|full> -> the register's words for it; the case id alone when the register did not travel
architecture() {
  _case=test-writing; [ "$1" = trivial ] && _case=test-writing-trivial
  _row=''
  [ -f "$HERE/agent-architectures.tsv" ] && _row="$(awk -F'\t' -v c="$_case" '$1 == c { print $3 "; rule: " $7; exit }' "$HERE/agent-architectures.tsv")"
  if [ -n "$_row" ]; then printf '%s: roles %s' "$_case" "$_row"; else printf '%s' "$_case"; fi
}

stop_work() {
  [ -d "$STATE/$SID" ] || return 0
  registered_projects > "$W/projects"
  : > "$W/out"
  while IFS="$TAB" read -r _n _p; do [ -f "$STATE/$SID/$_n" ] && printf '%s\t%s\n' "$_n" "$_p"; done < "$W/projects" > "$W/snapped"
  states_of "$W/snapped" "$W/now.d"
  HAVE_OWN=0; ! own_tokens || HAVE_OWN=1
  while IFS="$TAB" read -r _n _p; do
    [ -f "$STATE/$SID/$_n" ] || continue
    # The same state as at the prompt (HEAD and every dirty path with its hash) is no change: nothing more to read.
    ! same_state "$STATE/$SID/$_n" "$W/now.d/$_n" || continue
    changed_paths "$_p" "$STATE/$SID/$_n" "$W/now.d/$_n" | sort -u > "$W/changed" || continue
    awk -F'\t' '$1 == "present" { print $2 }' "$W/changed" > "$W/changed.present"   # a deleted path is neither a code change nor a test written
    # Code counts only when this session wrote it (harbor#1860): its absolute or relative spelling is a word of the session's tool calls. A
    # test counts whoever wrote it, since a command may name it shorter; with no transcript the git-only verdict stands.
    cp "$W/changed.present" "$W/changed.own"
    if [ "$HAVE_OWN" = 1 ]; then
      awk -v root="$_p" 'FNR == NR { T[$0] = 1; next } { if ((root "/" $0) in T || $0 in T || ("./" $0) in T) print }' "$W/own.tok" "$W/changed.present" > "$W/changed.own"
    fi
    : > "$W/code"; _t=0
    while IFS= read -r _f; do
      [ -n "$_f" ] || continue
      class_of "$_f"
      case "$CLASS" in test) _t=1 ;; esac
    done < "$W/changed.present"
    [ "$_t" -eq 0 ] || continue
    while IFS= read -r _f; do
      [ -n "$_f" ] || continue
      class_of "$_f"
      case "$CLASS" in code) printf '%s\n' "$_f" >> "$W/code" ;; esac
    done < "$W/changed.own"
    [ -s "$W/code" ] && [ "$_t" -eq 0 ] || continue
    gs_open "$_p" "$W/g" || continue
    _nf="$(wc -l < "$W/code" | tr -d ' ')"
    _nl=20; [ "$_nf" -gt 1 ] || _nl="$(size_of "$_p" "$STATE/$SID/$_n" "$W/code")"   # the size only tells one small file from the rest
    _arch=full; { [ "$_nf" -le 1 ] && [ "$_nl" -lt 20 ]; } && _arch=trivial
    _list="$(head -n 3 "$W/code" | sed 's/$/, /' | tr -d '\n' | sed 's/, $//')"; [ "$_nf" -le 3 ] || _list="$_list and $((_nf - 3)) more"
    printf 'member.tests: code changed in %s (%s) with no test. Add one now (company rules §8), by %s: red without the change, green with it, run by `sh tests/run.sh`. If no test fits, say why in one line.\n' "$_n" "$_list" "$(architecture "$_arch")" > "$W/out"
    return 0
  done < "$W/projects"
  return 0
}

if [ "$MODE" = snap ]; then bounded 5 snap_work || :; exit 0; fi
bounded 8 stop_work || exit 0
[ -s "$W/out" ] || exit 0
"$JQ" -nc --arg r "$(cat "$W/out")" '{decision: "block", reason: $r}'
exit 0
