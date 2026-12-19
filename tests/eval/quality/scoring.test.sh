#!/usr/bin/env sh
# eval-quality.sh selftest (harbor#1809): every scorer of the quality bench holds on a good and a bad workspace, no model.
. "$(dirname "$0")/../../lib/core.sh"; t_init
# evals/ is dev-layer (contracts/layers.tsv): the exported core has no bench, and the tool must say so, not run (harbor#1149).
if [ ! -d "$T_ROOT/evals/quality" ]; then
  t_section "the exported core: no bench, a red with its reason"
  out="$(sh "$T_ROOT/bin/eval-quality.sh" selftest 2>&1)"; rc=$?
  t_eq "selftest exits 1" 1 "$rc"
  t_has "it names the absent project" "$out" "the quality project is absent"
  t_done
fi
# uv is a required tool (deploy-doctor probes it; CI installs it with setup-uv): absent is a red, never a silent green.
command -v uv >/dev/null 2>&1 || { t_eq "uv is on PATH, so the bench can run" present absent; t_done; exit 1; }
t_section "the six scorers, the tasks and the arm switch"
out="$(sh "$T_ROOT/bin/eval-quality.sh" selftest 2>&1)"; rc=$?
t_eq "pytest passes" 0 "$rc"
t_has "it ran the scorers" "$out" "passed"
t_section "the routing bench: fixture and index hold both ways, no model"
out="$(sh "$T_ROOT/bin/eval-quality.sh" route cases 2>&1)"; rc=$?
t_eq "route cases passes" 0 "$rc"
t_has "every index row has a case" "$out" "cover"
t_done
