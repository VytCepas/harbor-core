#!/usr/bin/env sh
# ci-governor-hook.sh as a container runs it, alone in its folder (harbor#1895): a job line that cannot be
# written is one warning in the job log, never a failed job.
. "$(dirname "$0")/../../lib/core.sh"; t_init
mkdir -p "$T_TMP/hook" "$T_TMP/ev"; cp "$T_ROOT/bin/ci-governor-hook.sh" "$T_TMP/hook/"
hk() { HARBOR_CI_GOVERNOR_EVENTS="$1" GITHUB_RUN_ID=41 GITHUB_JOB=test GITHUB_REPOSITORY=acme/w sh "$T_TMP/hook/ci-governor-hook.sh" 2>&1; }

t_section "the job hook says when its line is lost"
OUT="$(hk "$T_TMP/ev")"; RC=$?
t_eq "control: a written line says nothing, exit 0" "|0|1" "$OUT|$RC|$(grep -c ' 41 test ' "$T_TMP/ev/trigger")"
OUT="$(hk "$T_TMP/absent")"; RC=$?
t_eq "a missing events folder: exit 0, one line" "0 1" "$RC $(printf '%s\n' "$OUT" | grep -c .)"
t_has "...a warning" "$OUT" "::warning::"
rm "$T_TMP/ev/trigger"; mkdir "$T_TMP/ev/trigger"; OUT="$(hk "$T_TMP/ev")"; RC=$?
t_eq "an append that fails: exit 0, one line" "0 1" "$RC $(printf '%s\n' "$OUT" | grep -c .)"
t_has "...a warning" "$OUT" "::warning::"
t_done
