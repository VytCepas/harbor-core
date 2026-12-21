#!/usr/bin/env sh
# lint-comment.sh (harbor#978) — file header line 2 and the comment rule, judged on the lines a branch adds.
#
#   sh bin/lint-comment.sh [--root DIR] [--base REF | --commit SHA] [--registry DIR]
#   sh bin/lint-comment.sh --census [--top N] [--root DIR]
#   sh bin/lint-comment.sh --help
#
#   lint.file-header     a file the branch ADDS opens `# <name> (<repo>#N) — <purpose>` on line 1, or on line 2 under
#                        a shebang; <name> is the file's own basename; `//` instead of `#` in .ts, .js and .mjs
#   lint.comment-added   a run of more than 3 ADDED comment lines is flagged, outside a new file's own header block,
#                        unless a line of the run says `comment-ok: <why>`. Linter directives (shellcheck, noqa, nolint,
#                        eslint-disable, @ts-*, type: ignore, go:) are not prose and do not count (harbor#1833, D-105)
#   lint.comment-excuse  an ADDED comment that justifies a workaround ("workaround", "hack", "for now", "temporary",
#                        TODO, FIXME, "because X doesn't", "ignore", "skip") with no issue ref, sitting beside an added
#                        suppression or skip (shellcheck disable, noqa, nolint, type: ignore, skip marks, || true), or
#                        trailing one. A short why with an issue ref (`harbor#12`) passes: fix the cause or cite the issue
#
# A run that opens at line 3 or earlier is the file's usage block (usage() prints it) and is not judged for length.
# Languages: sh bash py awk rb (#) and ts tsx js jsx mjs go rs (//). --commit SHA judges one commit (SHA^..SHA, the
# comment rules only); --census prints comment and code lines per language and, with --top N, the N tracked files with
# the densest justification comments (vendor/ and fixtures/ left out). The mode of each rule is the off switch: shadow.
#
# Only added lines are read (git diff -U0 against the merge-base), so a legacy comment block nobody touched is never
# flagged and the backlog stops growing without a rewrite. Each rule's mode is a cell of standards/naming/controls.tsv
# (warn when the row is missing): block exits 1, warn prints, shadow only records. LINT_REDLOG gets the rule id.
#   exit  0 pass, warn and shadow findings allowed · 1 a block finding · 2 usage · 3 unchecked (no base to compare)
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
HERE="$(CDPATH='' cd -- "$HERE" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$HERE/library-log.sh"
log_init lint-comment
usage() { awk 'NR < 2 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$HERE/${0##*/}"; }
ROOT=""; REG=""; BASE="${HARBOR_CI_BASE:-origin/main}"; COMMIT=""; CENSUS=0; TOP=0
while [ $# -gt 0 ]; do
  case "$1" in
    -h|--help) usage; exit 0 ;;
    --census) CENSUS=1 ;;
    --root|--registry|--base|--commit|--top) [ $# -ge 2 ] || { echo "lint-comment: $1 needs a value" >&2; exit 2; }
      case "$1" in --root) ROOT="$2" ;; --registry) REG="$2" ;; --base) BASE="$2" ;; --commit) COMMIT="$2" ;; --top) TOP="$2" ;; esac; shift ;;
    *) echo "lint-comment: unknown argument: $1 (sh $0 --help)" >&2; exit 2 ;;
  esac
  shift
done
ROOT="$(CDPATH='' cd -- "${ROOT:-$HERE/..}" 2>/dev/null && pwd)" || { echo "lint-comment: no such root" >&2; exit 2; }
REG="${REG:-$ROOT/standards/naming}"
case "$TOP" in ''|*[!0-9]*) echo "lint-comment: --top wants a number" >&2; exit 2 ;; esac
T="$(mktemp -d "${TMPDIR:-/tmp}/lint-comment.XXXXXX")"; trap 'rm -rf "$T"' EXIT INT TERM HUP
# Shared by the diff judge and the census: what a comment is, a directive, a suppression, an excuse.
cat > "$T/lib.awk" <<'AWK'
function leader(p,   e) {
  e = p; sub(/^.*\./, "", e)
  if (e ~ /^(sh|bash|py|awk|rb)$/) return "#"
  if (e ~ /^(ts|tsx|js|jsx|mjs|go|rs)$/) return "//"
  return ""
}
function lang(p,   e) {
  e = p; sub(/^.*\./, "", e)
  if (e ~ /^(sh|bash)$/) return "sh"
  if (e ~ /^(ts|tsx|js|jsx|mjs)$/) return "ts"
  if (e == "py" || e == "go") return e
  return ""
}
function trim(t) { sub(/^[ \t]+/, "", t); return t }
function directive(t,   l) {
  l = tolower(trim(t))
  return (l ~ /^(#|\/\/) ?(shellcheck |noqa|nolint|eslint-|pylint:|pragma[: ]|type: ?ignore|nosec|istanbul|prettier-ignore|@ts-|go:|\+build)/)
}
function iscomment(t, lead) { t = trim(t); return (lead != "" && index(t, lead) == 1 && t !~ /^#!/ && !directive(t)) }
function suppress(t,   l) {
  l = tolower(t)
  return (l ~ /shellcheck disable|noqa|nolint|eslint-disable|@ts-ignore|@ts-expect-error|type: ?ignore|pylint: ?disable|nosec|pragma: no cover|istanbul ignore|\|\| ?true|\|\| ?:([^a-z]|$)|(^|[^a-z.])t\.skip\(|pytest\.(mark\.)?skip|skipif|xfail|(^|[^a-z.])(it|test|describe)\.skip\(|@unittest\.skip|set \+e/)
}
function excuse(t,   l) {
  l = " " tolower(t) " "
  return (l ~ /[^a-z]workaround|[^a-z]hack[^a-z]|for now|temporarily|temporary (fix|hack|workaround|solution|measure|bypass|patch)|[^a-z]todo|[^a-z]fixme|[^a-z]xxx[^a-z]|[^a-z](ignor(e|ing)|skip(ping)?) (the|this|that|it|them|these|those|an?|any|all|errors?|failures?|lint|checks?|warnings?|tests?)[^a-z]|because .*(doesn.t|does not|can.t|cannot|won.t|isn.t|is not)|until we/)
}
function hasref(t) { return (t ~ /#[0-9]+/ || t ~ /https?:\/\//) }
function trailing(t, lead,   k, pre) {
  k = index(t, " " lead)
  if (!k) return ""
  pre = substr(t, 1, k)
  if (gsub(/"/, "\"", pre) % 2 || gsub(/\047/, "\047", pre) % 2) return ""   # inside a quoted string: data
  return substr(t, k + 1)
}
AWK
cat > "$T/census.awk" <<'AWK'
function fin() {
  if (lg == "") return
  C[lg] += cm; K[lg] += cd; X[lg] += ex
  if (top > 0 && cm + cd >= 50 && ex > 0) { D[path] = ex / (cm + cd); E[path] = ex; N[path] = cm + cd }
}
FNR == 1 { if (path != "") fin(); path = FILENAME; lead = leader(path); lg = lang(path); cm = 0; cd = 0; ex = 0 }
{
  if (lg == "") next
  t = trim($0)
  if (t == "") next
  if (iscomment($0, lead)) { cm++; if (excuse(t) && !hasref(t)) ex++ }
  else if (directive(t)) cd++
  else { cd++; tr = trailing($0, lead); if (tr != "" && excuse(tr) && !hasref(tr)) ex++ }
}
END {
  fin()
  printf "lang  comment_lines  code_lines  comment_share  excuse_lines\n"
  for (l in C) {
    tc += C[l]; tk += K[l]; tx += X[l]
    printf "%-5s %13d %11d %12.1f%% %13d\n", l, C[l], K[l], 100 * C[l] / (C[l] + K[l]), X[l]
  }
  printf "all   %13d %11d %12.1f%% %13d\n", tc, tk, (tc + tk) ? 100 * tc / (tc + tk) : 0, tx
  if (top > 0) {
    printf "\nworst files by excuse-comment density (excuse lines per 100 non-blank lines, min 50 lines):\n"
    printf "density\texcuse\tlines\tfile\n"
    cmd = "sort -rn | head -" top
    for (f in D) printf "%08.2f\t%d\t%d\t%s\n", 100 * D[f], E[f], N[f], f | cmd
  }
}
AWK
if [ "$CENSUS" -eq 1 ]; then
  git -C "$ROOT" ls-files | grep -Ev '(^|/)(vendor|fixtures|node_modules)/' > "$T/files"
  ( cd "$ROOT" && xargs awk -v top="$TOP" -f "$T/lib.awk" -f "$T/census.awk" < "$T/files" )
  exit 0
fi
if [ -n "$COMMIT" ]; then
  git -C "$ROOT" rev-parse --verify --quiet "$COMMIT^" > /dev/null || { echo "lint-comment: --commit wants a commit with a parent" >&2; exit 2; }
  mb="$(git -C "$ROOT" rev-parse "$COMMIT^")"; TO="$COMMIT"
else
  mb="$(git -C "$ROOT" merge-base HEAD "$BASE" 2>/dev/null)" || {
    log_fail "no base to compare against ($BASE): lint-comment judged NOTHING"; log_fix "sh $0 --base <ref>"; log_end || :; exit 3; }
  TO=""
fi
mode_of() { # <rule id> -> its controls.tsv mode, warn when the row is absent
  _m="$(awk -F'\t' -v id="$1" '$1 == id { print $2; exit }' "$REG/controls.tsv" 2>/dev/null)"
  case "$_m" in shadow|warn|block) printf '%s' "$_m" ;; *) printf warn ;; esac
}
git -C "$ROOT" diff --no-color --no-renames -U0 --diff-filter=AM "$mb" $TO -- > "$T/diff"
git -C "$ROOT" diff --no-renames --name-only --diff-filter=A "$mb" $TO -- > "$T/added"
# One record per finding: <rule> TAB <path:line> TAB <message>. A group of adjacent added lines is judged whole,
# so a comment is read beside the code it excuses.
cat > "$T/diff.awk" <<'AWK'
function flush(   i, a, b, k, kw, ref, ok, near) {
  i = 1
  while (i <= n) {
    if (!C[i]) { i++; continue }
    a = i; kw = 0; ref = 0; ok = 0
    while (i <= n && C[i]) { if (excuse(T[i])) kw = 1; if (hasref(T[i])) ref = 1; if (T[i] ~ /comment-ok:/) ok = 1; i++ }
    b = i - 1
    if (b - a + 1 > 3 && !ok && !H[a])
      printf "lint.comment-added\t%s:%d\t%d comment lines added in a row (budget 3): say what the code guards in 3 lines and cite the issue, or mark the block `comment-ok: <why>`\n", path, L[a], b - a + 1
    near = 0
    if (a > 1 && S[a - 1]) near = 1
    for (k = b + 1; k <= b + 2 && k <= n; k++) if (S[k]) near = 1
    if (kw && !ref && !ok && near)
      printf "lint.comment-excuse\t%s:%d\tcomment justifies a workaround beside a suppression or skip: fix the cause, or say why in 1-3 lines and cite the issue (#N)\n", path, L[a]
  }
  for (k = 1; k <= n; k++)
    if (S[k] && !C[k] && R[k] != "" && excuse(R[k]) && !hasref(R[k]))
      printf "lint.comment-excuse\t%s:%d\ttrailing comment justifies a suppression or skip: fix the cause, or cite the issue (#N)\n", path, L[k]
  n = 0
}
BEGIN { while ((getline l < added) > 0) NEW[l] = 1 }
/^\+\+\+ (b\/|\/dev\/null)/ { flush(); path = substr($0, 7); lead = leader(path); next }
/^@@ / { flush(); split($3, a, ","); ln = substr(a[1], 2) + 0; next }
/^\+/ {
  text = substr($0, 2)
  hdr = (path in NEW) && ln <= 8
  if (lead != "") {
    n++; L[n] = ln; T[n] = text
    C[n] = iscomment(text, lead); H[n] = (hdr || ln <= 3)
    S[n] = suppress(text)
    R[n] = (S[n] && !C[n]) ? trailing(text, lead) : ""
  }
  ln++; next
}
END { flush() }
AWK
awk -v added="$T/added" -f "$T/lib.awk" -f "$T/diff.awk" "$T/diff" > "$T/findings"
# header line 2 of every added script: read the file as it is in the working tree (not for --commit)
while IFS= read -r f; do
  [ -z "$COMMIT" ] || break
  [ -f "$ROOT/$f" ] || continue
  case "$f" in fixtures/*|*/fixtures/*) continue ;; *.sh|*.bash|*.py|*.awk|*.rb) lead='#' ;; *.ts|*.js|*.mjs) lead='//' ;; *) continue ;; esac
  want="${f##*/}"
  awk -v f="$f" -v lead="$lead" -v want="$want" '
    NR == 1 && /^#!/ { shebang = 1; next }
    { if (NR == 1 + shebang) {
        pre = lead " " want " ("
        if (index($0, pre) != 1 || $0 !~ / \([a-z0-9-]+#[0-9]+\) — ./)
          printf "lint.file-header\t%s:%d\tline %d must read `%s %s (<repo>#N) — <purpose>`\n", f, NR, NR, lead, want
        exit } }
    END { if (NR == 0) printf "lint.file-header\t%s:1\tempty file has no header\n", f }' "$ROOT/$f" >> "$T/findings"
done < "$T/added"
rc=0; n=0
while IFS="$(printf '\t')" read -r rule where msg; do
  [ -n "$rule" ] || continue
  n=$((n + 1)); mode="$(mode_of "$rule")"
  [ -z "${LINT_REDLOG:-}" ] || printf '%s\n' "$rule" >> "$LINT_REDLOG" 2>/dev/null || :
  case "$mode" in
    shadow) ;;
    block) log_fail "[$rule] $where — $msg"; log_nofix "standards/naming.md §10.7"; rc=1 ;;
    *) log_warn "[$rule] $where — $msg" ;;
  esac
done < "$T/findings"
[ "$n" -gt 0 ] && log_note "$n finding(s)" || log_ok "no added header or comment run breaks the rule (since $(printf %.8s "$mb"))"
log_end || :
exit "$rc"
