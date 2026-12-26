#!/usr/bin/env sh
# member-git-credential.sh (harbor#1725; control member.connectors) — git's credential helper for https://github.com, serving the GitHub connector's stored token.
#   git calls it as: /bin/sh <managed root>/bin/member-git-credential.sh get|store|erase   (set root-side in the system gitconfig by member-install.sh)
# The token is the one the person stored with `member-connectors.sh key github`. It answers `get` only when ALL hold, else it prints quit=1 and a reason on stderr:
#   1 the request is protocol=https, host=github.com                   2 <root>/connectors.json (root's, from the signed policy) lists the ref github
#   3 git's own HTTPS transport (git-remote-http/https) asked, not `git credential fill` or a shell: a token printed there would land in the agent's output
#   4 no trace that would print the Authorization header (GIT_TRACE_REDACT off), and TLS is verified for github.com against the system's trust alone
#   5 this helper is the only one git would hand the token to (a store, cache or manager helper after it would keep a copy where the agent can read it)
#   6 the store hands the token over. A command inside Claude Code's sandbox cannot read the store, so there it fails closed and says so.
# store and erase write nothing: the token stays where the person put it. The value reaches git on stdout and nowhere else: never argv, a file or a log.
# What this does not stop: a command run OUTSIDE the sandbox after the person's Yes runs as the person and can read the store itself. That Yes is the control.
# Test seam, honoured only when no harbor-member-mode sits beside this file: HARBOR_MEMBER_GIT_KEEP_ENV="A B" keeps those names for the store (a stub store).
set -eu
CTL=member.connectors
REF=github
case "${1:-}" in -h|--help) sed -n '2,3p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
_h0="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd -P)"; . "$_h0/library-log.sh"; log_init member-git-credential; LOG_FD=2   # stdout is git's
HERE="$_h0"
MARKER=0; [ -f "$HERE/harbor-member-mode" ] && [ ! -L "$HERE/harbor-member-mode" ] && MARKER=1
# refuse <reason> [fix]: git stops asking (quit=1, so it neither prompts nor tries another helper) and the person reads why.
refuse() { log_fail "$CTL: git credential for github.com refused: $1"; log_fix "${2:-docs/how-to/member-install.md, GitHub}"; log_end || :; printf 'quit=1\n'; exit 0; }

ACTION="${1:-}"
case "$ACTION" in
  get) ;;
  store) cat > /dev/null; exit 0 ;;   # never kept: the store already holds it
  erase) cat > /dev/null
    log_warn "$CTL: GitHub refused the stored token (expired, revoked, or missing a permission). In a terminal of your own: sh '$HERE/member-connectors.sh' key github"
    log_end || :; exit 0 ;;
  *) cat > /dev/null 2>&1 || :; exit 0 ;;   # an action this does not know is ignored, as git's protocol asks
esac

PROTO=''; HOST=''
while IFS= read -r _l; do
  _l="$(printf '%s' "$_l" | tr -d '\r')"
  [ -n "$_l" ] || break
  case "$_l" in protocol=*) PROTO="${_l#protocol=}" ;; host=*) HOST="${_l#host=}" ;; esac
done
# 1: another host or a plain-http request gets no answer at all, so git goes on as if this helper were not there.
[ "$PROTO" = https ] && [ "$HOST" = github.com ] || exit 0

ROOT="${HERE%/bin}"; [ "$ROOT" != "$HERE" ] || refuse "this file is not in a managed root's bin"
command -v jq >/dev/null 2>&1 || refuse "jq is missing, and without it the policy cannot be read"
# 2: the policy decides whether a GitHub token exists here at all.
CONF="$ROOT/connectors.json"
[ -f "$CONF" ] && [ ! -L "$CONF" ] && jq -e --arg r "$REF" 'type == "array" and any(.[]; .ref == $r)' "$CONF" > /dev/null 2>&1 \
  || refuse "this laptop's policy declares no GitHub connector (no ref $REF in $CONF)" "docs/how-to/hub-admin.md, the GitHub connector"

# 3: who asked. git's HTTPS transport runs the helper (directly, or through one sh -c); `git credential fill` and a shell do not. ps that cannot see the
# caller (a sandbox) is a refusal. A renamed binary passes this: it is a speed bump for the plain way to print the token, and the person's Yes is the wall.
asker() {
  _p="$PPID"; _i=0
  while [ "$_i" -lt 4 ]; do
    case "$_p" in ''|*[!0-9]*|0|1) return 1 ;; esac
    _c="$(ps -o comm= -p "$_p" 2>/dev/null)" || return 1
    _c="$(printf '%s' "$_c" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"; _c="${_c##*/}"; _c="${_c#-}"
    case "$_c" in
      git-remote-http|git-remote-https) return 0 ;;   # Linux truncates a comm to 15 characters: git-remote-http
      sh|dash|bash|zsh|ksh|ash) ;;
      *) return 1 ;;
    esac
    _p="$(ps -o ppid= -p "$_p" 2>/dev/null | tr -d ' ')" || return 1
    _i=$((_i + 1))
  done
  return 1
}
asker || refuse "only git's own HTTPS transport (git clone, fetch, pull, push) is given the token; this request came from elsewhere (git credential fill, a shell, or a command ps cannot see, as inside the sandbox)" \
  "run git clone, pull or push itself; inside Claude Code that is a command outside the sandbox, which asks you first"

# 4: a trace that prints the Authorization header, or TLS that is not checked, would hand the token to the output or to whoever sits on the wire.
case "${GIT_TRACE_REDACT:-1}" in 1|true|yes|on|TRUE|True|YES|ON) ;; *) refuse "GIT_TRACE_REDACT is off, so a trace would print the token" "unset GIT_TRACE_REDACT" ;; esac
[ -z "${GIT_SSL_NO_VERIFY:-}" ] || refuse "GIT_SSL_NO_VERIFY is set, so the token could go to a server that is not GitHub" "unset GIT_SSL_NO_VERIFY"
_sv="$(git config --type=bool --get-urlmatch http.sslverify https://github.com 2>/dev/null || :)"
[ "$_sv" != false ] || refuse "http.sslVerify is false for github.com, so the token could go to a server that is not GitHub" "git config --show-origin --get-regexp http"
# A CA bundle of the caller's choosing lets a proxy that holds its key read the token: only the system's trust is used for github.com.
for _v in GIT_SSL_CAINFO GIT_SSL_CAPATH SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE; do
  eval "_s=\${$_v:-}"; [ -z "$_s" ] || refuse "$_v is set, so a certificate authority other than the system's could vouch for a server that is not GitHub" "unset $_v"
done
for _k in http.sslcainfo http.sslcapath; do
  [ -z "$(git config --get-urlmatch "$_k" https://github.com 2>/dev/null || :)" ] || refuse "$_k is set for github.com, so a certificate authority other than the system's could vouch for a server that is not GitHub" "git config --show-origin --get-regexp http"
done

# 5: git hands a credential that worked to EVERY helper in its list (store). Read the list as git builds it for https://github.com: entries in config order,
# an empty value clears it. A key scoped to another host is skipped; any other scope (none, a pattern, a path) counts, so a doubt refuses.
_cfg="$(git config --show-origin --get-regexp '^credential\..*helper$' 2>/dev/null || :)"
_bad="$(printf '%s\n' "$_cfg" | awk -F'\t' '
  NF < 2 { next }
  { origin = $1; kv = $2; for (i = 3; i <= NF; i++) kv = kv "\t" $i
    sp = index(kv, " "); if (sp) { key = substr(kv, 1, sp - 1); val = substr(kv, sp + 1) } else { key = kv; val = "" }
    if (key !~ /^credential\..*helper$/) next
    url = key; sub(/^credential\.?/, "", url); sub(/\.?helper$/, "", url)
    if (url != "" && url !~ /github/ && url !~ /\*/ && url ~ /\./) next
    if (val == "") { n = 0; next }
    n++; o[n] = origin; v[n] = val }
  END { for (i = 1; i <= n; i++) if (v[i] !~ /member-git-credential\.sh/) print o[i] " " v[i]
        ours = 0; for (i = 1; i <= n; i++) if (v[i] ~ /member-git-credential\.sh/) ours++
        if (ours != 1) print "this helper is listed " ours " times" }')"
[ -z "$_bad" ] || refuse "another credential helper would be handed the GitHub token too, and could keep a copy where the agent can read it: $(printf '%s' "$_bad" | tr '\n' ';' | cut -c1-300)" \
  "remove it, or scope it to its own host (git config --show-origin --get-regexp credential); the company helper is the only one for https://github.com"

# 6: the store, from a clean environment: only the names a hook keeps, HOME from member.conf. Inside the sandbox it cannot be read, and this is where that shows.
LOGIN="$(sed -n 's/^login=//p' "$ROOT/member.conf" 2>/dev/null | head -n 1)"
HOME_CONF="$(sed -n 's/^home=//p' "$ROOT/member.conf" 2>/dev/null | head -n 1)"
case "$HOME_CONF" in /*) ;; *) refuse "$ROOT/member.conf names no absolute home" ;; esac
case "$LOGIN" in ''|-*|*[!A-Za-z0-9-]*) LOGIN=x-access-token ;; esac   # GitHub reads only the token; the name is for the person's own logs
KEEP=''; [ "$MARKER" = 1 ] || KEEP="${HARBOR_MEMBER_GIT_KEEP_ENV:-}"
for _v in $(env | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u); do
  case "$_v" in PATH|LANG|LC_ALL|LC_CTYPE|TMPDIR) ;; *) case " $KEEP " in *" $_v "*) continue ;; esac; unset "$_v" 2>/dev/null || : ;; esac
done
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
export HOME="$HOME_CONF" USER="$(id -un)" PATH="${PATH:-/usr/bin:/bin:/usr/sbin:/sbin}" HARBOR_MEMBER_GIT_LOGIN="$LOGIN"
# The child prints the answer: the value is in its environment only, printf is a builtin, and a value with a line break is refused, not sent half.
_out="$(sh "$HERE/secret" run "$REF" HARBOR_MEMBER_GIT_TOKEN -- /bin/sh -c '
  t="$HARBOR_MEMBER_GIT_TOKEN"   # secret-seam: the value bin/secret run handed this child, printed to git on stdout and nowhere else
  nl="
"
  case "$t" in ""|*"$nl"*) exit 3 ;; esac
  printf "username=%s\npassword=%s\n" "$HARBOR_MEMBER_GIT_LOGIN" "$t"' 2>/dev/null)" || _out=''
case "$_out" in
  username=*"
password="?*) printf '%s\n' "$_out"; _out='' ;;
  *) _out=''
     refuse "the GitHub token could not be read from the company store. Inside Claude Code's sandbox it never can be" \
       "run this git command outside the sandbox (Claude Code asks you first), or in a terminal of your own. Never stored? In a terminal of your own: sh '$HERE/member-connectors.sh' key github" ;;
esac
