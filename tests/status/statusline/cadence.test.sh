#!/usr/bin/env sh
# The CI tokens' staleness ceiling is each manual job's cadence in contracts/manual-jobs.tsv, not 900 s
# (operator decision 2026-12-05, harbor#1689). Split from row2.test.sh, which owns the 900 s fallback. `--dash`: under dash.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../../hooks/statusline-fixture.sh"
mtv() { printf '%s\n' "$1" > "$CFG/cache/main-tip-verdict.json"; }
rsw() { printf '%s\n' "$1" > "$CFG/cache/runner-switch.json"; }
ghp() { printf '%s\n' "$1" > "$CFG/cache/gh-plan.json"; }
cra() { printf '%s\n' "$1" > "$CFG/cache/ci-runner-alarm.json"; }

t_section "a manual job's cache is current for that job's cadence, not 900 s"
# The fixture pins an empty registry, so every 900 s case above is the no-row fallback. Here a registry names the four CI jobs.
CREG="$T_TMP/cad-manual-jobs.tsv"
printf 'ci.main-tip-verdict\t1d\tharbor run ci.main-tip-verdict\twhy\nci.runner-switch\t1d\tharbor run ci.runner-switch\twhy\nci.github-plan\t7d\tharbor run ci.github-plan\twhy\nci.runners\t1d\tharbor run ci.runners\twhy\n' > "$CREG"
cadall() { runat "{$WS}" | plain; }
cad() { HARBOR_STATUS_DUE_REGISTRY="$CREG" cadall; }
mtv '{"at":'"$((NOW - 1000))"',"repos":[{"repo":"o/blorp","tip":{"red":true,"at":'"$((NOW - 10800))"'}}]}'
O="$(cad)"
t_has "a red tip read 1000 s ago, inside a 1d cadence, is still claimed" "$O" "MAIN RED blorp 3h"
t_hasnt "...and does not say main?" "$O" "main?"
t_has "control: with no registry row the same cache says main? (900 s fallback)" "$(cadall)" "main?"
mtv '{"at":'"$((NOW - 86401))"',"repos":[{"repo":"o/blorp","tip":{"red":true,"at":'"$((NOW - 10800))"'}}]}'
O="$(cad)"
t_has "past the 1d cadence it says main?" "$O" "main?"
t_hasnt "...and claims no MAIN RED" "$O" "MAIN RED"
rm -f "$CFG/cache/main-tip-verdict.json"
rsw '{"at":'"$((NOW - 1000))"',"runner":"self-hosted","fallback":true,"percent":93,"unread":false}'
t_has "a fallback read 1000 s ago is still CI→local" "$(cad)" "CI→local 93%"
rsw '{"at":'"$((NOW - 86401))"',"runner":"self-hosted","fallback":true,"percent":93,"unread":false}'
t_has "past the 1d cadence it says CI?" "$(cad)" "CI?"
rsw '{"at":'"$((NOW - 1000))"',"runner":"github-hosted","fallback":false,"percent":12,"unread":true}'
t_has "an unread cache inside its cadence still says CI?" "$(cad)" "CI?"
rm -f "$CFG/cache/runner-switch.json"
ghp '{"at":'"$((NOW - 518400))"',"plan":"free","gate":"local","ack":{"plan":"pro","gate":"github"},"alarm":true,"unread":false}'
O="$(cad)"
t_has "a plan alarm read six days ago, inside a 7d cadence, is still claimed" "$O" "PLAN pro→free"
t_hasnt "...and does not say plan?" "$O" "plan?"
ghp '{"at":'"$((NOW - 604801))"',"plan":"free","gate":"local","ack":{"plan":"pro","gate":"github"},"alarm":true,"unread":false}'
t_has "past the 7d cadence it says plan?" "$(cad)" "plan?"
rm -f "$CFG/cache/gh-plan.json"
cra '{"at":'"$((NOW - 1000))"',"unread":false,"docker_down":true,"offline":[],"stuck":{"jobs":0}}'
O="$(cad)"
t_has "an outage read 1000 s ago is still claimed" "$O" "DOCKER DOWN"
t_hasnt "...and does not say runners?" "$O" "runners?"
cra '{"at":'"$((NOW - 86401))"',"unread":false,"docker_down":true,"offline":[],"stuck":{"jobs":0}}'
t_has "past the 1d cadence it says runners?" "$(cad)" "runners?"
rm -f "$CFG/cache/ci-runner-alarm.json"
printf 'ci.main-tip-verdict\t0d\tx\twhy\nci.runners\tsoon\tx\twhy\n' > "$CREG"
mtv '{"at":'"$((NOW - 1000))"',"repos":[{"repo":"o/blorp","tip":{"red":true,"at":'"$((NOW - 10800))"'}}]}'
t_has "a malformed cadence (0d) falls back to 900 s" "$(cad)" "main?"
rm -f "$CFG/cache/main-tip-verdict.json" "$CREG"

t_done
