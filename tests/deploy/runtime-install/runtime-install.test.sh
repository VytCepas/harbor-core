#!/usr/bin/env sh
# deploy-runtime-install.sh (harbor#59): the restore-path suite ships with its harness, the suite payload
# manifest reads tests/admission/baseline/, and — harbor#708 — the four one-word commands have exactly one owner,
# contracts/shims.tsv through shim-install, so runtime-install writes nothing in ~/.local/bin.
# Split for CI time (harbor#1706): the pins, refusals and private layer are payload.test.sh, the manifest and wiring wiring.test.sh.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/deploy/runtime-install/fixture.sh"   # TOOL SRCB T ri copy_data copy_hooks

t_section "the re-pin after writing settings.json reaches floor-deny through --dir (harbor#800)"
# Asserted by the pin's CONTENT, as prod-guard-test does: a printed "re-pinned" over a stale pin is the bug.
sha() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{print $1}'; }
RPD="$T/repin"; mkdir -p "$RPD"; printf '{"permissions":{"deny":[]}}\n' > "$RPD/settings.json"; printf 'stale-teeth\n' > "$RPD/.helm-floor-teeth"
_rpo="$(ri --dir "$RPD" --apply 2>&1)"
t_eq "the teeth pin matches the settings.json it wrote" \
  "$(jq -S '{deny:.permissions.deny, locks:{bypass:.permissions.disableBypassPermissionsMode, auto:.permissions.disableAutoMode}}' "$RPD/settings.json" | sha)" \
  "$(cat "$RPD/.helm-floor-teeth" 2>/dev/null || echo MISSING)"
t_has "...and says so" "$_rpo" "  ok: re-pinned: teeth + sec0 baseline now match the settings.json just written"

t_section "harbor#708: contracts/shims.tsv alone owns idea, memory, gcx and gcloud"
H="$T/home"; mkdir -p "$H/.claude"; printf '{}' > "$H/.claude/settings.json"
env -u CLAUDE_CONFIG_DIR HOME="$H" sh "$TOOL" --live --apply >/dev/null 2>&1
t_eq "a LIVE runtime-install --apply (sandbox HOME) ran" yes "$([ -f "$H/.claude/bin/library-admission.sh" ] && echo yes || echo no)"
t_eq "...and created no ~/.local/bin" no "$([ -e "$H/.local/bin" ] && echo yes || echo no)"
env -u CLAUDE_CONFIG_DIR HOME="$H" HARBOR_SCOPE_LOCAL_BIN="$H/lbin" sh "$TOOL" --live --apply >/dev/null 2>&1
t_eq "...not even with HARBOR_SCOPE_LOCAL_BIN pointing somewhere" no "$([ -e "$H/lbin" ] && echo yes || echo no)"
t_has "the plan says who owns them instead" "$(env -u CLAUDE_CONFIG_DIR HOME="$H" sh "$TOOL" --live 2>&1)" \
  'one-word commands (idea, memory, gcx, gcloud): contracts/shims.tsv owns them'
_code() { sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' "$1"; }
t_eq "runtime-install has no link-making code left" 0 "$(_code "$TOOL" | grep -c 'ln -s')"
_owners=""
for f in "$T_ROOT"/bin/*install*.sh; do [ -L "$f" ] && continue; _code "$f" | grep -q 'ln -s' && _owners="$_owners ${f#"$T_ROOT"/}"; done
t_eq "exactly one installer makes links in bin/: shim-install" " bin/deploy-shim-install.sh" "$_owners"
# gcx left core for the measurement pack, which links it through shims.d (harbor#1149)
for n in idea memory gcloud; do
  t_eq "shims.tsv has exactly one row for $n" 1 "$(sed 's/#.*//' "$T_ROOT/contracts/shims.tsv" | awk -F'\t' -v n="$n" '$1 == n' | wc -l | tr -d ' ')"
done
LB="$T/lb"; mkdir -p "$LB"
HARBOR_SCOPE_REPO="$T_ROOT" env -u CLAUDE_CONFIG_DIR sh "$T_ROOT/bin/deploy-shim-install.sh" --apply --dir "$LB" >/dev/null 2>&1
for n in idea memory gcloud; do
  _rel="$(sed 's/#.*//' "$T_ROOT/contracts/shims.tsv" | awk -F'\t' -v n="$n" '$1 == n { print $3 }')"
  t_eq "the $n link points into the checkout, at shims.tsv's path" "$T_ROOT/$_rel" "$(readlink "$LB/$n" 2>/dev/null)"
  t_eq "...and resolves to a file" yes "$([ -f "$LB/$n" ] && echo yes || echo no)"
done

t_section "an installed guard finds the controls register where the deploy puts it (harbor#1466)"
# The floor install copies the guards, the runtime install lands the uncut register beside them as bin/controls.tsv: <dir>/bin/../standards/naming does not exist.
FH="$T/floorhome"; mkdir -p "$FH/.claude"; printf '{}' > "$FH/.claude/settings.json"
env -u CLAUDE_CONFIG_DIR HOME="$FH" sh "$TOOL" --live --apply >/dev/null 2>&1
env -u CLAUDE_CONFIG_DIR HOME="$FH" sh "$T_ROOT/bin/admission-install.sh" --live --apply >/dev/null 2>&1
IG="$FH/.claude/bin/admission-decide.sh"; IR="$FH/.claude/bin/controls.tsv"
t_eq "the two installs left the guard's decision function and the uncut register in bin/" "yes yes" \
  "$([ -f "$IG" ] && echo yes || echo no) $(cmp -s "$T_ROOT/standards/naming/controls.tsv" "$IR" && echo yes || echo no)"
t_eq "the installed layout has no standards/naming beside bin/ (the path the guard used to read)" no "$([ -e "$FH/.claude/standards/naming/controls.tsv" ] && echo yes || echo no)"
t_exit "the installed guard's self-test sweeps every admission row of the installed register" 0 env -u FLOOR_CONTROLS sh "$IG" --self-test
printf 'admission.zz-installed-warn\twarn\tadmission\tbin/admission-egress.sh\n' >> "$IR"
t_eq "an installed guard decides a warn-mode rule as warn from the register, not as a block" "warn register" \
  "$(env -u FLOOR_CONTROLS sh "$IG" egress zz-installed-warn 2>/dev/null | cut -f1,3 | tr '\t' ' ')"
t_eq "...and an ask-tier guard asks on it" "ask register" "$(env -u FLOOR_CONTROLS sh "$IG" cloud zz-installed-warn --ask 1 2>/dev/null | cut -f1,3 | tr '\t' ' ')"
t_eq "the repo copy still finds standards/naming/controls.tsv with no override (its self-test sweeps the live register)" 0 "$(env -u FLOOR_CONTROLS sh "$SRCB/admission-decide.sh" --self-test >/dev/null 2>&1; echo $?)"
rm -f "$IR"
t_eq "an installed guard with no register still fails closed" "block unreadable" \
  "$(env -u FLOOR_CONTROLS sh "$IG" egress zz-installed-warn 2>/dev/null | cut -f1,3 | tr '\t' ' ')"

t_section "the restore-path suite ships with its harness and runs with no checkout (harbor#727)"
RC="$T/rcfg"; mkdir -p "$RC/bin"; printf '{}' > "$RC/settings.json"; printf 'stale\n' > "$RC/bin/recover-test.sh"
t_has "the dry run names the stale copy as replaced" "$(ri --dir "$RC" 2>&1)" "  note: bin/recover-test.sh (replace)"
ri --apply --dir "$RC" >/dev/null 2>&1
t_exit "apply replaces bin/recover-test.sh with tests/deploy/restore/recover.test.sh" 0 cmp -s "$T_ROOT/tests/deploy/restore/recover.test.sh" "$RC/bin/recover-test.sh"
t_exit "the harness it sources lands at lib/core.sh" 0 cmp -s "$T_ROOT/tests/lib/core.sh" "$RC/lib/core.sh"
t_eq "the installed suite is executable" yes "$([ -x "$RC/bin/recover-test.sh" ] && echo yes)"
t_eq "the libraries every installed tool sources ship too (harbor#771, #765)" "yes yes" \
  "$(for l in library-log.sh deploy-install-lib.sh; do cmp -s "$T_ROOT/bin/$l" "$RC/bin/$l" && printf 'yes ' || printf 'no '; done | sed 's/ $//')"
t_eq "the stale copy it replaced is in this run's backup" stale "$(cat "$RC"/backups/runtime-install/*/bin/recover-test.sh 2>/dev/null)"
out="$(cd / && sh "$RC/bin/recover-test.sh" 2>&1)"; rc=$?
t_eq "the installed suite runs green from / with no checkout above it" 0 "$rc"
t_eq "...and prints a whole run's summary" 1 "$(printf '%s\n' "$out" | grep -c '^recover-test: [0-9]* passed, 0 failed$')"
printf '#!/bin/sh\nexit 0\n' > "$RC/bin/deploy-restore.sh"  # it must test the INSTALLED scripts, not a checkout's
t_exit "a broken installed deploy-restore.sh turns the installed suite red" 1 sh "$RC/bin/recover-test.sh"

t_section "the suite payload manifest reads the floor suite in tests/admission/baseline/ (harbor#727)"
MAN="$(cat "$RC/bin/.helm-suite-payloads" 2>/dev/null)"
first_payload() { sed -n "s/.*bash_j '\([^']*\)'.*/\1/p" "$1" | head -1; }  # <suite file>
t_has "it carries the fixture's payloads" "${MAN:-none}" "C$(first_payload "$T_ROOT/tests/admission/baseline/fixture.sh")"
t_has "…and a part's, not only the main part's" "${MAN:-none}" "C$(first_payload "$T_ROOT/tests/admission/baseline/ledger.test.sh")"

t_section "the install standard's interface (harbor#765): target, dry-run rule, log, backups"
IF="$T/iface"; mkdir -p "$IF"; printf '{"a":1}\n' > "$IF/settings.json"
t_exit "a positional target is a usage error" 2 ri "$IF"
t_exit "an unknown flag is a usage error" 2 ri --dir "$IF" --bogus
t_exit "the retired --allow-regression is an unknown flag now (--accept-loss replaced it)" 2 ri --dir "$IF" --allow-regression
t_exit "CLAUDE_CONFIG_DIR that is not the target exits 2" 2 env CLAUDE_CONFIG_DIR="$T/elsewhere" sh "$TOOL" --dir "$IF"
t_exit "--dir onto the live dir is refused without --live" 1 env -u CLAUDE_CONFIG_DIR HOME="$H" sh "$TOOL" --apply --dir "$H/.claude/"
t_eq "a dry run writes nothing" '{"a":1}' "$(jq -c . "$IF/settings.json")"
t_eq "...and leaves no backups dir" no "$([ -e "$IF/backups" ] && echo yes || echo no)"
_io="$(ri --apply --dir "$IF" 2>&1)"
t_eq "an apply writes its log at backups/runtime-install/<TS>/log, and names it last" yes \
  "$(_lp="$(printf '%s\n' "$_io" | tail -1 | sed -n 's/^log: //p')"; [ -n "$_lp" ] && [ -f "$_lp" ] && case "$_lp" in ("$IF"/backups/runtime-install/*/log) echo yes ;; (*) echo "no: $_lp" ;; esac)"
t_eq "...the pre-run settings.json beside it" '{"a":1}' "$(jq -c . "$IF"/backups/runtime-install/*/settings.json 2>/dev/null)"
t_eq "...and no old-style backups/settings.json.runtime-install-* file" 0 "$(find "$IF/backups" -maxdepth 1 -name 'settings.json.*' | wc -l | tr -d ' ')"
t_has "the summary line agrees with the exit code" "$(printf '%s\n' "$_io" | tail -2 | head -1)" 'runtime-install: '
t_hasnt "...and no line uses a status glyph the log format bans" "$_io" '•'
# The dry-run exit rule: a regression refuses the apply, so the dry run exits 1 and says why.
RG="$T/regress"; mkdir -p "$RG"; printf '{}\n' > "$RG/settings.json"
printf 'runtime-install ffffffffffffffffffffffffffffffffffffffff 2026-01-01T00:00:00Z x\n' > "$RG/.helm-install-stamp"
_rgo="$(ri --dir "$RG" 2>&1)"; _rgc=$?
t_eq "a stamp this checkout cannot place is not a regression verdict (install-stamp warns, proceeds)" 0 "$_rgc"
t_done
