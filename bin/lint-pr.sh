#!/usr/bin/env sh
# lint-pr.sh (harbor#978, D-21): a PR's title, body and branch against the git naming standard.
#
#   sh lint-pr.sh --title <t> --body-file <f|-> --branch <b> [--files <f|->]     any one of the three, or all
#
# The title is judged as a commit subject and the branch as a branch, both by `lint-name.sh --check`
# (surfaces commit and branch); run inside a scaffolded repo, that repo's own form is accepted too. The body must carry the six labelled lines, a #<n> issue reference and
# no AI attribution (the pattern is hooks/commit-msg's, the one lint C2 reads too). The Tested line must carry evidence;
# given --files (the changed paths, one per line), the Touches line must name a path in that diff: each word is cut at its
# first * ? or { and the prefix must end at a path boundary or an extension dot, so `bin/lint-pr` matches bin/lint-pr.sh (harbor#1847).
# Each finding prints WARN with its rule id. A rule whose controls.tsv mode is warn never fails the run:
# exit 1 only for a block rule, 2 on a usage error, 0 otherwise.
set -eu

# $0 may be a PATH symlink (contracts/shims.tsv): follow it to the real bin/, where library-log.sh sits, as gate-push does.
_self="$0"
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")" && [ -n "$_sl" ] || break
  case "$_sl" in /*) ;; *) case "$_self" in */*) _sl="${_self%/*}/$_sl" ;; esac ;; esac
  _self="$_sl"
done
case "$_self" in */*) SRC="${_self%/*}" ;; *) SRC=. ;; esac
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$SRC/.." && pwd)}"
. "$SRC/library-log.sh"
log_init lint-pr
T="$(mktemp -d "${TMPDIR:-/tmp}/harbor.XXXXXX")"; trap 'rm -rf "$T"' EXIT
CONTROLS="$ROOT/standards/naming/controls.tsv"

usage() { awk 'NR < 2 { next } !/^#/ { exit } { sub(/^# ?/, ""); print }' "$0"; }
die() { echo "lint-pr: $1" >&2; exit 2; }

TITLE=''; HAVE_T=0; BODY=''; HAVE_B=0; BRANCH=''; HAVE_R=0; FILES=''; HAVE_F=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --title) [ "$#" -ge 2 ] || die "--title wants a value"; TITLE="$2"; HAVE_T=1; shift ;;
    --body-file) [ "$#" -ge 2 ] || die "--body-file wants a file or -"; BODY="$2"; HAVE_B=1; shift ;;
    --branch) [ "$#" -ge 2 ] || die "--branch wants a value"; BRANCH="$2"; HAVE_R=1; shift ;;
    --files) [ "$#" -ge 2 ] || die "--files wants a file or -"; FILES="$2"; HAVE_F=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument '$1' (see --help)" ;;
  esac
  shift
done
[ $((HAVE_T + HAVE_B + HAVE_R)) -gt 0 ] || die "nothing to judge: give --title, --body-file or --branch"
if [ "$HAVE_B" -eq 1 ]; then
  if [ "$BODY" = - ]; then cat > "$T/body"; else [ -f "$BODY" ] || die "no body file at $BODY"; cp "$BODY" "$T/body"; fi
fi
if [ "$HAVE_F" -eq 1 ]; then
  if [ "$FILES" = - ]; then cat > "$T/files"; else [ -f "$FILES" ] || die "no files list at $FILES"; cp "$FILES" "$T/files"; fi
fi
[ -f "$CONTROLS" ] || die "no standards/naming/controls.tsv under $ROOT"

# A rule's mode is controls.tsv's, never written here: block fails the run, shadow is silent, anything else warns.
mode_of() { # the register is read by name (harbor#1424); an absent row warns
  _mo="$(sh "$SRC/standard-register.sh" get --as standards/naming/controls.tsv --where "id=$1" "$CONTROLS" mode)" || die "controls.tsv is not the register schemas.tsv declares"
  printf '%s\n' "${_mo:-warn}"
}
BLOCKED=0
finding() { # <rule> <message>
  case "$(mode_of "$1")" in
    block) log_fail "[$1] $2"; log_fix "correct the PR title, body or branch: $1 is a block rule (standards/naming/controls.tsv)"; BLOCKED=1 ;;
    shadow) : ;;
    *) log_warn "[$1] $2" ;;
  esac
}
# In a scaffolded checkout (contracts/marker.md) the repo's own title and branch form is accepted too: its CI enforces the title
# and that both carry the same issue key (yard's validate-pr.yml), its push hook the branch. Harbor's own checkout, one that
# opted out, and one whose marker cannot be read get Harbor's form only.
OWN=0; _rt="$(git rev-parse --show-toplevel 2>/dev/null)" || _rt=''
# The verdict is the shared marker walk's, and only for a marker at this repo's own root.
# shellcheck disable=SC2034 # CLAUDE_PROJECT_DIR: read by library-admission.sh
if [ -n "$_rt" ] && [ -r "$_rt/.agents/config.yaml" ] && [ ! -f "$_rt/standards/naming/controls.tsv" ] \
  && ( CLAUDE_PROJECT_DIR="$_rt"; . "$SRC/library-admission.sh" 2>/dev/null || exit 1
       floor_in_repo && [ "$HARBOR_ADMISSION_MARKER_DIR" = "$_rt" ] ) >/dev/null 2>&1; then OWN=1; fi
repo_form() { # <surface> <name>
  [ "$OWN" -eq 1 ] || return 1
  case "$1" in
    commit) _re='^(feat|fix|chore|docs|test)(\([A-Z][A-Z0-9]{1,9}-[0-9]+\))?!?: [^ ]' ;;
    branch) _re='^(feat|fix|chore|docs|test)/[A-Za-z0-9._/-]+$' ;;
    *) return 1 ;;
  esac
  printf '%s\n' "$2" | grep -qE "$_re"
}
issue_key() { printf '%s\n' "$1" | sed -nE 's#^[a-z]+[(/]([A-Z][A-Z0-9]{1,9}-[0-9]+)[)-].*#\1#p'; } # <title or branch>
# lint-name's WARN and FAIL lines carry "[rule] subject — message"; re-emit each under this tool's own mode lookup.
surface() { # <surface> <name>
  ! repo_form "$1" "$2" || return 0
  sh "$ROOT/bin/lint-name.sh" --check "$1" "$2" < /dev/null > "$T/ln" 2>&1 || :
  awk '/^  (WARN|FAIL): \[[a-z0-9.-]+\] / { l = $0; sub(/^  (WARN|FAIL): \[/, "", l); r = l; sub(/\].*$/, "", r); sub(/^[^]]*\] /, "", l); print r " " l }' "$T/ln" > "$T/found"
  while IFS= read -r _l; do finding "${_l%% *}" "${_l#* }"; done < "$T/found"
}

log_head "pr"
[ "$HAVE_T" -eq 0 ] || surface commit "$TITLE"
[ "$HAVE_R" -eq 0 ] || surface branch "$BRANCH"
if [ "$HAVE_T$HAVE_R" = 11 ] && repo_form commit "$TITLE"; then   # a title already refused gets no second finding
  _kt="$(issue_key "$TITLE")"; _kb="$(issue_key "$BRANCH")"
  if [ "$_kt" = "$_kb" ]; then :
  elif [ -n "$_kt" ]; then finding name.branch "the title carries $_kt, the branch ${_kb:-no issue key}: this repo's CI wants <type>/$_kt-<slug>"
  else finding name.commit "the branch carries $_kb, the title no issue key: this repo's CI wants <type>($_kb): <subject>"; fi
fi
if [ "$HAVE_B" -eq 1 ]; then
  for _lab in What Touches Breaks Tested BPN Merge; do
    grep -qE "^\*\*$_lab:\*\* ." "$T/body" || finding lint.pr-body-shape "the body has no \`**$_lab:** …\` line (six labelled lines: What, Touches, Breaks, Tested, BPN, Merge)"
  done
  grep -qE '#[0-9]+' "$T/body" || finding lint.pr-issue-link "the body references no issue: add #<n> or <repo>#<n>"
  # The pattern is read out of hooks/commit-msg, as lint C2 does; no second copy lives here.
  _ere="$(sed -n "s/^HARBOR_LINT_ATTRIBUTION_ERE='\(.*\)'$/\1/p" "$ROOT/hooks/commit-msg" 2>/dev/null | head -1)"
  if [ -z "$_ere" ]; then die "hooks/commit-msg defines no HARBOR_LINT_ATTRIBUTION_ERE: the attribution rule has no pattern"
  elif grep -vE '^[[:space:]]*#' "$T/body" | grep -qiE "$_ere"; then
    finding lint.pr-no-ai-attribution "the body carries an AI attribution line (hooks/commit-msg HARBOR_LINT_ATTRIBUTION_ERE)"
  fi
  # An empty list is a failed lookup, not an empty diff: the Touches rule then stays silent (harbor#1847).
  if [ -s "$T/files" ]; then
    _tl="$(sed -n 's/^\*\*Touches:\*\* //p' "$T/body" | head -1)"
    # Path-like words only (a `path:line` loses its line); a wildcard word is judged by its prefix, a directory covers its files.
    _tv="$(TL="$_tl" awk '
      FNR == NR { file[++nf] = $0; next }
      END { tl = ENVIRON["TL"]; gsub(/\{[^}]*\}/, "*", tl); n = split(tl, w, /[ \t`(),;]+/)
        for (i = 1; i <= n; i++) { t = w[i]; sub(/[.:]+$/, "", t); sub(/:[0-9]+(-[0-9]+)?$/, "", t)
          if (t !~ /\// && t !~ /\.[A-Za-z][A-Za-z0-9]*$/) continue
          cut = sub(/[*?{}].*$/, "", t); sub(/\/+$/, "", t)
          if (t == "") continue
          any = 1
          for (f = 1; f <= nf; f++) { s = "/" file[f] "/"
            if (cut ? index(s, "/" t) : (index(s, "/" t "/") || index(s, "/" t "."))) { print "hit"; exit } } }
        print (any ? "miss" : "none") }' "$T/files")"
    [ "$_tv" != miss ] || finding lint.pr-touches-diff "no path on the Touches line is in the diff: the body may describe another change"
  fi
  # The Tested section runs to the next labelled line; an absent label is lint.pr-body-shape's finding.
  _td="$(awk '/^\*\*[A-Za-z]+:\*\*/ { on = /^\*\*Tested:\*\*/ } on' "$T/body")"
  if [ -n "$_td" ]; then
    printf '%s\n' "$_td" | grep -qiE '(^|[^[:alnum:]_#.-])[0-9]+([^[:alnum:]_-]|$)|https?://|(^|[^[:alnum:]_])red([^[:alnum:]_]|$)|muta[nt]' \
      || finding lint.pr-tested-evidence "the Tested line is empty, a placeholder or carries no count, link, exit code or red-first statement"
  fi
fi
log_end || :
[ "$BLOCKED" -eq 0 ]
