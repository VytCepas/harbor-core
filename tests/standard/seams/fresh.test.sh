#!/usr/bin/env sh
# bin/standard-seams-fresh.sh (harbor#1425) with the comparison stubbed: a stale copy is a finding, the report is the delta with
# ages, a fix is reported fixed, a receipt reaches the findings channel (a ticket, never a red PR), and a comparison that could
# not run is exit 3 and no green receipt. The comparison itself (a copy one commit behind turns red) is fleet's seams tests.
. "$(dirname "$0")/../../lib/core.sh"; t_init
CFG="$T_TMP/cfg"; mkdir -p "$CFG"
SEAMS="$T_TMP/seams.tsv"; TAB="$(printf '\t')"
printf 'id\tkind\tproducer\tconsumer\tcopy_path\tpin\tschema\tfreshness\towner\tallowed_lag\treason\npkg\tvendor\ta\tb\tv/\tM#c\t-\tcheck.seam-fresh\tstandard\t0\t-\n' > "$SEAMS"
STALE="$T_TMP/stale.sh"; printf '#!/bin/sh\nprintf "pkg\\tstale\\t6 file(s) differ, %s commit(s) behind\\n" "${BEHIND:-1}"\nexit 1\n' > "$STALE"
FRESH="$T_TMP/fresh.sh"; printf '#!/bin/sh\nexit 0\n' > "$FRESH"
BROKEN="$T_TMP/broken.sh"; printf '#!/bin/sh\necho boom >&2\nexit 3\n' > "$BROKEN"
UNCH="$T_TMP/unch.sh"; printf '#!/bin/sh\nprintf "pkg\\tunchecked\\tno checkout of a\\n"\nexit 0\n' > "$UNCH"
run() { sh "$T_ROOT/bin/standard-seams-fresh.sh" --register "$SEAMS" --root harbor="$T_ROOT" --checker "sh $1" --config-dir "$CFG" --today "$2" 2>&1; }
code() { sh "$T_ROOT/bin/standard-seams-fresh.sh" --register "$SEAMS" --root harbor="$T_ROOT" --checker "sh $1" --config-dir "$CFG" --today "$2" >/dev/null 2>&1; echo "exit $?"; }

t_section "a stale copy is a new finding"
_o="$(run "$STALE" 2026-11-02)"; rm -f "$CFG/cache/standard-seams-fresh.tsv"; _c="$(code "$STALE" 2026-11-02)"
t_has "stamped with the check id" "$_o" "[check:standard.seam-fresh]"
t_has "the seam and kind are the subject" "$_o" "check.seam-fresh pkg: stale"
t_has "the detail rides on the new line" "$_o" "6 file(s) differ"
t_eq "new finding exits 1" "exit 1" "$_c"

t_section "a second run with the producer further ahead is the same finding, not a new one"
_o="$(BEHIND=9 run "$STALE" 2026-11-09)"
t_has "nothing new" "$_o" "nothing new"
t_has "standing, with its age" "$_o" "oldest 7 day(s)"
t_eq "still exit 1, so harbor due keeps naming it" "exit 1" "$(BEHIND=9 code "$STALE" 2026-11-09)"

t_section "the receipt is the findings channel's input: a ticket"
_r="$CFG/cache/checks/standard.seam-fresh.json"
t_has "red" "$(cat "$_r")" '"status":"red"'
t_has "fresh for a weekly check" "$(cat "$_r")" '"fresh_days":9'
t_has "naming the seam" "$(cat "$_r")" "check.seam-fresh pkg: stale"

t_section "a re-vendor is reported fixed, and green"
_o="$(run "$FRESH" 2026-11-16)"
t_has "fixed" "$_o" "  fixed "
t_has "green" "$(cat "$_r")" '"status":"green"'
t_eq "and exits 0" "exit 0" "$(code "$FRESH" 2026-11-16)"

t_section "a comparison that could not run is not a green"
rm -rf "$CFG/cache"
sh "$T_ROOT/bin/standard-seams-fresh.sh" --register "$SEAMS" --root harbor="$T_ROOT" --checker "sh $BROKEN" --config-dir "$CFG" --today 2026-11-23 >/dev/null 2>&1
t_eq "exit 3" "3" "$?"
t_hasnt "no green receipt" "$(cat "$CFG/cache/checks/standard.seam-fresh.json" 2>/dev/null)" '"status":"green"'

t_section "a comparison that crashed with a finding's exit code is not a green (the November job's Python was too old)"
rm -rf "$CFG/cache"; run "$STALE" 2026-11-02 >/dev/null
CRASH="$T_TMP/crash.sh"; printf '#!/bin/sh\nprintf "Traceback (most recent call last):\\nTypeError: unsupported operand\\n" >&2\nexit 1\n' > "$CRASH"
_o="$(run "$CRASH" 2026-11-09)"
t_eq "exit 3" "exit 3" "$(code "$CRASH" 2026-11-09)"
t_has "the receipt is stood-down, so the ticket stays open" "$(cat "$_r")" '"status":"stood-down"'
t_has "the error itself is named, not the traceback's first line" "$_o" "TypeError: unsupported operand"
t_hasnt "nothing is reported fixed" "$_o" "  fixed "

t_section "a crash after the first finding, and a row that is no finding, are crashes too"
rm -rf "$CFG/cache"; run "$STALE" 2026-11-02 >/dev/null
HALF="$T_TMP/half.sh"; printf '#!/bin/sh\nprintf "other\\tstale\\tx\\n"\nprintf "Traceback (most recent call last):\\nOSError: gone\\n" >&2\nexit 1\n' > "$HALF"
_o="$(run "$HALF" 2026-11-09)"
t_eq "half a run: exit 3" "exit 3" "$(code "$HALF" 2026-11-09)"
t_hasnt "...and what it never reached is not reported fixed" "$_o" "  fixed "
TORN="$T_TMP/torn.sh"; printf '#!/bin/sh\nprintf "pkg\\tstale\\n"\nexit 0\n' > "$TORN"
t_eq "a row with no detail: exit 3" "exit 3" "$(code "$TORN" 2026-11-09)"
t_has "...and stood-down" "$(cat "$_r")" '"status":"stood-down"'

t_section "a run with no fleet checkout, or no place for its receipt, claims nothing"
rm -rf "$CFG/cache"; run "$FRESH" 2026-11-16 >/dev/null
t_has "the control: an earlier green" "$(cat "$_r")" '"status":"green"'
sh "$T_ROOT/bin/standard-seams-fresh.sh" --register "$SEAMS" --root harbor="$T_ROOT" --fleet "$T_TMP/nofleet" --config-dir "$CFG" --today 2026-11-17 >/dev/null 2>&1
t_eq "no fleet: exit 3" 3 "$?"
t_has "...and the earlier green does not stand" "$(cat "$_r")" '"status":"stood-down"'
rm -rf "$CFG/cache"; mkdir -p "$CFG/cache"; : > "$CFG/cache/checks"   # a file where the receipts' folder belongs
t_eq "a receipt that cannot be written: exit 3" "exit 3" "$(code "$FRESH" 2026-11-16)"
rm -rf "$CFG/cache"

t_section "a seam nobody could judge, with no earlier finding, is not a green"
rm -rf "$CFG/cache"; run "$UNCH" 2026-11-09 >/dev/null
t_has "stood-down" "$(cat "$_r")" '"status":"stood-down"'
t_eq "exit 0 means no finding, not judged: the receipt carries the rest" "exit 0" "$(code "$UNCH" 2026-11-09)"

t_section "a seam whose checkout was missing keeps its earlier finding standing"
rm -rf "$CFG/cache"; run "$STALE" 2026-11-02 >/dev/null
_o="$(run "$UNCH" 2026-11-09)"
t_hasnt "not reported fixed" "$_o" "  fixed "
t_has "named as not judged" "$_o" "not judged"
t_done
