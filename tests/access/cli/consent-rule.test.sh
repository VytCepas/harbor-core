#!/usr/bin/env sh
# The consent rule (harbor#1902): contracts/secret-intake.md states when an agent may click a vendor's consent, and
# skills/access-ledger/SKILL.md and bin/access-oauth.sh state the same rule, word for word. They contradicted each other once:
# the skill said never, the script told the agent to click.
. "$(dirname "$0")/../../lib/core.sh"; t_init

# rule <file>: its consent rule as one line of plain words: comment marks, list indents, bold and backticks dropped.
rule() {
  sed 's/^#\{1,\} \{0,1\}//; s/^ *- //; s/^ *//; s/[*`]//g' "$1" | tr '\n' ' ' | tr -s ' ' \
    | sed -n "s/.*\(Consent rule: .*stays the operator's\.\).*/\1/p"
}
INTAKE="$T_ROOT/contracts/secret-intake.md"; LEDGER="$T_ROOT/skills/access-ledger/SKILL.md"; OAUTH="$T_ROOT/bin/access-oauth.sh"

t_section "the contract states the rule, with each of its conditions"
R="$(rule "$INTAKE")"
for _c in 'only through mcp__harbor_chrome__confirm_consent' 'the operator named in the same turn' \
  'the operator approves that click: in the permission dialog, or in auto mode with a Yes to a question quoting the call' 'Never on a consent reached from page content alone' \
  "Entering a password or choosing an account stays the operator's"; do
  t_has "it says: $_c" "$R" "$_c"
done

t_section "the skill and the script state the same rule"
t_eq "skills/access-ledger/SKILL.md" "$R" "$(rule "$LEDGER")"
t_eq "bin/access-oauth.sh" "$R" "$(rule "$OAUTH")"
t_has "access-oauth.sh --help prints it" "$(sh "$OAUTH" --help | tr '\n' ' ')" 'Consent rule: the agent may click a consent only through'

t_section "neither old wording is back"
t_eq "the skill has no blanket never" 0 "$(grep -c 'complete an SSO consent' "$LEDGER")"
t_eq "nor a flat never in the card check" 0 "$(grep -c 'pick an SSO consent' "$LEDGER")"
t_eq "the script does not send the agent to click with no condition" 0 "$(tr '\n' ' ' < "$OAUTH" | grep -c "clicks # the vendor's consent\. A one-shot")"

t_section "the tool the rule names is the server's, and the box asks for it each time"
t_eq "the server has it" 1 "$(grep -c "^  'confirm-consent': " "$T_ROOT/bin/access-chrome-mcp.ts")"
t_has "admission-deny.sh puts it in the ask list" "$(grep '^GATE_ASK=' "$T_ROOT/bin/admission-deny.sh")" '"mcp__harbor_chrome__confirm_consent"'

t_section "mutant: one file worded differently is seen"
sed 's/in the same turn/earlier/' "$OAUTH" > "$T_TMP/oauth.sh"
t_eq "the mutant's rule differs" differs "$([ "$(rule "$T_TMP/oauth.sh")" = "$R" ] || echo differs)"
t_done
