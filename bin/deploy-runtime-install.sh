#!/usr/bin/env sh
# L0-5c (harbor#59) — install the Helm RUNTIME, which is not the floor (the install standard, harbor#765).
#   sh deploy-runtime-install.sh (--live | --dir PATH)           DRY RUN (the default): the plan, nothing written
#   sh deploy-runtime-install.sh --apply (--live | --dir PATH)   write, backing up first beside the run's log
#   --accept-loss   install even though this source lacks commits already installed (install-stamp)
#
# A second installer, apart from admission-install.sh: the runtime that installs no guard and wires no PreToolUse hook, so
# a withheld floor does not hold back the work-log library or the statusline. Append-only on hooks, backup first, re-pins.
# harbor#59, harbor#1860
set -eu

SRC="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
. "$SRC/library-log.sh"
. "$SRC/deploy-install-lib.sh"
log_init runtime-install
# The target, --help and every flag come from install-lib (lint D7): physical paths, --live only by
# flag, CLAUDE_CONFIG_DIR never picking the dir (harbor#52, P11-01, harbor#765).
il_parse "$@"
il_target
DIR="$IL_TARGET"
# The commit column of this run's .harbor-manifest rows (install standard §3): the checkout it runs from.
il_source "$SRC/.."
REFRESH="${HARBOR_STATUS_LINE_REFRESH:-30}"  # 30 s, not 10: every open session renders the glyph, ~0.35 s CPU each (harbor#1633)
# Whole seconds, 1 or more: jq --argjson exited 2 on text, and wrote 0, -5 or 2.5 into settings.json (harbor#1633).
case "$REFRESH" in ''|*[!0-9]*|0*)
  log_fail "HARBOR_STATUS_LINE_REFRESH is '$REFRESH', not a whole number of seconds from 1"
  log_fix "unset HARBOR_STATUS_LINE_REFRESH (the default is 30), or set it to a number such as 30"
  log_end; exit 1 ;;
esac
if ! command -v jq >/dev/null 2>&1; then
  log_fail "jq is required, and is not on PATH"
  log_fix "$(pkg_hint jq)"
  log_end; exit 1
fi
# Same idiom as guard-lib's floor_sha: sha256sum where it exists, shasum elsewhere. Used to detect the
# content pins this install invalidates, never to write one.
S="$DIR/settings.json"
if [ ! -f "$S" ]; then
  log_fail "no settings.json at $S"
  log_nofix "docs/how-to/harden-the-host.md — a config dir Claude Code has started in once"
  log_end; exit 1
fi

# Each file ships here because an installed script, job or hook needs it and no other installer puts it there, or because the
# copy a person or a schedule runs must be one a session cannot edit. An installed caller brings every script it reaches.
# File by file: docs/explanation/code-cases/bin-deploy-runtime-install.md (harbor#313, #765, #1050, #1895)
FILES="scope-roots.sh status-fleet-watch.sh status-outcome-metrics.sh check-run.sh check-manual-run.sh agent-idle-check.sh status-network.sh status-disk.sh library-admission.sh access-confinement.sh memory-log-token-save.sh lint-findings-run.sh eval-redteam-corpus-run.sh eval-guard-sample.sh eval-guard-sample.py standard-fleet-names-run.sh ticket-note.sh reply-shape.sh session-subagent-check.sh session-autocompact.sh session-cleanup.sh context-resolve.sh admission-deny.sh admission-install.sh deploy-install-stamp.sh gate-merged-check.sh status-fleet-glyph.sh status-tasks.sh status-subagent-glyph.sh context-peers.sh status-fleet-snapshot-refresh.sh housekeeping-clean.sh ci-queue.sh ci-main-tip-verdict.sh ci-github-plan.sh ci-runner-switch.sh ci-runners.sh ci-lost-job.sh ci-governor.sh ci-governor-hook.sh session-verdicts.sh admission-observe-report.sh deploy-restore.sh test-sandbox-make.sh worklog-push.sh memory-harvest.sh alert-probe.sh alert-notify.sh status-usage-aggregate.sh audit-triage-run.sh audit-triage.sh admission-verify.sh admission-decider-set.sh drift-renew-check.sh memory-store-check.sh context-budget.sh drift-reference-check.sh doc-cited-paths.awk failure-observe.sh library-log.sh deploy-install-lib.sh library-fs.sh library-hub.sh library-alert.sh status-obligations.sh ci-runners-fleet-lib.sh ci-runners-provision-lib.sh ci-runners-github-lib.sh ci-runners-watch-lib.sh gate-merge-stack.sh gate-merge-stack-resolve.py gate-merge-check.sh policy-check.sh event-dispatch.sh event-bus.sh audit-stream-lib.sh audit-collector-check.sh session-state.sh session-react-lib.sh session-notify.sh session-save-now.sh session-ci-watch.sh ci-wait.sh session-cleanup-report.sh session-check.sh session-title.sh status-suggest.sh box-tests.sh member-tests.sh library-git-safe.sh library-clipboard.sh context-compaction-digest.sh memory-secret-scan.sh reply-handover.sh access-chrome-mcp.py access-chrome-mcp.ts access-chrome-read.ts access-browser-agent.sh access-browser-tracker.mjs access-redact.sh access.sh access-get.sh access-oauth.sh secret access-desktop-mcp.ts access-desktop.sh"
# THE CORE SHARE (harbor#1436, standards/naming/kit.tsv): a clean box gets the registers and tools a system is built from, so `harbor
# scope install` plus this installer leave an empty but valid register set. The tools join FILES; each core-share register joins DATA
# as bin/standards/naming/<name>, cut to the core share by standard-kit.sh --core-file (a clean system has no hub controls and no legacy).
_KIT="$SRC/standard-kit.sh"
CORE_REGS=""
if [ -f "$_KIT" ] && [ -f "$SRC/../standards/naming/kit.tsv" ]; then
  FILES="$(printf '%s %s\n' "$FILES" "$(sh "$_KIT" --root "$SRC/.." --core-tools | tr '\n' ' ')" | tr ' ' '\n' | awk 'NF && !seen[$0]++' | tr '\n' ' ' | sed 's/ $//')"
  CORE_REGS="$(sh "$_KIT" --root "$SRC/.." --core | tr '\n' ' ')"
fi
# The restore-path suite and the harness it sources, as <checkout path>:<config-dir path> (harbor#727).
# Same relative layout as the repo, so bin/recover-test.sh finds ../lib/core.sh with no checkout.
SUITE="tests/deploy/restore/recover.test.sh:bin/recover-test.sh tests/lib/core.sh:lib/core.sh"
# Data files an installed script reads from its own directory, as <checkout path>:<config-dir path>. Inside bin/, which the
# snapshot set already covers and where no working tree's branch decides what they say (harbor#1115, #1149).
DATA="contracts/obligation-kinds.tsv:bin/obligation-kinds.tsv contracts/merge-stack-union.txt:bin/merge-stack-union.txt contracts/required-checks.tsv:bin/required-checks.tsv docs/reference/checks.md:bin/docs/reference/checks.md contracts/event-rules.tsv:bin/event-rules.tsv contracts/session-waiting.tsv:bin/session-waiting.tsv contracts/repo-slug.txt:bin/repo-slug.txt contracts/roots.tsv:bin/roots.tsv standards/naming/repo-kinds.tsv:bin/repo-kinds.tsv standards/naming/controls.tsv:bin/controls.tsv contracts/agent-architectures.tsv:bin/agent-architectures.tsv contracts/manual-jobs.tsv:bin/manual-jobs.tsv contracts/browser-agent-hosts.txt:bin/contracts/browser-agent-hosts.txt contracts/browser-blocked-hosts.txt:bin/contracts/browser-blocked-hosts.txt contracts/human-check-words.txt:bin/contracts/human-check-words.txt contracts/browser-tracker.txt:bin/contracts/browser-tracker.txt contracts/browser-script.tsv:bin/contracts/browser-script.tsv contracts/browser-shared-suffix.txt:bin/contracts/browser-shared-suffix.txt contracts/live-change-words.txt:bin/contracts/live-change-words.txt contracts/desktop-agent-bundles.txt:bin/contracts/desktop-agent-bundles.txt contracts/credential-patterns.tsv:bin/contracts/credential-patterns.tsv contracts/secret-legacy-refs.txt:bin/contracts/secret-legacy-refs.txt"
for _cr in $CORE_REGS; do DATA="$DATA standards/naming/$_cr:bin/standards/naming/$_cr"; done
# manual-jobs.tsv: the statusline's DUE token reads it beside itself once installed (it has no checkout above it). On the DATA line,
# not appended after it: drift-install reads the mapping from that one line, and an appended pair read as unsourced.

# scope-roots.sh (harbor#966) with its table bin/roots.tsv: ci-runners, fleet-snapshot-refresh and deploy-fleet find a sibling checkout
# through the repo registry from here; scope-roots.sh reads roots.tsv beside itself when it has no contracts/ above it.
# repo-kinds.tsv likewise: the installed scope-roots.sh --registry-check judges the kind column against it (harbor#961).
# controls.tsv: the installed injection engine reads each pack's mode from its row, beside itself (harbor#1422).

# Updated only where it is ALREADY installed, never installed here: B6 on a box without its scanners blocks every
# session, and admission-install.sh --with-b6 is the one opt-in. Without this its fixes never reach the box (harbor#103).
REFRESH_ONLY="admission-integrity.sh"
# INSTALLED UNDER AN OLD NAME COUNTS AS INSTALLED (harbor#961 W6). A box that opted into B6 before the rename holds
# guard-integrity.sh, and a presence test on the new name alone would never refresh it again: the old gate would go
# on judging a floor wired under the new names. So the refresh is owed when the file, or a regular file at one of
# the old names standards/naming/renames.tsv records for it, is in bin/; the copy goes under the new name, and
# floor-install (which owns the pins) retires the old one.
_refresh_old() { # <name> -> the first old name of it installed here, or 1
  for _rf_o in $(il_renamed_old "$SRC/.." "$1"); do
    [ -f "$DIR/bin/$_rf_o" ] && [ ! -L "$DIR/bin/$_rf_o" ] && { printf '%s\n' "$_rf_o"; return 0; }
  done
  return 1
}
# THE WORK-LOG REPO'S PRE-PUSH GATE (G1): worklog/pre-push into <dir>/MEMORY's own hooks/, which was a hand `cp`.
# Only <dir>/MEMORY, never HARBOR_MEMORY_LOG_DIR: a --dir run must not reach the live store. Skipped under a
# core.hooksPath (a shared hooks dir is not this repo's) and without gitleaks (the hook is fail-closed, so it
# would block every work-log push).
WL_SRC="$SRC/../worklog/pre-push"; WL_DEST=''; WL_WHY=''
if [ ! -f "$WL_SRC" ]; then WL_WHY="this checkout has no worklog/pre-push"
elif ! _wl_gd="$(git -C "$DIR/MEMORY" -c core.fsmonitor=false rev-parse --absolute-git-dir 2>/dev/null)" \
     || [ "$(_il_phys "$(git -C "$DIR/MEMORY" rev-parse --show-toplevel 2>/dev/null)")" != "$(_il_phys "$DIR/MEMORY")" ]; then
  WL_WHY="no work-log repo at $DIR/MEMORY"
elif [ -n "$(git -C "$DIR/MEMORY" config --get core.hooksPath 2>/dev/null)" ]; then
  WL_WHY="$DIR/MEMORY sets core.hooksPath, so its hooks are not in its own git dir; install worklog/pre-push there by hand"
elif ! command -v gitleaks >/dev/null 2>&1; then
  WL_WHY="gitleaks is not on PATH, and the hook blocks every push without it ($(pkg_hint gitleaks))"
else WL_DEST="$_wl_gd/hooks/pre-push"; fi


# ── ONE-WORD COMMANDS ARE NOT THIS INSTALLER'S (harbor#708) ─────────────────
# `idea`, `memory`, `gcx` and `gcloud` were linked here (LINK_CMDS) AND by shim-install from
# contracts/shims.tsv: two owners of one path, which is how a link gets repointed twice with nobody
# saying which won. shims.tsv is the one owner of ~/.local/bin now; this installer never touches it.


RESOLVER_HOOK="/bin/sh $DIR/bin/context-resolve.sh"
# The hook engines (hooks/<engine>/, D-88) are wired by bin/deploy-hooks.sh from their manifests, after their files
# are copied: desired state for harbor's own entries, <engine>.off, and a binding removed by hand stays removed.
# The why of each binding is in its manifest (harbor#1272).
HOOKS="$SRC/deploy-hooks.sh"
_src() { printf '%s/../%s' "$SRC" "$(il_src "$SRC/.." "$1")"; }  # FILES are installed names; an engine's bytes are in its folder

# Append-only hook merge: add the command if no entry already carries it. Compares
# the COMMAND STRING, so re-running is idempotent and an operator's own hook in
# the same event is never touched.
merge_session_hook() { # <settings-json-text> <command>
  # Same shape as admission-install.sh's merge_hook, a matcher-"" bucket: two shapes wired one hook twice (harbor#95).
  printf '%s' "$1" | jq --arg c "$2" '
    .hooks //= {} | .hooks.SessionStart //= []
    | if ([.hooks.SessionStart[]?.hooks[]?.command // empty] | index($c)) then .
      else .hooks.SessionStart += [{matcher: "", hooks: [{type: "command", command: $c}]}] end'
}

NEW="$(cat "$S")"
NEW="$(merge_session_hook "$NEW" "$RESOLVER_HOOK")"
# Both glyph keys in one pass: the harness calls the subagent script only when settings.json names it. No refreshInterval
# on the subagent key (the schema has none). It leaves the teeth pin alone; the B8 re-pin is still owed (harbor#1860).
NEW="$(printf '%s' "$NEW" | jq --arg c "/bin/sh $DIR/bin/status-fleet-glyph.sh" \
                               --arg sc "/bin/sh $DIR/bin/status-subagent-glyph.sh" --argjson r "$REFRESH" '
  .statusLine = {type: "command", command: $c, refreshInterval: $r}
  | .subagentStatusLine = {type: "command", command: $sc}')"

if [ "$IL_APPLY" -eq 1 ]; then log_head "apply to $DIR"; else log_head "plan for $DIR (dry run: nothing is written)"; fi
# A half install is worse than none: every file the payload names must be here before anything is.
_missing=0
for f in $FILES $REFRESH_ONLY; do
  [ -f "$(_src "$f")" ] && continue
  _missing=1
  log_fail "$f is missing from $SRC — refusing a half install"
  log_nofix "a checkout, or an installed copy, carrying every file deploy-runtime-install.sh names in FILES"
done
for _p in $SUITE; do
  [ -f "$SRC/../${_p%%:*}" ] && continue
  _missing=1
  log_fail "${_p%%:*} is missing from $SRC/.. — refusing a half install"
  log_nofix "a harbor checkout (the restore-path suite ships from its tests/)"
done
for _p in $DATA; do
  [ -f "$SRC/../${_p%%:*}" ] && continue
  _missing=1
  log_fail "${_p%%:*} is missing from $SRC/.. — refusing a half install"
  log_nofix "a harbor checkout (an installed script reads this data file beside bin/)"
done
[ -f "$SRC/check-registry-generate.sh" ] || {
  _missing=1
  log_fail "check-registry-generate.sh is missing from $SRC — refusing a half install"
  log_nofix "a harbor checkout (the register is installed composed with the private layer's rows)"
}
[ -f "$SRC/gate-required-generate.sh" ] || {
  _missing=1
  log_fail "gate-required-generate.sh is missing from $SRC — refusing a half install"
  log_nofix "a harbor checkout (the required-checks list is installed composed with the private layer's rows)"
}
[ "$_missing" -eq 0 ] || { log_end; exit 1; }
# THE REGISTER INSTALLS COMPOSED (harbor#1149): bin/docs/reference/checks.md is core docs/reference/checks.md plus the private layer's rows
# when that layer holds a checks.md, and exactly core when it does not, so a reader has ONE registry to open.
# A fragment that does not parse refuses the install; it is never dropped and the box left without its client rows.
CK_SRC="$SRC/../docs/reference/checks.md"
CK_TMP="$(mktemp "${TMPDIR:-/tmp}/runtime-install-checks.XXXXXX")" || { log_fail "could not make a temp file for the composed register"; log_nofix "TMPDIR"; log_end; exit 1; }
RC_TMP="$(mktemp "${TMPDIR:-/tmp}/runtime-install-required.XXXXXX")" || { log_fail "could not make a temp file for the composed required-checks list"; log_nofix "TMPDIR"; log_end; exit 1; }
trap 'rm -f "$CK_TMP" "$RC_TMP" "$RC_TMP.new" "$CK_TMP.in" "$CK_TMP.hooks" "$CK_TMP.mj" "$CK_TMP".core.*' EXIT
# The packs installed here (checks.d/<repo-id>.md, written by pack.sh) are composed in too, so reinstalling the runtime never drops their rows.
if _ck_err="$(sh "$SRC/check-registry-generate.sh" --core "$SRC/../docs/reference/checks.md" --packs "$DIR/checks.d" 2>&1 >"$CK_TMP")"; then CK_SRC="$CK_TMP"
else
  il_refuse "the private layer's checks.md or an installed pack's does not compose into the register: $(printf '%s' "$_ck_err" | sed -n 's/^.*FAIL[: ]*//p' | head -1)" \
    "sh $SRC/check-registry-generate.sh --packs '$DIR/checks.d'   # names the line; the private layer is contracts/private-layer.md, a pack's is contracts/pack.md"
fi
# THE REQUIRED-CHECKS LIST INSTALLS COMPOSED TOO (harbor#1149): bin/required-checks.tsv is harbor's own rows plus the private
# layer's required-checks.tsv (the rows whose repo cannot be named in core), and exactly core when that layer has none. An installed gate-merge-stack
# has no scope-roots.sh to find a layer with, so it reads the sum from beside itself. A file that does not compose refuses the install.
RC_SRC="$SRC/../contracts/required-checks.tsv"
if _rc_err="$(sh "$SRC/gate-required-generate.sh" --core "$SRC/../contracts/required-checks.tsv" 2>&1 >"$RC_TMP")"; then RC_SRC="$RC_TMP"
else
  il_refuse "the private layer's required-checks.tsv does not compose with core's: $(printf '%s' "$_rc_err" | sed -n 's/^.*FAIL[: ]*//p' | head -1)" \
    "sh $SRC/gate-required-generate.sh   # names the line; the private layer is contracts/private-layer.md"
fi
# THE PRIVATE LAYER'S MANUAL JOBS INSTALL AS A COPY (harbor#1630): bin/manual-jobs-private.tsv is <private layer>/manual-jobs.tsv byte for byte, so `harbor run`,
# `harbor due` and the statusline read the jobs from beside themselves, as they read core's, and a row added to the live checkout does nothing until this runs
# (a session can edit that checkout; it cannot write here). A row check-manual-run.sh refuses (a core id, a path as the script, no why) refuses the install, as a
# checks.md row that does not compose does. No file in the layer removes the installed copy, and says which jobs that drops.
MJ_PRIV="${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}/manual-jobs.tsv"; MJ_DEST="$DIR/bin/manual-jobs-private.tsv"; MJ_IN=""; MJ_GONE=0; [ -e "$MJ_PRIV" ] || MJ_GONE=1
if [ -e "$MJ_PRIV" ]; then
  if _mj_rows="$(sh "$SRC/check-manual-run.sh" --private-rows --file "$MJ_PRIV" 2>/dev/null)" \
     && [ -z "$(printf '%s\n' "$_mj_rows" | awk -F'\t' '$1 == "bad"')" ]; then MJ_IN="$MJ_PRIV"
  else
    il_refuse "the private layer's manual-jobs.tsv has a row that harbor run refuses: $(printf '%s\n' "$_mj_rows" | awk -F'\t' '$1 == "bad" { printf "line %s: %s", $2, $3; exit }')" \
      "sh $SRC/check-manual-run.sh --private-rows --file '$MJ_PRIV'   # names every row; the format is contracts/private-layer.md"
  fi
fi
_mj_ids() { awk -F'\t' '!/^#/ && NF >= 4 { print $1 }' "$1" 2>/dev/null | sort -u; }
data_src() { case "$1" in standards/naming/*:bin/standards/naming/*) _cf="${1%%:*}"; _cf="${_cf##*/}"; sh "$_KIT" --root "$SRC/.." --core-file "$_cf" > "$CK_TMP.core.$_cf" && printf '%s' "$CK_TMP.core.$_cf" ;; *) case "${1%%:*}" in docs/reference/checks.md) printf '%s' "$CK_SRC" ;; contracts/required-checks.tsv) printf '%s' "$RC_SRC" ;; *) printf '%s' "$SRC/../${1%%:*}" ;; esac ;; esac; } # <checkout path>:<config-dir path> -> the bytes to install
for f in $FILES; do
  if [ ! -f "$DIR/bin/$f" ]; then log_note "bin/$f (new)"
  elif cmp -s "$(_src "$f")" "$DIR/bin/$f"; then log_note "bin/$f (replace, identical)"
  else log_note "bin/$f (replace)"; fi
done
for _p in $SUITE; do
  if [ -f "$DIR/${_p#*:}" ]; then log_note "${_p#*:} (replace)"; else log_note "${_p#*:} (new)"; fi
done
for _p in $DATA; do
  if [ -f "$DIR/${_p#*:}" ]; then log_note "${_p#*:} (replace)"; else log_note "${_p#*:} (new)"; fi
done
if [ -n "$MJ_IN" ]; then
  if [ -f "$MJ_DEST" ]; then log_note "bin/manual-jobs-private.tsv (replace)"; else log_note "bin/manual-jobs-private.tsv (new)"; fi
fi
if [ -f "$MJ_DEST" ] && { [ -n "$MJ_IN" ] || [ "$MJ_GONE" = 1 ]; }; then
  if [ -n "$MJ_IN" ]; then _mj_ids "$MJ_IN" > "$CK_TMP.mj"; _mjdrop="$(_mj_ids "$MJ_DEST" | comm -23 - "$CK_TMP.mj" | paste -sd' ' -)"
  else _mjdrop="$(_mj_ids "$MJ_DEST" | paste -sd' ' -)"; fi
  [ -z "$_mjdrop" ] || log_warn "bin/manual-jobs-private.tsv DROPS the private manual job(s) $_mjdrop: harbor run no longer resolves them (the row left the layer's manual-jobs.tsv, or the layer is not found)"
  [ -n "$MJ_IN" ] || log_note "bin/manual-jobs-private.tsv (removed: the private layer has no manual-jobs.tsv)"
fi
if [ "$RC_SRC" = "$RC_TMP" ] && ! cmp -s "$RC_TMP" "$SRC/../contracts/required-checks.tsv"; then
  log_note "bin/required-checks.tsv is composed: core plus $(( $(grep -c '^[^#[:space:]]' "$RC_TMP") - $(grep -c '^[^#[:space:]]' "$SRC/../contracts/required-checks.tsv") )) row(s) from the private layer"
fi
# A merge gate that gets smaller is the one change of this install the operator must see at the approval, and the private layer's
# file (not a protected path) is how it can: a row of the installed list that the new list lacks is named, not just counted.
if [ -f "$DIR/bin/required-checks.tsv" ]; then
  grep '^[^#[:space:]]' "$RC_SRC" 2>/dev/null | sort -u > "$RC_TMP.new" || :
  _rcdrop="$(grep '^[^#[:space:]]' "$DIR/bin/required-checks.tsv" 2>/dev/null | sort -u | comm -23 - "$RC_TMP.new" | tr '\t' ' ')" || _rcdrop=""
  if [ -n "$_rcdrop" ]; then
    log_warn "bin/required-checks.tsv DROPS $(printf '%s\n' "$_rcdrop" | wc -l | tr -d ' ') required-check row(s) the installed copy has, so those repos' local merge gate gets smaller: $(printf '%s\n' "$_rcdrop" | paste -sd';' - | sed 's/;/; /g') (a row left core or the private layer's required-checks.tsv, or the layer is not found)"
  fi
fi
if [ "$CK_SRC" = "$CK_TMP" ] && ! cmp -s "$CK_TMP" "$SRC/../docs/reference/checks.md"; then
  _nreg() { awk '/^## / { p = ($0 ~ /^## Register/) } p && /^\| `/ { n++ } END { print n + 0 }' "$1"; }
  log_note "bin/docs/reference/checks.md is composed: core plus $(( $(_nreg "$CK_TMP") - $(_nreg "$SRC/../docs/reference/checks.md") )) register row(s) from the private layer and installed packs"
fi
# Named in the dry run whether or not it will be touched. "skip" is the answer to
# a question the operator would otherwise have to go read the source to settle —
# whether this installer is about to put a session-blocking gate on a box that
# never asked for one. Silence would read as "not considered".
for f in $REFRESH_ONLY; do
  if [ -f "$DIR/bin/$f" ]; then log_note "bin/$f (refresh — already installed)"
  elif _ro="$(_refresh_old "$f")"; then log_note "bin/$f (refresh — installed here under its old name $_ro, harbor#961)"
  else log_skip "bin/$f — not installed here; B6 installs only via admission-install.sh --with-b6"; fi
done
log_note "statusLine → command + refreshInterval ${REFRESH}s"
# ANNOUNCED FOR THE SAME REASON THE PINS ARE (harbor#275): a settings.json key the
# dry run never mentions is a key the operator did not know this installer owns.
log_note "subagentStatusLine → command (one row per live subagent)"
log_note "SessionStart += context-resolve.sh (append-only, idempotent)"
log_note "Stop, PostToolUseFailure and the rest: the hook engines, as bin/deploy-hooks.sh plans them below"
log_skip "one-word commands (idea, memory, gcx, gcloud): contracts/shims.tsv owns them, through shim-install (harbor#708)"
# The engines' wiring, asked of the renderer here as in --apply, so a bad manifest refuses the dry run too.
if _hk_plan="$(sh "$HOOKS" --plan "$DIR" --root "$SRC/.." --installer runtime-install 2>"$CK_TMP.hooks")"; then
  while IFS="$(printf '\t')" read -r _hv _he _hev _hm _ht; do
    [ -n "$_hv" ] || continue
    case "$_hv" in
      off) log_skip "$_hev: $_he.sh NOT wired: $DIR/$_he.off is present; to re-enable: rm it, then re-run" ;;
      removed) log_skip "$_hev: $_he.sh NOT wired: it was removed from settings.json by hand; to re-enable: add it back to $DIR/settings.json, and the next run keeps it" ;;
      *) log_note "$_hev ($_hm): $_he.sh — $_hv" ;;
    esac
  done <<EOF
$_hk_plan
EOF
else
  il_refuse "the hook engines' manifests do not render: $(sed -n 's/^.*FAIL[: ]*//p' "$CK_TMP.hooks" | head -1)" "sh $HOOKS --check"
fi
_hk_moves="$(printf '%s\n' "${_hk_plan:-}" | grep -cE '^(wire|prune)' || :)"
if [ "$(jq -S '{statusLine, subagentStatusLine, hooks}' "$S")" = "$(printf '%s' "$NEW" | jq -S '{statusLine, subagentStatusLine, hooks}')" ] && [ "$_hk_moves" = 0 ]
then log_ok "settings.json already carries every key and hook above"
else log_note "settings.json: the keys and hooks above would be merged in"; fi

if [ -z "$WL_DEST" ]; then log_skip "work-log pre-push: $WL_WHY"
elif cmp -s "$WL_SRC" "$WL_DEST"; then log_ok "work-log pre-push: $WL_DEST is current"
elif [ -f "$WL_DEST" ]; then log_note "work-log pre-push: $WL_DEST (replace)"
else log_note "work-log pre-push: $WL_DEST (new)"; fi

# ── would this deploy REMOVE work that is already installed? (harbor#115) ────
# Asked in BOTH modes, and now a refusal in both (the install standard's dry-run rule): a dry
# run that exits 0 over a regression is how deploy's plan phase missed the apply that failed.
# "The check said no" and "the check could not run" stay two answers (harbor#313).
if [ ! -f "$SRC/deploy-install-stamp.sh" ]; then
  il_refuse "the regression check could not run: deploy-install-stamp.sh is not beside this script ($SRC)" \
    "sh ~/port/harbor/bin/deploy-runtime-install.sh --apply $(il_spell)"
elif _st="$(sh "$SRC/deploy-install-stamp.sh" --check "$DIR" runtime-install 2>&1)"; then
  log_ok "no regression against what is installed (install-stamp)"
else
  il_loss "this source lacks work already installed in $DIR ($(printf '%s\n' "$_st" | sed -n 's/^  FAIL: //p' | head -1))" \
    "$(il_cmd --apply --accept-loss)"
  while IFS= read -r _l; do [ -z "$_l" ] || log_note "$_l"; done <<EOF
$(printf '%s\n' "$_st" | sed -n 's/^  note: //p')
EOF
fi
il_stop
if [ "$IL_APPLY" -eq 0 ]; then
  il_renamed_retire "$SRC/.." 0 $FILES $REFRESH_ONLY
  [ "$IL_REFUSED" -eq 1 ] || il_apply_next runtime
  log_end; exit $?
fi

mkdir -p "$DIR/bin"
il_backup "$S" || { log_end; exit 1; }
# The pre-run bytes of every file this run REPLACES with different content; identical bytes lose nothing.
for f in $FILES $REFRESH_ONLY; do
  if [ -f "$DIR/bin/$f" ] && ! cmp -s "$(_src "$f")" "$DIR/bin/$f"; then il_backup "$DIR/bin/$f" || { log_end; exit 1; }; fi
done
for _p in $SUITE $DATA; do
  if [ -f "$DIR/${_p#*:}" ] && ! cmp -s "$(data_src "$_p")" "$DIR/${_p#*:}"; then il_backup "$DIR/${_p#*:}" || { log_end; exit 1; }; fi
done
if [ -f "$MJ_DEST" ] && { [ "$MJ_GONE" = 1 ] || { [ -n "$MJ_IN" ] && ! cmp -s "$MJ_IN" "$MJ_DEST"; }; }; then il_backup "$MJ_DEST" || { log_end; exit 1; }; fi
for f in $FILES; do il_install_exec "$(_src "$f")" "$DIR/bin/$f"; il_manifest "bin/$f"; done
log_ok "copied $(printf '%s\n' $FILES | wc -l | tr -d ' ') files into $DIR/bin"
# The old names this payload's renames left (harbor#949); a pinned one is floor-install's.
il_renamed_retire "$SRC/.." 0 $FILES $REFRESH_ONLY || { log_end; exit 1; }
for _p in $SUITE; do
  mkdir -p "$DIR/$(dirname "${_p#*:}")"
  case "${_p#*:}" in
    bin/*) il_install_exec "$SRC/../${_p%%:*}" "$DIR/${_p#*:}" ;;
    *) cp "$SRC/../${_p%%:*}" "$DIR/${_p#*:}"; chmod 0644 "$DIR/${_p#*:}" ;;
  esac
  il_manifest "${_p#*:}"
done
for _p in $DATA; do
  mkdir -p "$DIR/$(dirname "${_p#*:}")"; cp "$(data_src "$_p")" "$DIR/${_p#*:}"; chmod 0644 "$DIR/${_p#*:}"
  il_manifest "${_p#*:}"
done
log_ok "data files read beside bin/: $(for _p in $DATA; do printf '%s ' "${_p#*:}"; done | sed 's/ $//')"
if [ -n "$WL_DEST" ] && ! cmp -s "$WL_SRC" "$WL_DEST"; then
  [ ! -f "$WL_DEST" ] || il_backup "$WL_DEST" || { log_end; exit 1; }
  mkdir -p "$(dirname "$WL_DEST")"
  il_install_exec "$WL_SRC" "$WL_DEST" || { log_end; exit 1; }
  log_ok "work-log pre-push: worklog/pre-push installed at $WL_DEST"
fi
if [ -n "$MJ_IN" ]; then
  cp "$MJ_IN" "$MJ_DEST"; chmod 0644 "$MJ_DEST"; il_manifest "bin/manual-jobs-private.tsv"
  log_ok "bin/manual-jobs-private.tsv: the private layer's $(_mj_ids "$MJ_IN" | wc -l | tr -d ' ') manual job(s), read by harbor run and harbor due"
elif [ "$MJ_GONE" = 1 ] && [ -f "$MJ_DEST" ]; then rm -f "$MJ_DEST"; log_ok "bin/manual-jobs-private.tsv removed: the private layer has no manual-jobs.tsv"; fi
log_ok "the restore-path suite and its harness: $(for _p in $SUITE; do printf '%s ' "${_p#*:}"; done | sed 's/ $//')"
# The floor suite's payloads, one per line (C command, P path): failure-capture takes the suite's own traffic out of its
# recurrence count. Payloads only, not +x, beside the scripts where the floor defends them (harbor#727, harbor#1860).
_ftd="$SRC/../tests/admission/baseline"   # harbor#961 W2: the floor suite, its parts and their fixture
if [ -f "$_ftd/baseline.test.sh" ]; then
  for _ftf in "$_ftd"/fixture.sh "$_ftd"/*.test.sh; do
    [ -f "$_ftf" ] || continue
    sed -n "s/.*bash_j '\([^']*\)'.*/C\1/p" "$_ftf"
    sed -n 's/.*edit_j [A-Za-z][A-Za-z]* "\([^"]*\)".*/P\1/p' "$_ftf"
  done | sort -u > "$DIR/bin/.helm-suite-payloads"
  chmod 0644 "$DIR/bin/.helm-suite-payloads"
fi
# The refresh-only copy, guarded by presence. Note the test is on $DIR/bin/$f and
# not on a flag: the box itself is the record of whether B6 was opted into, and
# it cannot go stale the way a flag can.
_b6_refreshed=""
for f in $REFRESH_ONLY; do
  [ -f "$DIR/bin/$f" ] || _refresh_old "$f" >/dev/null || continue
  il_install_exec "$(_src "$f")" "$DIR/bin/$f"; il_manifest "bin/$f"
  _b6_refreshed="${_b6_refreshed}${_b6_refreshed:+ }$f"
done
if [ -n "$_b6_refreshed" ]; then log_ok "b6: $_b6_refreshed refreshed (already installed here)"
else log_skip "b6: not installed here — admission-integrity.sh left alone"; fi
# The engines' entries, rendered now that their files are in $DIR/bin: the renderer refuses to wire a script not there.
printf '%s' "$NEW" > "$CK_TMP.in"
NEW="$(sh "$HOOKS" --settings "$DIR" --in "$CK_TMP.in" --root "$SRC/.." --installer runtime-install 2>"$CK_TMP.hooks")" \
  || { log_fail "the hook engines' wiring did not render: $(sed -n 's/^.*FAIL[: ]*//p' "$CK_TMP.hooks" | head -1)"; log_nofix "sh $HOOKS --check"; log_end; exit 1; }
il_write_json "$NEW" "$S" || { log_end; exit 1; }
sh "$HOOKS" --record "$DIR" --root "$SRC/.." --installer runtime-install >/dev/null 2>"$CK_TMP.hooks" \
  || log_warn "settings.json is written, but what is wired was not recorded, so a binding removed by hand may come back on the next run: $(sed -n 's/^.*FAIL[: ]*//p' "$CK_TMP.hooks" | head -1)"
log_ok "settings.json: statusLine, subagentStatusLine and the hooks merged; the old bytes are in $IL_BK"

# This install just replaced content-pinned files, and B6 blocks the next session on a stale pin. Report it, never re-pin:
# re-baselining the guard library is a person's act. Only pins that exist, as B6 checks only those (harbor#1860).
_pin_drift=""
if [ -d "$DIR/.helm-pins" ]; then
  for f in $FILES; do
    _p="$DIR/.helm-pins/$f.sha256"
    [ -f "$_p" ] || continue
    _want="$(cat "$_p" 2>/dev/null)"
    _have="$(il_sha < "$DIR/bin/$f" 2>/dev/null || true)"
    [ "$_want" = "$_have" ] || _pin_drift="${_pin_drift}${_pin_drift:+ }$f"
  done
fi
# B6's OWN pin, tracked apart from $_pin_drift because the CONSEQUENCE differs: nothing reads it back
# (B6 does not check B6), so its staleness never blocks a session and must not borrow the banner.
_b6_pin_stale=""
for f in $_b6_refreshed; do
  _p="$DIR/.helm-pins/$f.sha256"
  [ -f "$_p" ] || continue
  [ "$(cat "$_p" 2>/dev/null)" = "$(il_sha < "$DIR/bin/$f" 2>/dev/null || true)" ] \
    || _b6_pin_stale="${_b6_pin_stale}${_b6_pin_stale:+ }$f"
done

# RE-PIN. This installer just wrote settings.json, so the teeth pin is now stale
# by our own hand. Leaving that would hand the operator a drift alarm caused by
# the tool that told them to run it — and would make B6, once installed, block
# every session. --repin adds no deny entry, so a withdrawn entry stays withdrawn.
if [ -f "$DIR/.helm-floor-teeth" ] || [ -f "$DIR/.sec0-baseline.sha256" ]; then
  _fd_rc=0; _fd="$(il_run sh "$SRC/admission-deny.sh" --repin 2>&1)" || _fd_rc=$?
  if [ "$_fd_rc" -eq 0 ]; then
    log_ok "re-pinned: teeth + sec0 baseline now match the settings.json just written"
  else
    log_fail "floor-deny --repin exited $_fd_rc, so the teeth pin is behind settings.json: $(printf '%s\n' "$_fd" | tail -1)"
    log_fix "sh $SRC/admission-deny.sh --repin $(il_spell)"
  fi
fi

log_note "verify the work-log is alive, asserting the record and not the exit code: P=\$(mktemp -d); git -C \"\$P\" init -q; printf '{\"session_id\":\"probe-1\",\"cwd\":\"'\"\$HOME\"'\"}' > \"\$P/payload.json\"; /bin/sh $DIR/bin/context-resolve.sh < \"\$P/payload.json\"; HARBOR_MEMORY_LOG_DIR=\"\$P\" /bin/sh $DIR/bin/worklog-push.sh < \"\$P/payload.json\"; find \"\$P/WORK\" -type f   # expect ONE session record"

# NOT A FALSE ALARM (harbor#285): floor-install copies then re-pins its own payload, so a stale pin on
# a file it carries is a note naming it; only a pin it does not carry keeps the banner. Read from
# admission-install.sh, never copied here: an unreadable list makes every file banner-worthy.
_fi_pay=" $(sed -n -e "s/^GUARDS='\(.*\)'\$/\1/p" -e "s/^RECOVERY='\(.*\)'\$/\1/p" "$SRC/admission-install.sh" 2>/dev/null | tr '\n' ' ') "
_pin_cov=""; _pin_hard=""
for f in $_pin_drift; do
  case "$_fi_pay" in *" $f "*) _pin_cov="${_pin_cov}${_pin_cov:+ }$f" ;; *) _pin_hard="${_pin_hard}${_pin_hard:+ }$f" ;; esac
done
if [ -n "$_pin_cov" ]; then
  if [ "${HARBOR_DEPLOY_ACTIVE:-0}" = 1 ]; then
    log_note "content pins behind for: $_pin_cov — floor-install re-pins them next in this deploy"
  else
    log_note "content pins behind for: $_pin_cov — floor-install re-pins them: sh $SRC/admission-install.sh $(il_spell) --apply, next in the documented order (B6 blocks a new session until it runs)"
  fi
fi
if [ -n "$_pin_hard" ]; then
  log_warn "B6 CONTENT PINS ARE NOW STALE — the next SessionStart will be BLOCKED: this install replaced content-pinned file(s): $_pin_hard (both copies came from this checkout, so only the pin is behind; re-pinning is YOURS to do, not an installer's)"
  log_fix "for g in $_pin_hard; do $( command -v sha256sum >/dev/null 2>&1 && echo sha256sum || echo 'shasum -a 256' ) < $DIR/bin/\$g | awk '{print \$1}' > $DIR/.helm-pins/\$g.sha256; done; /bin/sh $DIR/bin/admission-integrity.sh < /dev/null"
  log_note "or go back to before the last deploy: sh $DIR/bin/deploy-restore.sh $(il_spell)   (the plan; add --apply)"
fi

# RECORD WHAT WAS DEPLOYED (harbor#115), only after the apply ran; --live is install-stamp's own gate.
_stw_rc=0
if [ "$IL_LIVE" -eq 1 ]; then _stw="$(sh "$SRC/deploy-install-stamp.sh" --write "$DIR" runtime-install --live 2>&1)" || _stw_rc=$?
else _stw="$(sh "$SRC/deploy-install-stamp.sh" --write "$DIR" runtime-install 2>&1)" || _stw_rc=$?; fi
if [ "$_stw_rc" -eq 0 ]; then
  log_ok "install-stamp: recorded runtime-install in $DIR/.helm-install-stamp"
else
  log_warn "install-stamp could not record this deploy, so the next run cannot detect a rollback: $(printf '%s\n' "$_stw" | tail -1)"
  log_fix "sh $SRC/deploy-install-stamp.sh --write '$DIR' runtime-install$( [ "$IL_LIVE" -eq 1 ] && echo ' --live' )"
fi

# A runtime-install row whose file is gone records nothing (bin/CHECKS.md survived its move, harbor#1437): dropped, so
# the live verify can fail on a row with no file. Another installer's rows are its own to prune.
if [ "$IL_APPLY" -eq 1 ] && [ -f "$DIR/.harbor-manifest" ]; then
  awk '!/^#/ && NF >= 5 && $(NF - 1) == "runtime-install" { r = $0; sub(/^[^ ]+ [^ ]+ /, "", r); sub(/ [^ ]+ [^ ]+$/, "", r); print r }' "$DIR/.harbor-manifest" |
  while IFS= read -r _gone; do
    [ -e "$DIR/$_gone" ] || [ -L "$DIR/$_gone" ] || printf '%s\n' "$_gone"
  done > "${TMPDIR:-/tmp}/runtime-install-gone.$$"
  while IFS= read -r _gone; do il_manifest_drop "$_gone"; log_note "manifest: dropped the row for $_gone, a file this install no longer ships and that is gone"; done < "${TMPDIR:-/tmp}/runtime-install-gone.$$"
  rm -f "${TMPDIR:-/tmp}/runtime-install-gone.$$"
fi

# What this run installed, one row per file (install standard §3); B6 never reads it.
il_manifest_write || { log_end; exit 1; }
if [ -n "$_b6_pin_stale" ]; then
  log_note "$_b6_pin_stale was refreshed, so its pin in .helm-pins/ is behind; nothing reads that pin back (B6 does not check itself), so the next session is unaffected, and admission-install.sh --with-b6 rewrites it"
fi
log_end; exit $?
