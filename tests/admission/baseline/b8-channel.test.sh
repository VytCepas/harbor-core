#!/usr/bin/env sh
# floor suite, B6/B8 channels: who receives what admission-integrity.sh says at SessionStart. A re-pin is the operator's act,
# so it goes to systemMessage alone; what a model can use goes to additionalContext too, stamped with the session's governance
# token and the control id. A blocking verdict reaches both. Split from b8.test.sh, which is at its 500-line budget.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/fixture.sh"

C="$TMP/b8channel"; mkdir -p "$C/bin" "$C/skills/demo"
printf '{"permissions":{"allow":[],"deny":[],"disableBypassPermissionsMode":"disable","disableAutoMode":"disable"}}\n' > "$C/settings.json"
printf 'be helpful\n' > "$C/CLAUDE.md"; printf 'name: demo\n' > "$C/skills/demo/SKILL.md"
for g in library-admission.sh admission-normalize.awk admission-self-edit.sh admission-bash.sh admission-egress.sh \
         annotate-web.sh admission-hook.sh pin-instructions.sh admission-deny.sh admission-integrity.sh govern-token.sh; do cp "$SRC/$g" "$C/bin/$g"; done
chmod +x "$C"/bin/*.sh
env -u CLAUDE_CONFIG_DIR sh "$SRC/admission-install.sh" --dir "$C" --apply >/dev/null 2>&1
printf 'saltvalue\n' > "$C/.helm-govern-salt"
run() { printf '{"hook_event_name":"SessionStart","source":"startup","session_id":"%s"}' "${1:-sid-1}" | CLAUDE_CONFIG_DIR="$C" sh "$C/bin/admission-integrity.sh" 2>/dev/null; }
person() { printf '%s' "$1" | jq -r '.systemMessage // ""'; }
model() { printf '%s' "$1" | jq -r '.hookSpecificOutput.additionalContext // ""'; }
TOK="$(CLAUDE_CONFIG_DIR="$C" sh "$C/bin/govern-token.sh" --token sid-1)"
t_eq "the fixture has a session token" 12 "$(printf '%s' "$TOK" | wc -c | tr -d ' ')"

t_section "a re-pin advisory is the operator's"
t_eq "pinned: silent" "" "$(run)"
printf 'one more line\n' >> "$C/CLAUDE.md"
o="$(run)"
t_has "the operator is told which surface changed" "$(person "$o")" 'INSTRUCTION SURFACES changed since pinning (1 path(s): CLAUDE.md)'
t_has "...and how to re-pin" "$(person "$o")" 're-pin from YOUR OWN TERMINAL'
t_eq "the model receives nothing" "" "$(model "$o")"
t_eq "it does not stop the session" unset "$(printf '%s' "$o" | jq -r '.continue // "unset"')"

t_has "a second session gets the count alone: the path was named once" "$(person "$(run sid-2)")" '0 new since the last session'
printf 'and another\n' >> "$C/CLAUDE.md"
CLAUDE_CODE_ENTRYPOINT=sdk-cli; export CLAUDE_CODE_ENTRYPOINT; run sid-3 >/dev/null; unset CLAUDE_CODE_ENTRYPOINT
t_has "a headless session does not use up the naming" "$(person "$(run sid-4)")" '(1 path(s): CLAUDE.md)'

t_section "what a model can act on reaches it, stamped"
mkdir -p "$C/projects/-x/memory"; printf 'a\n' > "$C/projects/-x/memory/a.md"
printf '#!/bin/sh\necho %s\n' "'{\"index\":{\"bytes\":14000,\"allowance\":13050,\"over\":true},\"full_index\":{\"tiered\":true}}'" > "$C/bin/memory-store-check.sh"; chmod +x "$C/bin/memory-store-check.sh"
o="$(run)"; m="$(model "$o")"
t_has "the model is told the index is over" "$m" 'the memory INDEX is OVER its allowance (14000 B against 13050 B)'
t_eq "its first words are the token and the control id" "[HARBOR GOVERNANCE $TOK] [admission.floor-integrity] " "$(printf '%s' "$m" | cut -c1-61)"
t_hasnt "the re-pin is not in the model's copy" "$m" 're-pin'
t_has "the operator's copy holds both" "$(person "$o")" 're-pin from YOUR OWN TERMINAL'
t_has "...the index too" "$(person "$o")" 'INDEX is OVER'
t_hasnt "the operator's copy carries no token" "$(person "$o")" "$TOK"
mv "$C/.helm-govern-salt" "$T_TMP/salt"
t_has "no salt: the id stays, the token goes" "$(model "$(run)")" '[HARBOR GOVERNANCE] [admission.floor-integrity] HELM FLOOR'
mv "$T_TMP/salt" "$C/.helm-govern-salt"; rm -f "$C/bin/memory-store-check.sh"
: > "$C/.helm-instructions.sha256.keep"; cp "$C/.helm-instructions.sha256" "$T_TMP/pin"; chmod 000 "$C/.helm-instructions.sha256"
if [ "$(id -u)" != 0 ]; then t_has "a check that cannot run is the model's to know" "$(model "$(run)")" 'the instruction surfaces are NOT being checked'; fi
chmod 600 "$C/.helm-instructions.sha256"; rm -f "$C/.helm-instructions.sha256.keep"

t_section "a blocking verdict still reaches the model"
chmod u+w "$C/bin" "$C/bin/admission-egress.sh"; printf '# tampered\n' >> "$C/bin/admission-egress.sh"
o="$(run)"
t_eq "drift stops the session" false "$(printf '%s' "$o" | jq -r '.continue')"
t_has "the model reads the drift, by its control id" "$(model "$o")" "[admission.floor-integrity] HELM FLOOR INTEGRITY GATE"
t_hasnt "...with no token: a block never runs a script of the dir it just judged" "$(model "$o")" "$TOK"
t_has "...and which file" "$(model "$o")" 'admission-egress.sh'
t_has "the operator reads it too" "$(person "$o")" 'admission-egress.sh'

ff_sealed
t_done
