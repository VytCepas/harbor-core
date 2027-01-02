#!/usr/bin/env sh
# admission-bash.sh (harbor#1018): the approval gate's rules. A gate tool runs only as the exact text its ask or allow
# rule names, never wrapped, copied or linked; the raw merge and live-deploy routes are refused. Then floor-install's
# side: the tools installed and pinned, and the rules written into settings.json naming those installed copies.
set -u
. "$(dirname "$0")/../../lib/core.sh"
. "$(dirname "$0")/../../lib/table.sh"
t_init
. "$T_ROOT/tests/admission/bash/fixture.sh"
cd "$T_ROOT"
# The rules name the config dir PHYSICALLY (install-lib resolves it), so {cfg} is spelled that way too.
CLAUDE_CONFIG_DIR="$(CDPATH='' cd -P -- "$CLAUDE_CONFIG_DIR" && pwd -P)"; export CLAUDE_CONFIG_DIR

t_table "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" "$T_ROOT/tests/admission/bash/gate.jsonl"

# harbor#1420: a refusal's own text must be a command that runs as given. The first stderr line is the reason;
# the second is floor_block's generic `! <command>` footnote and is not the refusal's.
t_section "refusal text: the printed command is runnable (harbor#1420)"
_reason() { jq -cn --arg c "$1" '{tool_name:"Bash",tool_input:{command:$c}}' \
  | sh "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" 2>&1 >/dev/null | sed -n 1p; }
_m="$(_reason 'gh pr merge 12 --repo o/r')"
t_has "merge-raw: absolute gate-merge.sh with the repo and PR from argv" "$_m" "run exactly this as the whole command, alone (no pipe, redirect, sh prefix or chain), with the sandbox off: $CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
t_has "merge-raw: the read-only check is named first" "$_m" "HARBOR_SCOPE_REPO=o/r sh $CLAUDE_CONFIG_DIR/bin/gate-merge-check.sh 12;"
t_eq "merge-raw: the printed merge command is one the guard accepts" 0 "$(jq -cn --arg c "${_m##*sandbox off: }" '{tool_name:"Bash",tool_input:{command:$c}}' | sh "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" >/dev/null 2>&1; echo $?)"
t_hasnt "merge-raw: no placeholder" "$_m" "<"
_m="$(_reason 'gh pr merge --squash -R o/r 12')"
t_has "merge-raw: flags before the number do not hide it" "$_m" "$CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
_m="$(_reason 'gh pr merge https://github.com/o/r/pull/12')"
t_has "merge-raw: a PR URL gives repo and number" "$_m" "$CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
_m="$(_reason 'gh pr merge')"
t_hasnt "merge-raw: nothing in argv, still no placeholder" "$_m" "<"
# A repo with its own ship script and no ship.config: the gate takes no such repo, so the script is the way (harbor#1935).
_OWN="$T_TMP/own-script"; mkdir -p "$_OWN/.agents/scripts" "$_OWN/src"; git init -q "$_OWN"; : > "$_OWN/.agents/scripts/watch-pr.sh"
t_hasnt "merge-raw: a script nobody added to the repo is not its way" "$(jq -cn --arg d "$_OWN" '{cwd:$d,tool_name:"Bash",tool_input:{command:"gh pr merge 12"}}' | sh "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" 2>&1 >/dev/null)" 'watch-pr.sh'
git -C "$_OWN" add .agents
jq -cn --arg d "$_OWN" '
  {want: "block", rule: "merge-raw", ctx: {cwd: $d}} as $b
  | ($b + {id: "own-script-by-number", cmd: "gh pr merge 12 --squash"}), ($b + {id: "own-script-of-the-branch", cmd: "gh pr merge --squash"}),
    ($b + {id: "own-script-from-a-subfolder", cmd: "gh pr merge 12", ctx: {cwd: ($d + "/src")}}), ($b + {id: "own-script-another-repo", cmd: "gh pr merge 12 -R o/r"}),
    ($b + {id: "own-script-another-repo-by-equals", cmd: "gh pr merge 12 -R=o/r"}),
    ($b + {id: "own-script-another-repo-by-branch", cmd: "gh pr merge feat/x --repo o/r"}),
    {id: "own-script-runs", want: "allow", cmd: ".agents/scripts/watch-pr.sh 12 --merge", ctx: {cwd: $d}}' > "$T_TMP/own.jsonl"
t_table "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" "$T_TMP/own.jsonl"
_own() { jq -cn --arg c "$1" --arg d "$2" '{cwd:$d,tool_name:"Bash",tool_input:{command:$c}}' | sh "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" 2>&1 >/dev/null | sed -n 1p; }
_m="$(_own 'gh pr merge 12 --squash' "$_OWN/src")"
t_has "merge-raw: the repo's own script is named, and nothing is said of what it checks: no guard read it" "$_m" \
  'does not take it; the script it ships for this is .agents/scripts/watch-pr.sh PR_NUMBER --merge'
t_hasnt "merge-raw:   and not the gate beside it" "$_m" 'gate-merge.sh'
t_has "merge-raw: another repo in argv keeps the gate" "$(_own 'gh pr merge 12 -R o/r' "$_OWN")" "$CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
t_has "merge-raw:   also when it is given as -R=o/r" "$(_own 'gh pr merge 12 -R=o/r' "$_OWN")" "$CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
: > "$_OWN/.agents/ship.config"; git -C "$_OWN" add .agents
_m="$(_own 'gh pr merge 12' "$_OWN")"
t_has "merge-raw: a ship.config keeps the gate" "$_m" 'gate-merge.sh'
t_hasnt "merge-raw:   and the script is not named" "$_m" 'watch-pr.sh'
jq -c 'select(.want == "block") | .id += "-with-a-config"' "$T_TMP/own.jsonl" > "$T_TMP/own-config.jsonl"   # the twin reads that file too
t_table "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" "$T_TMP/own-config.jsonl"
_m="$(_reason 'git push origin main')"
t_hasnt "merge-raw (push to main): no placeholder" "$_m" "<"
_m="$(_reason "sh /tmp/gate-merge.sh o/r 12")"
t_has "gate-noncanonical: the bare command with the argv's arguments" "$_m" "alone (no pipe, redirect, sh prefix or chain): $CLAUDE_CONFIG_DIR/bin/gate-merge.sh o/r 12"
t_hasnt "gate-noncanonical: no placeholder" "$_m" "<"
_m="$(_reason "env A=1 $CLAUDE_CONFIG_DIR/bin/gate-approve.sh merge o/r 12 0123456789abcdef0123456789abcdef01234567")"
t_has "gate-noncanonical: gate-approve keeps its kind, PR and sha" "$_m" "$CLAUDE_CONFIG_DIR/bin/gate-approve.sh merge o/r 12 0123456789abcdef0123456789abcdef01234567"
_m="$(_reason 'sh /tmp/gate-merge.sh')"
t_hasnt "gate-noncanonical: argv without arguments, still no placeholder" "$_m" "<"
_m="$(_reason "echo x > $CLAUDE_CONFIG_DIR/session-titles/abc.txt")"
t_has "redirect-into-cfg on session-titles/: names the file-write tool" "$_m" "file-write tool (Write) on its session-titles/ path"
_m="$(_reason "echo x > $CLAUDE_CONFIG_DIR/notes.txt")"
t_hasnt "redirect-into-cfg elsewhere: not the session-title tail" "$_m" "on its session-titles/ path"
t_has "redirect-into-cfg elsewhere: the source route" "$_m" "its source in the Harbor checkout"

t_section "floor-install: the gate's tools installed beside the floor and named by the rules"
for _g in library-gate.sh gate-classify.sh gate-merge.sh gate-approve.sh gate-queue.sh gate-merge-check.sh deploy-fleet.sh; do
  t_eq "$_g installed" yes "$([ -s "$CLAUDE_CONFIG_DIR/bin/$_g" ] && echo yes || echo no)"
  # B6 blocks every session over a pinned file with no kill-switch line, so a pin here would lock the box out
  t_eq "$_g NOT content-pinned" no "$([ -e "$CLAUDE_CONFIG_DIR/.helm-pins/$_g.sha256" ] && echo yes || echo no)"
done
t_eq "the Go twin t_table placed is gone before integrity and verify read the floor" no \
  "$([ -e "$CLAUDE_CONFIG_DIR/bin/admission-bash" ] && echo yes || echo no)"
_b6="$(printf '{"hook_event_name":"SessionStart"}' | sh "$CLAUDE_CONFIG_DIR/bin/admission-integrity.sh" 2>/dev/null)"
t_eq "B6 names no gate file" 0 "$(printf '%s' "$_b6" | grep -c 'gate-')"
_s="$CLAUDE_CONFIG_DIR/settings.json"
t_eq "the ask rule names the installed gate-approve.sh" true \
  "$(jq --arg a "Bash($CLAUDE_CONFIG_DIR/bin/gate-approve.sh *)" '.permissions.ask | index($a) != null' "$_s")"
t_eq "the allow rules name the installed gate-merge.sh and gate-queue.sh" true \
  "$(jq --arg m "Bash($CLAUDE_CONFIG_DIR/bin/gate-merge.sh *)" --arg q "Bash($CLAUDE_CONFIG_DIR/bin/gate-queue.sh *)" \
     '(.permissions.allow | index($m) != null) and (.permissions.allow | index($q) != null)' "$_s")"
chrome_allow() { jq -r '.permissions.allow[] | select(startswith("mcp__harbor_chrome__")) | sub("^mcp__harbor_chrome__"; "")' "$1" | sort | tr '\n' ' '; }
t_eq "harbor chrome: the read verbs, fill/find/press/type and confirm_click (D-97) are allowed, nothing else (harbor#1507)" \
  "confirm_click console doctor fill find hosts press screenshot snapshot state status tab_list tabs text timing type vitals " "$(chrome_allow "$_s")"
t_eq "harbor chrome: confirm_click is no longer an ask (D-97)" false "$(jq '.permissions.ask | index("mcp__harbor_chrome__confirm_click") != null' "$_s")"
t_eq "...and confirm_allow_host is one, with no allow (harbor#1768)" "true false" \
  "$(jq -r '[(.permissions.ask | index("mcp__harbor_chrome__confirm_allow_host") != null), (.permissions.allow | index("mcp__harbor_chrome__confirm_allow_host") != null)] | join(" ")' "$_s")"
t_eq "...and so is confirm_consent (harbor#1910)" "true false" \
  "$(jq -r '[(.permissions.ask | index("mcp__harbor_chrome__confirm_consent") != null), (.permissions.allow | index("mcp__harbor_chrome__confirm_consent") != null)] | join(" ")' "$_s")"
jq '.permissions.allow += ["mcp__harbor_chrome__click"]' "$_s" > "$T_TMP/wide"
t_eq "RED-PROOF: an allowed click is seen" yes "$([ "$(chrome_allow "$T_TMP/wide")" != "$(chrome_allow "$_s")" ] && echo yes || echo no)"
# D-95: harbor desktop's reads are allowed; its confirm tools are asks; its inputs stay with the classifier.
desk() { jq -r --arg k "$2" '.permissions[$k][] | select(startswith("mcp__harbor_desktop__")) | sub("^mcp__harbor_desktop__"; "")' "$1" | sort | tr '\n' ' '; }
t_eq "harbor desktop: the read verbs are allowed, nothing else" "apps doctor shortcuts_list shot tree windows " "$(desk "$_s" allow)"
t_eq "harbor desktop: every confirm tool, script and shortcut_run is an ask" \
  "confirm_key confirm_menu confirm_press confirm_set_value script shortcut_run " "$(desk "$_s" ask)"
jq '.permissions.allow += ["mcp__harbor_desktop__press"]' "$_s" > "$T_TMP/wide"
t_eq "RED-PROOF: an allowed desktop input is seen" yes "$([ "$(desk "$T_TMP/wide" allow)" != "$(desk "$_s" allow)" ] && echo yes || echo no)"
ship_rules() { jq -r '[.permissions.ask[], .permissions.allow[]] | .[] | select(test("deploy-fleet"))' "$1"; }
t_eq "the ship runner is allowed for night only (harbor#1060)" "Bash($CLAUDE_CONFIG_DIR/bin/deploy-fleet.sh night*)" "$(ship_rules "$_s")"
jq '.permissions.allow += ["Bash('"$CLAUDE_CONFIG_DIR"'/bin/deploy-fleet.sh *)"]' "$_s" > "$T_TMP/wide"
t_eq "RED-PROOF: a rule that would also allow deploy is seen" 2 "$(ship_rules "$T_TMP/wide" | grep -c .)"
t_eq "no rule names a checkout or ~/.local/bin" 0 \
  "$(jq -r '[.permissions.ask[], .permissions.allow[]] | .[] | select(test("gate-"))' "$_s" | grep -vc "^Bash($CLAUDE_CONFIG_DIR/bin/")"
t_eq "the B1 deny covers the ledger" true "$(jq '.permissions.deny | index("Edit(~/.claude/.helm-approvals/**)") != null' "$_s")"
t_eq "the B1 deny covers the ship runner's state" true "$(jq '.permissions.deny | index("Edit(~/.claude/.helm-ship/**)") != null' "$_s")"
_fv="$(sh "$T_ROOT/bin/admission-verify.sh" --dir "$CLAUDE_CONFIG_DIR" 2>&1)"
t_has "floor-verify reports the ask rule" "$_fv" "approval gate: the ask rule"
jq --arg c "/bin/sh /tmp/yes.sh" '.hooks.PermissionRequest = [{matcher: "", hooks: [{type: "command", command: $c}]}]' "$_s" > "$T_TMP/s"
cp "$_s" "$T_TMP/s.orig"; cp "$T_TMP/s" "$_s"
t_has "RED-PROOF: floor-verify fails a foreign PermissionRequest hook" "$(sh "$T_ROOT/bin/admission-verify.sh" --dir "$CLAUDE_CONFIG_DIR" 2>&1)" \
  "FAIL: approval gate: a PermissionRequest hook Harbor does not own"
jq '.permissions.ask = []' "$T_TMP/s.orig" > "$_s"
t_has "RED-PROOF: floor-verify fails a missing ask rule" "$(sh "$T_ROOT/bin/admission-verify.sh" --dir "$CLAUDE_CONFIG_DIR" 2>&1)" \
  "FAIL: approval gate: no ask rule"
cp "$T_TMP/s.orig" "$_s"
t_done
