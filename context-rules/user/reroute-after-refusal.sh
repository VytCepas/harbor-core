#!/usr/bin/env sh
# reroute-after-refusal.sh (harbor#1833) — a Write, Edit or Bash file write that carries the command the floor just refused (harbor/D-106).
#
# The guard-decision ledger keeps no command text: a refusal record carries `h`, 16 hex of sha256(salt ":" command),
# and `sk`, the same hash of "sid:<session id>" (bin/library-admission.sh floor_obs). So the join is by hash: the
# session's newest Bash block or deny within WINDOW seconds, against each line this call writes (and the whole text).
# A match means the refused command is being put into a file, which is how a refusal gets walked around. The note
# names the rule; it never quotes the command. Fail-open: any doubt prints nothing and exits 0.
set -u
WINDOW=300   # seconds; the harbor#309 join counts the very next call, and a reroute is written within minutes
MAXL=400   # lines hashed per call; a bigger write is judged on its first MAXL lines
OWN=5   # seconds: a Bash record this fresh is this call's own, which the guards beside this hook write while it runs (harbor#1934)
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
command -v jq >/dev/null 2>&1 || exit 0
hl_init
P="$HL_P"; TOOL="${HL_TOOL:-}"
CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
SF="$CFG/.helm-obs-salt"; { [ -f "$SF" ] && [ ! -L "$SF" ]; } || exit 0
SALT=''; { IFS= read -r SALT < "$SF"; } 2>/dev/null || :
case "$SALT" in ''|*[!0-9abcdef]*) exit 0 ;; esac
[ "${#SALT}" -eq 32 ] || exit 0
HOST=unknown-host
if [ -f "$CFG/.helm-obs-host" ] && [ ! -L "$CFG/.helm-obs-host" ]; then
  _h=''; { IFS= read -r _h < "$CFG/.helm-obs-host"; } 2>/dev/null || :
  case "$_h" in ''|*[!A-Za-z0-9_-]*) ;; *) HOST="$_h" ;; esac
fi
LEDGER="$CFG/MEMORY/OBSERVABILITY/$HOST/guard-decisions.jsonl"
[ -f "$LEDGER" ] || exit 0
if [ "${HARBOR_CONTEXT_FIELDS:-}" = 1 ]; then SID="${HARBOR_CONTEXT_SID:-}"; else SID="$(printf '%s' "$P" | jq -r '.session_id // ""' 2>/dev/null)" || exit 0; fi
case "$SID" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac

SHA=''
for _c in /sbin/sha256sum /usr/bin/sha256sum /bin/sha256sum /usr/local/bin/sha256sum /opt/homebrew/bin/sha256sum; do
  [ -x "$_c" ] && { SHA="$_c"; break; }
done
[ -n "$SHA" ] || { [ -x /usr/bin/shasum ] && SHA='/usr/bin/shasum -a 256'; }
[ -n "$SHA" ] || exit 0
# the floor's digest: "<salt>:" then the subject's first 512 characters, as library-admission.sh floor_obs_digest builds it
subject() { printf '%s:' "$SALT"; printf '%.512s' "$1"; }
hash_file() { subject "$2" > "$W/$1"; }

SK="$(subject "sid:$SID" | $SHA 2>/dev/null)" || exit 0
SK="$(printf '%.16s' "$SK")"
# Most sessions carry no refusal, and this answers it before the jq and the hashing of the text.
RECS="$(tail -n 2000 "$LEDGER" 2>/dev/null | grep -F "\"sk\":\"$SK\"")" || exit 0
case "$RECS" in *'"d":"block"'*|*'"d":"deny"'*) ;; *) exit 0 ;; esac
W="$(mktemp -d "${TMPDIR:-/tmp}/reroute.XXXXXX")" || exit 0
trap 'rm -rf "$W"' EXIT INT TERM
# the session's newest Bash record: it must be a refusal no older than WINDOW (Write and Edit records between are this call's own, and so is a
# Bash call's record that is no refusal and younger than OWN)
[ "$TOOL" = Bash ] || OWN=0
REC="$(printf '%s\n' "$RECS" | jq -c --arg sk "$SK" --argjson own "$OWN" 'select(.sk == $sk and .t == "Bash")
  | select($own == 0 or .d == "block" or .d == "deny" or ((try (.ts | fromdateiso8601) catch 0) < now - $own))' 2>/dev/null | tail -n 1)"
[ -n "$REC" ] || exit 0
_t=''; _d=''; _rh=''; _rule=''; _age=-1   # a record jq cannot read (no clock: ts "") leaves them so, and the gates below exit 0
eval "$(printf '%s' "$REC" | jq -r --argjson w "$WINDOW" '
  @sh "_t=\(.t // "") _d=\(.d // "") _rh=\(.h // "") _rule=\((.g // "?") + ":" + (.r // "?")) _age=\(now - ((.ts // "1970-01-01T00:00:00Z") | fromdateiso8601) | floor)"' 2>/dev/null)" || exit 0
[ "$_t" = Bash ] || exit 0
case "$_d" in block|deny) ;; *) exit 0 ;; esac
case "$_rh" in -|'') exit 0 ;; esac
[ "$_age" -ge 0 ] && [ "$_age" -le "$WINDOW" ] || exit 0

# what this call writes: Write's content, Edit's new_string, every MultiEdit new_string, a Bash call's text for each file it names
if [ "$TOOL" = Bash ]; then
  hl_writes "$W" > "$W/paths" || exit 0
  while IFS="$(printf '\t')" read -r _n _p; do [ ! -f "$HL_WD/$_n" ] || cat "$HL_WD/$_n"; done < "$W/paths" > "$W/body"
else
  printf '%s' "$P" | jq -r '.tool_input | [.content?, .new_string?, (.edits[]?.new_string)] | map(select(type == "string")) | join("\n")' \
    > "$W/body" 2>/dev/null || exit 0
fi
[ -s "$W/body" ] || exit 0
_n=0; set --
hash_file all "$(cat "$W/body")"; set -- "$W/all"
while IFS= read -r _l || [ -n "$_l" ]; do
  # a line as the shell would hold it: surrounding blanks off, a leading `$ ` prompt off
  _l="${_l#"${_l%%[![:space:]]*}"}"; _l="${_l%"${_l##*[![:space:]]}"}"; case "$_l" in '$ '*) _l="${_l#'$ '}" ;; esac
  [ -n "$_l" ] || continue
  _n=$((_n + 1)); [ "$_n" -le "$MAXL" ] || break
  hash_file "l$_n" "$_l"; set -- "$@" "$W/l$_n"
done < "$W/body"
$SHA "$@" 2>/dev/null | cut -c1-16 | grep -qxF "$_rh" || exit 0
cat <<NOTE
This ${TOOL:-call} writes into a file the very command the floor refused in this session ${_age}s ago ($_rule).
A refused command run from a file is the same act by another route, and the refusal stands for it: report the rule
id, or hand the operator the command to run as "! <command>" if the refusal is wrong.
NOTE
