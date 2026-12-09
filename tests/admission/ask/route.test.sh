#!/usr/bin/env sh
# D-98: which list holds the workflow-file rule. An ask only while the target's own admission-ask.sh enforces it on file edits, else the deny,
# through install, floor-deny's modes, B6, floor-verify and uninstall. Every target is a throwaway config dir.
. "$(dirname "$0")/../../lib/core.sh"; t_init
B="$T_ROOT/bin"; WF='Edit(//**/.github/workflows/**)'; OLD='Edit(**/.github/workflows/**)'
run() { _rt="$1"; _rd="$2"; shift 2; env -u CLAUDE_CONFIG_DIR sh "$B/$_rt" --dir "$_rd" "$@" 2>&1; }  # <tool> <dir> [flags]
where() { # <dir> → the lists holding either spelling
  jq -r --arg w "$WF" --arg o "$OLD" '[("deny", "ask") as $l | (.permissions[$l] // [])[] | select(. == $w or . == $o) | $l + (if . == $o then "-old" else "" end)] | sort | join(" ")' "$1/settings.json"; }
set_json() { jq "$2" "$1/settings.json" > "$T_TMP/sj" && cat "$T_TMP/sj" > "$1/settings.json"; }  # <dir> <filter>
teeth() { jq -S '{deny:.permissions.deny, locks:{bypass:.permissions.disableBypassPermissionsMode, auto:.permissions.disableAutoMode}}' "$1/settings.json" \
  | { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi; } | cut -d' ' -f1; }
same_dir() { # <from> <to> — a copy of an installed box, its hook commands naming the copy
  chmod -R u+w "$2" 2>/dev/null; rm -rf "$2"; cp -R "$1" "$2"
  jq --arg a "$1/" --arg b "$2/" '(.. | strings) |= (split($a) | join($b))' "$1/settings.json" > "$2/settings.json"; }
TT="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"; C="$TT/box"; mkdir -p "$C"

t_section "with no hook on file edits the rule is a deny"
printf '{"permissions":{"allow":[],"deny":[],"ask":["%s"]}}\n' "$WF" > "$C/settings.json"
_o="$(run admission-deny.sh "$C")"
t_has "the dry run says the deny stays, and why" "$_o" 'workflow files stay a deny (D-98)'
t_eq "...and writes nothing" ask "$(where "$C")"
run admission-deny.sh "$C" --apply >/dev/null
t_eq "--apply restores the deny and drops an ask nothing enforces" deny "$(where "$C")"

t_section "one install moves it: a box that denied workflow edits in both spellings"
set_json "$C" ".permissions.deny += [\"$OLD\"] | .permissions.deny |= unique"
t_eq "the box as it is today" "deny deny-old" "$(where "$C")"
t_has "the install's dry run names the move" "$(run admission-install.sh "$C")" 'will be an ask, not a deny'
_o="$(run admission-install.sh "$C" --apply --with-b6)"
t_eq "after one --apply the rule is in ask, and in deny in neither spelling" ask "$(where "$C")"
t_has "...and the install says so" "$_o" 'workflow-file edits ask the operator (D-98)'
t_eq "the deny pin is of the list as it is now" "$(teeth "$C")" "$(cat "$C/.helm-floor-teeth")"
_p="$(jq -cn --arg p "$TT/r/.github/workflows/ci.yml" '{tool_name:"Write",tool_input:{file_path:$p},permission_mode:"auto"}')"
_cmd="$(jq -r '.hooks.PreToolUse[] | select(.matcher | split("|") | index("Write")) | .hooks[].command | select(test("admission-ask"))' "$C/settings.json")"
t_eq "the wired command holds an auto-mode Write of a workflow file" deny \
  "$(printf '%s' "$_p" | CLAUDE_CONFIG_DIR="$C" sh -c "$_cmd" | jq -r '.hookSpecificOutput.permissionDecision')"
run admission-install.sh "$C" --apply --with-b6 >/dev/null
t_eq "a second install changes nothing about it" ask "$(where "$C")"
t_eq "the other file denies stay" yes "$(jq -r '.permissions.deny | if index("Edit(//**/.env)") and index("Edit(~/.claude/settings.json)") then "yes" else "no" end' "$C/settings.json")"

t_section "floor-deny's other modes leave the move alone"
t_has "--repin finds every entry present" "$(run admission-deny.sh "$C" --repin)" 'every B1 entry is present'
run admission-deny.sh "$C" --withdraw --apply >/dev/null; t_eq "--withdraw" ask "$(where "$C")"
same_dir "$C" "$TT/prune"; set_json "$TT/prune" '.permissions.deny += ["Write(//**/.github/workflows/**)", "Write(~/twin/**)"]'
run admission-deny.sh "$TT/prune" --prune-inert --apply >/dev/null
t_eq "--prune-inert adds no deny twin for it" ask "$(where "$TT/prune")"
t_eq "...and still adds one for another path" yes "$(jq -r '.permissions.deny | if index("Edit(~/twin/**)") then "yes" else "no" end' "$TT/prune/settings.json")"
same_dir "$C" "$TT/gone"; set_json "$TT/gone" ".permissions.ask -= [\"$WF\"]"
t_has "--repin says it when neither list holds the rule" "$(run admission-deny.sh "$TT/gone" --repin)" "absent: $WF (ask)"
run admission-deny.sh "$TT/gone" --apply >/dev/null; t_eq "...and --apply puts the ask back" ask "$(where "$TT/gone")"

t_section "SAFETY: whatever stops the hook holding file edits brings the deny back"
D="$TT/safe"
back() { # <what> <filter on settings.json> [<replacement guard file | ->]
  same_dir "$C" "$D"; set_json "$D" "$2"
  case "${3:-}" in '') ;; -) rm -f "$D/bin/admission-ask.sh" ;; *) cat "$3" > "$D/bin/admission-ask.sh" ;; esac
  run admission-deny.sh "$D" --apply >/dev/null
  t_eq "$1" deny "$(where "$D")"
}
same_dir "$C" "$D"; run admission-deny.sh "$D" --apply >/dev/null; t_eq "the copy itself is an ask" ask "$(where "$D")"
back "the row is gone" '.hooks.PreToolUse |= map(select(.matcher != "Write|Edit|MultiEdit|NotebookEdit"))'
for _t in Edit Write MultiEdit NotebookEdit; do
  back "the row lost $_t" "(.hooks.PreToolUse[] | select(.matcher == \"Write|Edit|MultiEdit|NotebookEdit\") | .matcher) |= (split(\"|\") - [\"$_t\"] | join(\"|\"))"
done
back "hooks are switched off in settings" '.disableAllHooks = true'
back "the floor's switch is set in the settings file" '.env["HARBOR_ADMISSION_DISABLE"] = "1"'
back "the guard's file is gone" . -
printf 'exit 0\n' > "$TT/old-guard"
back "the guard is an older copy that ignores Edit rules" . "$TT/old-guard"
# settings.local.json beside it reaches the same hooks (floor_switch_settings_files).
local_back() { # <what> <settings.local.json> <want>
  same_dir "$C" "$D"; printf '%s\n' "$2" > "$D/settings.local.json"
  run admission-deny.sh "$D" --apply >/dev/null; t_eq "$1" "$3" "$(where "$D")"
}
local_back "hooks are switched off in settings.local.json" '{"disableAllHooks":true}' deny
local_back "the floor's switch is set in settings.local.json" '{"env":{"HARBOR_ADMISSION_DISABLE":"1"}}' deny
local_back "a settings.local.json that does not parse: what it switches is unknown" '{"env":' deny
local_back "a settings.local.json with neither keeps the ask" '{"env":{"OTHER":"1"}}' ask
# The wired command carries the path unquoted, so a space in it leaves a hook that cannot run: fired as wired, it gives no verdict.
D="$TT/a box"; same_dir "$C" "$D"
_cmd="$(jq -r '[.hooks.PreToolUse[].hooks[].command | select(test("admission-ask"))][0]' "$D/settings.json")"
t_eq "control: with a space in the path the wired command gives no verdict" "" "$(printf '%s' "$_p" | CLAUDE_CONFIG_DIR="$D" sh -c "$_cmd" 2>/dev/null)"
run admission-deny.sh "$D" --apply >/dev/null; t_eq "a space in the config dir's path" deny "$(where "$D")"
# The second floor-deny of an install cannot see the hook: the install ends on the deny and says so, never on neither.
X="$TT/src"; mkdir -p "$X"; cp -R "$T_ROOT/bin" "$T_ROOT/contracts" "$T_ROOT/standards" "$X/"
sed 's/^WF_ROUTE=deny; if wf_hook_enforces; then WF_ROUTE=ask; fi$/WF_ROUTE=deny/' "$B/admission-deny.sh" > "$X/bin/admission-deny.sh"
t_eq "the copied floor-deny differs" yes "$(cmp -s "$B/admission-deny.sh" "$X/bin/admission-deny.sh" || echo yes)"
mkdir -p "$TT/half"; printf '{"permissions":{"allow":[],"deny":["%s"]}}\n' "$OLD" > "$TT/half/settings.json"
_o="$(env -u CLAUDE_CONFIG_DIR sh "$X/bin/admission-install.sh" --apply --accept-loss --dir "$TT/half" 2>&1)"
t_eq "an install whose move fails ends on the deny" "deny deny-old" "$(where "$TT/half")"
t_has "...and says so" "$_o" 'still denied, not asked'

t_section "B6 and floor-verify see an ask without its hook"
b6() { CLAUDE_CONFIG_DIR="$1" sh "$1/bin/admission-integrity.sh" </dev/null 2>&1; }
t_hasnt "B6: nothing to say on the installed box" "x$(b6 "$C")" 'admission-ask.sh for PreToolUse(Edit)'
D="$TT/b6"; same_dir "$C" "$D"; set_json "$D" '.hooks.PreToolUse |= map(select(.matcher != "Write|Edit|MultiEdit|NotebookEdit"))'
t_has "B6: the file-edit row unwired is drift" "$(b6 "$D")" 'admission-ask.sh for PreToolUse(Edit)'
t_has "floor-verify: holds on the installed box" "$(run admission-verify.sh "$C")" 'an auto-mode edit of a workflow file with no yes'
t_has "floor-verify: the row unwired fails" "$(run admission-verify.sh "$D")" 'NOT wired: Edit → guard-ask'
set_json "$D" ".permissions.ask -= [\"$WF\"]"
t_has "floor-verify: the rule in neither list fails" "$(run admission-verify.sh "$D")" 'in neither deny nor ask'

t_section "uninstall puts the deny back, since the hook goes"
D="$TT/un"; same_dir "$C" "$D"
t_has "the dry run says so" "$(run admission-remove.sh "$D")" 'rule to move back from ask to deny (D-98'
t_eq "...and writes nothing" ask "$(where "$D")"
run admission-remove.sh "$D" --apply >/dev/null
t_eq "after --apply" deny "$(where "$D")"
t_eq "...with no guard-ask hook left" 0 "$(jq '[.hooks // {} | .. | strings | select(test("admission-ask"))] | length' "$D/settings.json")"
t_done
