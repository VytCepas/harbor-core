#!/usr/bin/env sh
# memory-lint (harbor#6 — workstream D, D2) — the deterministic anti-rot gate
# over a memory store. No LLM, no Bun, no network: every finding is a fact about
# the files, reproducible by anyone with awk and git.
#
# Five checks, not the same kind of thing:
#   dangling    a note links to a slug no note carries. HARD under --strict.
#   dead-path   a note cites ](./relative) that does not resolve. HARD.
#   collision   two notes share a slug, so every link to it is ambiguous. HARD.
#   cited-path  a note cites an absolute, ~ or <repo>/ path that is not there (check memory.cited-path, harbor#643). REPORT-ONLY.
#   stale       not touched in a long time. REPORT-ONLY always: age is not a defect, and failing on it teaches
#               touching files to silence a linter (constitution §2.11, a false positive is a defect).
# Why sh and not the engine: it must run where bun does not (CI preflight), so the dangling definition exists in two
# languages. fixtures/memory/expected.json pins the answer and tests/memory/memory/memory.test.sh asserts this script
# and tools/memory/graph.ts each reproduce it.
# Removed notes: docs/explanation/code-cases/bin-memory-lint.md
set -u

# NOGLOB: lists are split by IFS and expanded unquoted, which does not stop pathname expansion; a filename or
# [[link]] containing * ? [ ] would be expanded against the cwd and findings would depend on where the lint ran.
set -f

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# The default is the notes store, as bin/memory.sh resolves it (harbor#1010): projects/<home-key>/memory, else the old MEMORY tree.
STORE="${HARBOR_MEMORY_ROOT:-}"
if [ -z "$STORE" ]; then
  . "$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)/library-fs.sh"   # fs_session_keys: the harness's key (harbor#966)
  _hk="$(CDPATH='' cd -- "$HOME" 2>/dev/null && pwd -P | fs_session_keys)"
  if [ -n "$_hk" ] && [ -d "$CFG/projects/$_hk/memory" ]; then STORE="$CFG/projects/$_hk/memory"; else STORE="$CFG/MEMORY"; fi
fi
STRICT=0
STRICT_NAMES=0
NAMES=0
JSON=0
STALE_DAYS=365

# Status lines are log-lib's, on stderr: stdout is the findings (or the JSON) and only that (contracts/logging.md).
_here="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
. "$_here/library-log.sh"
log_init memory-lint
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2

# die <what failed> <fix command>: FAIL, its fix, the summary, exit 2 (a usage error is not a run).
die() { log_fail "$1"; log_fix "$2"; log_end || :; exit 2; }

usage() {
  cat <<'USAGE'
memory-lint (harbor#6) — deterministic anti-rot over a memory store

  memory-lint.sh [--root DIR] [--strict] [--json] [--stale-days N]

  --strict       exit 1 when a dangling reference, dead path or slug collision
                 is found. Staleness never fails, in any mode.
  --json         machine-readable report
  --stale-days N staleness threshold in days (default 365, report-only)
  --names        also judge note and folder names (below), report-only
  CITED-PATH (check memory.cited-path, report-only, off with HARBOR_MEMORY_CITED_PATHS=0): an absolute or ~ path a note
  cites that does not exist, or a `<repo>/path` under PORT_ROOT ending in a file extension or a slash. Not judged: a pattern, placeholder or URL, a line that says the path is gone, and (counted
  as unchecked) a missing path in a system folder (/etc, /var, /usr, /home, /root, /srv: it may be a server's) or inside
  a repo under PORT_ROOT (default ~/port) that is not checked out.

  --strict-names implies --names, and also exit 1 on a name finding. Names are report-only without it, because the live store predates
                 D-24 and a gate that is red on day one gets switched off (CONSTITUTION No.2.11)

  NAME checks (harbor#1010, D-24, D-34): NAME-CLAIM a note whose file name is not lowercase kebab `<subject>-<claim>`
  (two words at least; MEMORY.md, INDEX-FULL.md and README.md are the store's own); NAME-STEM a note whose front
  matter `name:` differs from its file stem; NAME-DIR a subfolder that is not lowercase kebab; NAME-HOST a path
  segment that is a raw machine name (hostname -s, or HARBOR_MEMORY_HOST_NAMES, space separated) and not the lowercase alias.
USAGE
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --root)       [ "$#" -ge 2 ] || die "--root needs a directory" "sh bin/memory-lint.sh --help"
                  STORE="$2"; shift 2 ;;
    --root=*)     STORE="${1#--root=}"; shift ;;
    --stale-days) [ "$#" -ge 2 ] || die "--stale-days needs a number" "sh bin/memory-lint.sh --help"
                  # Validated here: under dash a non-numeric operand makes $((…)) abort with "Illegal number" instead of a usage error.
                  case "$2" in ''|*[!0-9]*) die "--stale-days expects a non-negative integer, got $2" "sh bin/memory-lint.sh --stale-days 365" ;; esac
                  STALE_DAYS="$2"; shift 2 ;;
    --strict)     STRICT=1; shift ;;
    --names)      NAMES=1; shift ;;
    --strict-names) STRICT_NAMES=1; NAMES=1; shift ;;
    --json)       JSON=1; shift ;;
    -h|--help)    usage; exit 0 ;;
    *)            usage >&2; die "unknown argument $1" "sh bin/memory-lint.sh --help" ;;
  esac
done

[ -d "$STORE" ] || die "no store at $STORE" "sh bin/memory-lint.sh --root <the memory store directory>"

TMP="${TMPDIR:-/tmp}/harbor-memory-lint.$$"
mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT INT TERM HUP

# Same scope as the engine (tools/memory/store.ts): dot-dirs are history or another scope, indexes/ is derived. The file
# list is newline-delimited (-print0 is not portable); the fixture corpus holds a name with a space to keep that honest.
# -L is not cosmetic (harbor#608): a governed repo's silo is a SYMLINK to the $HOME store, and `find` without -L does
# not follow a symlinked start path, so the walk returned nothing while the index was real and every pointer read as dangling.
find -L "$STORE" -type d \( -name '.*' -o -name node_modules -o -name indexes \) -prune -o \
     -type f -name '*.md' -print 2>"$TMP/unread" | LC_ALL=C sort > "$TMP/files"

# slug<TAB>relpath for every note, in a stable order.
: > "$TMP/slugs"
OLDIFS="$IFS"
IFS='
'
for f in $(cat "$TMP/files"); do
  b="${f##*/}"
  printf '%s\t%s\n' "${b%.md}" "${f#"$STORE"/}" >> "$TMP/slugs"
done
IFS="$OLDIFS"
cut -f1 "$TMP/slugs" | LC_ALL=C sort -u > "$TMP/slugset"

# link extraction: one awk pass per file emitting `line<TAB>dialect<TAB>target`; only awk can track frontmatter state,
# and `related:` means a list, a scalar or a block of objects depending on what follows it.
extract_links() { # <file>
  # An unclosed frontmatter block is not frontmatter: tools/memory/store.ts treats it as all body, while this awk
  # once parsed the whole file as frontmatter and fabricated dangling references. The closing fence is found first, in its own pass.
  _fm_closed="$(awk 'NR==1 && $0=="---" {f=1; next} f && $0=="---" {print 1; exit}' "$1")"
  awk -v fmclosed="${_fm_closed:-0}" '
    function emit(line, dialect, target) {
      gsub(/^[ \t]+|[ \t]+$/, "", target)
      if (target != "") printf "%d\t%s\t%s\n", line, dialect, target
    }
    NR == 1 && $0 == "---" && fmclosed == 1 { infm = 1; next }
    infm && $0 == "---"    { infm = 0; inrel = 0; next }
    infm {
      if ($0 ~ /^related:[ \t]*\[/) {
        s = $0; sub(/^related:[ \t]*\[/, "", s); sub(/\].*$/, "", s)
        n = split(s, parts, ",")
        for (i = 1; i <= n; i++) { gsub(/["'"'"']/, "", parts[i]); emit(NR, "frontmatter", parts[i]) }
        inrel = 0; next
      }
      if ($0 ~ /^related:[ \t]*$/) { inrel = 1; next }
      if ($0 ~ /^[A-Za-z_][A-Za-z0-9_-]*:/) { inrel = 0 }
      if (inrel) {
        # `- slug: x`, `  slug: x`, or a bare `- x`. Any other key inside an
        # object item (type:, note:) is deliberately ignored, not guessed at.
        if ($0 ~ /^[ \t]*-?[ \t]*slug:/) { s = $0; sub(/^[ \t]*-?[ \t]*slug:[ \t]*/, "", s); gsub(/["'"'"']/, "", s); emit(NR, "frontmatter", s) }
        else if ($0 ~ /^[ \t]*-[ \t]*[^ \t]/) {
          s = $0; sub(/^[ \t]*-[ \t]*/, "", s)
          if (s !~ /^[A-Za-z_][A-Za-z0-9_-]*:/) { gsub(/["'"'"']/, "", s); emit(NR, "frontmatter", s) }
        }
      }
    }
    # Code is not prose, in agreement with tools/memory/store.ts: `[[ $? == 1 ]]` is a shell test, not a wikilink.
    /^[ \t]*(```|~~~)/ { infence = !infence; next }
    infence { next }
    {
      s = $0
      gsub(/`[^`]*`/, "", s)      # inline spans: the real case was in backticks
      while (match(s, /\[\[[^]]+\]\]/)) {
        t = substr(s, RSTART + 2, RLENGTH - 4)
        sub(/\|.*$/, "", t)
        emit(NR, "wikilink", t)
        s = substr(s, RSTART + RLENGTH)
      }
    }
  ' "$1"
}

# Normalised exactly as tools/memory/graph.ts normalizeTarget() does: strip an
# anchor, a .md suffix and any directory prefix, then lowercase. Two readers
# that disagree about what a link POINTS AT disagree about everything after.
normalize() { # <target>
  printf '%s' "$1" \
    | sed -e 's/#.*$//' -e 's/\.md$//' -e 's#.*/##' \
    | tr '[:upper:]' '[:lower:]' \
    | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

: > "$TMP/dangling"
: > "$TMP/deadpath"

OLDIFS="$IFS"
IFS='
'
for f in $(cat "$TMP/files"); do
  rel="${f#"$STORE"/}"
  for row in $(extract_links "$f"); do
    ln="${row%%	*}"
    rest="${row#*	}"
    dialect="${rest%%	*}"
    target="${rest#*	}"
    norm="$(normalize "$target")"
    [ -n "$norm" ] || continue
    if ! LC_ALL=C grep -qxF -- "$norm" "$TMP/slugset"; then
      printf '%s\t%s\t%s\t%s\n' "$rel" "$ln" "$dialect" "$target" >> "$TMP/dangling"
    fi
  done
  # Relative path citations: ](./x) and ](../x), resolved against the CITING
  # file's directory, never the store root — the mistake lint rule T3 made on
  # its first run, which fired on six correct links.
  d="$(dirname "$f")"
  for row in $(grep -noE '\]\(\.\.?/[^)#[:space:]]*' "$f" 2>/dev/null || true); do
    ln="${row%%:*}"
    p="${row#*:}"
    p="${p#](}"
    [ -n "$p" ] || continue
    [ -e "$d/$p" ] || printf '%s\t%s\t%s\n' "$rel" "$ln" "$p" >> "$TMP/deadpath"
  done
done
IFS="$OLDIFS"

# ── cited absolute and ~ paths (check memory.cited-path, harbor#643) ────────
# `file<TAB>line<TAB>path` per candidate, one awk over every note. A URL never starts a token with / or ~, and a line that says a path is gone is history.
# A relative path counts only as `<folder under PORT_ROOT that is or holds a checkout>/…`, ending in a file extension or a slash: anything else is prose.
port_repos() { # run in $( ), so the glob switch stays in there
  set +f
  for _d in "${PORT_ROOT:-$HOME/port}"/*; do
    case "$_d" in *[[:space:]]*) continue ;; esac   # a citation is cut at a space, so it cannot name this folder
    for _g in "$_d/.git" "$_d"/*/.git; do
      if [ -e "$_g" ]; then printf '%s ' "${_d##*/}"; break; fi
    done
  done
}
cited_of() { # <file>...
  awk -v repos="$REPOS" '
    BEGIN { nr = split(repos, r, " "); for (i = 1; i <= nr; i++) repo[r[i]] = 1 }
    { l = tolower($0); gsub(/—|–/, " ", l); gsub(/~?\/[^ `)]*/, "", l) }   # the words of a path are not the note saying it is gone
    l ~ /gone|removed|deleted|retired|decommissioned|no longer|not exist|n.t exist|never existed|missing|moved|renamed|replaced|formerly|obsolete|absent|wiped|dropped|resolves? nowhere|used to |~~/ { next }
    {
      s = $0
      gsub(/[A-Za-z][A-Za-z0-9+.-]*:\/\/[^ \t`"<>|]*/, " ", s)   # a URL, its query included, cites nothing here
      n = split(s, t, /[ \t`"()|;=,]+/)
      for (i = 1; i <= n; i++) {
        p = t[i]
        sub(/^(\047|‘)+/, "", p)   # an apostrophe inside a name stays
        sub(/^(\*\*|<|\[)/, "", p); sub(/(\*\*|\]|>)$/, "", p)
        rel = 0
        if (p !~ /^~?\//) { h = p; if (!sub(/\/.*/, "", h) || !(h in repo)) continue; rel = 1; dir = (p ~ /\/(\047|’|[).,:!])*$/) }
        if (p ~ /[*?{}<>$%\\]|\[|\]|\.\.\.|…|XXX|YYYY|NNN|^\/path\/|\/path\/to|^~\/path(\/|$)/) continue
        sub(/[:#].*$/, "", p); sub(/(\047|’|[.!\/])+$/, "", p)
        if (p ~ /[-_]$/ || p ~ /\/\//) continue
        if (rel) { if (dir || p ~ /\/[^\/]*[^\/.]\.[A-Za-z][A-Za-z0-9]*$/) printf "%s\t%d\t%s\n", FILENAME, FNR, p }
        else if (p ~ /^~\/./ || p ~ /^\/[^\/]+\/./) printf "%s\t%d\t%s\n", FILENAME, FNR, p
      }
    }
  ' "$@"
}
# 0 there or not ours to judge · 1 missing · 2 unchecked. No process: a store can miss hundreds of paths.
cited_missing() { # <path as cited>
  _pr="${PORT_ROOT:-$HOME/port}"
  case "$1" in "~/"*) _cp="$HOME/${1#??}" ;; /*) _cp="$1"; _c1="${1#/}"; [ -d "/${_c1%%/*}" ] || return 0 ;; *) _cp="$_pr/$1" ;; esac
  [ ! -e "$_cp" ] || return 0
  case "$1" in /etc/*|/var/*|/usr/*|/home/*|/root/*|/srv/*) return 2 ;; esac   # a system path may be a server this note is about
  case "$_cp" in "$_pr"/*) _rp="${_cp#"$_pr"/}"; [ -d "$_pr/${_rp%%/*}" ] || return 2 ;; esac
  _an="$_cp"
  while [ -n "$_an" ] && [ ! -e "$_an" ]; do _nx="$_an"; _an="${_an%/*}"; done
  [ -n "$_an" ] || return 1
  if [ -d "$_an" ]; then
    { [ -r "$_an" ] && [ -x "$_an" ]; } || return 2
    # A token cut at a space: the directory holds a name that goes on past it.
    set +f
    for _e in "$_an/${_nx##*/} "*; do
      if [ -e "$_e" ]; then set -f; return 0; fi
    done
    set -f
  fi
  return 1
}
# Sets CP, the path to report. The whole token first; then without a dash that follows it, and a possessive.
cited_state() { # <token>
  CP="$1"
  cited_missing "$CP"; _cs=$?
  [ "$_cs" -ne 0 ] || return 0
  _t="${CP%%—*}"; _t="${_t%%–*}"
  while :; do case "$_t" in *[./!]) _t="${_t%?}" ;; *) break ;; esac; done
  _t="${_t%\'s}"; _t="${_t%’s}"
  [ "$_t" != "$CP" ] || return "$_cs"
  CP="$_t"
  cited_missing "$CP"
}
: > "$TMP/cited"
UNCHECKED=0
UNREAD=0
if [ "${HARBOR_MEMORY_CITED_PATHS:-1}" != 0 ]; then
  # One note awk cannot open would end its run over all the others.
  while IFS= read -r f; do
    if [ -r "$f" ]; then printf '%s\n' "$f"; else printf '%s\n' "$f" >> "$TMP/unread"; fi
  done < "$TMP/files" > "$TMP/readable"
  UNREAD="$(grep -c . "$TMP/unread" || :)"
  OLDIFS="$IFS"
  IFS='
'
  # shellcheck disable=SC2046 # one note per line, noglob is on
  set -- $(cat "$TMP/readable")
  IFS="$OLDIFS"
  REPOS="$(port_repos)"
  [ "$#" -eq 0 ] || cited_of "$@" | LC_ALL=C sort -u -t'	' -k1,1 -k2,2n -k3 > "$TMP/candidates"
  [ ! -f "$TMP/candidates" ] || while IFS='	' read -r f ln p; do
    cited_state "$p" && continue
    case $? in
      1) printf '%s\t%s\t%s\n' "${f#"$STORE"/}" "$ln" "$CP" >> "$TMP/cited" ;;
      *) UNCHECKED=$((UNCHECKED + 1)) ;;
    esac
  done < "$TMP/candidates"
fi

# ── collisions ──────────────────────────────────────────────────────────────
cut -f1 "$TMP/slugs" | LC_ALL=C sort | uniq -d > "$TMP/dupslugs"

count() { [ -s "$1" ] && wc -l < "$1" | tr -d ' ' || echo 0; }

# ── names (harbor#1010 PR 4; D-24 claim-style, D-34 host alias) ─────────────
# Pure functions of the path and the front matter: nothing here reads a clock or git. A finding is
# `kind<TAB>path<TAB>why`. Report-only unless --strict-names (see usage).
: > "$TMP/names"
HOSTS="${HARBOR_MEMORY_HOST_NAMES:-$(hostname -s 2>/dev/null || true)}"
is_kebab() { case "$1" in ''|*[!abcdefghijklmnopqrstuvwxyz0123456789-]*|-*|*-|*--*) return 1 ;; *) return 0 ;; esac; }
OLDIFS="$IFS"
IFS='
'
for f in $( [ "$NAMES" -eq 1 ] && cat "$TMP/files" ); do
  rel="${f#"$STORE"/}"; stem="${rel##*/}"; stem="${stem%.md}"
  # NAME-DIR and NAME-HOST read every directory segment of the path.
  _d="${rel%/*}"; [ "$_d" = "$rel" ] && _d=""
  IFS=/
  for seg in $_d; do
    is_kebab "$seg" || printf 'NAME-DIR\t%s\tsubfolder "%s" is not lowercase kebab\n' "$rel" "$seg" >> "$TMP/names"
  done
  IFS='
'
  for seg in $_d "$stem"; do
    for h in $HOSTS; do
      [ "$(printf '%s' "$seg" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')" ] || continue
      [ "$seg" != "$h" ] || printf 'NAME-HOST\t%s\t"%s" is a raw machine name; use the lowercase host alias\n' "$rel" "$seg" >> "$TMP/names"
    done
  done
  case "$stem" in MEMORY|INDEX-FULL|README) continue ;; esac
  if ! is_kebab "$stem"; then
    printf 'NAME-CLAIM\t%s\tfile name is not lowercase kebab <subject>-<claim>\n' "$rel" >> "$TMP/names"
  else
    case "$stem" in *-*) ;; *) printf 'NAME-CLAIM\t%s\tone word is a subject with no claim\n' "$rel" >> "$TMP/names" ;; esac
  fi
  _nm="$(awk 'NR==1 && $0=="---" {f=1; next} f && $0=="---" {exit} f && /^name:/ {sub(/^name:[ \t]*/, ""); gsub(/["'"'"']/, ""); print; exit}' "$f")"
  [ -z "$_nm" ] || [ "$_nm" = "$stem" ] || printf 'NAME-STEM\t%s\tfront matter name "%s" differs from the file stem\n' "$rel" "$_nm" >> "$TMP/names"
done
IFS="$OLDIFS"
N_NAMES="$(count "$TMP/names")"

# ── staleness (report-only, git-derived) ────────────────────────────────────
# git log, not mtime: a fresh clone rewrites every mtime. A store that is not a git repo has no age, reported as such.
: > "$TMP/stale"
if git -C "$STORE" rev-parse --git-dir >/dev/null 2>&1; then
  NOW="$(date +%s)"
  CUTOFF=$((NOW - STALE_DAYS * 86400))
  # One `git log` per note, slow on purpose (24 s on the live store). harbor#216's single `--name-only` pass (113 ms)
  # was wrong four ways, all silent; each is now an assertion in tests/memory/memory/memory.test.sh. A fast path needs:
  #   1 a nested store: `--name-only` paths are repo-root-relative (`--relative -- .`);
  #   2 core.quotePath: C-quoted non-ASCII names never equal `find`'s (`-c core.quotePath=false`);
  #   3 a filename that looks like the commit-header marker (`C<digits>`) re-dates every later path;
  #   4 merge commits: `--name-only` prints nothing for a merge, `git log -1 -- <path>` matches history simplification.
  OLDIFS="$IFS"
  IFS='
'
  for f in $(cat "$TMP/files"); do
    rel="${f#"$STORE"/}"
    ts="$(git -C "$STORE" log -1 --format=%ct -- "$rel" 2>/dev/null || true)"
    [ -n "$ts" ] || continue
    [ "$ts" -lt "$CUTOFF" ] 2>/dev/null && printf '%s\t%s\n' "$rel" "$(( (NOW - ts) / 86400 ))" >> "$TMP/stale"
  done
  IFS="$OLDIFS"
  GIT_BACKED=true
else
  GIT_BACKED=false
fi

count() { [ -s "$1" ] && wc -l < "$1" | tr -d ' ' || echo 0; }
N_DANGLING="$(count "$TMP/dangling")"
N_DEADPATH="$(count "$TMP/deadpath")"
N_DUP="$(count "$TMP/dupslugs")"
N_STALE="$(count "$TMP/stale")"
N_CITED="$(count "$TMP/cited")"
N_NOTES="$(count "$TMP/files")"

if [ "$JSON" -eq 1 ]; then
  printf '{"schema_version":1,"root":"%s","notes":%s,"git_backed":%s,"stale_days":%s,' \
    "$STORE" "$N_NOTES" "$GIT_BACKED" "$STALE_DAYS"
  printf '"dangling":['
  _f=1
  while IFS='	' read -r rel ln dialect target; do
    [ "$_f" -eq 1 ] || printf ','
    _f=0
    printf '{"path":"%s","line":%s,"dialect":"%s","target":"%s"}' "$rel" "$ln" "$dialect" "$target"
  done < "$TMP/dangling"
  printf '],"dead_paths":['
  _f=1
  while IFS='	' read -r rel ln p; do
    [ "$_f" -eq 1 ] || printf ','
    _f=0
    printf '{"path":"%s","line":%s,"cites":"%s"}' "$rel" "$ln" "$p"
  done < "$TMP/deadpath"
  printf '],"cited_paths":['
  _f=1
  while IFS='	' read -r rel ln p; do
    [ "$_f" -eq 1 ] || printf ','
    _f=0
    printf '{"check":"memory.cited-path","path":"%s","line":%s,"cites":"%s"}' "$rel" "$ln" "$p"
  done < "$TMP/cited"
  printf '],"cited_paths_unchecked":%s,"collisions":[' "$((UNCHECKED + UNREAD))"
  _f=1
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    [ "$_f" -eq 1 ] || printf ','
    _f=0
    printf '"%s"' "$s"
  done < "$TMP/dupslugs"
  printf '],"stale":%s,"name_findings":[' "$N_STALE"
  _f=1
  while IFS='	' read -r k rel why; do
    [ "$_f" -eq 1 ] || printf ','
    _f=0
    printf '{"kind":"%s","path":"%s","why":"%s"}' "$k" "$rel" "$(printf '%s' "$why" | sed 's/"/\\"/g')"
  done < "$TMP/names"
  printf ']}\n'
else
  while IFS='	' read -r rel ln dialect target; do
    printf 'DANGLING  %s:%s (%s) -> %s\n' "$rel" "$ln" "$dialect" "$target"
  done < "$TMP/dangling"
  while IFS='	' read -r rel ln p; do
    printf 'DEAD-PATH %s:%s cites %s\n' "$rel" "$ln" "$p"
  done < "$TMP/deadpath"
  while IFS='	' read -r rel ln p; do
    printf 'CITED-PATH [check:memory.cited-path] %s:%s cites %s\n' "$rel" "$ln" "$p"
  done < "$TMP/cited"
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    printf 'COLLISION slug "%s" is carried by:\n' "$s"
    LC_ALL=C grep -E "^$s	" "$TMP/slugs" | cut -f2 | sed 's/^/            /'
  done < "$TMP/dupslugs"
  while IFS='	' read -r k rel why; do
    printf '%-10s %s: %s\n' "$k" "$rel" "$why"
  done < "$TMP/names"
  while IFS='	' read -r rel days; do
    printf 'STALE     %s (%s days since its last commit, report-only)\n' "$rel" "$days"
  done < "$TMP/stale"
fi

# The verdict, on stderr. A finding that --strict gates is a FAIL; without it, a WARN that cannot change the exit.
_gate() { # <count> <what> <fix>
  [ "$1" -gt 0 ] || return 0
  if [ "$STRICT" -eq 1 ]; then log_fail "$1 $2"; log_fix "$3"; else log_warn "$1 $2"; log_fix "$3"; fi
}
log_head "$N_NOTES note(s) in $STORE"
_gate "$N_DANGLING" "dangling reference(s)" "write the note each DANGLING line names, or drop the link"
_gate "$N_DEADPATH" "dead path citation(s)" "correct the path each DEAD-PATH line cites"
_gate "$N_DUP" "slug collision(s)" "rename or merge the notes each COLLISION line lists"
if [ "$N_CITED" -gt 0 ]; then
  log_warn "[check:memory.cited-path] $N_CITED cited path(s) not there, report-only"
  log_fix "correct the path each CITED-PATH line cites, say on that line that it is gone, or retire the note"
fi
[ "$UNREAD" -eq 0 ] || log_warn "[check:memory.cited-path] $UNREAD note(s) or folder(s) could not be read: their paths are not judged"
[ "$UNCHECKED" -eq 0 ] || log_note "[check:memory.cited-path] $UNCHECKED cited path(s) unchecked: a system folder, a repo not checked out, or an unreadable folder"
if [ "$N_NAMES" -gt 0 ]; then
  _nfix="rename the note or folder each NAME-* line names (D-24 <subject>-<claim>, lowercase kebab); links follow the slug"
  if [ "$STRICT_NAMES" -eq 1 ]; then log_fail "$N_NAMES name finding(s)"; log_fix "$_nfix"; else log_warn "$N_NAMES name finding(s), report-only without --strict-names"; log_fix "$_nfix"; fi
fi
[ $((N_DANGLING + N_DEADPATH + N_DUP)) -gt 0 ] || log_ok "no dangling reference, dead path or slug collision"
[ "$N_STALE" -eq 0 ] || log_note "$N_STALE stale note(s), report-only: age is not a defect"
[ "$GIT_BACKED" = true ] || log_note "store is not a git repo — staleness not measured"
log_end; exit $?
