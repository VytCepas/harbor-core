#!/usr/bin/env sh
# context-budget.sh --ratchet and its deploy.sh preflight wiring: the always-on core surface may only go down.
# Fixture trees only: the ratchet reads policy/constitution.md, tracked skills and commands and the repo CLAUDE.md, never ~/.claude.
# RT_TOOL: run this suite against another build of the script (red proof).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="${RT_TOOL:-$T_ROOT/bin/context-budget.sh}"
F="$T_TMP/tree"; mkdir -p "$F/bin" "$F/registries" "$F/policy" "$F/skills/amb" "$F/skills/hid" "$F/vendor/skills/vend"
cp "$TOOL" "$F/bin/context-budget.sh"; cp "$T_ROOT/bin/library-log.sh" "$F/bin/library-log.sh"; cp "$T_ROOT/bin/library-fs.sh" "$F/bin/library-fs.sh"
fill() { _n=0; : > "$1"; while [ "$_n" -lt "$2" ]; do printf 'c' >> "$1"; _n=$((_n+1)); done; }  # <file> <bytes>
skill() { printf -- '---\nname: %s\ndescription: %s\n%s---\n' "$2" "$3" "$4" > "$1/SKILL.md"; }  # <dir> <name> <desc> <extra>
fill "$F/policy/constitution.md" 1000
skill "$F/skills/amb" amb "an ambient core skill" ''
skill "$F/skills/hid" hid "a hidden skill that must cost nothing" 'disable-model-invocation: true
'
skill "$F/vendor/skills/vend" vend "a vendored ambient skill" ''
rt() { ( cd "$F" && HARBOR_CONTEXT_RATCHET_BASELINE="${RB:-$F/registries/context-ratchet.tsv}" sh bin/context-budget.sh --ratchet ) > "$T_TMP/out" 2>&1; }
want=$(( 1000 + $(printf 'description: an ambient core skill' | wc -c) + $(printf 'description: a vendored ambient skill' | wc -c) ))
base() { printf '# header\n%s\t2026-10-26\twhy\n' "$1" > "$F/registries/context-ratchet.tsv"; }  # <bytes>

t_section "1 · at and under the baseline it passes"
base "$want"; rt; RC=$?
t_eq "at the baseline: exit" 0 "$RC"
t_has "...and says so" "$(cat "$T_TMP/out")" "at the $want B recorded in registries/context-ratchet.tsv"
base $(( want + 500 )); rt; RC=$?
t_eq "under the baseline: exit" 0 "$RC"
t_has "...and prints the lower number to record" "$(cat "$T_TMP/out")" "set registries/context-ratchet.tsv to $want"

t_section "2 · over the baseline it refuses, and names what to cut"
base $(( want - 10 )); rt; RC=$?
t_eq "over the baseline: exit" 1 "$RC"
OUT="$(cat "$T_TMP/out")"
t_has "the growth is stated" "$OUT" "(+10 B)"
t_has "the baseline file is named" "$OUT" "registries/context-ratchet.tsv"
t_has "the largest contributor is named with its bytes" "$OUT" "top contributor: 1000 B  policy/constitution.md"
t_has "a tracked ambient skill is a contributor" "$OUT" "skill description: vend"
t_has "the fix line says how to raise it deliberately" "$OUT" "say why in the commit"
t_hasnt "a hidden skill costs nothing and is not listed" "$OUT" "skill description: hid"
skill "$F/skills/hid" hid "a hidden skill that must cost nothing" ''; rt
t_has "control: the same skill, once ambient, is listed" "$(cat "$T_TMP/out")" "skill description: hid"
skill "$F/skills/hid" hid "a hidden skill that must cost nothing" 'disable-model-invocation: true
'

t_section "3 · the number counts what the checkout controls and nothing else"
base "$want"; mkdir -p "$F/home/.claude/projects/x/memory"; fill "$F/home/.claude/projects/x/memory/MEMORY.md" 9000
( cd "$F" && HOME="$F/home" CLAUDE_CONFIG_DIR="$F/home/.claude" sh bin/context-budget.sh --ratchet ) > "$T_TMP/out" 2>&1; RC=$?
t_eq "a 9 KB memory index on the box does not move it" 0 "$RC"
fill "$F/policy/constitution.md" 1001; rt; RC=$?
t_eq "one byte of policy/constitution.md does" 1 "$RC"
fill "$F/policy/constitution.md" 1000

t_section "3b · the repo's own CLAUDE.md, its @imports and the command descriptions are counted, so a cut to them cannot regrow"
base "$want"; mkdir -p "$F/commands"
printf -- '---\ndescription: a slash command every session lists\n---\nbody not counted\n' > "$F/commands/cmd.md"; rt; RC=$?
t_eq "a command description: exit" 1 "$RC"
t_has "...priced as its description line, named" "$(cat "$T_TMP/out")" "(+$(printf 'description: a slash command every session lists' | wc -c | tr -d ' ') B)"
rm -rf "$F/commands"
printf '# r\n\n@AGENTS.md\n' > "$F/CLAUDE.md"; fill "$F/AGENTS.md" 300; rt; RC=$?
t_eq "a CLAUDE.md with an @import: exit" 1 "$RC"
t_has "...both files are charged" "$(cat "$T_TMP/out")" "(+$(( $(wc -c < "$F/CLAUDE.md") + 300 )) B)"
t_has "...and the import is named as a contributor" "$(cat "$T_TMP/out")" "AGENTS.md (@import of CLAUDE.md)"
rm -f "$F/CLAUDE.md" "$F/AGENTS.md"

t_section "3c · the repo-not-adopted SessionStart note is priced on its fixture, so its growth goes red"
G="$T_TMP/gtree"; mkdir -p "$G/bin" "$G/registries" "$G/context-rules/user" "$G/contracts" "$G/standards/naming" "$G/policy"
cp "$T_ROOT"/bin/*.sh "$G/bin/"
cp "$TOOL" "$G/bin/context-budget.sh"; cp "$T_ROOT/contracts/roots.tsv" "$G/contracts/"; cp "$T_ROOT"/standards/naming/*.tsv "$G/standards/naming/"
cp "$T_ROOT/context-rules/user/repo-not-adopted.sh" "$T_ROOT/context-rules/user/route-lib.sh" "$G/context-rules/user/"; fill "$G/policy/constitution.md" 1000
grt() { ( cd "$G" && HARBOR_CONTEXT_RATCHET_BASELINE="$G/registries/context-ratchet.tsv" sh bin/context-budget.sh --ratchet ) > "$T_TMP/gout" 2>&1; }
printf '# h\n1000\t2026-12-22\twhy\n' > "$G/registries/context-ratchet.tsv"; grt; RC=$?
t_eq "its row in shadow, the model is not sent it, so it is not priced: exit (harbor#1706)" 0 "$RC"
awk -F'\t' -v OFS='\t' '$1 == "context.repo-not-adopted" { $2 = "warn" } { print }' "$T_ROOT/standards/naming/controls.tsv" > "$G/standards/naming/controls.tsv"
grt
NOTEB="$(sed -n 's/.*core always-on surface is \([0-9]*\) B.*/\1/p' "$T_TMP/gout")"
t_eq "the note is priced, not 0" yes "$([ "${NOTEB:-1000}" -gt 1100 ] && echo yes || echo "no, ${NOTEB:-none}")"
printf '# h\n%s\t2026-12-22\twhy\n' "$NOTEB" > "$G/registries/context-ratchet.tsv"; grt; RC=$?
t_eq "at its own number: exit" 0 "$RC"
sed 's/leave the run to them/leave the run to them, and say it twice so the note grows/' "$T_ROOT/context-rules/user/repo-not-adopted.sh" > "$G/context-rules/user/repo-not-adopted.sh"
t_eq "the mutant differs (the sed hit)" yes "$(cmp -s "$T_ROOT/context-rules/user/repo-not-adopted.sh" "$G/context-rules/user/repo-not-adopted.sh" && echo no || echo yes)"
grt; RC=$?
t_eq "a longer note: exit" 1 "$RC"
t_has "...by the bytes it grew" "$(cat "$T_TMP/gout")" "(+$(printf ', and say it twice so the note grows' | wc -c | tr -d ' ') B)"
CLAUDE_CODE_ENTRYPOINT=sdk-cli; export CLAUDE_CODE_ENTRYPOINT; cp "$T_ROOT/context-rules/user/repo-not-adopted.sh" "$G/context-rules/user/"; grt; RC=$?
t_eq "a headless run prices it the same: exit" 0 "$RC"; unset CLAUDE_CODE_ENTRYPOINT
t_has "...at the same number" "$(cat "$T_TMP/gout")" "at the $NOTEB B recorded"
printf '#!/bin/sh\nexit 0\n' > "$G/context-rules/user/repo-not-adopted.sh"; grt; RC=$?
t_eq "a note that prints nothing is not priced at 0, it is refused: exit" 1 "$RC"
t_has "...and says why" "$(cat "$T_TMP/gout")" "priced at 0 B"

t_section "4 · a missing or unreadable baseline refuses rather than passing"
rm -f "$F/registries/context-ratchet.tsv"; rt; RC=$?
t_eq "no baseline file: exit" 1 "$RC"
t_has "...and says nothing was compared" "$(cat "$T_TMP/out")" "nothing was compared"
printf '# header\nlots\t2026-10-26\twhy\n' > "$F/registries/context-ratchet.tsv"; rt; RC=$?
t_eq "a non-numeric baseline: exit" 1 "$RC"

t_section "5 · deploy.sh runs it in preflight, and a refusal is a deploy FAIL"
D="$(cat "$T_ROOT/bin/deploy.sh")"
t_has "deploy.sh calls context-budget.sh --ratchet" "$D" 'context-budget.sh" --ratchet'
t_has "...and turns its failure into a preflight _bad" "$D" "_bad 'context ratchet:"
t_eq "the in-tree baseline passes today" "exit 0" "exit $(cd "$T_ROOT" && sh bin/context-budget.sh --ratchet >/dev/null 2>&1; echo $?)"
t_done
