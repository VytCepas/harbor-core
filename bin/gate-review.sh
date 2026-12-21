#!/usr/bin/env sh
# gate-review.sh (harbor#1018, D-99) — the review fan-out's record: gate-push refuses a push no record covers, and
# gate-merge.sh, in a repo whose ship.config says `agent-review required`, refuses an unprotected head with no
# `agent-review` status and lands a protected one on it.
#
#   gate-review record <unfixed> <summary>   audit-review-fanout ran on HEAD (committed); <unfixed> = confirmed
#                                            findings left unfixed, which must be 0 for the record to cover anything
#   gate-review check [<rev>]                exit 0 when a record covers <rev> (default HEAD); stdout says which
#   gate-review tier [<rev>]                 the review tier of <rev>'s change against the default branch: `TIER TAB operator|product|docs
#                                            TAB lenses TAB risk` (D-107). docs needs no lens, product one, operator the full fan-out
#   gate-review post [<rev>] [<remote>]      set the `agent-review` commit status on <rev> from that record, in the
#                                            GitHub repo <remote> (default origin) is configured as
#
# COVERS. A record covers its own commit and any descendant whose change since it is at most 200 lines, added plus
# deleted, so fixing what the review found, or a red CI, needs no second review; a larger change does. A record for a
# commit already on the default branch covers nothing, and `record` prunes records over 30 days old. The record is
# the session's own word, as the review is: it guards the quality of what lands, never containment (D-99).
# MAIN'S LINES ARE NOT THE CHANGE (harbor#1278): counted from the reviewed commit with main merged in, so a clean
# `git merge origin/main` is 0; an own edit or a conflict resolved by hand still counts.
# TIERS (harbor#1833, D-107). A change whose every path is a docs row of .agents/review-tiers.tsv (read from the default branch, so a head
# cannot lower its own tier) needs no record: `check` passes and `post` sets the status with that reason. Off: touch
# ~/.local/state/harbor/review-tier.off (every change then needs its record, as before). No operator step is added or implied.
# Exit 0 ok, 1 not covered or refused, 2 usage.
set -u
# HERE is the real bin/: the ~/.local/bin/gate-review shim is a symlink, and library-log.sh sits beside the target.
_self="$0"
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")"
  case "$_sl" in /*) _self="$_sl" ;; *) _self="$(dirname "$_self")/$_sl" ;; esac
done
HERE="$(dirname "$_self")"
LOG_FD=2   # stdout carries only check's answer
. "$HERE/library-log.sh"
log_init gate-review
. "$HERE/library-gate.sh"
DELTA=200
usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }
# refuse <what> <fix> [exit]
refuse() { log_fail "$1"; log_fix "$2"; log_end || :; exit "${3:-1}"; }
FIX="spawn audit-review-fanout's lenses on the branch in the background, keep working, fix what its verifiers confirm, commit, then: gate-review record 0 '<summary>'"

store() {
  _gc="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$_gc" in /*) ;; *) _gc="$(pwd -P)/$_gc" ;; esac
  printf '%s/gate-review' "$_gc"
}
# The default branch as fetched: a record on it belongs to an earlier, merged change.
base() {
  _b="$(git rev-parse -q --verify refs/remotes/origin/HEAD 2>/dev/null)" \
    || _b="$(git rev-parse -q --verify refs/remotes/origin/main 2>/dev/null)" \
    || _b="$(git rev-parse -q --verify refs/remotes/origin/master 2>/dev/null)" || _b=""
  printf '%s' "$_b"
}
lines() { git diff --numstat "$1" "$2" -- 2>/dev/null | awk '{ n += ($1 == "-" ? 1 : $1) + ($2 == "-" ? 1 : $2) } END { print n + 0 }'; }
# since <record> <rev> <base> → lines changed from <record> to <rev> that the default branch did not bring: counted from
# <record> merged with <rev>'s merge-base on <base>. Main moved nothing since the review, no base, or no tree from
# merge-tree: the plain diff, as before.
since() {
  if [ -n "$3" ] && _mb="$(git merge-base "$2" "$3" 2>/dev/null)" && ! git merge-base --is-ancestor "$_mb" "$1" 2>/dev/null; then
    _mt="$(git merge-tree --write-tree --no-messages "$1" "$_mb" 2>/dev/null | sed -n 1p)"
    case "$_mt" in *[!0123456789abcdef]*|'') ;; *) lines "$_mt" "$2"; return ;; esac
  fi
  lines "$1" "$2"
}

# cover <sha> → "<record sha> <lines since> <summary>" for the closest record covering <sha>; 1 when none does.
cover() {
  _st="$(store)" || return 1; [ -d "$_st" ] || return 1
  _bs="$(base)"; _best=""; _bn=""
  for _f in "$_st"/*; do
    [ -f "$_f" ] || continue
    _r="${_f##*/}"
    case "$_r" in *[!0123456789abcdef]*|'') continue ;; esac
    IFS="$(printf '\t')" read -r _v _at _un _sum < "$_f" 2>/dev/null || continue
    [ "$_v" = v1 ] && [ "$_un" = 0 ] || continue
    [ "$_r" = "$1" ] || git merge-base --is-ancestor "$_r" "$1" 2>/dev/null || continue
    [ -z "$_bs" ] || ! git merge-base --is-ancestor "$_r" "$_bs" 2>/dev/null || continue
    _n="$(since "$_r" "$1" "$_bs")"
    [ "$_n" -le "$DELTA" ] || continue
    if [ -z "$_bn" ] || [ "$_n" -lt "$_bn" ]; then _best="$_r"; _bn="$_n"; _bsum="$_sum"; fi
  done
  [ -n "$_best" ] || return 1
  printf '%s %s %s\n' "$_best" "$_bn" "$_bsum"
}
# tier <sha> → the TIER line for the change from the default branch to <sha>; empty when it cannot be judged or the switch is off
tier() {
  [ ! -e "${HARBOR_STATUS_DIR:-$HOME/.local/state/harbor}/review-tier.off" ] || return 0
  _tb="$(base)"; [ -n "$_tb" ] || return 0
  _tm="$(git merge-base "$1" "$_tb" 2>/dev/null)" || return 0
  _tr="$(git rev-parse --show-toplevel 2>/dev/null)" || return 0
  GATE_TMP="$(mktemp -d "${TMPDIR:-/tmp}/gate-review.XXXXXX")" || return 0
  git diff --no-renames --name-only "$_tm" "$1" -- >"$GATE_TMP/changed" 2>/dev/null || { rm -rf "$GATE_TMP"; return 0; }
  # an empty change list is unjudgeable, never "docs only": nothing is exempted on a failed diff
  [ -s "$GATE_TMP/changed" ] || { rm -rf "$GATE_TMP"; return 0; }
  gate_review_tier "$_tr" "$_tb" <"$GATE_TMP/changed" 2>/dev/null
  _trc=$?; rm -rf "$GATE_TMP"; return "$_trc"
}
# rev <rev> → its commit sha; the caller exits 2 when there is none (an exit here would end only the substitution)
rev() { git rev-parse -q --verify "${1:-HEAD}^{commit}" 2>/dev/null; }
s12() { printf '%s' "$1" | cut -c1-12; }

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  record)
    [ $# -ge 2 ] || usage
    _un="$1"; shift; _sum="$(printf '%s' "$*" | tr '\t\n' '  ' | cut -c1-200)"
    case "$_un" in ''|*[!0-9]*) usage ;; esac
    [ -n "$_sum" ] || usage
    _s="$(rev HEAD)" || refuse "no commit to record a review of" "git commit, then gate-review record again" 2
    git diff --quiet HEAD -- 2>/dev/null || refuse "uncommitted tracked changes: a record is bound to a commit" "commit what the review judged, then gate-review record again"
    _st="$(store)" || refuse "not inside a git repository" "cd <repo>" 2
    mkdir -p "$_st" || refuse "could not create $_st" "ls -ld $(dirname "$_st")"
    printf 'v1\t%s\t%s\t%s\n' "$(date +%s)" "$_un" "$_sum" > "$_st/$_s.tmp.$$" && mv "$_st/$_s.tmp.$$" "$_st/$_s" \
      || refuse "could not write the record under $_st" "ls -ld $_st"
    find "$_st" -type f -mtime +30 -exec rm -f {} + 2>/dev/null || :
    [ "$_un" = 0 ] || refuse "recorded $_un confirmed finding(s) left unfixed on $(s12 "$_s"): this record covers no push or merge" \
      "fix them, commit, then gate-review record 0 '<summary>'"
    log_ok "recorded: $(s12 "$_s") reviewed, nothing confirmed left unfixed" ;;
  tier)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review tier <rev>" 2
    _t="$(tier "$_s")"; [ -n "$_t" ] || refuse "cannot judge the tier of $(s12 "$_s")" "git fetch origin; the default branch must be known"
    printf '%s\n' "$_t" ;;
  check)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review check <rev>" 2
    case "$(tier "$_s")" in *"docs$(printf '\t')0"*) printf 'docs only: no review needed\n'; log_ok "$(s12 "$_s") changes docs only, so no review covers it or needs to"; log_end; exit 0 ;; esac
    _c="$(cover "$_s")" || refuse "no review covers $(s12 "$_s")" "$FIX"
    set -f; set -- $_c; set +f
    printf 'reviewed at %s, %s line(s) changed since\n' "$(s12 "$1")" "$2"
    log_ok "$(s12 "$_s") is covered by the review of $(s12 "$1")" ;;
  post)
    _s="$(rev "${1:-HEAD}")" || refuse "no commit '${1:-HEAD}'" "gate-review post <rev> [<remote>]" 2
    _rm="${2:-origin}"
    case "$(tier "$_s")" in
      *"docs$(printf '\t')0"*) _d="docs only: no review needed (tier docs, risk low)" ;;
      *) _c="$(cover "$_s")" || refuse "no review covers $(s12 "$_s"): nothing posted" "$FIX"
         set -f; set -- $_c; set +f
         _d="$(printf 'reviewed at %s, +%s line(s) since, 0 unfixed' "$(s12 "$1")" "$2")" ;;
    esac
    _slug="$(slug_of_url "$(git config --get "remote.$_rm.url" 2>/dev/null)")"
    slug_valid "$_slug" || refuse "remote '$_rm' is not a GitHub repo: nothing posted" "git remote -v"
    gh api -X POST "repos/$_slug/statuses/$_s" -f state=success -f context=agent-review -f description="$_d" >/dev/null \
      || refuse "could not set agent-review on $_s in $_slug" "the caller needs statuses: write on $_slug; then gate-review post $_s $_rm"
    log_ok "agent-review set on $(s12 "$_s") in $_slug: $_d" ;;
  -h|--help) usage ;;
  *) usage ;;
esac
log_end
