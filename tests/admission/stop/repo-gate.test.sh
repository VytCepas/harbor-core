#!/usr/bin/env sh
# admission-stop.sh SG-4 beside a repo's own stop gate (harbor#1936): one moment, one order. Yard's gate runs the fast tests at the same
# Stop and is silent on green, so SG-4 counts that run; wherever that gate would not run them, SG-4 judges as everywhere.
. "$(dirname "$0")/../../lib/core.sh"; t_init
GUARD="$T_ROOT/bin/admission-stop.sh"; W="$T_TMP/rg"; CFG="$W/cfg"; BIN="$W/bin"; mkdir -p "$CFG/.helm-context" "$CFG/plugins" "$BIN"
printf '#!/bin/sh\nexit 0\n' > "$BIN/just"; chmod +x "$BIN/just"
g() { git -C "$P" -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null "$@" >/dev/null 2>&1; }
repo() { # <name> → $P: a governed repo with a test-quick recipe, one committed file, changed since
  P="$(mkdir -p "$W/$1" && cd "$W/$1" && pwd -P)"; git init -q "$P" 2>/dev/null; mkdir -p "$P/.agents/hooks" "$P/.claude"; : > "$P/.agents/hooks/stop-gate.sh"
  printf 'scope: project\n' > "$P/.agents/config.yaml"; printf 'test-quick:\n\tpytest\n' > "$P/justfile"; printf 'x = 1\n' > "$P/app.py"
  printf '%s\n' '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":".agents/hooks/stop-gate.sh"}]}]}}' > "$P/.claude/settings.json"
  g add -A; g commit -qm init; printf 'x = 2\n' > "$P/app.py"; }
stop() { # [ENV=VALUE…] → block | allow: a turn that wrote app.py and ran nothing
  echo . >> "$W/n"; N="$(grep -c . "$W/n")"   # a file: each call is a subshell, and the gate speaks once per session
  printf 'ambient\n' > "$CFG/.helm-context/s$N"
  jq -cn --arg p "$P/app.py" '{type:"assistant",message:{content:[{type:"tool_use",id:"e",name:"Edit",input:{file_path:$p}}]}}' > "$W/tx$N"
  jq -cn --arg tx "$W/tx$N" --arg s "s$N" --arg c "$P" '{session_id:$s,transcript_path:$tx,stop_hook_active:false,cwd:$c}' \
    | env PATH="$BIN:$PATH" CLAUDE_CONFIG_DIR="$CFG" HARBOR_ADMISSION_SG4=block "$@" sh "$GUARD" 2>/dev/null > "$W/out"
  if [ -s "$W/out" ]; then jq -r '.decision // "allow"' "$W/out"; else echo allow; fi; }

t_section "the repo's own stop gate runs the tests at this Stop: SG-4 has nothing to add"
repo wired; t_eq "a Stop hook named stop-gate, an uncommitted change, a test-quick recipe" allow "$(stop)"
repo old; sed 's/stop-gate/stop_gate/' "$P/.claude/settings.json" > "$W/s"; cat "$W/s" > "$P/.claude/settings.json"; mv "$P/.agents/hooks/stop-gate.sh" "$P/.agents/hooks/stop_gate.sh"; t_eq "the older name of that hook" allow "$(stop)"
for _at in '\"$CLAUDE_PROJECT_DIR\"/tools/stop-gate.sh' '${CLAUDE_PROJECT_DIR}/tools/stop-gate.sh' 'bash tools/stop-gate.sh --quiet'; do
  repo "at$(printf '%s' "$_at" | cksum | cut -d' ' -f1)"; mkdir "$P/tools"; mv "$P/.agents/hooks/stop-gate.sh" "$P/tools/"
  printf '{"hooks":{"Stop":[{"hooks":[{"type":"command","command":"%s"}]}]}}\n' "$_at" > "$P/.claude/settings.json"
  t_eq "a gate that the repo keeps elsewhere, wired as $_at" allow "$(stop)"
  rm "$P/tools/stop-gate.sh"; t_eq "...and gone from there: SG-4 judges" block "$(stop)"
done
repo own; rm "$P/justfile"; t_eq "a command of its own instead of the recipe" allow "$(stop PROJECT_INIT_STOP_GATE_COMMAND='make quick')"
repo plugin; printf '{"enabledPlugins":{"project-init-workflow@yard":true}}\n' > "$P/.claude/settings.json"
_pl="$CFG/plugins/cache/yard/project-init-workflow"; mkdir -p "$_pl/1.0/hooks" "$_pl/0.9/hooks"; : > "$_pl/1.0/hooks/stop-gate.sh"; : > "$_pl/0.9/hooks/stop-gate.sh"
record() { jq -n --arg p "$1" --arg at "$_pl/1.0" '{plugins:{"project-init-workflow@yard":[{scope:"project",projectPath:$p,installPath:$at}]}}' > "$CFG/plugins/installed_plugins.json"; }
record "$P"; t_eq "the plugin that brings the hook, installed for this repo" allow "$(stop)"
rm "$_pl/1.0/hooks/stop-gate.sh"; t_eq "...whose stop gate is gone from disk, though an older version still has one: SG-4 judges" block "$(stop)"; : > "$_pl/1.0/hooks/stop-gate.sh"
record /another/project
t_eq "...installed for another project only: SG-4 judges" block "$(stop)"
rm "$CFG/plugins/installed_plugins.json"; t_eq "...enabled but not installed here: SG-4 judges" block "$(stop)"

t_section "that gate would not run them: SG-4 judges"
repo none; printf '{}\n' > "$P/.claude/settings.json"; t_eq "a marker without the hook" block "$(stop)"
t_has "...and names the repo's own fast tests" "$(jq -r .reason "$W/out")" 'Run `just test-quick`'
repo gone; rm "$P/.agents/hooks/stop-gate.sh"; t_eq "the hook is wired and its file is gone" block "$(stop)"
repo pre; printf '%s\n' '{"hooks":{"PreToolUse":[{"hooks":[{"type":"command","command":"x/stop-gate.sh"}]}]}}' > "$P/.claude/settings.json"
t_eq "the hook wired to another event" block "$(stop)"
repo committed; g add -A; g commit -qm two; t_eq "everything committed: that gate has nothing to verify" block "$(stop)"
repo off; t_eq "that gate is switched off" block "$(stop PROJECT_INIT_STOP_GATE=0)"
repo recipe; printf 'lint:\n\truff\n' > "$P/justfile"; t_eq "no test-quick recipe" block "$(stop)"
repo nojust; rm "$BIN/just"; t_eq "just is not installed" block "$(stop PATH=/usr/bin:/bin)"
t_done
