#!/usr/bin/env sh
# admission-bash.sh (harbor#3, B3): the destroy part of its rule table, on an installed floor.
set -u
. "$(dirname "$0")/../../lib/core.sh"
. "$(dirname "$0")/../../lib/table.sh"
t_init
. "$T_ROOT/tests/admission/bash/fixture.sh"
cd "$T_ROOT"  # rows with no CLAUDE_PROJECT_DIR run inside this repo, as tests/floor/'s parts do

# harbor#954: marked repos that do and do not wire github_command_guard, for the force-push rows.
_gw() { # <dir> <settings-file> <json>
  mkdir -p "$T_TMP/$1/.agents" "$T_TMP/$1/.claude" "$T_TMP/$1/sub"
  printf 'context: repo\n' > "$T_TMP/$1/.agents/config.yaml"
  printf '%s\n' "$3" > "$T_TMP/$1/.claude/$2"
}
_gcg='"\"$CLAUDE_PROJECT_DIR\"/.agents/hooks/github_command_guard.sh"'
_gw guarded-hook settings.json "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":$_gcg}]}]}}"
_gw guarded-local settings.local.json "{\"hooks\":{\"PreToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":$_gcg}]}]}}"
_gw guarded-plugin settings.json '{"enabledPlugins":{"project-init-lifecycle@project-init":true}}'
_gw guarded-renamed settings.json '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"\"$CLAUDE_PROJECT_DIR\"/.agents/hooks/admission-github-command.sh"}]}]}}'
_gw guard-post-only settings.json "{\"hooks\":{\"PostToolUse\":[{\"matcher\":\"Bash\",\"hooks\":[{\"type\":\"command\",\"command\":$_gcg}]}]}}"
_gw guard-named-only settings.json '{"permissions":{"allow":["Bash(.agents/hooks/github_command_guard.sh)"]}}'
_gw plugin-disabled settings.json '{"enabledPlugins":{"project-init-lifecycle@project-init":false}}'
_gw plugin-local-off settings.json '{"enabledPlugins":{"project-init-lifecycle@project-init":true}}'
printf '%s\n' '{"enabledPlugins":{"project-init-lifecycle@project-init":false}}' > "$T_TMP/plugin-local-off/.claude/settings.local.json"
_gw plugin-not-installed settings.json '{"enabledPlugins":{"project-init-lifecycle@elsewhere":true}}'
_gw guard-symlinked settings.local.json '{}'
ln -s "$T_TMP/guarded-hook/.claude/settings.json" "$T_TMP/guard-symlinked/.claude/settings.json"
# harbor#1919: a project- or local-scoped record counts for its own folder only. One marketplace name per record shape.
_own="$(CDPATH='' cd -P -- "$T_TMP" && pwd -P)"; _up="$(printf '%s' "$T_ROOT" | sed 's#/[^/]*#../#g')"
for _d in own own-local own-link own-second own-managed own-elsewhere own-gone own-noscope own-newscope own-nopath own-relative own-object own-worktree own-badlocal own-user own-control; do
  _gw "$_d" settings.json "{\"enabledPlugins\":{\"project-init-lifecycle@$_d\":true}}"
done
printf '{"enabledPlugins":"none"}\n' > "$T_TMP/own-badlocal/.claude/settings.local.json"
ln -s "$_own/own-link" "$T_TMP/own-alias"; mkdir -p "$T_TMP/own-user/sub"
mkdir -p "$T_TMP/own/.git/worktrees/w"; printf 'gitdir: %s/own/.git/worktrees/w\n' "$_own" > "$T_TMP/own-worktree/.git"
printf '%s/own-worktree/.git\n' "$_own" > "$T_TMP/own/.git/worktrees/w/gitdir"
_ip() { # <marketplace> <record>...: one key of installed_plugins.json
  printf ',"project-init-lifecycle@%s":[' "$1"; shift; _sep=""
  for _r in "$@"; do printf '%s{"installPath":"/nowhere","version":"1"%s}' "$_sep" "$_r"; _sep=,; done; printf ']'
}
_in() { printf ',"scope":"%s","projectPath":"%s"' "$1" "$2"; }
mkdir -p "$CLAUDE_CONFIG_DIR/plugins"
{ printf '{"version":2,"plugins":{"project-init-lifecycle@project-init":[{"scope":"user","installPath":"/nowhere","version":"1"}]'
  _ip own "$(_in project "$_own/own")"; _ip own-local "$(_in local "$T_TMP/own-local")"; _ip own-link "$(_in project "$_own/own-alias")"
  _ip own-second "$(_in project "$_own/own")" "$(_in project "$_own/own-second")"; _ip own-managed ',"scope":"managed"'
  _ip own-elsewhere "$(_in project "$_own/own")"; _ip own-gone "$(_in project "$_own/renamed-since")"
  _ip own-noscope ",\"projectPath\":\"$_own/own-noscope\""; _ip own-newscope "$(_in session "$_own/own-newscope")"
  _ip own-nopath ',"scope":"project"'; _ip own-relative "$(_in project "$_up${_own#/}/own-relative")"
  _ip own-user ',"scope":"user"'; _ip own-control "$(_in project "$_own/own-control\n")"
  _ip own-worktree "$(_in project "$_own/own")"; _ip own-badlocal "$(_in project "$_own/own-badlocal")"
  printf ',"project-init-lifecycle@own-object":{"scope":"user","installPath":"/nowhere"}}}\n'; } > "$CLAUDE_CONFIG_DIR/plugins/installed_plugins.json"
for _d in cfg-none cfg-broken cfg-array; do mkdir -p "$T_TMP/$_d/plugins"; done
printf 'not json\n' > "$T_TMP/cfg-broken/plugins/installed_plugins.json"
printf '[{"scope":"user"}]\n' > "$T_TMP/cfg-array/plugins/installed_plugins.json"

t_table "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" "$T_ROOT/tests/admission/bash/destroy.jsonl"
t_done
