#!/usr/bin/env sh
# O-34 (harbor#1441): the escape class `x` of the bash guard's ledger record. Split from ledger.test.sh when that file
# passed the 500-line budget; the sink setup below is the same lines as its OBSERVE-1 section.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/fixture.sh"

t_section "O-34 (harbor#1441): the escape class of an unconfined Bash call"
OHOST="$(. "$SRC/library-admission.sh" 2>/dev/null; floor_host_token)"
ODIR="$CFG/MEMORY/OBSERVABILITY/$OHOST"
OSINK="$ODIR/guard-decisions.jsonl"
oopen()  { chmod 0700 "$ODIR" 2>/dev/null || :; }
oclose() { chmod 0500 "$ODIR" 2>/dev/null || :; }
otrunc() { oopen; : > "$OSINK" 2>/dev/null || :; oclose; }
CLAUDE_CONFIG_DIR="$CFG" sh "$CFG/bin/admission-observe.sh" </dev/null >/dev/null 2>&1
t_exit "O-34 the SessionStart writer created the sink" 0 test -f "$OSINK"
# O-34 (harbor#1441): the escape class `x` is a closed enum read from the command's first verb, never a payload byte. It is
# set only on the bash guard's record of an unconfined call; every other record writes `-`.
_oxu() { # <command> -> the class `x` of the bash guard's record for it, run as the unconfined retry
  otrunc; printf '%s' "$(jq -nc --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c,dangerouslyDisableSandbox:true}}')" \
    | (cd "$T_ROOT" && CLAUDE_CONFIG_DIR="$CFG" sh "$CFG/bin/admission-bash.sh") >/dev/null 2>&1
  jq -r 'select(.g == "bash") | .x' "$OSINK" | tail -1
}
mkdir -p "$TMP/managed"; export HARBOR_SCOPE_MANAGED_SETTINGS="$TMP/managed/managed-settings.json"; : > "$TMP/managed/harbor-confinement"
t_eq "O-34 git is vcs" vcs "$(_oxu 'git status')"
t_eq "O-34 a cd prefix does not hide the verb" vcs "$(_oxu 'cd /tmp && gh pr list')"
t_eq "O-34 an env assignment does not hide the verb" vcs "$(_oxu 'GIT_PAGER=cat git log')"
t_eq "O-34 a path-form verb keeps its basename" vcs "$(_oxu '/usr/bin/git status')"
t_eq "O-34 grep is readonly" readonly "$(_oxu 'grep -rn foo .')"
t_eq "O-34 gcloud is cloud" cloud "$(_oxu 'gcloud projects list')"
t_eq "O-34 docker is container" container "$(_oxu 'docker ps')"
t_eq "O-34 sh is script" script "$(_oxu 'sh bin/status.sh')"
t_eq "O-34 python3 is interp" interp "$(_oxu 'python3 tool.py')"
t_eq "O-34 curl is network" network "$(_oxu 'curl -sS https://example.com')"
t_eq "O-34 mkdir is fsmutate" fsmutate "$(_oxu 'mkdir -p /tmp/zz')"
t_eq "O-34 launchctl is system" system "$(_oxu 'launchctl list')"
t_eq "O-34 a for loop is compound" compound "$(_oxu 'for f in a b; do echo "$f"; done')"
t_eq "O-34 an unknown verb is other" other "$(_oxu 'zzunknown --flag')"
t_eq "O-34 a bus emit is event-bus, whatever runs it" event-bus "$(_oxu 'sh bin/event-bus.sh emit obligation.open x')"
t_eq "O-34 a write to a session title is session-title" session-title "$(_oxu "echo t > $CFG/session-titles/s1.txt")"
otrunc
printf '%s' '{"tool_name":"Bash","tool_input":{"command":"git status ZZBYTESZZ"}}' | (cd "$T_ROOT" && CLAUDE_CONFIG_DIR="$CFG" sh "$CFG/bin/admission-bash.sh") >/dev/null 2>&1
t_eq "O-34 a confined call carries no class" - "$(jq -r 'select(.g == "bash") | .x' "$OSINK" | tail -1)"
t_hasnt "O-34 no command byte reaches the ledger" "$(cat "$OSINK")" 'ZZBYTESZZ'
# O-35 (harbor/D-100): a call an excludedCommands row covers runs outside the sandbox by design. It is counted as its own
# value of `c`, so it neither inflates the escape rate nor passes as confined. The rows come from the marker, never the call.
_ocx() { # <guard file> <command> -> `c` of the bash guard's record for it, run without the retry flag
  otrunc; printf '%s' "$(jq -nc --arg c "$2" '{tool_name:"Bash",tool_input:{command:$c}}')" \
    | (cd "$T_ROOT" && CLAUDE_CONFIG_DIR="$CFG" $1) >/dev/null 2>&1
  jq -r 'select(.g == "bash") | .c' "$OSINK" | tail -1
}
printf 'confinement installed by deploy-confinement.sh (harbor#1298)\nexclude=/opt/probe/bin/route.sh *\nexclude=/opt/probe/bin/exact.sh\n' > "$TMP/managed/harbor-confinement"
_g="sh $CFG/bin/admission-bash.sh"
# The Go twin writes the same record (AGENTS.md: Go held byte-equal to its sh twin); built here when Go is on the box.
# It finds its config dir from where it sits, so it runs from the fixture's bin and goes again after.
_gob="$(command -v go 2>/dev/null || :)"; _gg="$CFG/bin/admission-bash"; _ggnew=0
if [ -n "$_gob" ] && [ ! -e "$_gg" ]; then (cd "$T_ROOT/go/admission-bash" && GOTOOLCHAIN=local CGO_ENABLED=0 GOCACHE="$TMP/gocache" "$_gob" build -trimpath -o "$_gg" . >/dev/null 2>&1) && _ggnew=1; fi
for _gx in "$_g" "$_gg"; do
  case "$_gx" in sh\ *) _gn=sh ;; *) [ -x "$_gx" ] || continue; _gn=go ;; esac
  t_eq "O-35 ($_gn) a call the row covers is excluded" excluded "$(_ocx "$_gx" '/opt/probe/bin/route.sh new feat/x')"
  t_eq "O-35 ($_gn) the row's command alone is covered by ' *'" excluded "$(_ocx "$_gx" '/opt/probe/bin/route.sh')"
  t_eq "O-35 ($_gn) a row with no wildcard is exact" excluded "$(_ocx "$_gx" '/opt/probe/bin/exact.sh')"
  t_eq "O-35 ($_gn) ...and arguments take it out" confined "$(_ocx "$_gx" '/opt/probe/bin/exact.sh more')"
  t_eq "O-35 ($_gn) a name that only starts the same is not covered" confined "$(_ocx "$_gx" '/opt/probe/bin/route.shx new')"
  t_eq "O-35 ($_gn) a chain stays confined in Claude Code, so it counts confined" confined "$(_ocx "$_gx" '/opt/probe/bin/route.sh new x && ls')"
  t_eq "O-35 ($_gn) a substitution likewise" confined "$(_ocx "$_gx" '/opt/probe/bin/route.sh new $(id -u)')"
  t_eq "O-35 ($_gn) the retry flag still reads unconfined" unconfined "$(otrunc; printf '%s' '{"tool_name":"Bash","tool_input":{"command":"/opt/probe/bin/route.sh new x","dangerouslyDisableSandbox":true}}' | (cd "$T_ROOT" && CLAUDE_CONFIG_DIR="$CFG" $_gx) >/dev/null 2>&1; jq -r 'select(.g == "bash") | .c' "$OSINK" | tail -1)"
done
[ "$_ggnew" = 0 ] || rm -f "$_gg"
rm -f "$TMP/managed/harbor-confinement"; unset HARBOR_SCOPE_MANAGED_SETTINGS
ff_sealed
t_done
