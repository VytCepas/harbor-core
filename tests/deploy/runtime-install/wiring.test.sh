#!/usr/bin/env sh
# deploy-runtime-install.sh (harbor#59), part of runtime-install.test.sh split for CI time (harbor#1706): the install
# manifest, the installed dispatcher and ci-runners, the other hooks each install wires, the jq message and the refresh knob.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/deploy/runtime-install/fixture.sh"   # TOOL SRCB T ri copy_data copy_hooks

t_section "the install manifest (install standard §3): a row per file it wrote, SUITE paths included"
MI="$T/mf"; mkdir -p "$MI/bin"; printf '{}\n' > "$MI/settings.json"
ri --dir "$MI" >/dev/null 2>&1
t_eq "a dry run writes no manifest" no "$([ -e "$MI/.harbor-manifest" ] && echo yes || echo no)"
printf '#!/bin/sh\n# an opted-in B6\n' > "$MI/bin/admission-integrity.sh"
ri --apply --dir "$MI" >/dev/null 2>&1
_h="$(git -C "$T_ROOT" rev-parse HEAD)"
mrow() { grep " $1 " "$MI/.harbor-manifest" 2>/dev/null | awk '{print $1, $2, $4, $5}'; }
t_eq "every FILES entry is a row" "$(sed -n 's/^FILES="\(.*\)"/\1/p' "$TOOL" | wc -w | tr -d ' ')" \
  "$(for f in $(sed -n 's/^FILES="\(.*\)"/\1/p' "$TOOL"); do grep -c " bin/$f runtime-install " "$MI/.harbor-manifest"; done | awk '{ s += $1 } END { print s }')"
t_eq "the suite is recorded where it was installed, bin/recover-test.sh" "$(git hash-object "$MI/bin/recover-test.sh") 100755 runtime-install $_h" "$(mrow bin/recover-test.sh)"
t_eq "...and its harness at lib/core.sh, 100644" "$(git hash-object "$MI/lib/core.sh") 100644 runtime-install $_h" "$(mrow lib/core.sh)"
t_eq "an installed B6 it refreshed is a row" runtime-install "$(mrow bin/admission-integrity.sh | awk '{print $3}')"
t_eq "the generated suite payload file is not a row: no repo file is its source" "" "$(mrow bin/.helm-suite-payloads)"
MN="$T/mf-nob6"; mkdir -p "$MN"; printf '{}\n' > "$MN/settings.json"; ri --apply --dir "$MN" >/dev/null 2>&1
t_eq "a B6 it did not install has no row" 0 "$(grep -c ' bin/admission-integrity.sh ' "$MN/.harbor-manifest")"

t_section "a manifest row whose file is gone is pruned by the next install (harbor#1437)"
# bin/CHECKS.md moved to bin/docs/reference/checks.md and its row stayed in the live manifest, where nothing read it back.
printf '%s 100644 bin/CHECKS.md runtime-install %s\n' "$(printf x | git hash-object --stdin)" "$_h" >> "$MI/.harbor-manifest"
printf '%s 100644 bin/gone/with space.md runtime-install %s\n' "$(printf y | git hash-object --stdin)" "$_h" >> "$MI/.harbor-manifest"
printf '%s 100644 bin/theirs.md some-other-installer %s\n' "$(printf z | git hash-object --stdin)" "$_h" >> "$MI/.harbor-manifest"
t_eq "control: the dangling rows are in the manifest" 3 "$(grep -c -e ' bin/CHECKS.md ' -e ' bin/gone/with space.md ' -e ' bin/theirs.md ' "$MI/.harbor-manifest")"
ri --dir "$MI" >/dev/null 2>&1
t_eq "a dry run prunes nothing" 3 "$(grep -c -e ' bin/CHECKS.md ' -e ' bin/gone/with space.md ' -e ' bin/theirs.md ' "$MI/.harbor-manifest")"
ri --apply --dir "$MI" >/dev/null 2>&1
t_eq "the runtime-install rows with no file are gone" 0 "$(grep -c -e ' bin/CHECKS.md ' -e ' bin/gone/with space.md ' "$MI/.harbor-manifest")"
t_eq "another installer's row is not this one's to prune" 1 "$(grep -c ' bin/theirs.md ' "$MI/.harbor-manifest")"
t_eq "a row whose file exists stays" "$(git hash-object "$MI/bin/recover-test.sh") 100755 runtime-install $_h" "$(mrow bin/recover-test.sh)"

t_section "the installed dispatcher follows with the installed bus: the loop guard's cause reaches it (harbor#1044 r2 #3)"
# runtime-install alone must ship a bus that passes HARBOR_EVENT_CAUSE on; the dispatcher refuses (4) beside one that does not.
t_eq "event-bus.sh is installed beside event-dispatch.sh, the repo's bytes" yes \
  "$(cmp -s "$T_ROOT/bin/event-bus.sh" "$MI/bin/event-bus.sh" && echo yes || echo no)"
# env -u CLAUDECODE: the dispatcher refuses to follow inside a Claude session (r3 #1), and this suite may run in one.
_rc=0; env -u CLAUDECODE HARBOR_EVENT_DIR="$T/mf-bus" HARBOR_SCOPE_CACHE_DIR="$T/mf-cache" CLAUDE_CONFIG_DIR="$MI" sh "$MI/bin/event-dispatch.sh" dispatch --once >/dev/null 2>&1 || _rc=$?
t_eq "the installed dispatcher's dispatch --once exits 0 beside it" 0 "$_rc"
t_section "the installed dispatcher judges its presets by the register and presets installed with it (harbor#1044 r3 #5)"
for _f in docs/reference/checks.md event-rules.tsv; do
  t_eq "bin/$_f is installed with a manifest row" 1 "$(grep -c " bin/$_f runtime-install " "$MI/.harbor-manifest")"
done
for _p in event.alerting event.fleet-snapshot; do
  _rc=0; env -u CLAUDECODE HARBOR_EVENT_DIR="$T/mf-bus" HARBOR_SCOPE_CACHE_DIR="$T/mf-cache" CLAUDE_CONFIG_DIR="$MI" HOME="$T/mf-home" \
    sh "$MI/bin/event-dispatch.sh" on --preset "$_p" >/dev/null 2>&1 || _rc=$?
  t_eq "$_p: on --preset exits 0 with no checkout in reach (HOME has no ~/port/harbor)" 0 "$_rc"
done
t_hasnt "...and neither is refused on load" "$(env -u CLAUDECODE HARBOR_EVENT_DIR="$T/mf-bus" CLAUDE_CONFIG_DIR="$MI" HOME="$T/mf-home" sh "$MI/bin/event-dispatch.sh" on --list 2>/dev/null)" "REFUSED"

t_section "the installed ci-runners.sh reads the billing phrase from its installed sibling (harbor#1091)"
# #1091 moved the phrase into ci-lost-job.sh and did not install it: the live tick warned and re-ran nothing.
t_eq "installed ci-lost-job.sh prints the billing pattern" yes \
  "$([ -n "$(sh "$MI/bin/ci-lost-job.sh" --billing-pattern 2>/dev/null)" ] && echo yes || echo no)"
t_section "the installed ci-runners.sh runs from its installed dir: it sources its four sibling libs (harbor#1060 split)"
# a sibling left out of FILES is the #1091 bug again: sourcing fails and every verb dies. list reads the fleet lib, tick the other three.
RX="$T/rx"; mkdir -p "$RX/cache" "$RX/cfg"; printf '[]\n' > "$RX/cache/fleet-snapshot.json"
printf '#!/bin/sh\nexit 1\n' > "$RX/gh"; printf '#!/bin/sh\nexit 0\n' > "$RX/docker"; chmod +x "$RX/gh" "$RX/docker"   # gh answers nothing, docker an empty list
rxrun() { HARBOR_TEST_GH="$RX/gh" HARBOR_CI_DOCKER="$RX/docker" HARBOR_SCOPE_CACHE_DIR="$RX/cache" CLAUDE_CONFIG_DIR="$RX/cfg" HARBOR_CI_EVENTS_DIR="$RX/ev" \
            sh "$MI/bin/ci-runners.sh" "$@" 2>&1; }
t_eq "installed ci-runners list --json answers (fleet lib)" harbor "$(rxrun list --json | jq -r '.[0].repo')"
t_eq "installed ci-runners tick runs to the end (provision, github and watch libs)" 0 "$(rxrun tick >/dev/null; echo $?)"
t_eq "...and wrote its drift cache" yes "$([ -s "$RX/cache/ci-runners.json" ] && echo yes || echo no)"

t_section "harbor#1257: session-title.sh is wired at UserPromptSubmit and SessionStart, once, and its sentinel stops the wiring"
_stn() { jq -r --arg e "$2" '[.hooks[$e][]?.hooks[]?.command // empty | select(contains("session-title.sh"))] | length' "$1/settings.json"; }
ST="$T/st-on"; mkdir -p "$ST"; printf '{}' > "$ST/settings.json"; ri --apply --dir "$ST" >/dev/null 2>&1; ri --apply --dir "$ST" >/dev/null 2>&1
t_eq "two installs wire exactly one UserPromptSubmit entry" 1 "$(_stn "$ST" UserPromptSubmit)"
t_eq "...and exactly one SessionStart entry" 1 "$(_stn "$ST" SessionStart)"
t_eq "...and ship the hook" yes "$([ -f "$ST/bin/session-title.sh" ] && echo yes || echo no)"
STO="$T/st-off"; mkdir -p "$STO"; printf '{}' > "$STO/settings.json"; : > "$STO/session-title.off"; ri --apply --dir "$STO" >/dev/null 2>&1
t_eq "session-title.off in the config dir: not wired at UserPromptSubmit" 0 "$(_stn "$STO" UserPromptSubmit)"
t_eq "...nor at SessionStart" 0 "$(_stn "$STO" SessionStart)"

t_section "harbor#1298: access-confinement.sh is wired at PreToolUse(Bash), once, and its sentinel stops the wiring"
_acn() { jq -r '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?.command // empty | select(contains("access-confinement.sh"))] | length' "$1/settings.json"; }
AC="$T/ac-on"; mkdir -p "$AC"; printf '{}' > "$AC/settings.json"; ri --apply --dir "$AC" >/dev/null 2>&1; ri --apply --dir "$AC" >/dev/null 2>&1
t_eq "two installs wire exactly one PreToolUse(Bash) entry" 1 "$(_acn "$AC")"
t_eq "...and ship the hook" yes "$([ -f "$AC/bin/access-confinement.sh" ] && echo yes || echo no)"
ACO="$T/ac-off"; mkdir -p "$ACO"; printf '{}' > "$ACO/settings.json"; : > "$ACO/access-confinement.off"; ri --apply --dir "$ACO" >/dev/null 2>&1
t_eq "access-confinement.off in the config dir: not wired" 0 "$(_acn "$ACO")"

t_section "harbor#1272: the engines' wiring is rendered by deploy-hooks.sh from their manifests"
_tnn() { jq -r '[.hooks.Stop[]?.hooks[]?.command // empty | select(contains("ticket-note.sh"))] | length' "$1/settings.json"; }
_nbind="$(grep -l '^installer	runtime-install$' "$T_ROOT"/hooks/*/manifest.tsv | xargs cat | grep -c '^wire	')"  # this installer's only
HK="$T/hk"; mkdir -p "$HK"; printf '{}' > "$HK/settings.json"; ri --apply --dir "$HK" >/dev/null 2>&1
t_eq "an install records every binding it wired" "$_nbind" "$(wc -l < "$HK/.harbor-hooks-wired" 2>/dev/null | tr -d ' ')"
( jq '.hooks.Stop |= map(select([.hooks[]?.command] | any(contains("ticket-note.sh")) | not))' "$HK/settings.json" > "$HK/s" && mv "$HK/s" "$HK/settings.json" )  # a subshell: jq hashed here would answer the no-jq control below
t_eq "CONTROL: ticket-note's entry was taken out by hand" 0 "$(_tnn "$HK")"
t_has "the dry run says it stays out, and how to bring it back" "$(ri --dir "$HK" 2>&1)" "ticket-note.sh NOT wired: it was removed from settings.json by hand"
ri --apply --dir "$HK" >/dev/null 2>&1
t_eq "...and the next install leaves it out (harbor#362, for every engine)" 0 "$(_tnn "$HK")"
HD="$T/hk-dup"; mkdir -p "$HD"; printf '{}' > "$HD/settings.json"; ri --apply --dir "$HD" >/dev/null 2>&1
( jq --arg c "/bin/sh $HOME/.local/bin/ticket-note.sh" '.hooks.Stop += [{matcher: "", hooks: [{type: "command", command: $c}]}]' "$HD/settings.json" > "$HD/s" && mv "$HD/s" "$HD/settings.json" )
t_eq "CONTROL: a second ticket-note entry, at another path" 2 "$(_tnn "$HD")"
ri --apply --dir "$HD" >/dev/null 2>&1
t_eq "an install re-renders it to the one entry the manifest wants" 1 "$(_tnn "$HD")"
t_eq "...which runs the copy in this config dir" "/bin/sh $HD/bin/ticket-note.sh" "$(jq -r '[.hooks.Stop[]?.hooks[]?.command | select(contains("ticket-note.sh"))][0]' "$HD/settings.json")"
CM="$T/hk-bad-src"; mkdir -p "$CM/bin" "$CM/tests/deploy/restore" "$CM/tests/lib"
cp "$T_ROOT"/bin/*.sh "$T_ROOT"/bin/*.awk "$T_ROOT"/bin/*.py "$T_ROOT"/bin/*.ts "$T_ROOT"/bin/*.mjs "$T_ROOT"/bin/secret "$CM/bin/"; cp "$T_ROOT/tests/deploy/restore/recover.test.sh" "$CM/tests/deploy/restore/"
cp "$T_ROOT/tests/lib/core.sh" "$CM/tests/lib/"; copy_data "$CM"; copy_hooks "$CM"
printf 'bogus\tkey\n' >> "$CM/hooks/ticket-note/manifest.tsv"
HB="$T/hk-bad"; mkdir -p "$HB"; printf '{}' > "$HB/settings.json"
_hbo="$(env -u CLAUDE_CONFIG_DIR sh "$CM/bin/deploy-runtime-install.sh" --dir "$HB" 2>&1)"; _hbr=$?
t_eq "a manifest that does not render refuses the dry run" 1 "$_hbr"
t_has "...naming the manifest's defect" "$_hbo" "do not render: hooks/ticket-note/manifest.tsv"
env -u CLAUDE_CONFIG_DIR sh "$CM/bin/deploy-runtime-install.sh" --apply --dir "$HB" >/dev/null 2>&1
t_eq "...and --apply writes nothing to settings.json" '{}' "$(cat "$HB/settings.json")"

t_section "a missing jq names the package manager of THIS OS (harbor#618)"
. "$T_ROOT/tests/lib/linux-sim.sh"; NJ="$T/nojq-path"; linux_path "$NJ" jq uname apt-get brew
NJD="$T/nojq-dir"; mkdir -p "$NJD/.claude"; printf '{}' > "$NJD/.claude/settings.json"
nj_run() { # <uname answer> <manager stub|-> -> the run's combined output with no jq on PATH
  _p="$T/nj-$1-$2"; rm -rf "$_p"; mkdir -p "$_p"
  printf '#!/bin/sh\necho %s\n' "$1" > "$_p/uname"; chmod +x "$_p/uname"
  [ "$2" = - ] || { printf '#!/bin/sh\nexit 0\n' > "$_p/$2"; chmod +x "$_p/$2"; }
  env -u CLAUDE_CONFIG_DIR PATH="$_p:$NJ" sh "$TOOL" --dir "$NJD/.claude" 2>&1
}
# A fresh shell: this one ran jq above, and its command hash would answer from the old PATH.
t_eq "control: the stripped PATH has no jq" "" "$(env PATH="$NJ" sh -c 'command -v jq')"
t_has "Linux with apt-get: the FAIL says jq is missing" "$(nj_run Linux apt-get)" "  FAIL: jq is required, and is not on PATH"
t_has "Linux with apt-get: the fix is apt-get" "$(nj_run Linux apt-get)" "  fix: sudo apt-get install -y jq"
t_has "Linux with dnf: the fix is dnf" "$(nj_run Linux dnf)" "  fix: sudo dnf install -y jq"
t_hasnt "Linux: the fix never says brew" "$(nj_run Linux apt-get)" "brew"
t_has "macOS: the fix is brew" "$(nj_run Darwin -)" "  fix: brew install jq"

t_section "HARBOR_STATUS_LINE_REFRESH: whole seconds from 1, or the install refuses before it writes (harbor#1633)"
for _v in abc 0 -5 2.5 030; do
  RD="$T/refresh-$_v"; mkdir -p "$RD"; printf '{"permissions":{"deny":[]}}\n' > "$RD/settings.json"
  _rc=0; _o="$(HARBOR_STATUS_LINE_REFRESH="$_v" ri --dir "$RD" --apply 2>&1)" || _rc=$?
  t_eq "'$_v' is refused" 1 "$_rc"
  t_has "...naming the variable and its value" "$_o" "HARBOR_STATUS_LINE_REFRESH is '$_v'"
  t_eq "...and settings.json is untouched" '{"permissions":{"deny":[]}}' "$(cat "$RD/settings.json")"
done
RD="$T/refresh-45"; mkdir -p "$RD"; printf '{"permissions":{"deny":[]}}\n' > "$RD/settings.json"
HARBOR_STATUS_LINE_REFRESH=45 ri --dir "$RD" --apply >/dev/null 2>&1
t_eq "a whole number is written as the refreshInterval" 45 "$(jq -r '.statusLine.refreshInterval' "$RD/settings.json")"

t_section "the work-log repo's pre-push gate is installed from worklog/pre-push, not by hand"
GL="$T/glbin"; mkdir -p "$GL"; printf '#!/bin/sh\nexit 0\n' > "$GL/gitleaks"; chmod +x "$GL/gitleaks"
wl() { PATH="$GL:$PATH" ri "$@"; }
WD="$T/wl"; mkdir -p "$WD"; printf '{}' > "$WD/settings.json"; git init -q "$WD/MEMORY"; WH="$WD/MEMORY/.git/hooks/pre-push"
t_has "the dry run names the hook as new" "$(wl --dir "$WD" 2>&1)" "work-log pre-push: $WH (new)"
t_eq "...and writes nothing" no "$([ -e "$WH" ] && echo yes || echo no)"
_wlo="$(wl --dir "$WD" --apply 2>&1)"
t_exit "apply installs worklog/pre-push byte for byte" 0 cmp -s "$T_ROOT/worklog/pre-push" "$WH"
t_eq "...executable" yes "$([ -x "$WH" ] && echo yes || echo no)"
t_has "...and says where" "$_wlo" "ok: work-log pre-push: worklog/pre-push installed at $WH"
t_has "the next dry run finds it current" "$(wl --dir "$WD" 2>&1)" "ok: work-log pre-push: $WH is current"
printf '#!/bin/sh\nexit 0\n' > "$WH"; wl --dir "$WD" --apply >/dev/null 2>&1
t_exit "a stale hook is replaced" 0 cmp -s "$T_ROOT/worklog/pre-push" "$WH"
t_eq "...and its old bytes are in this run's backup" 1 "$(find "$WD/backups/runtime-install" -path '*MEMORY/.git/hooks/pre-push' -exec grep -l '^exit 0$' {} + 2>/dev/null | wc -l | tr -d ' ')"
ND="$T/wl-none"; mkdir -p "$ND"; printf '{}' > "$ND/settings.json"
t_has "no MEMORY repo: skipped, and said so" "$(wl --dir "$ND" --apply 2>&1)" "work-log pre-push: no work-log repo at"
HD="$T/wl-hp"; mkdir -p "$HD"; printf '{}' > "$HD/settings.json"; git init -q "$HD/MEMORY"; git -C "$HD/MEMORY" config core.hooksPath "$T/shared-hooks"
t_has "a core.hooksPath: skipped, and said so" "$(wl --dir "$HD" --apply 2>&1)" "sets core.hooksPath"
t_eq "...writing neither hooks dir" "no no" "$([ -e "$HD/MEMORY/.git/hooks/pre-push" ] && echo yes || echo no) $([ -e "$T/shared-hooks/pre-push" ] && echo yes || echo no)"
# No gitleaks: its own directory is shadowed by one holding everything else there.
NG="$T/nogl"; mkdir -p "$NG"; _gd=''; _gl="$(command -v gitleaks 2>/dev/null || :)"
if [ -n "$_gl" ]; then _gd="$(dirname "$_gl")"; for _f in "$_gd"/*; do [ "${_f##*/}" = gitleaks ] || ln -s "$_f" "$NG/${_f##*/}"; done; fi
_np="$(printf '%s' "$PATH" | tr ':' '\n' | awk -v d="$_gd" -v n="$NG" '$0 == d { print n; next } { print }' | paste -sd: -)"
GD="$T/wl-nogl"; mkdir -p "$GD"; printf '{}' > "$GD/settings.json"; git init -q "$GD/MEMORY"
t_has "no gitleaks: skipped, since the fail-closed hook would block every push" "$(PATH="$_np" ri --dir "$GD" --apply 2>&1)" "gitleaks is not on PATH"
t_eq "...and nothing installed" no "$([ -e "$GD/MEMORY/.git/hooks/pre-push" ] && echo yes || echo no)"
t_done
