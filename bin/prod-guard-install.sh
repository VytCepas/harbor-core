#!/usr/bin/env sh
# B10 (harbor#56) — install prod_guard AMBIENTLY, which nothing currently does.
#   sh prod-guard-install.sh [--apply] (--live | --dir PATH)   DRY RUN unless --apply; backup-first
#     --live is the only way to target ~/.claude. PROJECT_INIT_SRC names the yard checkout.
#
# Why: yard's prod_guard.py owns the cloud/data destruction corpus by contract (bin/admission-bash.sh:6-8), yet no
# settings file on this box wired it (harbor#56), so gcloud/bq/gsutil/terraform/kubectl calls ran unguarded.
# Copies, not pointers: a hook wired at a git working tree changes meaning on `git checkout`. Installs
# $DIR/hooks/prod_guard.py (byte copy of the authoritative guard, source repo over mirror) and $DIR/bin/prod-guard-ambient.sh (the deferral shim).
# One PreToolUse `ask`-posture hook, not a floor guard (harbor#56): a prompt on ~0.4% of Bash calls.
# Removed notes: docs/explanation/code-cases/bin-prod-guard-install.md
set -eu
SRC="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
. "$SRC/library-log.sh"
. "$SRC/deploy-install-lib.sh"
log_init prod-guard-install
il_parse "$@"
il_target
DIR="$IL_TARGET"
if [ "$IL_APPLY" -eq 1 ]; then log_head "apply to $DIR"; else log_head "plan for $DIR (dry run: nothing is written)"; fi
command -v jq >/dev/null 2>&1 || { log_fail "jq is required"; log_fix "$(pkg_hint jq)"; log_end; exit 1; }

# Source selection is a security decision. The marketplace clone is a MIRROR that goes stale silently: it lacked the
# PI-903 symlink refusal (yard#904), so installing from it would spread, machine-wide, a guard a planted `.agents`
# symlink defeats. Preferring the source repo when present is the only ordering that cannot install a known-vulnerable guard.
PI_SRC="${PROJECT_INIT_SRC:-$(sh "$SRC/scope-roots.sh" --get HARBOR_SCOPE_SCAFFOLDER)}/templates/base/dot_agents/hooks/prod_guard.py"
# The mirror is the TARGET's own marketplace clone, never one CLAUDE_CONFIG_DIR points at.
# yard's marketplace and plugin names are its interface, read from contracts/scaffolder-plugins.tsv (harbor#999).
_spl() { awk -F'\t' -v k="$1" '$1 == k { print $2; exit }' "$SRC/../contracts/scaffolder-plugins.tsv" 2>/dev/null; }
PI_MKT="$(_spl marketplace)"; PI_WF="$(_spl workflow)"; PI_LC="$(_spl lifecycle)"
[ -n "$PI_MKT" ] && [ -n "$PI_WF" ] && [ -n "$PI_LC" ] || { log_fail "no yard plugin names at $SRC/../contracts/scaffolder-plugins.tsv"
  log_nofix "harbor#999: the marketplace, workflow and lifecycle rows name yard's plugins"; log_end; exit 1; }
PLUGIN_MIRROR="$DIR/plugins/marketplaces/$PI_MKT/plugins/$PI_WF/hooks/prod_guard.py"
if [ -f "$PI_SRC" ]; then PLUGIN="$PI_SRC"; SRC_KIND="upstream source repo"
else PLUGIN="$PLUGIN_MIRROR"; SRC_KIND="marketplace mirror (source repo absent)"; fi
S="$DIR/settings.json"
if [ ! -f "$S" ]; then
  log_fail "no settings.json at $S"
  log_nofix "harbor#56: prod-guard-install wires an existing Claude Code config dir"
  log_end; exit 1
fi
if [ ! -f "$PLUGIN" ]; then
  log_fail "no prod_guard.py at $PLUGIN"
  log_nofix "harbor#56: prod_guard.py comes from a yard checkout (PROJECT_INIT_SRC, else the registry's yard checkout)"
  log_end; exit 1
fi
log_note "source: $PLUGIN ($SRC_KIND)"

# Refuse to install a guard that a symlink defeats: `_find_config` locates where `safety.allow` is read, so a copy
# without the refusal lets a planted allowlist disable the deny table, and installing it ambiently spreads the bypass.
# Asserted on the CONTENT of whichever copy won, whatever the channel does later.
if ! grep -q 'is_symlink' "$PLUGIN"; then
  il_refuse "the selected prod_guard.py has no symlink refusal (PI-903): a planted .agents symlink would supply its own safety.allow and disable the deny table" \
    "none automatic — see yard#904 (ac85947); fix the source, then: $(il_cmd --apply)"
fi

# Verified at install time so the runtime never has to.
if ! command -v python3 >/dev/null 2>&1; then
  il_refuse "python3 is not on PATH, and the shim runs prod_guard.py with it" "$(pkg_hint python3)"
fi

G_DST="$DIR/hooks/prod_guard.py"
S_DST="$DIR/bin/prod-guard-ambient.sh"
CMD="/bin/sh $S_DST $G_DST"

# Wired as floor-install wires its vetoes, onFailure included (harbor#1277); a hook already wired gains the key.
ONFAIL="$(il_onfailure)"
NEW="$(il_merge_hook "$S" PreToolUse "Bash" "$CMD" "$ONFAIL")"

if [ "$IL_APPLY" -eq 0 ]; then
  log_note "guard: would copy $PLUGIN to $G_DST"
  log_note "shim: would copy $SRC/prod-guard-ambient.sh to $S_DST"
fi
# Name the mirror's staleness: it is what made the refusal above necessary. A plugin update or a scaffold from the mirror gets the guard it holds.
if [ -f "$PI_SRC" ] && [ -f "$PLUGIN_MIRROR" ] && ! cmp -s "$PI_SRC" "$PLUGIN_MIRROR"; then
  log_warn "the marketplace mirror differs from the source repo, so a plugin update or a scaffold from it gets another guard than this box runs"
  log_fix "claude plugin marketplace update $PI_MKT"
fi
# The mirror is what an update WOULD install; the loaded copy is the installed one, and a current mirror over a stale install read green (harbor#925).
INSTALLED="$DIR/plugins/installed_plugins.json"
if [ -f "$PI_SRC" ] && [ -f "$INSTALLED" ]; then
  # A project-scope record whose folder is gone is loaded by no session (harbor#709): named, never compared (harbor#1923).
  _gone=''; _nl='
'
  while IFS= read -r _gp; do
    if [ -z "$_gp" ] || [ -d "$_gp" ]; then continue; fi
    _gone="$_gone$_gp$_nl"
    log_note "an install record of $PI_WF names a folder that is gone, so no session loads it: $(printf '%s' "$_gp" | LC_ALL=C tr '[:cntrl:]' '?') (harbor#709)"
  done <<EOF
$(jq -r --arg id "$PI_WF@$PI_MKT" '[.plugins[$id][]? | select((.installPath // "") != "") | .projectPath // empty] | unique[]' "$INSTALLED" 2>/dev/null)
EOF
  # Fields split on \037, never a tab: IFS merges empty tab fields and @tsv escapes a tab in a path (review #932).
  _ins="$(jq -r --arg id "$PI_WF@$PI_MKT" --arg gone "$_gone" 'def f: if . == null or . == "" then "?" else tostring | gsub("[[:cntrl:]]"; "?") end;
      # One command per record, or none: a scope outside the four is no shell text, and a project record with no folder, or one no terminal can take, names no place to run it.
      def up: (.scope // "") as $s | (.projectPath // "") as $p
        | if (["", "user", "project", "local", "managed"] | index($s) | not) or ($p == "" and ($s == "project" or $s == "local")) or ($p | test("[[:cntrl:]]")) then empty
          else ("claude plugin update " + $id + (if $s == "" then "" else " --scope " + $s end)) as $c
            | if $p == "" then $c else "(cd \($p | @sh) && \($c))" end end;
      ($gone | split("\n") | map(select(. != ""))) as $g
      | [.plugins[$id][]? | select((.installPath // "") != "") | select((.projectPath // "") as $p | $g | index($p) | not)]
      | group_by(.installPath)[]
      | [(.[0].installPath | tostring), (.[0].version | f), ([.[] | "\(.scope | f):\(if (.projectPath // "") == "" then "-" else .projectPath | f end)"] | join(", ")),
         ([.[] | up] | unique | join("; "))]
      | join("\u001f")' "$INSTALLED" 2>/dev/null)" \
    || { _ins=""; log_warn "could not read $INSTALLED, so the installed plugin was not compared with the source repo"; }
  _us="$(printf '\037')"
  while IFS="$_us" read -r _ip _iv _iw _iu; do
    [ -n "$_ip" ] || continue
    if [ -f "$_ip/hooks/prod_guard.py" ] && cmp -s "$PI_SRC" "$_ip/hooks/prod_guard.py"; then
      log_ok "installed $PI_WF $_iv matches the source repo ($_iw)"; continue
    fi
    if [ -f "$_ip/hooks/prod_guard.py" ]; then _how="differs from the source repo"; else _how="has no hooks/prod_guard.py at $_ip"; fi
    log_warn "the INSTALLED $PI_WF $_iv $_how, and it is the copy Claude Code loads ($_iw)"
    if [ -n "$_iu" ]; then log_fix "$_iu"
    else log_nofix "its record in $INSTALLED, which names no project folder or no known scope to aim an update at (harbor#709)"; fi
  done <<EOF
$_ins
EOF
fi
# Enabled is not installed: with no record for its folder, a repo that names the plugin loads nothing and says nothing (a move or a
# rename leaves the record behind). harbor#709: fleet, zarija and client-dashboards were found so. A user-scope record serves every folder.
_recs="$(if [ -f "$INSTALLED" ]; then jq -c '.plugins | objects' "$INSTALLED" 2>/dev/null; else echo '{}'; fi || :)"   # no file yet: no record
_repos="$(sh "$SRC/scope-roots.sh" --repos 2>/dev/null || :)"
if [ -z "$_recs" ] || [ -z "$_repos" ]; then
  if [ -z "$_recs" ]; then _how="could not read $INSTALLED"; else _how="scope-roots.sh --repos named no repo"; fi
  log_warn "$_how, so no repo was checked for a plugin it enables without an install record (harbor#709)"
else
  _tab="$(printf '\t')"
  while IFS="$_tab" read -r _rn _rp; do
    [ -d "$_rp/.claude" ] || continue
    _rs="$_rp/.claude/settings.json"; [ -f "$_rs" ] || _rs=/dev/null
    _rl="$_rp/.claude/settings.local.json"; [ -f "$_rl" ] || _rl=/dev/null   # the local file wins: its false turns the plugin off here
    _rr="$(CDPATH='' cd -- "$_rp" && pwd -P)"
    for _pl in "$PI_WF" "$PI_LC"; do
      jq -es --arg id "$_pl@$PI_MKT" 'map(.enabledPlugins // {}) | add | .[$id] == true' "$_rs" "$_rl" >/dev/null 2>&1 || continue
      printf '%s' "$_recs" | jq -e --arg id "$_pl@$PI_MKT" --arg p "$_rp" --arg r "$_rr" 'any(.[$id][]?; (.installPath // "") != "" and ((.projectPath // "") as $q | $q == "" or $q == $p or $q == $r))' >/dev/null 2>&1 && continue
      log_warn "$_rn enables $_pl, but no install record names its folder, so no session there loads it (harbor#709)"
      _sc=local; if jq -e --arg id "$_pl@$PI_MKT" '.enabledPlugins[$id] == true' "$_rs" >/dev/null 2>&1; then _sc=project; fi
      log_fix "(cd $(jq -rn --arg p "$_rp" '$p | @sh') && claude plugin install $_pl@$PI_MKT --scope $_sc)"
    done
  done <<EOF
$_repos
EOF
fi
if [ "$(jq -r --arg c "$CMD" '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]?.command] | index($c) != null' "$S")" = true ]; then
  if [ -z "$ONFAIL" ] || [ "$(jq -r --arg c "$CMD" '[.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]? | select(.command == $c) | .onFailure // ""] | first' "$S")" = "$ONFAIL" ]; then
    log_ok "PreToolUse Bash: $CMD already wired"
  else
    log_note "PreToolUse Bash: $CMD is wired; would set onFailure $ONFAIL on it"
  fi
else
  log_note "PreToolUse Bash: would wire $CMD"
fi

il_stop
if [ "$IL_APPLY" -eq 0 ]; then
  [ "$IL_REFUSED" -eq 1 ] || il_apply_next prod-guard
  log_end; exit $?
fi

# Backups beside the run's log (never settings.json.bak.* in the config root).
{ il_backup "$S" && il_backup "$G_DST" && il_backup "$S_DST"; } || { log_end; exit 1; }
mkdir -p "$DIR/hooks" "$DIR/bin"
if ! { cp "$PLUGIN" "$G_DST.tmp.$$" && mv -f "$G_DST.tmp.$$" "$G_DST" \
       && cp "$SRC/prod-guard-ambient.sh" "$S_DST.tmp.$$" && chmod 0755 "$S_DST.tmp.$$" && mv -f "$S_DST.tmp.$$" "$S_DST"; }; then
  rm -f "$G_DST.tmp.$$" "$S_DST.tmp.$$"
  log_fail "could not install $G_DST or $S_DST"
  log_nofix "the cp/mv error above; the previous copies are in $IL_BK"
  log_end; exit 1
fi
log_ok "guard: copied $PLUGIN to $G_DST"
log_ok "shim: copied $SRC/prod-guard-ambient.sh to $S_DST"
# Their rows in the install manifest (install standard §3), each with its own source's commit: the guard
# comes from yard (or the marketplace mirror), the shim from this checkout.
il_source "$(dirname -- "$PLUGIN")"; il_manifest hooks/prod_guard.py
il_source "$SRC/.."; il_manifest bin/prod-guard-ambient.sh
il_manifest_write || { log_end; exit 1; }
il_write_json "$NEW" "$S" || { log_end; exit 1; }
log_ok "settings.json: PreToolUse Bash wired to the shim"
log_note "backup: $IL_BK"

# RE-PIN (as deploy-runtime-install.sh does): this run just wrote settings.json, so the teeth pin is stale by our own
# hand and would raise a drift alarm (and block B6). --repin adds no deny entry, so a withdrawn entry stays withdrawn.
if [ -f "$DIR/.helm-floor-teeth" ] || [ -f "$DIR/.sec0-baseline.sha256" ]; then
  # floor-deny takes this run's own target, --live or --dir (the install standard, harbor#800).
  if il_run sh "$SRC/admission-deny.sh" --repin >/dev/null 2>&1; then
    log_ok "re-pinned: teeth + sec0 baseline now match the settings.json just written"
  else
    log_fail "admission-deny.sh could not re-pin the teeth and sec0 baseline for $DIR"
    log_fix "sh $SRC/admission-deny.sh --repin $(il_spell)"
  fi
fi

# Prove the installed pair actually answers, rather than asserting it did.
PAY='{"session_id":"install-verify","cwd":"/","hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"gcloud sql instances delete prod-db"}}'
OUT="$(printf '%s' "$PAY" | /bin/sh "$S_DST" "$G_DST" 2>&1 || true)"
case "$OUT" in
  *'"permissionDecision": "ask"'*|*'"permissionDecision":"ask"'*) _asks=1 ;;
  *) _asks=0 ;;
esac
if [ "$_asks" -eq 1 ]; then
  log_ok "verified: a destructive gcloud command now returns ask"
else
  log_fail "the installed pair did not ask for a destructive gcloud command; it printed: $(printf '%s' "$OUT" | cut -c1-200)"
  log_nofix "harbor#56; the previous install is in $IL_BK"
fi
log_end; exit $?
