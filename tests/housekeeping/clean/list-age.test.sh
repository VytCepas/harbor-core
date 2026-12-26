#!/usr/bin/env sh
# harbor-clean and the fleet's project list (harbor#1425): a list over an hour old adds no repo to the sweep.
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/housekeeping-clean.sh"
H="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)/box"; CFG="$H/.claude"; mkdir -p "$CFG/cache"
export HARBOR_HOUSEKEEPING_CLEAN_SCRATCH="$T_TMP/scratch" HARBOR_SCOPE_CACHE_DIR="$CFG/cache" HARBOR_HOUSEKEEPING_CLEAN_GH=none
mkdir -p "$T_TMP/scratch"
run() { HARBOR_HOUSEKEEPING_CLEAN_HOME="$H" CLAUDE_CONFIG_DIR="$CFG" sh "$TOOL" "$@" 2>&1; }

t_section "an old project list adds no repo to the sweep (harbor#1425)"
F="$T_TMP/elsewhere/listed"; mkdir -p "$F"; git init -q "$F"; git -C "$F" symbolic-ref HEAD refs/heads/main
gf() { git -C "$F" -c user.email=t@t -c user.name=t -c commit.gpgsign=false "$@"; }
printf 'v1\n' > "$F/f.txt"; gf add f.txt; gf commit -qm v1
git init -q --bare "$T_TMP/origin-listed.git"; gf remote add origin "$T_TMP/origin-listed.git"; gf push -q origin main; gf branch outside main
printf '[{"descriptor":{"name":"listed","path":"%s"}}]\n' "$F" > "$CFG/cache/fleet-snapshot.json"
HARBOR_SCOPE_FLEET_CONTROLLER_BIN=/nonexistent; export HARBOR_SCOPE_FLEET_CONTROLLER_BIN
t_has "control: a current list adds the repo" "$(run landed-branches)" "listed outside"
touch -t 202601010000 "$CFG/cache/fleet-snapshot.json"; _o="$(run landed-branches)"
t_hasnt "an old one adds nothing" "$_o" "listed outside"
t_has "...and says its age" "$_o" "days old"
unset HARBOR_SCOPE_FLEET_CONTROLLER_BIN; rm -f "$CFG/cache/fleet-snapshot.json"
_o="$(run landed-branches)"
t_has "with neither list nor Fleet it says what was swept" "$_o" "swept only the repos found on disk"
: > "$T_TMP/fleet.yaml"
t_has "a machine configured for Fleet says the list is missing" "$(HARBOR_SCOPE_FLEET_FILE="$T_TMP/fleet.yaml" run landed-branches)" "no current project list"
t_done
