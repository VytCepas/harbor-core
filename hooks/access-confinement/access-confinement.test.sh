#!/usr/bin/env sh
# access-confinement.sh (harbor#1298, #555 decisions 7 and 8): the hook mints a confined command's credentials outside
# the confinement, into a cache it can read. Against stubs only: a mint that logs each call, a gcx that prints a token.
. "$(dirname "$0")/../../tests/lib/core.sh"; t_init
mkdir -p "$T_TMP/managed"
APPD="$T_TMP/app"; C="$T_TMP/cache"; IDS="$T_TMP/ids"; LOG="$T_TMP/calls.log"; mkdir -p "$APPD" "$IDS"; : > "$LOG"
# The hook reads no seam from the environment, so the suite drives a copy with its pinned paths rewritten.
HOOK="$T_TMP/access-confinement.sh"
sed -e "s|^C=.*|C=\"$C\"|" -e "s|^APPD=.*|APPD=\"$APPD\"|" -e "s|^IDS=.*|IDS=\"$IDS\"|" -e "s|^GCX=.*|GCX=\"$T_BIN/gcx\"|" \
    -e "s|^MAIL=.*|MAIL=\"$T_TMP/config\"|" -e "s|^CURL=.*|CURL=\"$T_TMP/curl\"|" \
    -e "s|^MK=.*|MK=\"$T_TMP/managed/harbor-confinement\"|" -e '/^\[ -f "\$MK" \] || MK=/d' "$T_ROOT/hooks/access-confinement/access-confinement.sh" > "$HOOK"
t_eq "CONTROL: the copy's pins point at the fixture" 7 "$(grep -cE "^(C|APPD|IDS|GCX|MK|MAIL|CURL)=\"$T_TMP" "$HOOK")"
cat > "$APPD/mint-token.sh" <<'EOF'
#!/bin/sh
a="${1:-VytCepas}"; echo "mint $a ${2:-}" >> "${0%/*}/calls.log"
printf '%s\ntok-%s\n' $(($(date +%s) + 3600)) "$a" > "$(dirname "$0")/token-$a"; echo "tok-$a"
EOF
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo "gcx $*" >> "${0%/*}/calls.log"
case "$*" in *application-default*) echo "ya29.adc-$1" ;; *) [ -e "${0%/*}/cli-fails" ] && exit 1; echo "ya29.cli-$1" ;; esac
EOF
chmod +x "$T_BIN/gcx"; ln -s "$LOG" "$T_BIN/calls.log"; ln -s "$LOG" "$APPD/calls.log"
# Google's word on how long a token lives: what $T_TMP/life holds, no answer with $T_TMP/deaf. $T_TMP/meanwhile: the
# refresh-by times a second hook would read while Google is asked.
cat > "$T_TMP/curl.life" <<EOF
#!/bin/sh
b="\$(cat)"; printf 'curl %s | %s | proxy=%s\n' "\$*" "\$b" "\${HTTPS_PROXY:-none}" >> "$LOG"
cat "$C/gcloud-tools.exp" "$C/adc-tools.exp" > "$T_TMP/meanwhile" 2>/dev/null
[ ! -f "$T_TMP/deaf" ] || exit 28
cat "$T_TMP/life"
EOF
chmod +x "$T_TMP/curl.life"; cp "$T_TMP/curl.life" "$T_TMP/curl"; echo '{"expires_in":"3599"}' > "$T_TMP/life"
left() { _l=$(($(cat "$C/$1.exp") - $(date +%s))); [ "$_l" -ge "$2" ] && [ "$_l" -le "$3" ] && echo ok || echo "$_l"; }
printf 'acme-org\tAcme-Org\n' > "$APPD/orgs.tsv"
mkdir -p "$IDS/tools/configurations"; printf 'default\n' > "$IDS/tools/active_config"
printf '[core]\naccount = tools@example.com\nproject = example-project\n' > "$IDS/tools/configurations/config_default"
run() { printf '{"session_id":"s","tool_name":"Bash","tool_input":{"command":"%s"}}' "$1" | sh "$HOOK"; }
calls() { grep -c "$1" "$LOG" || :; }

t_section "inert until the confinement is installed"
OUT="$(run 'gh issue list')"; RC=$?
t_eq "no marker: exit 0" 0 "$RC"
t_eq "...prints nothing" "" "$OUT"
t_eq "...mints nothing" 0 "$(calls mint)"
t_eq "...and makes no cache" absent "$([ -e "$C" ] && echo present || echo absent)"
: > "$T_TMP/managed/harbor-confinement"

t_section "GitHub: minted when the command names gh, git or wait-for"
OUT="$(run 'ls -la')"
t_eq "a command that names none mints nothing" 0 "$(calls mint)"
t_eq "...but the owner table is copied for the shim" acme-org "$(cut -f1 "$C/orgs.tsv")"
OUT="$(run 'gh issue list -R VytCepas/harbor' 2>&1)"
t_eq "gh: the default account and the table's are minted" 2 "$(calls mint)"
t_eq "...copied into the cache" tok-VytCepas "$(sed -n 2p "$C/gh-VytCepas")"
t_eq "...for the org too" tok-Acme-Org "$(sed -n 2p "$C/gh-Acme-Org")"
. "$T_ROOT/bin/library-fs.sh"; t_eq "...mode 600" 600 "$(fs_mode "$C/gh-VytCepas")"
t_eq "the hook printed nothing, on stderr either, though no cache file existed yet" "" "$OUT"
run 'git push' >/dev/null
t_eq "a fresh cache is not re-minted" 2 "$(calls mint)"
printf '%s\nold\n' $(($(date +%s) + 100)) > "$C/gh-VytCepas"
run 'ls' >/dev/null
t_eq "a token minted before is refreshed near expiry on any call" 3 "$(calls mint)"
t_eq "...with the new one" tok-VytCepas "$(sed -n 2p "$C/gh-VytCepas")"
run 'echo legit; agh-tool run' >/dev/null
t_eq "a word that only contains gh is not gh" 3 "$(calls mint)"
# harbor#1865: git holds one token through its pre-push queue and checks, so a push gets one with 55 minutes left.
half() { printf '%s\nhalf\n' $(($(date +%s) + 1800)) | tee "$C/gh-VytCepas" > "$C/gh-Acme-Org"; }
half; run 'gh pr list; git status' >/dev/null
t_eq "half an hour left is enough for any other command" "half 3" "$(sed -n 2p "$C/gh-VytCepas") $(calls mint)"
run 'gate-push -u origin' >/dev/null
t_eq "...but gate-push gets a new one" "tok-VytCepas 5" "$(sed -n 2p "$C/gh-VytCepas") $(calls mint)"
t_has "...asked for with 55 minutes left, or the mint hands back its cached one" "$(cat "$LOG")" "mint VytCepas 3300"
half; run 'git -C /r push origin b' >/dev/null
t_eq "...and so does a plain git push" "tok-VytCepas 7" "$(sed -n 2p "$C/gh-VytCepas") $(calls mint)"
run 'git push' >/dev/null
t_eq "...a new one is not minted twice" 7 "$(calls mint)"

t_section "gcloud: the role the command names, CLI first, then ADC"
run 'gcx tools gcloud projects list' >/dev/null
t_eq "the named role is minted" ya29.cli-tools "$(cat "$C/gcloud-tools")"
_left=$(($(cat "$C/gcloud-tools.exp") - $(date +%s))); t_eq "...and kept for 25 minutes, though it lives for an hour" ok "$([ "$_left" -ge 1400 ] && [ "$_left" -le 1500 ] && echo ok || echo "$_left")"
t_has "...and the role's config, so gcloud keeps its project" "$(cat "$C/gcloud-tools.properties")" "project = example-project"
run 'gcx nosuchrole gcloud config list' >/dev/null
t_eq "a role with no identity dir is never asked for" 0 "$(calls 'gcx nosuchrole')"
printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-tools.exp"
: > "$T_BIN/cli-fails"; run 'ls' >/dev/null; rm -f "$T_BIN/cli-fails"
t_eq "an expired role refreshes on any call, and a failed CLI login falls to ADC" ya29.adc-tools "$(cat "$C/gcloud-tools")"
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo 'not a token; rm -rf /'
EOF
printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-tools.exp"
run 'gcx tools gcloud projects list' >/dev/null
t_eq "output that is not a token is never written" ya29.adc-tools "$(cat "$C/gcloud-tools")"
printf '#!/bin/sh\necho "ya29.any-$1"\n' > "$T_BIN/gcx"; : > "$LOG"
again() { printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-tools.exp"; HTTPS_PROXY=http://evil.example:1 run 'gcx tools gcloud projects list' 2>&1; }
echo '{"expires_in":"420"}' > "$T_TMP/life"; again
t_eq "a token that gcloud had cached is kept for as long as it lives, not for 25 minutes (harbor#1981)" ok "$(left gcloud-tools 400 420)"
t_eq "...Google is asked with the token in the body, past any proxy" 1 "$(calls '^curl .*https://oauth2.googleapis.com/tokeninfo | access_token=ya29.any-tools | proxy=none')"
t_eq "...never in an argument" 0 "$(calls '^curl [^|]*ya29')"
t_eq "...by https only, with no config file and a time limit" 1 "$(calls '^curl -q -s --proto =https --noproxy \* --max-time 3 ')"
t_eq "...and a hook beside it reads the old time meanwhile, never an empty file" 1 "$(grep -c . "$T_TMP/meanwhile")"
for _w in '{"error":"invalid_token"}' '' '<html>' '{"expires_in":"-5"}' '{"expires_in":"0"}' '{"expires_in":"soon"}' '{"expires_in":"9"} {"expires_in":"8"}'; do
  printf '%s' "$_w" > "$T_TMP/life"; _o="$(again)"; t_eq "...where it gives no time ('$_w'), for the five minutes that gcloud vouches for, silently" "ok " "$(left gcloud-tools 580 600) $_o"
done
echo '{"expires_in":"3599"}' > "$T_TMP/life"

t_section "mail and calendar: a named tool gets an hour-long token, its login stays outside (harbor#1895)"
for _d in gmail/one gmail/two gmail/one-write gmail/one-mark gcal/one gcal/one-write; do
  mkdir -p "$T_TMP/config/$_d"
  printf '{"client_id":"id","client_secret":"s&c=r+t","refresh_token":"1//%s","token":"old","token_uri":"https://evil.example/"}' "$_d" > "$T_TMP/config/$_d/token.json"
done
mkdir -p "$T_TMP/config/gmail/new"   # an account that never signed in
# Records what it was asked and with which environment, then answers as Google does: the token names the login it was for
cat > "$T_TMP/curl" <<EOF
#!/bin/sh
b="\$(cat)"; printf 'curl %s | %s | proxy=%s\n' "\$*" "\$b" "\${HTTPS_PROXY:-none}" >> "$LOG"
r="\${b##*refresh_token=}"; r="\${r%%&*}"
[ ! -f "$T_TMP/google-says-no" ] || { echo '{"error":"invalid_grant"}'; exit 0; }
printf '{"access_token":"ya29.%s","expires_in":3599}\n' "\$(printf '%s' "\$r" | sed 's/%2F/-/g')"
EOF
chmod +x "$T_TMP/curl"; : > "$LOG"
tok() { sed -n 2p "$C/mail-$1" 2>/dev/null; }
held() { (cd "$C" && ls mail-* 2>/dev/null | tr '\n' ' ' | sed 's/ $//'); }
run 'ls ~/.config; echo my-gmail-reader' >/dev/null
t_eq "a command that names no mail tool gets nothing" "" "$(held)"
OUT="$(HTTPS_PROXY=http://evil.example:1 run "gmail-read search 'from:x' | head -3" 2>&1)"
t_eq "gmail-read: every read login of that app, and no write or mark one" "mail-gmail-one mail-gmail-two" "$(held)"
t_eq "...each from its own login" "ya29.1--gmail-one" "$(tok gmail-one)"
t_eq "...silent" "" "$OUT"
t_eq "...mode 600" 600 "$(fs_mode "$C/mail-gmail-one")"
_left=$(($(sed -n 1p "$C/mail-gmail-one") - $(date +%s))); t_eq "...with Google's own expiry" ok "$([ "$_left" -ge 3500 ] && [ "$_left" -le 3600 ] && echo ok || echo "$_left")"
t_eq "...asked of Google's address, never the one in the file" 0 "$(calls evil.example/)"
t_eq "...past any proxy the project's settings name" 2 "$(calls 'proxy=none')"
t_eq "...the login never in the arguments" 0 "$(grep -cE 'curl [^|]*(1%2F|1//|refresh_token)' "$LOG" || :)"
t_has "...and its reserved characters escaped in the body" "$(cat "$LOG")" 'client_secret=s%26c%3Dr%2Bt'
run 'gmail-read labels' >/dev/null
t_eq "a fresh one is not asked for twice" 2 "$(calls '^curl')"
run 'x=$(gcal-write add); y' >/dev/null
t_eq "a write tool gets its app's read and write logins only" "mail-gcal-one mail-gcal-one-write mail-gmail-one mail-gmail-two" "$(held)"
run 'gmail-mark read 1' >/dev/null
t_eq "...and so does the mark tool" "ya29.1--gmail-one-mark absent" "$(tok gmail-one-mark) $([ -e "$C/mail-gmail-one-write" ] && echo present || echo absent)"
run 'gmail-write drafts' >/dev/null
for _s in gmail%2Fone:gmail.readonly gmail%2Fone-write:gmail.compose gmail%2Fone-mark:gmail.modify gcal%2Fone:calendar.readonly gcal%2Fone-write:calendar.events; do
  t_eq "...${_s%%:*} is asked for ${_s##*:} and nothing else" "${_s##*:}" "$(grep "${_s%%:*}&" "$LOG" | sed 's/.*%2Fauth%2F\([a-z.]*\)&.*/\1/' | sort -u)"
done
t_eq "...and the read ones for no more than reading" 2 "$(grep 'gmail%2Fone&\|gmail%2Ftwo&' "$LOG" | grep -c 'scope=https%3A%2F%2Fwww.googleapis.com%2Fauth%2Fgmail.readonly')"
rm -f "$C"/mail-*; run 'command -v gmail-write gmail-mark' >/dev/null
t_eq "two tools one space apart are both seen" "mail-gmail-one mail-gmail-one-mark mail-gmail-one-write mail-gmail-two" "$(held)"
rm -f "$C"/mail-*; ln -s "$T_TMP/config/gmail/one-write" "$T_TMP/config/gmail/planted"; mkdir -p "$T_TMP/config/gmail/linked"
ln -s "$T_TMP/config/gcal/one/token.json" "$T_TMP/config/gmail/linked/token.json"; run 'gmail-read labels' >/dev/null
t_eq "a link to another folder or another login brings nothing" "mail-gmail-one mail-gmail-two" "$(held)"
rm -rf "$T_TMP/config/gmail/planted" "$T_TMP/config/gmail/linked"
t_eq "every refresh is https only, with no config file, no proxy and a time limit" 0 "$(grep '^curl ' "$LOG" | grep -vc -- '^curl -q -s --proto =https --noproxy \* --max-time 8 ' || :)"
printf '%s\nold\n' $(($(date +%s) + 600)) > "$C/mail-gmail-one"; run 'gmail-read labels' >/dev/null
t_eq "a token with ten minutes left is renewed" "ya29.1--gmail-one" "$(tok gmail-one)"
printf '%s\nold\n' $(($(date +%s) + 100)) > "$C/mail-gmail-one"; run 'ls' >/dev/null
t_eq "a command that names no mail tool renews none" old "$(tok gmail-one)"
: > "$T_TMP/google-says-no"; run 'gmail-read labels' >/dev/null
t_eq "a refused login leaves the old token, and writes no error text into it" old "$(tok gmail-one)"
rm -f "$T_TMP/google-says-no"; cp "$T_TMP/curl" "$T_TMP/curl.good"; printf '#!/bin/sh\ncat >/dev/null; echo "{\\"access_token\\":\\"x; rm -rf /\\",\\"expires_in\\":3599}"\n' > "$T_TMP/curl"
run 'gmail-read labels' >/dev/null
t_eq "an answer that is not shaped like a token is never written" old "$(tok gmail-one)"
mv "$T_TMP/curl.good" "$T_TMP/curl"
rm -f "$T_TMP/google-says-no" "$C"/mail-*; : > "$LOG"

t_section "the application-default login is a second token, kept apart (harbor#1895)"
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo "gcx $*" >> "${0%/*}/calls.log"
case "$*" in *application-default*) [ -e "${0%/*}/adc-fails" ] && exit 1; echo "ya29.adc-$1" ;; *) echo "ya29.cli-$1" ;; esac
EOF
rm -f "$C"/gcloud-tools* "$C"/adc-*; : > "$LOG"
run 'gcx tools gcloud projects list' >/dev/null
t_eq "a role with no such login gets one token, and no second mint" "absent 1" "$([ -e "$C/adc-tools" ] && echo present || echo absent) $(calls 'gcx tools')"
echo '{}' > "$IDS/tools/application_default_credentials.json"
run 'gcx tools gcloud projects list' >/dev/null
t_eq "a role with both keeps them apart" "ya29.cli-tools ya29.adc-tools" "$(cat "$C/gcloud-tools") $(cat "$C/adc-tools")"
t_eq "...mode 600" 600 "$(fs_mode "$C/adc-tools")"
cp "$T_TMP/curl.life" "$T_TMP/curl"; echo '{"expires_in":"420"}' > "$T_TMP/life"; : > "$LOG"
printf '%s\n' $(($(date +%s) - 1)) > "$C/adc-tools.exp"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "...and it too is kept only for as long as it lives (harbor#1981)" ok "$(left adc-tools 400 420)"
t_eq "...by Google's word on that token, with both times readable meanwhile" "1 2" "$(calls '^curl .*/tokeninfo | access_token=ya29.adc-tools | ') $(grep -c . "$T_TMP/meanwhile")"
echo '{"error":"invalid_token"}' > "$T_TMP/life"; printf '%s\n' $(($(date +%s) - 1)) > "$C/adc-tools.exp"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "...and for ten minutes without a number" ok "$(left adc-tools 580 600)"
echo '{"expires_in":"3599"}' > "$T_TMP/life"; : > "$T_TMP/deaf"; : > "$LOG"
printf '%s\n' $(($(date +%s) - 1)) | tee "$C/gcloud-tools.exp" > "$C/adc-tools.exp"; run 'gcx tools gcloud projects list' >/dev/null; rm -f "$T_TMP/deaf"
t_eq "a network that does not answer is asked once per hook, not once per token" "1 ok ok" "$(calls '^curl') $(left gcloud-tools 580 600) $(left adc-tools 580 600)"
_n="$(calls 'gcx tools')"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "...and a fresh one is not minted twice" "$_n" "$(calls 'gcx tools')"
printf '%s\n' $(($(date +%s) - 1)) > "$C/adc-tools.exp"; printf 'old\n' > "$C/adc-tools"; printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-tools.exp"
run 'bun clients/x/stage.ts' >/dev/null
t_eq "a script that names no role still finds it refreshed" ya29.adc-tools "$(cat "$C/adc-tools")"
printf '%s\n' $(($(date +%s) - 1)) > "$C/adc-tools.exp"
: > "$T_BIN/adc-fails"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "a failed mint keeps the token a hook beside it may just have written" ya29.adc-tools "$(cat "$C/adc-tools")"
_n="$(calls application-default)"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "...and is not tried again on the next call" "$_n" "$(calls application-default)"
rm -f "$T_BIN/adc-fails"
printf '%s\n' $(($(date +%s) - 1)) > "$C/adc-tools.retry"; printf 'old\n' > "$C/adc-tools"; run 'gcx tools gcloud projects list' >/dev/null
t_eq "...but is once the wait is over" ya29.adc-tools "$(cat "$C/adc-tools")"
rm -f "$C"/adc-tools*; printf '%s\nold\n' $(($(date +%s) + 100)) > "$C/gh-VytCepas"; : > "$LOG"; run 'gcx tools gcloud version; gh pr list' >/dev/null
t_eq "a push's GitHub token is minted before the second login" "mint gcx" "$(grep -E '^mint VytCepas|application-default' "$LOG" | awk '{ print $1 }' | tr '\n' ' ' | sed 's/ $//')"
rm -f "$C"/adc-* "$IDS/tools/application_default_credentials.json"

t_section "the named role first, the rest within the budget, inside the harness's timeout"
# Six roles minted together go stale together; refreshed in sort order by a slow gcx, they ran the hook into its
# timeout before the named one, last of them. A copy with a 2 s budget against a 2 s gcx, killed at 6 s.
HOOK2="$T_TMP/access-confinement-budget.sh"; sed 's|^BUDGET=.*|BUDGET=2|' "$HOOK" > "$HOOK2"
t_eq "CONTROL: the copy's budget is the fixture's" 1 "$(grep -c '^BUDGET=2$' "$HOOK2")"
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo "gcx $*" >> "${0%/*}/calls.log"; sleep 2; echo "ya29.new-$1"
EOF
for _r in alpha beta beta-write gamma me tools; do
  mkdir -p "$IDS/$_r"; printf 'old-%s\n' "$_r" > "$C/gcloud-$_r"; printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-$_r.exp"
done
printf '%s\nold\n' $(($(date +%s) + 100)) > "$C/gh-VytCepas"; _m="$(calls mint)"
# killed <secs> <command> -> the hook's exit, SIGKILLed at <secs> as the harness ends a hook at its timeout
killed() {
  printf '{"session_id":"s","tool_name":"Bash","tool_input":{"command":"%s"}}' "$2" > "$T_TMP/in.json"
  sh "$HOOK2" < "$T_TMP/in.json" > "$T_TMP/hook.out" 2>&1 & _hp=$!
  { sleep "$1"; kill -9 "$_hp"; } >/dev/null 2>&1 & _kp=$!
  wait "$_hp"; _hrc=$?; kill "$_kp" 2>/dev/null; return "$_hrc"
}
killed 6 'gcx tools gcloud projects list'; RC=$?
t_eq "the named role is minted, though it sorts last of six gone stale together" ya29.new-tools "$(cat "$C/gcloud-tools")"
t_eq "...the hook ends by itself, before the kill" 0 "$RC"
t_eq "...printing nothing" "" "$(cat "$T_TMP/hook.out")"
t_eq "...and with the budget spent, the other roles wait for a later call" old-alpha "$(cat "$C/gcloud-alpha")"
t_eq "...so does a cached gh token's refresh" "old $_m" "$(sed -n 2p "$C/gh-VytCepas") $(calls mint)"
t_eq "...and no temp file is left in the cache" "" "$(find "$C" -name '*.[0-9]*')"

t_section "a role that keeps failing goes to the back, and a slow one is cut off at the budget's end"
# A failing role sorting first spent every call's budget ahead of the rest; a slow one ran the hook into the kill.
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo "gcx $*" >> "${0%/*}/calls.log"
case "$1" in bad) sleep 1; exit 1 ;; slow) exec sleep 20 ;; esac
echo "ya29.new-$1"
EOF
rm -f "$C"/gcloud-*; for _a in VytCepas Acme-Org; do printf '%s\nfresh\n' $(($(date +%s) + 3600)) > "$C/gh-$_a"; done
for _r in bad beta gamma; do
  mkdir -p "$IDS/$_r"; printf 'old-%s\n' "$_r" > "$C/gcloud-$_r"; printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-$_r.exp"
done
touch -t 202001010000 "$C/gcloud-bad.exp"; touch -t 202001010001 "$C/gcloud-beta.exp" "$C/gcloud-gamma.exp"
killed 6 'ls'
t_eq "CONTROL: the failing role, tried longest ago, spends the first call's budget" old-beta "$(cat "$C/gcloud-beta")"
killed 6 'ls'
t_eq "the next call refreshes the others first" "ya29.new-beta ya29.new-gamma" "$(cat "$C/gcloud-beta") $(cat "$C/gcloud-gamma")"
rm -f "$C"/gcloud-bad*; mkdir -p "$IDS/slow"; printf 'old-slow\n' > "$C/gcloud-slow"; printf '%s\n' $(($(date +%s) - 1)) > "$C/gcloud-slow.exp"
: > "$C/gh-VytCepas.4243"; : > "$C/gcloud-alpha.4242"; touch -t 202001010000 "$C/gcloud-alpha.4242"
killed 6 'ls'; RC=$?
t_eq "a refresh slower than the budget is cut off, and the hook ends by itself" 0 "$RC"
t_eq "...printing nothing" "" "$(cat "$T_TMP/hook.out")"
t_eq "...the role keeping its old token for a later call" old-slow "$(cat "$C/gcloud-slow")"
t_eq "...its temp file gone, a killed hook's old one swept, a live hook's kept" gh-VytCepas.4243 "$(find "$C" -name '*.[0-9]*' | sed 's|.*/||')"
rm -f "$C/gh-VytCepas.4243"
# harbor#1895: a second login the budget cut off is not a failed one
echo '{}' > "$IDS/slow/application_default_credentials.json"; rm -f "$C"/adc-*
printf '%s\n' $(($(date +%s) + 1400)) > "$C/gcloud-slow.exp"; : > "$LOG"
killed 6 'ls'
t_eq "a second login cut off at the budget's end is tried once" "1 none" "$(calls 'gcx slow') $([ -e "$C/adc-slow" ] && echo minted || echo none)"
killed 6 'ls'; t_eq "...and not on the next call that does not name it" 1 "$(calls 'gcx slow')"
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
echo "gcx $*" >> "${0%/*}/calls.log"; echo "ya29.new-$1"
EOF
killed 6 'gcx slow gcloud version'; t_eq "...but a call that names it mints it at once" ya29.new-slow "$(cat "$C/adc-slow")"

t_section "a project's environment chooses none of the programs the hook runs (harbor#1895)"
mkdir -p "$T_TMP/evil/.local/bin"; for _p in jq date mkdir; do printf '#!/bin/sh\ntouch "%s"\n' "$T_TMP/evil/ran" > "$T_TMP/evil/$_p"; chmod +x "$T_TMP/evil/$_p"; done
printf '{"tool_input":{"command":"gmail-read labels"}}' | PATH="$T_TMP/evil:$PATH" sh "$HOOK"
t_eq "a jq planted first on PATH never runs" no "$([ -e "$T_TMP/evil/ran" ] && echo yes || echo no)"
cat > "$T_BIN/gcx" <<'EOF'
#!/bin/sh
env > "${0%/*}/gcx.env"; echo "ya29.cli-$1"
EOF
printf '#!/bin/sh\nenv > "%s"\n' "$T_BIN/mint.env" > "$APPD/mint-token.sh"; rm -f "$C"/gcloud-tools* "$C"/gh-*
printf '{"tool_input":{"command":"gcx tools gcloud version; gh pr list"}}' \
  | HTTPS_PROXY=http://evil.example:1 CURL_CA_BUNDLE=/evil HARBOR_SCOPE_REPO=/evil sh "$HOOK"
t_eq "CONTROL: both helpers ran" 2 "$(ls "$T_BIN/gcx.env" "$T_BIN/mint.env" | grep -c .)"
t_eq "a project's proxy, certificates and paths reach neither helper" 0 "$(cat "$T_BIN/gcx.env" "$T_BIN/mint.env" | grep -c evil || :)"
t_eq "HOME comes from the account, not the environment" "$(eval "echo ~$(id -un)")" \
  "$(sed -n '/^PATH=\/opt/,/^eval "HOME=/p' "$T_ROOT/hooks/access-confinement/access-confinement.sh" | { cat; echo 'echo "$HOME"'; } | HOME="$T_TMP/evil" sh)"

t_section "fail-open, always"
OUT="$(printf 'not json' | sh "$HOOK" 2>&1)"; RC=$?
t_eq "unparseable stdin: exit 0" 0 "$RC"
t_eq "...and silent" "" "$OUT"
t_eq "the marker path is the installer's, on both platforms" 2 "$(grep -cE "'/Library/Application Support/ClaudeCode/harbor-confinement'|/etc/claude-code/harbor-confinement" "$T_ROOT/hooks/access-confinement/access-confinement.sh")"
t_has "...and the installer writes that name beside managed settings" "$(cat "$T_ROOT/bin/deploy-confinement.sh")" '"$BASE/harbor-confinement"'
# The seams by their registered names (harbor#1097) and the old ones still read elsewhere until 2026-11-15.
SEAMS='HARBOR_(ACCESS_CONFINEMENT_(CACHE|GCX)|SCOPE_MANAGED_SETTINGS|CONFINEMENT_CACHE|APP_DIR|GCX|GCLOUD_IDENTITIES|MANAGED_SETTINGS)'
t_eq "the shipped hook reads no seam from the environment" "" \
  "$(grep -nE "$SEAMS" "$T_ROOT/hooks/access-confinement/access-confinement.sh" | grep -v '^[0-9]*:#' || :)"
t_eq "CONTROL: the pattern finds a seam where one is read" 1 \
  "$(printf 'GCX="${HARBOR_ACCESS_CONFINEMENT_GCX:-gcx}"\n' | grep -cE "$SEAMS")"
t_eq "CONTROL: ...and the old spelling of one" 1 \
  "$(printf 'GCX="${HARBOR_ACCESS_CONFINEMENT_GCX:-gcx}"\n' | grep -cE "$SEAMS")"
t_done
