#!/usr/bin/env sh
# ci-wait.sh (harbor#1367) — a PR's CI verdict, woken by the event bus: one GitHub read per finished job, never a poll loop.
#
#   sh ci-wait.sh <owner/repo>#<n> | <github.com pull URL> [--timeout S]
#   harbor event ci …                       the same: a sub-verb of `harbor event`, which hands it here
#
# It reads `gh pr checks` once, then sleeps on `event-bus.sh wait` for the next ci.job.done (contracts/event-kinds.tsv)
# and reads again, a few times over 30 s because GitHub posts a verdict after the job's own hook. A job on a runner
# this box does not host emits nothing, so each sleep is capped at HARBOR_CI_WAIT_BACKSTOP (300 s) and the read
# runs anyway: a slower answer, never a missed one.
#
# NOT CI: `review/decision` (yard scaffolds' review-status.yml) stays pending until a person approves. A
# wait for "nothing pending" took it for CI and sat out its 40-minute deadline on 2026-10-25 with 18 checks green.
# The contexts in NOT_CI are named in the verdict and never waited on; HARBOR_CI_NOT_CHECKS replaces the list.
#
# Prints one line: `<owner/repo>#<n>: green|red|pending (<count> <bucket>, …; not CI: <name> <bucket>; failed: <name> <bucket>;
# pending: <name>, …)`: a failed, cancelled or pending check is named, not only counted.
# Exit 0 green · 1 red · 3 deadline, still running (as `harbor event wait`) · 2 usage · 4 GitHub unreadable.
set -u
# $0 may be a PATH symlink (contracts/shims.tsv): follow it to the real bin/, where library-log.sh sits, as gate-push does.
_self="$0"
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")" && [ -n "$_sl" ] || break
  case "$_sl" in /*) ;; *) case "$_self" in */*) _sl="${_self%/*}/$_sl" ;; esac ;; esac
  _self="$_sl"
done
case "$_self" in */*) HERE="${_self%/*}" ;; *) HERE=. ;; esac
usage() { awk 'NR < 2 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$0"; }
case "${1:-}" in -h|--help) usage; exit 0 ;; '') usage >&2; exit 2 ;; esac
# The verdict is the one line on stdout; every refusal goes through the house log on stderr.
. "$HERE/library-log.sh"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2; log_init ci-wait
die() { log_fail "$2"; log_nofix "sh $0 --help"; log_end >/dev/null 2>&1 || :; exit "$1"; }  # <exit code> <why>

NOT_CI="${HARBOR_CI_NOT_CHECKS-review/decision}"
BACKSTOP="${HARBOR_CI_WAIT_BACKSTOP:-300}"; case "$BACKSTOP" in ''|*[!0-9]*|0) BACKSTOP=300 ;; esac
SETTLE="${HARBOR_CI_WAIT_SETTLE:-2 5 10 15}"
TARGET="$1"; shift; TIMEOUT=1800
while [ $# -gt 0 ]; do
  case "$1" in
    --timeout) [ $# -ge 2 ] || die 2 "--timeout needs seconds"; TIMEOUT="$2"; shift 2 ;;
    *) die 2 "unknown argument $1" ;;
  esac
done
case "$TIMEOUT" in ''|*[!0-9]*|0) die 2 "--timeout needs seconds above 0" ;; esac

case "$TARGET" in
  https://github.com/*/*/pull/*) _p="${TARGET#https://github.com/}"; REPO="${_p%%/pull/*}"; N="${_p##*/pull/}"; N="${N%%[/?#]*}" ;;
  */*'#'*) REPO="${TARGET%%#*}"; N="${TARGET##*#}" ;;
  *) die 2 "give <owner/repo>#<n> or a github.com pull URL, not $TARGET" ;;
esac
case "$REPO" in ''|*[!A-Za-z0-9._/-]*|*/*/*) die 2 "$REPO is not owner/repo" ;; */*) ;; *) die 2 "$REPO is not owner/repo" ;; esac
case "$N" in ''|*[!0-9]*) die 2 "$N is not a PR number" ;; esac
command -v gh >/dev/null 2>&1 || die 4 "gh is not on PATH"
command -v jq >/dev/null 2>&1 || die 4 "jq is not on PATH"

now() { date +%s; }
# REQUIRED checks the base branch names (classic protection or a ruleset), read once: green waits until each has reported.
# On 2026-10-26 a mirror job passed before GitHub posted the required public-ci, and the wait said green (#1370).
required() {
  _b="$(gh pr view "$N" -R "$REPO" --json baseRefName --jq .baseRefName 2>/dev/null)" || _b=""
  case "$_b" in ''|*[!A-Za-z0-9._/-]*) return 0 ;; esac
  { gh api "repos/$REPO/branches/$_b" --jq '.protection.required_status_checks.contexts[]?' 2>/dev/null || :
    gh api "repos/$REPO/rules/branches/$_b" --jq '.[] | select(.type == "required_status_checks") | .parameters.required_status_checks[].context' 2>/dev/null || :
  } | sort -u | tr '\n' '\t'
}
REQ="$(required)"
# One read: sets V (green, red, pending, none or error) and LINE. `gh pr checks` exits 8 while anything is pending,
# so its output decides, not its exit code. A PR with no checks gets no JSON, only "no checks reported" on stderr:
# that is none, not an unreadable GitHub.
# A failed or cancelled check whose link is an Actions run being re-run is pending, not red (2026-11-16: harbor#1549's
# public-ci commit status still carried attempt 1's fail while attempt 2 ran, and the wait said red at once). One read
# per such run, only on a read that has one; the owner, repo and run id are matched to a charset before they reach gh.
reruns() { # <checks json> → the run URLs, one a line, whose status is not completed
  printf '%s' "$1" | jq -r '.[]? | select(.bucket == "fail" or .bucket == "cancel") | .link // empty' 2>/dev/null \
    | grep -oE '^https://github\.com/[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/actions/runs/[0-9]+' | sort -u \
    | while IFS= read -r _u; do
        _q="${_u#https://github.com/}"; _o="${_q%%/*}"; _q="${_q#*/}"; _rp="${_q%%/*}"; _id="${_q##*/}"
        _st="$(gh api "repos/$_o/$_rp/actions/runs/$_id" --jq .status 2>/dev/null)" || _st=""
        case "$_st" in queued|in_progress|waiting|requested|pending) printf '%s\n' "$_u" ;; esac
      done
}
read_checks() {
  _j="$(gh pr checks "$N" -R "$REPO" --json name,bucket,link 2>&1)" || :
  case "$_j" in "no checks reported"*) _j='[]' ;; esac
  _rr="$(reruns "$_j" | tr '\n' ' ')"
  _r="$(printf '%s' "$_j" | jq -r --arg not "$NOT_CI" --arg req "$REQ" --arg rr "$_rr" '
    ($rr | split(" ") | map(select(length > 0))) as $rerun
    | map(if (.bucket == "fail" or .bucket == "cancel") and ((.link // "") as $l | $rerun | any(. as $u | $l | startswith($u) and (ltrimstr($u) | test("^([^0-9]|$)"))))
          then .bucket = "pending" | .rerun = true else . end)
    | ($not | split(" ")) as $n
    | ($req | split("\t") | map(select(length > 0))) as $rq
    | ([.[].name]) as $have | ($rq | map(select(. as $x | $have | index($x) | not))) as $miss
    | [.[] | select(.name as $x | $n | index($x) | not)] as $ci
    | [.[] | select(.name as $x | $n | index($x))] as $nc
    | ($ci | map(.bucket)) as $b
    | (if ($ci | length) == 0 then "none" elif ($b | index("pending")) then "pending"
       elif ($b | any(. == "fail" or . == "cancel")) then "red" else "green" end)
    | (if (. == "green" or . == "none") and ($miss | length) > 0 then "pending" else . end) as $v
    | "\($v)\t\($ci | group_by(.bucket) | map("\(length) \(.[0].bucket)") | join(", "))\t\($nc | map("\(.name) \(.bucket)") | join(", "))\t\($miss | join(", "))\t\($ci | map(select(.bucket == "fail" or .bucket == "cancel")) | map("\(.name) \(.bucket)") | join(", "))\t\($ci | map(select(.bucket == "pending")) | map(.name + (if .rerun then " (re-run)" else "" end)) | join(", "))"
  ' 2>/dev/null)" || _r=""
  if [ -z "$_r" ]; then V=error; LINE="$REPO#$N: GitHub did not answer"; return; fi
  V="${_r%%	*}"; _r="${_r#*	}"; _counts="${_r%%	*}"; _r="${_r#*	}"; _nc="${_r%%	*}"; _r="${_r#*	}"
  _miss="${_r%%	*}"; _r="${_r#*	}"; _bad="${_r%%	*}"; _pend="${_r#*	}"
  # The names, not only the counts (2026-11-16: "1 cancel, 1 pending" hid that the relay job was the one cancelled).
  LINE="$REPO#$N: $V (${_counts:-no checks yet}${_nc:+; not CI: $_nc}${_miss:+; required, not reported yet: $_miss}${_bad:+; failed: $_bad}${_pend:+; pending: $_pend})"
}
# A settled verdict read by an agent session goes on the bus as ci.verdict (the retry cap, context-rules/user/retry-cap.md,
# counts reds per PR and head sha from it). Ids only: the session, 0 or 1, the head branch and sha, each charset-gated.
# HARBOR_CI_VERDICT_EVENTS=0 emits nothing; no session id (a person's shell, CI) emits nothing.
record() { # <exit>
  [ "${HARBOR_CI_VERDICT_EVENTS:-1}" != 0 ] || return 0
  _sid="${CLAUDE_CODE_SESSION_ID:-}"; case "$_sid" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  _h="$(gh pr view "$N" -R "$REPO" --json headRefName,headRefOid --jq '.headRefName + " " + .headRefOid' 2>/dev/null)" || _h=""
  _br="${_h%% *}"; _sha=""; case "$_h" in *' '*) _sha="${_h#* }" ;; esac
  case "$_br" in *[!A-Za-z0-9._/-]*) _br="" ;; esac
  case "$_sha" in *[!0123456789abcdef]*) _sha="" ;; esac
  sh "$HERE/event-bus.sh" emit ci.verdict "$REPO#$N" --src ci-wait \
    --data "$(jq -cn --arg s "$_sid" --argjson e "$1" --arg ev "branch=$_br sha=$_sha" '{session_id: $s, exit: $e, evidence: $ev}')" >/dev/null 2>&1 || :
}
verdict() { # exits on a settled read
  case "$V" in
    green) printf '%s\n' "$LINE"; record 0; exit 0 ;;
    red) printf '%s\n' "$LINE"; record 1; exit 1 ;;
    error) ERRORS=$((ERRORS + 1)); [ "$ERRORS" -lt 3 ] || die 4 "$LINE, three reads running" ;;
    *) ERRORS=0 ;;
  esac
}

DL=$(( $(now) + TIMEOUT )); ERRORS=0
read_checks; verdict
while :; do
  _left=$(( DL - $(now) ))
  [ "$_left" -gt 0 ] || { printf '%s\n' "${LINE%% (*}: still running after ${TIMEOUT}s (${LINE#* (}"; exit 3; }
  _s="$BACKSTOP"; [ "$_left" -ge "$_s" ] || _s="$_left"
  # 0: a job finished somewhere on this box; 3: the backstop ran out. Either way the next step is a read.
  sh "$HERE/event-bus.sh" wait '"kind":"ci\.job\.done"' --timeout "$_s" >/dev/null 2>&1 || :
  for _d in $SETTLE; do
    [ $(( DL - $(now) )) -gt "$_d" ] || break
    sleep "$_d"; read_checks; verdict
    [ "$V" = pending ] || [ "$V" = none ] || break
  done
done
