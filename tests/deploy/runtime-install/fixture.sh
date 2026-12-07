#!/usr/bin/env sh
# Shared by the runtime-install suites (runtime-install, payload, wiring): split at section boundaries for CI time (harbor#1706).
# Sourced after t_init. Each section builds its own targets under $T, so the parts share only these names.
unset CLAUDECODE HARBOR_DEPLOY_ACTIVE  # a run inside a session or a deploy must not decide a case
TOOL="$T_ROOT/bin/deploy-runtime-install.sh"; SRCB="$T_ROOT/bin"; T="$(CDPATH= cd -P -- "$T_TMP" && pwd -P)"
ri() { env -u CLAUDE_CONFIG_DIR sh "$TOOL" "$@"; }  # t_init's CLAUDE_CONFIG_DIR is not these targets
# copy_data <copy root>: every DATA source deploy-runtime-install.sh names, so a copied checkout is not a half install
# (harbor#1115; harbor#1044 added docs/reference/checks.md and event-rules.tsv). Derived from the line, never a second list.
copy_data() {
  for _dp in $(sed -n 's/^DATA="\(.*\)"$/\1/p' "$T_ROOT/bin/deploy-runtime-install.sh"); do
    mkdir -p "$1/$(dirname "${_dp%%:*}")"; cp "$T_ROOT/${_dp%%:*}" "$1/${_dp%%:*}"
  done
}
# The hook engines' folders (D-88): their bytes and manifests are payload too, so a copied checkout carries them.
copy_hooks() { cp -R "$T_ROOT/hooks" "$1/"; }
