#!/usr/bin/env sh
# outcome.test.sh (harbor#1833) — bin/status-outcome-metrics.sh (D-107): survival, revert, unreviewed-merge and notes-per-session, from a fixture
# repository whose answers are known, plus the receipt that is its destination. Each number is checked against a value worked out by hand.
. "$(dirname "$0")/../../lib/core.sh"; t_init
S="$T_ROOT/bin/status-outcome-metrics.sh"
W="$T_TMP/w"; R="$W/repo"; CFG="$W/cfg"; mkdir -p "$R" "$CFG"
NOW=1800000000; D=86400
g() { git -C "$R" -c user.name=t -c user.email=t@t.invalid "$@"; }
at() { GIT_AUTHOR_DATE="@$1 +0000" GIT_COMMITTER_DATE="@$1 +0000"; export GIT_AUTHOR_DATE GIT_COMMITTER_DATE; }
g init -q -b main; at $((NOW - 100 * D)); printf 'x\n' > "$R/base"; g add base; g commit -qm base
# PR #1 merged 45 days ago adds 10 lines; a direct commit later rewrites 3 of them: survival 7 of 10
at $((NOW - 46 * D)); g checkout -qb p1; seq 1 10 > "$R/a.txt"; g add a.txt; g commit -qm 'add a'
at $((NOW - 45 * D)); g checkout -q main; g merge -q --no-ff p1 -m 'Merge pull request #1 from x/p1'
at $((NOW - 40 * D)); sed -i.bak '1,3s/.*/changed/' "$R/a.txt"; rm "$R/a.txt.bak"; g commit -qam 'rewrite 3 lines'
# PRs #2 (reverted), #3 (reviewed by the agent), #4 (no review at all) merged inside the window
for n in 2 3 4; do at $((NOW - (10 - n) * D)); g checkout -qb p$n main; printf '%s\n' $n > "$R/f$n"; g add "f$n"; g commit -qm "feat $n"
  at $((NOW - (10 - n) * D + 60)); g checkout -q main; g merge -q --no-ff p$n -m "Merge pull request #$n from x/p$n"; done
M2="$(g log --first-parent --merges --format='%H %s' | awk '/#2 /{print $1}')"
at $((NOW - D)); g revert -m 1 --no-edit "$M2" >/dev/null
printf '2\tyes\tno\n3\tyes\tno\n4\tno\tno\n' > "$W/feed"
# the ledger: two sessions, 3 and 1 spoken notes, a shadow note that does not count
OD="$CFG/MEMORY/OBSERVABILITY/h"; mkdir -p "$OD"
TS="$(date -u -r "$NOW" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$NOW" +%Y-%m-%dT%H:%M:%SZ)"
for row in "s1 advise" "s1 advise" "s1 deny" "s2 advise" "s2 shadow" "s2 allow"; do set -- $row
  g_="inject"; [ "$2" = allow ] && g_="bash"; printf '{"ts":"%s","g":"%s","d":"%s","sk":"%s"}\n' "$TS" "$g_" "$2" "$1"; done > "$OD/guard-decisions.jsonl"
run() { HARBOR_TEST_NOW=$NOW HARBOR_STATUS_OUTCOME_REVIEW_FEED="$W/feed" HARBOR_STATUS_GATE_EPOCH=0 CLAUDE_CONFIG_DIR="$CFG" sh "$S" --repo "$R" --base main "$@" 2>&1; }

t_section "the four numbers match the hand count"
j="$(HARBOR_TEST_NOW=$NOW HARBOR_STATUS_OUTCOME_REVIEW_FEED="$W/feed" HARBOR_STATUS_GATE_EPOCH=0 CLAUDE_CONFIG_DIR="$CFG" sh "$S" --repo "$R" --base main --json 2>/dev/null)"
t_eq "survival: 7 of 10 lines kept" "70.0" "$(printf '%s' "$j" | jq -r .survival_pct)"
t_eq "revert: 1 of 3 PRs in the window" "33.3" "$(printf '%s' "$j" | jq -r .revert_pct)"
t_eq "unreviewed: only #4 has neither review" "33.3" "$(printf '%s' "$j" | jq -r .unreviewed_pct)"
t_eq "notes: 4 spoken over 2 sessions" "2.0" "$(printf '%s' "$j" | jq -r .notes_per_session_mean)"
out="$(run)"
t_has "the text report names the research baseline" "$out" "agent ~75%"

t_section "the receipt is the destination"
run --receipt >/dev/null; rc=$?
t_eq "a tripped threshold exits 1" 1 "$(HARBOR_TEST_NOW=$NOW HARBOR_STATUS_OUTCOME_REVIEW_FEED="$W/feed" HARBOR_STATUS_GATE_EPOCH=0 CLAUDE_CONFIG_DIR="$CFG" sh "$S" --repo "$R" --base main >/dev/null 2>&1; echo $?)"
t_eq "the receipt is red" "red" "$(jq -r .status "$CFG/cache/checks/status.outcome-metrics.json")"
t_has "...and names unreviewed merges" "$(jq -r ".subjects|join(\"|\")" "$CFG/cache/checks/status.outcome-metrics.json")" "unreviewed merges: 1 of 3"
t_has "...and names survival" "$(jq -r '.subjects|join("|")' "$CFG/cache/checks/status.outcome-metrics.json")" "survival 70.0% is under 75%"
printf '2\tyes\tno\n3\tyes\tno\n4\tyes\tno\n' > "$W/feed"
HARBOR_STATUS_SURVIVAL_MIN=50 HARBOR_STATUS_REVERT_MAX=50 run --receipt >/dev/null
t_eq "under the thresholds the receipt is green" "green" "$(jq -r .status "$CFG/cache/checks/status.outcome-metrics.json")"

t_red check.status.outcome-metrics   # the tripped threshold wrote a red receipt above

t_section "a merge in the max lane carries the review status and still counts as unreviewed (D-111)"
# gh api <path> --jq <filter>: every commit carries $GH_STATUS, no pull request has a person's review
mkdir -p "$W/shim"; g remote add origin https://github.com/acme/widgets.git
printf '%s\n' '#!/bin/sh' 'case "$2" in */statuses) printf "%s" "$GH_STATUS" ;; */reviews) printf "[]" ;; *) exit 1 ;; esac | jq -r "$4"' > "$W/shim/gh"; chmod +x "$W/shim/gh"
SAYS="$(sed -n 's/^MAX_SAYS="\(.*\)"$/\1/p' "$T_ROOT/bin/gate-review.sh")"   # the gate's own words, so the two cannot drift apart
live() { GH_STATUS="$(jq -nc --arg d "$1" '[{context: "agent-review", state: "success", description: $d}]')" PATH="$W/shim:$PATH" HARBOR_TEST_NOW=$NOW \
  HARBOR_STATUS_GATE_EPOCH=0 CLAUDE_CONFIG_DIR="$CFG" sh "$S" --repo "$R" --base main --json 2>/dev/null | jq -r .unreviewed_pct; }
t_eq "a reviewed head is reviewed" "0.0" "$(live 'reviewed at abc, +0 line(s) since, 0 unfixed')"
t_eq "a head of the max lane is not" "100.0" "$(live "${SAYS:?gate-review.sh has no MAX_SAYS}")"

t_section "no data is n/a, never a trip"
E="$W/empty"; mkdir -p "$E"; git -C "$E" init -q -b main; git -C "$E" -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty -m x
o="$(HARBOR_TEST_NOW=$NOW CLAUDE_CONFIG_DIR="$W/none" sh "$S" --repo "$E" --base main --json 2>/dev/null)"
t_eq "survival n/a on an empty history" "n/a" "$(printf '%s' "$o" | jq -r .survival_pct)"
t_done
