#!/usr/bin/env sh
# access-confinement.sh (harbor#1298, #555 decisions 7 and 8) — the PreToolUse(Bash) hook that keeps a confined
# command's credentials fresh, minted OUTSIDE the confinement: a hook runs outside it, the command it gates does not.
#   <cache>/gh-<account>            the App installation token, as mint-token.sh caches it (expiry, token)
#   <cache>/orgs.tsv                the owner->account table (not secret; the denied dir hides it from the shim)
#   <cache>/gcloud-<role>           a gcx role's access token alone, for CLOUDSDK_AUTH_ACCESS_TOKEN_FILE
#   <cache>/adc-<role>, .exp        the role's application-default token: a second login, often another account, so it is
#                                   never swapped for the first. bin/gcloud prints it to a confined caller (harbor#1895)
#   <cache>/gcloud-<role>.exp       its refresh-by time;  <cache>/gcloud-<role>.properties  the role's config (no secret)
#   <cache>/mail-<app>-<account>    an access token of one mail or calendar login (expiry, token). The login itself, which
#                                   never expires, is a Read deny row (bin/deploy-harden.sh) no confined command can open
# The cache is readable from inside the confinement and writable only outside it (contracts/confinement-paths.txt).
# It acts only while the confinement is installed (the marker deploy-confinement.sh leaves beside managed settings).
# A credential is minted when the command names its tool (gh, git, wait-for; gcx <role>), and one minted before is
# refreshed near expiry on any call, so a script that reaches gh or gcx indirectly still finds it fresh. The named ones
# go first, and the rest refresh only within BUDGET seconds: roles minted together go stale together.
# Fail-open: it prints nothing and exits 0 on every path; a missed mint surfaces as the tool's own refusal.
# NO SEAM IS READ FROM THE ENVIRONMENT (review, #1300): a project's settings `env` reaches this hook, which runs outside
# the confinement, so an overridable mint script or gcx path would run a repo's code there. That holds for PATH and HOME
# too: both are set below, before anything they find runs, and each helper starts with those two alone (harbor#1895). Tests drive a copy with these lines rewritten.
set -u
case "${1:-}" in -h|--help) awk 'NR<2{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;; esac
# Silent on every path: a redirect that fails (a missing cache file, an unwritable temp) reports on the shell's stderr
exec 2>/dev/null
PATH=/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin; export PATH
_u="$(id -un)"; case "$_u" in ''|*[!A-Za-z0-9._-]*) exit 0 ;; esac
eval "HOME=~$_u"; case "$HOME" in /*) export HOME ;; *) exit 0 ;; esac
PATH="$PATH:$HOME/google-cloud-sdk/bin:/snap/bin"   # where Linux keeps gcloud
C="$HOME/.cache/harbor/confinement"
APPD="$HOME/.config/harbor-app"
IDS="$HOME/.config/gcloud/identities"
GCX="$HOME/.local/bin/gcx"
MAIL="$HOME/.config"
CURL=/usr/bin/curl
# Seconds the hook spends on credentials the command does not name, a third of the 30 s hook timeout (deploy-runtime-install.sh):
# a gcloud refresh is cut off at their end, and gh's starts only inside them, so at most one gh mint runs past, and 3 s of
# a network that does not answer (keep, below).
BUDGET=10
# The marker path is deploy-confinement.sh's; tests/admission/baseline/confinement.test.sh holds the copies equal.
MK='/Library/Application Support/ClaudeCode/harbor-confinement'
[ -f "$MK" ] || MK=/etc/claude-code/harbor-confinement
[ -f "$MK" ] || exit 0
command -v jq >/dev/null 2>&1 || exit 0
CMD="$(jq -r '.tool_input.command // empty' 2>/dev/null)" || exit 0
umask 077
mkdir -p "$C" 2>/dev/null && chmod 700 "$C" 2>/dev/null || exit 0
NOW="$(date +%s)" || exit 0
# A temp outlives its hook only when the harness killed that hook; older than any live hook, it is litter
find "$C" -name '*.[0-9]*' -mmin +1 -exec rm -f {} + 2>/dev/null
# stale <file> <margin> -> 0 when the expiry on the file's first line is within <margin> seconds, or unreadable
stale() { _x=; read -r _x < "$1" 2>/dev/null || return 0; case "$_x" in ''|*[!0-9]*) return 0 ;; esac; [ "$_x" -le $((NOW + $2)) ]; }
# put <src> <dst> -> an atomic copy into the cache, so a confined reader never sees half a token
put() { cp "$1" "$2.$$" 2>/dev/null && mv "$2.$$" "$2" 2>/dev/null || rm -f "$2.$$"; }
# over -> 0 once the hook has run BUDGET seconds
over() { [ "$(date +%s)" -ge $((NOW + BUDGET)) ]; }
# gtok <role> <budgeted> <auth args> -> 0 with gcx's output in _t; a budgeted run is killed once over. Into a file, not
# a pipe: a pipe would keep the hook waiting on whatever the killed gcx left running.
gtok() {
  _g=$1 _b=$2; shift 2
  [ -z "$_b" ] || ! over || return 1
  env -i PATH="$PATH" HOME="$HOME" "$GCX" "$_g" gcloud auth "$@" > "$C/gcloud-$_g.$$" & _p=$!
  [ -z "$_b" ] || { while kill -0 "$_p"; do over && kill "$_p"; sleep 1; done; } >/dev/null 2>&1 &
  wait "$_p" && _t="$(cat "$C/gcloud-$_g.$$")" && [ -n "$_t" ]
}
# keep <token> -> its refresh-by time in _k: what Google says it has left, 25 minutes at most. gcloud prints a token it has
# cached while that has 5 minutes, and one kept for 25 was served dead (harbor#1981). Without a number: 10, so it is used for
# those 5. A network that does not answer is asked once per hook.
_deaf=
keep() {
  _k=; [ -n "$_deaf" ] || _k="$(printf 'access_token=%s' "$1" | env -i "$CURL" -q -s --proto =https --noproxy '*' --max-time 3 \
    --data @- https://oauth2.googleapis.com/tokeninfo)" || _deaf=1
  _k="$(printf '%s' "$_k" | jq -r '.expires_in | tonumber | floor')"
  case "$_k" in ''|0|*[!0-9]*) _k=600 ;; esac
  [ "$_k" -le 1500 ] || _k=1500
  _k=$((NOW + _k))
}
# gmint <role> [budgeted] -> the role's access token into the cache when it is near its refresh-by time
gmint() {
  [ -d "$IDS/$1" ] || return 0
  stale "$C/gcloud-$1.exp" 300 || return 0
  [ -z "${2:-}" ] || ! over || return 0
  _t=; gtok "$1" "${2:-}" print-access-token || gtok "$1" "${2:-}" application-default print-access-token || _t=
  rm -f "$C/gcloud-$1.$$"
  # A failed role goes to the back of the queue below, so one that keeps failing cannot spend every call's budget
  case "$_t" in ''|*[!A-Za-z0-9._-]*) touch -c "$C/gcloud-$1.exp"; return 0 ;; esac
  printf '%s\n' "$_t" > "$C/gcloud-$1.$$" && mv "$C/gcloud-$1.$$" "$C/gcloud-$1" || { rm -f "$C/gcloud-$1.$$"; return 0; }
  keep "$_t"; printf '%s\n' "$_k" > "$C/gcloud-$1.exp"
  _cfg=default; read -r _cfg < "$IDS/$1/active_config" 2>/dev/null || _cfg=default
  [ ! -f "$IDS/$1/configurations/config_$_cfg" ] || put "$IDS/$1/configurations/config_$_cfg" "$C/gcloud-$1.properties"
}

# amint <role> [budgeted] -> the role's application-default token, where the role has such a login. A failed mint
# leaves the token it has, which a hook running beside this one may just have written, and is not tried again for five
# minutes: the command may name the role on every call. One the budget cut off (.slow) waits on unnamed calls only.
amint() {
  [ -f "$IDS/$1/application_default_credentials.json" ] || return 0
  stale "$C/adc-$1.exp" 300 && stale "$C/adc-$1.retry" 0 || return 0
  [ -z "${2:-}" ] || { ! over && stale "$C/adc-$1.slow" 0; } || return 0
  _t=; gtok "$1" "${2:-}" application-default print-access-token || _t=
  rm -f "$C/gcloud-$1.$$"
  case "$_t" in
    ''|*[!A-Za-z0-9._-]*) _w=retry; [ -z "${2:-}" ] || ! over || _w=slow; printf '%s\n' $((NOW + 300)) > "$C/adc-$1.$_w" ;;
    *) keep "$_t"; printf '%s\n' "$_t" > "$C/adc-$1.$$" && mv "$C/adc-$1.$$" "$C/adc-$1" && printf '%s\n' "$_k" > "$C/adc-$1.exp" || rm -f "$C/adc-$1.$$" ;;
  esac
}

# gcloud through gcx, first each role the command names: nothing below may spend the hook's timeout before them.
_named=" $(printf '%s\n' "$CMD" | grep -oE '(^|[^A-Za-z0-9_-])gcx[[:space:]]+[A-Za-z0-9_-]+' | awk '{ print $NF }' | sort -u | tr '\n' ' ')"
for _r in $_named; do gmint "$_r"; done

# Mail and calendar (harbor#1895): a named mailcal tool gets a token for each login of its app it can use: the read
# ones, plus its own kind. One login per folder, one narrow scope per login, so a read never brings a write token.
# mailmint <app> <account> <scope>: the refresh goes to Google's address, not the token_uri a file names, and asks for the
# scope the folder's kind stands for, so a folder under a false name brings no more; the login travels on stdin, never
# argv; and curl starts with an empty environment and no config file, so no project's proxy or CA sees it.
mailmint() {
  stale "$C/mail-$1-$2" 660 || return 0
  jq -er --arg scope "https://www.googleapis.com/auth/$3" 'select(.client_id and .client_secret and .refresh_token)
      | . + {$scope, grant_type: "refresh_token"} | [("client_id", "client_secret", "refresh_token", "scope", "grant_type") as $k
      | "\($k)=\(.[$k] | @uri)"] | join("&")' "$MAIL/$1/$2/token.json" \
    | env -i "$CURL" -q -s --proto =https --noproxy '*' --max-time 8 --data @- https://oauth2.googleapis.com/token \
    | jq -er --argjson now "$NOW" 'select((.access_token | test("^[A-Za-z0-9._-]+$")) and .expires_in > 0)
      | "\($now + .expires_in | floor)\n\(.access_token)"' > "$C/mail-$1-$2.$$" \
    && mv "$C/mail-$1-$2.$$" "$C/mail-$1-$2" || rm -f "$C/mail-$1-$2.$$"
}
_tools=" $(printf '%s\n' "$CMD" | tr -cs 'A-Za-z0-9_-' '\n' | grep -xE 'gmail-(read|write|mark)|gcal-(read|write)' | sort -u | tr '\n' ' ')"
for _d in "$MAIL/gmail"/*/ "$MAIL/gcal"/*/; do
  _d="${_d%/}"; _a="${_d##*/}"; _app="${_d%/*}"; _app="${_app##*/}"
  case "$_app $_a" in *[!A-Za-z0-9._\ -]*) continue ;; *-write) _k=write ;; *-mark) _k=mark ;; *) _k=read ;; esac
  # Any tool of the app reads; only its own kind writes or marks
  case "$_k$_tools" in read*" $_app-"*|*" $_app-$_k "*) ;; *) continue ;; esac
  # A link could stand for another kind's folder, or for a login that is not mail at all
  [ ! -L "$_d" ] && [ ! -L "$_d/token.json" ] && [ -f "$_d/token.json" ] || continue
  case "$_app-$_k" in
    gmail-read) _s=gmail.readonly ;; gmail-write) _s=gmail.compose ;; gmail-mark) _s=gmail.modify ;;
    gcal-read) _s=calendar.readonly ;; gcal-write) _s=calendar.events ;; *) continue ;;
  esac
  mailmint "$_app" "$_a" "$_s" &
done
wait

# GitHub: every account the table names, plus the default the mint and the shim fall back to.
if cmp -s "$APPD/orgs.tsv" "$C/orgs.tsv" 2>/dev/null; then :; elif [ -f "$APPD/orgs.tsv" ]; then put "$APPD/orgs.tsv" "$C/orgs.tsv"; fi
case " $CMD " in *[!A-Za-z0-9_-]gh[!A-Za-z0-9_-]*|*[!A-Za-z0-9_-]git[!A-Za-z0-9_-]*|*wait-for*|*gate-push*) WANT=1 ;; *) WANT=0 ;; esac
# git reads its token once, before pre-push runs, so a push needs one that outlives the queue and the checks: 55 minutes
# left, else a new one (harbor#1865). Any other command keeps 11 minutes.
MARGIN=660; LEFT=600
case " $CMD " in *gate-push*|*[!A-Za-z0-9_-]git[!A-Za-z0-9_-]*push*) MARGIN=3300; LEFT=3300 ;; esac
for _a in VytCepas $(awk -F'\t' 'NF >= 2 && $2 ~ /^[A-Za-z0-9-]+$/ { print $2 }' "$APPD/orgs.tsv" 2>/dev/null | sort -u); do
  [ "$WANT" = 1 ] || [ -f "$C/gh-$_a" ] || continue
  # 11 minutes: mint-token.sh hands back its cached token until 10 are left, so this never copies a dying one twice
  stale "$C/gh-$_a" "$MARGIN" || continue
  [ "$WANT" = 1 ] || ! over || break
  env -i PATH="$PATH" HOME="$HOME" sh "$APPD/mint-token.sh" "$_a" "$LEFT" >/dev/null 2>&1 && [ -f "$APPD/token-$_a" ] && put "$APPD/token-$_a" "$C/gh-$_a"
done

# The named roles' second login comes after GitHub's: a slow one must not cost a push its token.
for _r in $_named; do amint "$_r"; done

# Then each role minted before, near its refresh-by time, within the budget: the one tried longest ago first.
for _f in $(cd "$C" && ls -tr gcloud-*.exp); do
  _r="${_f#gcloud-}"; _r="${_r%.exp}"
  case "$_named " in *" $_r "*) ;; *) gmint "$_r" budgeted; amint "$_r" budgeted ;; esac
done
exit 0
