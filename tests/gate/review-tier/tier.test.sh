#!/usr/bin/env sh
# tier.test.sh (harbor#1833) — the middle review tier (D-107): gate-classify.sh --tier names how much review a change needs, from the register
# .agents/review-tiers.tsv and the protected-paths register. docs-only: no lens; product/code: one lens; guard, floor and constitution
# paths: the full fan-out. Never an operator step. The register's risk column is the vocabulary of contracts/risk-tiers.tsv.
. "$(dirname "$0")/../../lib/core.sh"; t_init
C="$T_ROOT/bin/gate-classify.sh"; W="$T_TMP/repo"
mkdir -p "$W/.agents" "$W/contracts"; cp "$T_ROOT/contracts/hub-vocabulary.tsv" "$W/contracts/"; printf 'repo acme/widgets\nprotected .agents/reg.tsv\n' > "$W/.agents/ship.config"
printf 'glob\tclass\treason\nbin/guard-*\tguard\tguards\n' > "$W/.agents/reg.tsv"
printf 'glob\ttier\tlenses\trisk\treason\ndocs/**\tdocs\t0\tlow\tprose\n*.md\tdocs\t0\tlow\tprose\n' > "$W/.agents/review-tiers.tsv"
tier() { sh "$C" --tier "$W" "$@" 2>/dev/null | tr '\t' ' '; }

t_section "the tier of a change is its strictest path"
t_eq "docs only: no lens, low risk" "TIER docs 0 low" "$(tier docs/a.md README.md)"
t_eq "one product file among docs: one lens" "TIER product 1 medium" "$(tier docs/a.md src/x.c)"
t_eq "a guard path: the full fan-out" "TIER operator 5 very-high" "$(tier docs/a.md src/x.c bin/guard-x.sh)"
t_eq "the protected register itself is never docs" "TIER operator 5 very-high" "$(tier .agents/reg.tsv)"
t_eq "an empty change needs nothing" "TIER docs 0 low" "$(printf '' | sh "$C" --tier "$W" 2>/dev/null | tr '\t' ' ')"
t_eq "paths on stdin" "TIER product 1 medium" "$(printf 'src/y.c\ndocs/b.md\n' | sh "$C" --tier "$W" 2>/dev/null | tr '\t' ' ')"

t_section "a repo with no tier register gets today's rule: every change is product"
rm "$W/.agents/review-tiers.tsv"
t_eq "docs are not exempt without a register" "TIER product 1 medium" "$(tier docs/a.md)"

t_section "a product row wins over a docs row: a page agents load is reviewed"
printf 'glob\ttier\tlenses\trisk\treason\ndocs/**\tdocs\t0\tlow\tprose\ndocs/agent/**\tproduct\t1\tmedium\tloaded\n' > "$W/.agents/review-tiers.tsv"
t_eq "the page under docs/agent/ is one lens" "TIER product 1 medium" "$(tier docs/agent/INDEX.md)"
t_eq "...a page beside it stays docs" "TIER docs 0 low" "$(tier docs/agents.md)"

t_section "an empty --ref is refused, never read as the head's own rules"
RC=0; sh "$C" --tier --ref "" "$W" docs/a.md >/dev/null 2>&1 || RC=$?
t_eq "exit 2" 2 "$RC"

t_section "the register is held to the risk vocabulary"
printf 'glob\ttier\tlenses\trisk\treason\ndocs/**\tdocs\t0\tnegligible\tx\n' > "$W/.agents/review-tiers.tsv"
RC=0; sh "$C" --tier "$W" docs/a.md >/dev/null 2>&1 || RC=$?
t_eq "a risk outside contracts/hub-vocabulary.tsv's tiers is refused (exit 2)" 2 "$RC"
t_section "harbor's own register"
H="$T_ROOT/.agents/review-tiers.tsv"
t_eq "it exists" 1 "$([ -f "$H" ] && echo 1 || echo 0)"
bad="$(awk -F'\t' 'NR == FNR { if ($1 == "tier") v[$2] = 1; next } $0 !~ /^#/ && NF >= 4 && $1 != "glob" && !($4 in v) { print $4 }' "$T_ROOT/contracts/hub-vocabulary.tsv" "$H" | sort -u | tr '\n' ' ')"
t_eq "every risk it names is a tier risk-tiers.tsv is written in (hub-vocabulary.tsv)" "" "$bad"
t_eq "the operator tier is the tier the block-mode controls hold in risk-tiers.tsv" "very-high" "$(awk -F'\t' '$1 ~ /^admission\./ && $2 == "very-high" { print $2; exit }' "$T_ROOT/contracts/risk-tiers.tsv")"
HR="$T_ROOT"
t_eq "a script under docs/ is product, not docs" "TIER product 1 medium" "$(sh "$C" --tier "$T_ROOT" docs/x/run.sh 2>/dev/null | tr '\t' ' ')"
t_eq "a docs page in harbor is docs" "TIER docs 0 low" "$(sh "$C" --tier "$HR" docs/how-to/x.md 2>/dev/null | tr '\t' ' ')"
t_eq "the moment index agents load is product" "TIER product 1 medium" "$(sh "$C" --tier "$HR" docs/agent/INDEX.md 2>/dev/null | tr '\t' ' ')"
t_eq "a hook script in harbor is the full fan-out" "TIER operator 5 very-high" "$(sh "$C" --tier "$HR" bin/admission-bash.sh 2>/dev/null | tr '\t' ' ')"
t_eq "a test file is one lens" "TIER product 1 medium" "$(sh "$C" --tier "$HR" tests/x/y.test.sh 2>/dev/null | tr '\t' ' ')"

t_section "gate-review: a docs-only head needs no record, a product head still does, a head cannot lower its own tier"
GR="$T_ROOT/bin/gate-review.sh"; Q="$T_TMP/q"; mkdir -p "$Q/.agents" "$Q/docs" "$Q/src" "$Q/contracts"
cp "$T_ROOT/contracts/hub-vocabulary.tsv" "$Q/contracts/"; cp "$W/.agents/ship.config" "$W/.agents/reg.tsv" "$Q/.agents/"
printf 'glob\ttier\tlenses\trisk\treason\ndocs/**\tdocs\t0\tlow\tprose\n' > "$Q/.agents/review-tiers.tsv"
q() { git -C "$Q" -c user.name=t -c user.email=t@t.invalid "$@"; }
q init -q -b main; echo a > "$Q/docs/a.md"; echo c > "$Q/src/c.c"; q add -A; q commit -qm base; q update-ref refs/remotes/origin/main HEAD
export HARBOR_STATUS_DIR="$T_TMP/st"
grc() { ( cd "$Q" && sh "$GR" "$@" >/dev/null 2>&1; echo $? ); }
q checkout -qb d; echo b >> "$Q/docs/a.md"; q commit -qam docs
t_eq "docs-only head: check passes with no record" 0 "$(grc check)"
t_eq "...and its tier is docs" "TIER docs 0 low" "$(cd "$Q" && sh "$GR" tier 2>/dev/null | tr '\t' ' ')"
q checkout -qb p main; echo x >> "$Q/src/c.c"; q commit -qam code
q checkout -qb same main
t_eq "a head with no change is not docs-only: no exemption" 1 "$(grc check)"
q checkout -q p
t_eq "a code head with no record is refused as before" 1 "$(grc check)"
t_eq "...and is tier product, one lens" "TIER product 1 medium" "$(cd "$Q" && sh "$GR" tier 2>/dev/null | tr '\t' ' ')"
q checkout -qb sneak main; printf 'glob\ttier\tlenses\trisk\treason\nsrc/**\tdocs\t0\tlow\tself-downgrade\n' > "$Q/.agents/review-tiers.tsv"; echo y >> "$Q/src/c.c"; q commit -qam sneak
t_eq "a head that edits the register to call its code docs is still refused" 1 "$(grc check)"
q checkout -qb unguard main; mkdir -p "$Q/bin"; printf 'glob\tclass\treason\n' > "$Q/.agents/reg.tsv"; q commit -qam "drop the guard row"; echo z > "$Q/bin/guard-x.sh"; q add -A; q commit -qm guard
git -C "$Q" diff --name-only main HEAD | grep -v reg.tsv > "$T_TMP/unguard.paths"
t_eq "a head that drops a protected row still owes the fan-out on that path" "TIER operator 5 very-high" "$(sh "$C" --tier --ref main "$Q" < "$T_TMP/unguard.paths" 2>/dev/null | tr '\t' ' ')"
q checkout -qb guardmore main; printf 'glob\tclass\treason\nbin/guard-*\tguard\tguards\nsrc/**\tguard\tnew\n' > "$Q/.agents/reg.tsv"; q commit -qam "protect src"
t_eq "...and one that adds a row is held to it at once" "TIER operator 5 very-high" "$(sh "$C" --tier --ref main "$Q" src/c.c 2>/dev/null | tr '\t' ' ')"
touch_off() { mkdir -p "$HARBOR_STATUS_DIR"; : > "$HARBOR_STATUS_DIR/review-tier.off"; }
q checkout -q d; touch_off
t_eq "the off switch brings back the record for a docs head" 1 "$(grc check)"
t_done
