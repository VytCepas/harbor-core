#!/usr/bin/env sh
[ "${HARBOR_ADMISSION_DISABLE:-0}" = "1" ] && exit 0
# B9 (harbor#39) - fail-CLOSED wrapper for the PreToolUse floor guards: a missing jq/guard or a guard crash never exits 2, so it turns into a deny.
#   sh admission-hook.sh <guard-path>            # fail-CLOSED (PreToolUse)
#   sh admission-hook.sh --advisory <guard-path> # never blocks (PostToolUse; exit 2 means nothing there)
# The escape hatch on line 2 is first on purpose: a broken floor must never lock the operator out of fixing it.
# Removed notes: docs/explanation/code-cases/bin-admission-hook.md
set -u

ADVISORY=0
if [ "${1:-}" = "--advisory" ]; then ADVISORY=1; shift; fi
GUARD="${1:-}"
# harbor#810: this wrapper's own crash is a deny. Safe only because this file has no set -e (under -e bash 3.2 hands an EXIT trap $?=0).
trap '_fr=$?; case $_fr in 0|2) ;; *) [ "$ADVISORY" = 1 ] && exit 0; printf "HELM FLOOR [wrapper]: BLOCKED — admission-hook.sh failed internally (exit %s) before a verdict\n" "$_fr" >&2; exit 2 ;; esac' EXIT

# OBSERVE-1 (harbor#41): the wrapper's OWN denies; guard-lib is sourced lazily, on the deny path only.
obs() { # <rule>
  # Resolve from the wrapper's own directory, never $GUARD: an empty or relative GUARD would source an attacker-authored
  # ./library-admission.sh from the session cwd (#47 finding 16, harbor#810).
  case "$0" in */*) _lib="${0%/*}" ;; *) _lib=. ;; esac
  _lib="$(CDPATH= cd -- "${_lib:-/}" 2>/dev/null && pwd)/library-admission.sh"
  case "$_lib" in /*) ;; *) return 0 ;; esac
  [ -f "$_lib" ] && [ ! -L "$_lib" ] || return 0
  # shellcheck source=/dev/null
  { . "$_lib"; } 2>/dev/null || return 0
  # No subject (harbor#350): cleared so an env-supplied FLOOR_OBS_SUBJECT cannot reach the digest. Cleared, not validated.
  # shellcheck disable=SC2034 # FLOOR_OBS_SUBJECT: read by library-admission.sh
  FLOOR_OBS_SUBJECT=''
  floor_log_decision wrapper deny "$1" 2>/dev/null || :
  return 0
}

deny() { # <reason> [rule]
  printf 'HELM FLOOR [wrapper]: BLOCKED — %s\n' "$1" >&2
  printf 'The floor could not evaluate this call, so it denied it (fail-closed).\n' >&2
  printf 'Fix the guard, or open an unguarded session: HARBOR_ADMISSION_DISABLE=1 claude\n' >&2
  obs "${2:-wrapper-unknown.meta}"
  exit 2
}
pass_or_deny() { # <reason> [rule]
  if [ "$ADVISORY" = "1" ]; then obs "${2:-wrapper-unknown.meta}"; exit 0; fi
  deny "$1" "${2:-wrapper-unknown.meta}"
}

# Token carries the guard name (+rc) only when it fits floor_log_decision's [a-z0-9-]/40 gate, else the bare class.
# No $(...): a fork on every call.
RULE=""
set_rule() { # <bare-rule> [numeric-suffix] -> sets RULE to <token>.meta
  RULE="$1.meta"
  _b="${GUARD##*/}"; _b="${_b%.sh}"
  case "$_b" in ''|*[!abcdefghijklmnopqrstuvwxyz0-9-]*) return 0 ;; esac
  if [ -n "${2:-}" ]; then
    case "$2" in *[!0-9]*) ;; *) [ $((${#1} + ${#_b} + ${#2} + 2)) -le 40 ] && RULE="$1-$_b-$2.meta" && return 0 ;; esac
  fi
  [ $((${#1} + ${#_b} + 1)) -le 40 ] && RULE="$1-$_b.meta"
  return 0
}

[ -n "$GUARD" ] && [ -s "$GUARD" ] || { set_rule wrapper-guard-missing; pass_or_deny "guard missing or empty: ${GUARD:-<none>}" "$RULE"; }
# D6: a BINARY guard, an executable regular file whose name is not *.sh, runs as itself; a script
# runs under sh. Never a silent fallback: a binary that is missing or empty was denied on the line above.
_bin=0
case "$GUARD" in *.sh) ;; *) if [ -f "$GUARD" ] && [ -x "$GUARD" ]; then _bin=1; fi ;; esac

# Canary: without jq every floor_field is empty and a guard allows everything. Mirrors guard-lib's FLOOR_JQ allowlist,
# duplicated on purpose (this must answer when guard-lib is unreadable); keep both copies in step (harbor#341).
_fjq="${FLOOR_JQ:-}"
case "$_fjq" in
  /usr/bin/jq|/bin/jq|/usr/local/bin/jq|/opt/homebrew/bin/jq) [ -x "$_fjq" ] || _fjq="" ;;
  *) _fjq="" ;;
esac
{ [ -n "$_fjq" ] || [ -x /usr/bin/jq ] || command -v jq >/dev/null 2>&1; } \
  || pass_or_deny "jq is unavailable — the guards cannot parse the hook payload" wrapper-no-jq.meta
{ [ -x /usr/bin/grep ] || command -v grep >/dev/null 2>&1; } || pass_or_deny "grep is unavailable" wrapper-no-grep.meta

# stdin is consumed once: read it here and hand it to the guard (harbor#810: an unread payload is a deny).
_cat=/bin/cat; [ -x "$_cat" ] || _cat=cat
# harbor#1249: exec, or bash 3.2 forks a second time for cat, and that fork failing was the wrong deny. 126/127 with nothing
# read means cat never started and stdin is whole: retry. Any other failure may have eaten part of the payload: deny.
_try=0
while :; do
  IN="$(exec "$_cat" 2>/dev/null)"
  case "$?:$_try:$IN" in
    0:*) break ;;
    126:[01]:|127:[01]:) _try=$((_try + 1)) ;;
    *) pass_or_deny "the hook payload could not be read" wrapper-no-input.meta ;;
  esac
done
# Pass 14 E-3: a payload jq rejects made every guard read empty and allow; nothing readable is nothing vetted.
_pj="$_fjq"; [ -n "$_pj" ] || { [ -x /usr/bin/jq ] && _pj=/usr/bin/jq; } || _pj=jq
printf '%s' "$IN" | "$_pj" -e 'type == "object"' >/dev/null 2>&1 \
  || { set_rule wrapper-bad-json; pass_or_deny "the hook payload is not JSON jq can parse, so no guard could read it" "$RULE"; }

# The guard's stderr goes to a mktemp file (harbor#555: only $TMPDIR is writable in the confinement; /tmp is the fallback).
# /usr/bin first: a stripped PATH must not deny (B9). The exec saves a fork that can fail, as for cat above.
_ef="$(exec /usr/bin/mktemp "${TMPDIR:-/tmp}/floor-hook.XXXXXX" 2>/dev/null)" \
  || _ef="$(/usr/bin/mktemp "${TMPDIR:-/tmp}/floor-hook.XXXXXX" 2>/dev/null || mktemp "${TMPDIR:-/tmp}/floor-hook.XXXXXX" 2>/dev/null \
  || /usr/bin/mktemp /tmp/floor-hook.XXXXXX 2>/dev/null || mktemp /tmp/floor-hook.XXXXXX 2>/dev/null)" \
  || pass_or_deny "no temp file for the guard's stderr could be made" wrapper-no-tmp.meta
# harbor#1911: the feeder's status is lost in the pipeline, so it writes a mark into the guard's stdout (fd 3) once the payload is in
# whole or the guard has closed the pipe itself (off switch, quick allow). No mark: killed or cut short, so a 0 judged nothing.
# Why not a file, and why SIGPIPE is ignored: docs/explanation/code-cases/bin-admission-hook.md
_mark="fed.${_ef##*.}."
feed() {
  trap '' PIPE
  # A byte that still goes in means the guard is reading: the payload was cut, no mark. Three tries: a signal can interrupt
  # the byte as well. The write to fd 2 (/dev/null) takes what bash 3.2 kept from the failed ones and would put before the mark.
  printf '%s' "$IN" || { { printf ' ' || printf ' ' || printf ' '; } && return 0; printf ' ' >&2; }
  printf '%s' "$_mark" >&3
}
# harbor#1927: a shell that cannot write a heredoc's temp file (full disk; /var/tmp, /tmp and the current folder refuse) leaves an
# sh guard's lookups empty, and it allows. So the guard's own shell first reads one back, or exits 75; then it becomes the guard.
# A damaged guard is no verdict either: bash 3.2's `.` stops at a zero byte and answers 0, so a file without its #! line ends 126.
_sh_guard='IFS= read -r _hd <<HD && [ "$_hd" = whole ] || exit 75
whole
HD
IFS= read -r _hd < "$0"; case "$_hd" in "#!"*) ;; *) exit 126 ;; esac
unset _hd
. "$0"'
case "$GUARD" in */*) _sg="$GUARD" ;; *) _sg="./$GUARD" ;; esac   # `.` searches PATH for a bare name
run_guard() { # sets OUT, RC, FED and ERR
  if [ "$_bin" = 1 ]; then OUT="$({ feed 2>/dev/null | "$GUARD" 2>"$_ef" 3>&-; } 3>&1)"
  else OUT="$({ feed 2>/dev/null | sh -c "$_sh_guard" "$_sg" 2>"$_ef" 3>&-; } 3>&1)"; fi
  RC=$?
  # The mark is in front unless the guard printed before it had read all. Then sed: the shell's own cut takes time^2 and keeps newlines.
  FED=1
  case "$OUT" in
    "$_mark"*) OUT="${OUT#"$_mark"}" ;;
    *"$_mark"*) _cut="$(printf '%s' "$OUT" | LC_ALL=C sed "s/fed[.]${_ef##*.}[.]//" 2>/dev/null)" || _cut="${OUT%%"$_mark"*}${OUT#*"$_mark"}"
      OUT="$_cut" ;;
    *) FED=0 ;;
  esac
  ERR="$(exec "$_cat" "$_ef" 2>/dev/null)" || ERR="fork: the guard's stderr could not be read"
}
run_guard
# A blocking guard only judges (its one write is a ledger line) and $IN is whole, so a run that a signal, a fork or a descriptor
# failure or a cut payload spoiled is run again, at most twice, and the retry's verdict is the verdict. 128 is bash's own fork
# failure. A 2 is always a verdict: never retried. An advisory hook is not pure: annotate-web prints its label, then marks the
# context as labelled, and a second run prints nothing. So what a spoiled advisory run printed is delivered, and it is not repeated.
_try=0
while :; do
  case "$RC:$ERR" in
    2:*) break ;;
    128:*|*"fork: "*|*"Cannot fork"*|*"Resource temporarily unavailable"*|*"Too many open files"*|*"Cannot allocate memory"*) ;;
    0:*) [ "$FED" = 0 ] || break ;;
    75:*) [ "$_bin" = 0 ] || break ;;
    *"Interrupted system call"*) [ "$_bin" = 0 ] || break ;;   # a sh-only failure: a binary writes no builtin printf
    *) break ;;
  esac
  if [ "$ADVISORY" = 1 ] && [ -n "$OUT" ]; then printf '%s\n' "$OUT"; break; fi   # recorded below, exit 0
  [ "$_try" -lt 2 ] || break
  _try=$((_try + 1))
  run_guard
done
rm -f "$_ef"

# harbor#810: an allow carrying a fork or descriptor failure on stderr judged nothing, so it is refused like no verdict.
case "$RC:$ERR" in
  0:*"fork: "*|0:*"Cannot fork"*|0:*"Resource temporarily unavailable"*|0:*"Too many open files"*|0:*"Cannot allocate memory"*)
    printf '%s\n' "$ERR" >&2
    set_rule wrapper-resource-fail
    pass_or_deny "$(basename "$GUARD") allowed after a fork or file-descriptor failure, so the allow is unproven" "$RULE" ;;
esac
if [ "$RC:$_bin" = 75:0 ]; then
  [ -n "$ERR" ] && printf '%s\n' "$ERR" >&2
  set_rule wrapper-no-heredoc
  pass_or_deny "${GUARD##*/} did not run: sh cannot write a heredoc's temp file (the disk is full, or /var/tmp, /tmp and the current folder all refuse writes)" "$RULE"
fi
if [ "$RC:$FED" = 0:0 ]; then
  [ -n "$ERR" ] && printf '%s\n' "$ERR" >&2
  set_rule wrapper-cut-payload
  pass_or_deny "${GUARD##*/} allowed a payload that was cut on the way to it, so the allow is unproven" "$RULE"
fi
case "$RC" in
  0) [ -n "$OUT" ] && printf '%s\n' "$OUT"          # allow (pass any stdout through)
     [ -n "$ERR" ] && printf '%s\n' "$ERR" >&2
     exit 0 ;;
  2) [ -n "$ERR" ] && printf '%s\n' "$ERR" >&2      # the guard's own deny + reason
     exit 2 ;;
  *) # ANY other code — 1 (syntax error), 126 (not executable), 127 (missing),
     # 137 (killed) — is a guard that did not reach a verdict. Deny.
     [ -n "$ERR" ] && printf '%s\n' "$ERR" >&2
     set_rule wrapper-no-verdict "$RC"
     pass_or_deny "$(basename "$GUARD") exited $RC without a verdict" "$RULE" ;;
esac
