#!/usr/bin/env sh
# bin/lint-name.sh --gen issue-taxonomy (harbor#978): the label list is generated from label-axes.tsv, never a second copy.
. "$(dirname "$0")/../../lib/core.sh"; t_init
HARBOR_SCOPE_PRIVATE="$T_TMP/no-private"; export HARBOR_SCOPE_PRIVATE
R="$T_TMP/r"; mkdir -p "$R/standards"; cp -R "$T_ROOT/standards/naming" "$R/standards/naming"
gen() { sh "$T_ROOT/bin/lint-name.sh" --root "$R" --gen issue-taxonomy >/dev/null 2>&1; }
t_section "the generated taxonomy"
t_exit "--gen issue-taxonomy exits 0" 0 sh "$T_ROOT/bin/lint-name.sh" --root "$R" --gen issue-taxonomy
TX="$R/build/naming/issue-taxonomy.tsv"; AX="$R/standards/naming/label-axes.tsv"
rows() { awk -F'\t' '!/^#/ && NF >= 4' "$1"; }
t_has "a type label keeps the name in use" "$(cat "$TX")" "$(printf 'type\tbug\t-')"
t_has "P0-critical keeps its name on the priority axis" "$(cat "$TX")" "$(printf 'priority\tP0-critical\t-')"
t_has "an axis row becomes a #AXIS cardinality line" "$(cat "$TX")" "$(printf '#AXIS\ttype\t1\t1')"
t_has "the theme axis takes at least one" "$(cat "$TX")" "$(printf '#AXIS\ttheme\t1\t99')"
t_eq "a label only some repos carry (status local) is not the connector's" "" "$(rows "$TX" | cut -f2 | grep -x -e P1-high -e 'area:\*')"
t_eq "no second name for a label: the legacy map is gone" "no" "$([ -e "$R/build/naming/label-map.tsv" ] && echo yes || echo no)"
# The connector counts an epic:* label as the issue's type and calls the blocked axis `status`; the finding axis is not its to apply.
kinds() { awk -F'\t' -v OFS='\t' '$1 == "finding" { next } { if ($1 == "epic") $1 = "type"; if ($1 == "blocked") $1 = "status"; print }'; }
t_section "no second list: every row of contracts/issue-taxonomy.tsv is the register's, with the connector's two kind names"
t_eq "kind, label, globs and meaning are equal both ways" "$(rows "$TX" | kinds | LC_ALL=C sort)" "$(rows "$T_ROOT/contracts/issue-taxonomy.tsv" | LC_ALL=C sort)"
t_section "the register is whole: every label has an axis row and a known status"
t_eq "every label's axis has an axis row" "" "$(awk -F'\t' '/^#/ || $1 == "id" { next } $3 == "-" { A[$2] = 1; next } { L[$1] = $2 } END { for (l in L) if (!(L[l] in A)) print l }' "$AX")"
t_eq "a status is ok or local" "" "$(awk -F'\t' '/^#/ || $1 == "id" { next } $7 != "ok" && $7 != "local" { print $1 }' "$AX")"
t_eq "a prefix row is local: it cannot be created" "" "$(awk -F'\t' '/^#/ { next } $1 ~ /\*$/ && $7 != "local" { print $1 }' "$AX")"
t_section "a registry edit changes the output with no other edit"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "bug" { $1 = "defect" } { print }' "$T_ROOT/standards/naming/label-axes.tsv" > "$AX"
gen
t_has "renaming the id in the registry renames the generated label" "$(cat "$TX")" "$(printf 'type\tdefect\t')"
t_hasnt "…and the old id is gone" "$(cat "$TX")" "$(printf 'type\tbug\t')"
t_section "--gen vendors: a dialect checker's vendor list is the registry's (harbor#985)"
VR="$T_TMP/v"; mkdir -p "$VR/standards"; cp -R "$T_ROOT/standards/naming" "$VR/standards/naming"
# The real fb row retired with its window (2026-11-15); the generator is unchanged, so a synthetic legacy dialect token stands in.
printf 'xoldfb\tmeta\tlegacy\tcli,dialect,glossary\t2000-01-01\ta vendor token valid inside a dialect until touched\n' >> "$VR/standards/naming/aliases.tsv"
cp "$VR/standards/naming/aliases.tsv" "$T_TMP/aliases.fixture"
vgen() { sh "$T_ROOT/bin/lint-name.sh" --root "$VR" --gen vendors >/dev/null 2>&1; }
t_exit "--gen vendors exits 0" 0 sh "$T_ROOT/bin/lint-name.sh" --root "$VR" --gen vendors
VT="$VR/build/naming/vendors.tsv"
t_has "a dialect token maps to meta as a legacy token" "$(cat "$VT")" "$(printf 'xoldfb\tmeta\tlegacy')"
t_has "the current vendor term is listed" "$(cat "$VT")" "$(printf 'meta\tmeta\tcurrent')"
TB="$(printf '\t')"; sed "s/^xoldfb${TB}meta/xoldfb${TB}metaa/" "$T_TMP/aliases.fixture" > "$VR/standards/naming/aliases.tsv"
vgen
t_has "mutation: changing the registry changes the result" "$(cat "$VT")" "$(printf 'xoldfb\tmetaa\tlegacy')"
t_done
