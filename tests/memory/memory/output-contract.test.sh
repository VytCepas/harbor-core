#!/usr/bin/env sh
# memory.sh's output follows contracts/logging.md (harbor#771): stdout is the answer and only that; every status line
# is log-lib's, on stderr; a clean search logs nothing; a refusal is FAIL, its fix, the summary. The store is a
# fixture and the engine is never reached (HARBOR_MEMORY_BUN names a runtime that is not there).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/memory.sh"
S="$T_TMP/store"; mkdir -p "$S"; printf '# alpha\nfindme here\n' > "$S/alpha.md"; printf '# beta\n' > "$S/beta.md"
NOBUN="$T_TMP/no-bun"
run() { env HARBOR_MEMORY_BUN="$NOBUN" sh "$TOOL" "$@" >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?"; }
OUT() { cat "$T_TMP/out"; }; ERR() { cat "$T_TMP/err"; }
after_fail() { awk '/^  FAIL:/ { f = 1; next } f { print; exit }' "$T_TMP/err"; }

t_section "a search that answers: the results on stdout, an empty stderr"
t_eq "exit 0" "exit 0" "$(run --root "$S" findme)"
t_has "the hit is data" "$(OUT)" "alpha.md"
t_has "the tier line is the answer's" "$(OUT)" "memory: 1 result(s), tier grep"
t_eq "nothing is logged" "" "$(ERR)"
t_eq "a miss is still a clean answer" "exit 0" "$(run --root "$S" zznothingzz)"
t_eq "...with nothing logged" "" "$(ERR)"

t_section "a verb that needs the runtime: FAIL, its fix, the summary, exit 2"
t_eq "graph without bun exits 2" "exit 2" "$(run --root "$S" graph alpha)"
t_eq "stdout is empty" "" "$(OUT)"
t_has "the FAIL names the verb" "$(ERR)" '  FAIL: `graph` needs bun, which is not installed'
t_has "the next line is its fix" "$(after_fail)" "  fix: memory <terms>"
t_eq "the summary ends it" "memory: 0 ok, 1 failed, 0 warnings" "$(ERR | tail -1)"

t_section "a bad flag value is a usage error with the same shape"
t_eq "a non-numeric --limit exits 2" "exit 2" "$(run --root "$S" --limit abc findme)"
t_has "the FAIL names it" "$(ERR)" "  FAIL: --limit expects a non-negative integer, got abc"
t_has "and has a fix" "$(after_fail)" "  fix: memory --limit 10 <terms>"
t_eq "the summary ends it" "memory: 0 ok, 1 failed, 0 warnings" "$(ERR | tail -1)"
t_eq "--root with no directory exits 2" "exit 2" "$(run --root)"
t_has "and says so" "$(ERR)" "  FAIL: --root needs a directory"

t_section "no store is an empty answer (exit 0), said as a WARN with its fix"
t_eq "exit 0" "exit 0" "$(run --root "$T_TMP/none" findme)"
t_eq "stdout is empty" "" "$(OUT)"
t_has "the WARN names the path" "$(ERR)" "  WARN: no store at $T_TMP/none"
t_eq "the summary counts a warning" "memory: 0 ok, 0 failed, 1 warnings" "$(ERR | tail -1)"
t_section "one search, ten results, and how many more (harbor#1425)"
M="$T_TMP/many"; mkdir -p "$M"; for i in 01 02 03 04 05 06 07 08 09 10 11 12 13; do printf 'consent mode %s\n' "$i" > "$M/n$i.md"; done
for _rung in grep bm25; do
  _bun=/nonexistent/bun; [ "$_rung" = grep ] || _bun="$(command -v bun || :)"
  [ -n "$_bun" ] || { echo "  SKIP: no bun on this machine, so the bm25 tier is not judged"; continue; }
  _o="$(HARBOR_MEMORY_BUN="$_bun" sh "$T_ROOT/bin/harbor" memory --root "$M" consent mode 2>&1)"
  t_eq "$_rung: the last line says how many more" "memory: 10 result(s), tier $_rung; 3 more (--limit 0 = all)" "$(printf '%s\n' "$_o" | tail -1)"
  t_eq "$_rung: --limit 0 is all" "memory: 13 result(s), tier $_rung" "$(HARBOR_MEMORY_BUN="$_bun" sh "$T_ROOT/bin/harbor" memory --root "$M" --limit 0 consent mode 2>&1 | tail -1)"
  t_eq "$_rung: --json keeps every hit" "13 0" "$(HARBOR_MEMORY_BUN="$_bun" sh "$T_ROOT/bin/harbor" memory --root "$M" --json consent mode 2>/dev/null | jq -r '"\(.count) \(.more)"')"
done
t_section "harbor memory asks Fleet where Fleet reads this store, and says so where it cannot (harbor#1425)"
FB="$T_TMP/fleet-cli"; FY="$T_TMP/f.yaml"; H1="$T_TMP/h1"; S="$H1/cfg/MEMORY"
mkdir -p "$S"; printf 'consent here\n' > "$S/own.md"; ln -s "$S" "$T_TMP/alias"
fleet_is() { printf '#!/bin/sh\n%s\n' "$1" > "$FB"; chmod +x "$FB"; }
echoes() { fleet_is 'case " $* " in *" --json "*) echo "[{\"file\":{\"project\":\"p\",\"path\":\"/x/a.md\",\"name\":\"a\",\"description\":null,\"body\":\"long\"},\"line_number\":2,\"line\":\"hit\",\"score\":1.5,\"matched\":1,\"total_notes\":4}]" ;; *) echo "fleet: $*" ;; esac'; }
lists() { printf 'fleet: []\nmemory_sources:\n%s\nroot: /x\n' "$1" > "$FY"; }
via() { env HOME="$H1" CLAUDE_CONFIG_DIR="$H1/cfg" HARBOR_MEMORY_BUN=/nonexistent/bun HARBOR_SCOPE_FLEET_CONTROLLER_BIN="$FB" HARBOR_SCOPE_FLEET_FILE="$FY" sh "$T_ROOT/bin/harbor" memory "$@" 2>&1; }
plain() { env HOME="$H1" CLAUDE_CONFIG_DIR="$H1/cfg" HARBOR_MEMORY_BUN=/nonexistent/bun HARBOR_SCOPE_FLEET_CONTROLLER_BIN="$FB" HARBOR_SCOPE_FLEET_FILE="$FY" sh "$T_ROOT/bin/memory.sh" "$@" 2>&1; }
OWN="memory: 1 result(s), tier grep"; echoes; lists "  - $S"
t_eq "the words are Fleet's to answer, ten notes" "fleet: memory --fleet $FY --limit 10 -- consent mode" "$(via consent mode)"
t_eq "...a limit is passed on" "fleet: memory --fleet $FY --limit 3 -- consent" "$(via --limit=3 consent)"
t_eq "...every word is a word, a subcommand's name too" "fleet: memory --fleet $FY --limit 10 -- graph theory" "$(via graph theory)"
t_eq "...a word like a flag goes after --" "fleet: memory --fleet $FY --limit 10 -- --nope" "$(via -- --nope)"
t_eq "--json is this tool's one shape, and no note's body" '["fleet","consent",1,3,"/x/a.md","p",false]' \
  "$(via --json consent | jq -c '[.tier, .query, .count, .more, .results[0].path, .results[0].project, (.results[0] | has("body"))]')"
lists "  - \"$T_TMP/alias\"  # by another path"
t_has "the store named through a link counts" "$(via consent)" "fleet: memory"
for _l in "  - $T_TMP/elsewhere" "  []"; do lists "$_l"; _o="$(via consent)"
  t_has "a Fleet that does not list this store is not asked: [${_l#"${_l%%[![:space:]]*}"}]" "$_o" "$OWN"; t_has "...and it is said" "$_o" "does not list"; done
lists "  - $S"; fleet_is 'echo half; exit 3'; _o="$(via consent)"
t_has "a Fleet that fails is said" "$_o" "Fleet failed (exit 3): only this store is searched"
t_has "...this store answers" "$_o" "$OWN"; t_hasnt "...and its half answer is not shown" "$_o" "half"
fleet_is 'echo nonsense'; t_has "unreadable JSON is said" "$(via --json consent)" "Fleet's JSON could not be read"
mkdir -p "$T_TMP/slp"; RS="$(command -v sleep)"; printf '#!/bin/sh\n[ "$1" != 30 ] || set -- 1\nexec "%s" "$@"\n' "$RS" > "$T_TMP/slp/sleep"; chmod +x "$T_TMP/slp/sleep"
fleet_is 'sleep 5; echo late'; _p="$PATH"; PATH="$T_TMP/slp:$PATH"; _o="$(via consent)"; PATH="$_p"
t_has "a Fleet that hangs is cut at 30 s" "$_o" "did not answer in 30 s"; t_has "...and this store answers" "$_o" "$OWN"
echoes; rm -f "$FB"; _o="$(via consent)"; t_has "no Fleet: this store answers" "$_o" "$OWN"; t_hasnt "...without a word about Fleet" "$_o" "Fleet"
echoes; lists "  - $M"   # Fleet reads it too: only the caller's naming it keeps the search here
t_has "a named store stays this tool's" "$(via --root "$M" consent)" "3 more"
t_has "...in the = form" "$(via --root="$M" consent)" "3 more"
t_has "...and from the environment" "$(HARBOR_MEMORY_ROOT="$M" via consent)" "3 more"
lists "  - $S"
t_has "the plain command never asks Fleet" "$(plain consent)" "$OWN"
t_exit "an unknown flag is a usage error" 2 via --nope consent
t_exit "no words is a usage error" 2 via
t_has "--help is help" "$(via --help)" "on-demand L0 memory retrieval"

t_done
