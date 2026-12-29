#!/usr/bin/env sh
# cost.test.sh (harbor#1833) — bin/ci-cost.sh: the flake ledger, the slowest suites, and the proposed (never applied) split plan.
. "$(dirname "$0")/../../lib/core.sh"; t_init
S="$T_ROOT/bin/ci-cost.sh"; W="$T_TMP/w"; mkdir -p "$W"
L="$W/ledger.tsv"; D="$W/dur.tsv";
printf '# generated\n400\ttests/a/big.test.sh\n150\ttests/b/mid.test.sh\n120\ttests/c/wide.test.sh\n10\ttests/d/small.test.sh\n' > "$D"
export HARBOR_CI_FLAKE_LEDGER="$L" HARBOR_CI_SUITE_DURATIONS="$D"
t_section "the ledger"
sh "$S" record-flake tests/b/mid.test.sh rerun-green "failed once: x"
sh "$S" record-flake tests/b/mid.test.sh rerun-green "failed once: y"
sh "$S" record-flake tests/b/mid.test.sh flipped-exit "exits 1, 2"
sh "$S" record-flake tests/d/small.test.sh rerun-green "z"
t_eq "four rows, four columns" "4 4" "$(awk -F'\t' 'END { print NR, NF }' "$L")"
out="$(sh "$S" flakes 2>&1)"
t_has "the report counts per suite, most often first" "$out" "  3x  tests/b/mid.test.sh"
t_has "...with the rerun cost" "$out" "150s each rerun"
t_has "three in 30 days is flagged for a fix" "$out" "<- fix this one"
t_red check.ci-flake-ledger   # three reds in the window flagged the suite
t_hasnt "...one is not" "$(printf '%s' "$out" | grep small)" "fix this one"
printf '1\ttests/old/x.sh\trerun-green\told\n' >> "$L"
t_hasnt "a row older than the window is not counted" "$(sh "$S" flakes --days 30 2>&1)" "tests/old/x.sh"
rm -f "$L"; (cd "$W" && HARBOR_CI_FLAKE_LEDGER=off sh "$S" record-flake s k d)
t_eq "off writes nothing, not even a file named off" 0 "$([ -e "$L" ] || [ -e "$W/off" ] && echo 1 || echo 0)"
: > "$W/afile"; RC=0; O="$(HARBOR_CI_FLAKE_LEDGER="$W/afile/ledger.tsv" sh "$S" record-flake s k d 2>&1)" || RC=$?
t_eq "a ledger that cannot be written is an exit 1, not a silent clean ledger" 1 "$RC"
t_has "...and says so" "$O" "flake not recorded"
t_section "slow and plan"
t_has "slow lists the longest first with the share over 100s" "$(sh "$S" slow 2>&1)" "3 suite(s) over 100s hold 99% of the total"
cp "$T_ROOT/contracts/suite-paths.txt" "$W/orig"
O="$(HARBOR_CI_SUITE_DURATIONS="$D" sh "$S" plan 2>&1)"
t_has "plan says it applies nothing" "$O" "PROPOSED, not applied"
t_has "a 400s suite is split" "$O" "split into ~4 suites"
printf '150\ttests/none/unlisted.test.sh\n' > "$W/dur2"
t_has "a suite with no trigger row is unknown, never 'keep: 0 paths'" "$(HARBOR_CI_SUITE_DURATIONS="$W/dur2" sh "$S" plan 2>&1)" "unknown: no row in contracts/suite-paths.txt"
t_hasnt "a 10s suite is not in the plan" "$O" "small.test.sh"
t_eq "the plan changed no file of the checkout" "$(cat "$W/orig")" "$(cat "$T_ROOT/contracts/suite-paths.txt")"
t_done
