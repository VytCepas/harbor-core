#!/usr/bin/env sh
# gate-register-derive.sh's red-proofs (harbor#1018, #1149), out of classify.test.sh (harbor#1706). They run on a fixture tree
# the deriver derives in full: each source the deriver seeds from protects one fixture path that nothing else reaches; a control
# shows the unmutated deriver protects it, the mutation drops that source, and the path goes open. A copy of the real tree
# could not do this: it lacked hooks/, so an empty engine list swallowed every installer and gate row (harbor#1706), and on a
# faithful copy doc-fresh-verify.sh has a second route. classify.test.sh keeps `--check` against the real register.
. "$(dirname "$0")/../../lib/core.sh"; t_init
C="$T_ROOT/bin/gate-classify.sh"; F="$T_TMP/fx"; TAB="$(printf '\t')"
mkdir -p "$F/bin" "$F/hooks/fxe" "$F/contracts" "$F/.agents" "$F/.github/workflows" "$F/runners/linux" "$F/tests/lib"
cp "$T_ROOT/bin/gate-register-derive.sh" "$T_ROOT/bin/library-log.sh" "$F/bin/"
# 1 · an installer's payload, a call from it, its wiring, floor-install's table, a gate tool; a hook engine's manifest
printf 'FILES="fx-shipped.sh"\nsh "$DIR/bin/fx-wired.sh"\n' > "$F/bin/fx-install.sh"
printf "floor_hooks() { cat <<'ROWS'\nPreToolUse;Bash;fx-floor.sh\nROWS\n}\n" > "$F/bin/admission-install.sh"
printf '#!/bin/sh\nsh "$HERE/fx-called.sh"\n' > "$F/bin/fx-shipped.sh"
printf '#!/bin/sh\nsh "$HERE/fx-gate-called.sh"\n' > "$F/bin/gate-fx.sh"
for _b in fx-called.sh fx-wired.sh fx-floor.sh fx-gate-called.sh fx-shim fx-verify.sh fx-fresh.sh ci-verified.sh; do printf '#!/bin/sh\n' > "$F/bin/$_b"; done
printf '#!/bin/sh\n' > "$F/hooks/fxe/fxe.sh"; printf 'wire%sSessionStart%s-%s10\n' "$TAB" "$TAB" "$TAB" > "$F/hooks/fxe/manifest.tsv"
# 3 · a shim target in this repo, and the two registers; 4 · a ship.config command; 5 · the suite lists, a workflow's call
printf 'var\tbase\trel\nHARBOR_SCOPE_REPO\tREPOS\tfx\n' > "$F/contracts/roots.tsv"
printf 'name\troot\trel\nfx-shim\tHARBOR_SCOPE_REPO\tbin/fx-shim\n' > "$F/contracts/shims.tsv"
printf 'repo o/fx\nprotected .agents/protected-paths.tsv\nverify sh bin/fx-verify.sh --live\n' > "$F/.agents/ship.config"
for _c in suites.txt suite-paths.txt required-checks.tsv; do : > "$F/contracts/$_c"; done
printf 'jobs:\n  a:\n    steps:\n      - run: sh bin/fx-fresh.sh\n' > "$F/.github/workflows/governance.yml"
printf 'jobs:\n  a:\n    steps:\n      - run: echo mirror\n' > "$F/.github/workflows/public-ci.yml"
: > "$F/runners/linux/Dockerfile"; : > "$F/tests/lib/row.sh"
printf 'glob\tclass\treason\n%s\n%s\n' "$(sed -n "s/^BEGIN='\(.*\)'$/\1/p" "$F/bin/gate-register-derive.sh")" '# END derived' > "$F/.agents/protected-paths.tsv"
# <dir> → the fixture under <dir> with its register written by <dir>'s deriver
derive() { sh "$1/bin/gate-register-derive.sh" --write >/dev/null 2>&1; }
cp -R "$F" "$T_TMP/base"; derive "$T_TMP/base"

t_section "the fixture: the unmutated deriver protects every path a source alone reaches"
for _p in bin/fx-shipped.sh bin/fx-called.sh bin/fx-wired.sh bin/fx-floor.sh bin/gate-fx.sh bin/fx-gate-called.sh hooks/fxe/fxe.sh \
          bin/fx-shim contracts/shims.tsv bin/fx-verify.sh contracts/suites.txt tests/lib/row.sh bin/fx-fresh.sh; do
  t_exit "$_p is protected" 1 sh "$C" "$T_TMP/base" "$_p"
done
t_exit "control: a path no source reaches is open" 0 sh "$C" "$T_TMP/base" bin/fx-unreached.sh

t_section "harbor's register: every source of the derived block is load-bearing"
_n=0
rp() { # <what> <sed expression> <path it alone protected>
  _n=$((_n + 1)); _d="$T_TMP/rp$_n"; cp -R "$F" "$_d"
  sed "$2" "$T_ROOT/bin/gate-register-derive.sh" > "$_d/bin/gate-register-derive.sh"
  t_exit "RED-PROOF $1: the mutation applies" 1 cmp -s "$_d/bin/gate-register-derive.sh" "$T_ROOT/bin/gate-register-derive.sh"
  derive "$_d"
  t_exit "RED-PROOF $1: without it, $3 is open" 0 sh "$C" "$_d" "$3"
}
rp "installer payloads" 's/s\/^(FILES|GUARDS|/s\/^(NONE|GUARDS|/' bin/fx-shipped.sh
rp "calls, to a fixpoint" 's/^      calls "\$ROOT\/\$_f" |/      : |/' bin/fx-called.sh
rp "installer wiring" '/^  grep -ohE /s/DIR\/bin/NONE\/bin/' bin/fx-wired.sh
rp "the gate tools" 's|for _g in "\$ROOT"/bin/gate-\*\.sh; do|for _g in; do|' bin/gate-fx.sh
rp "hook engine manifests" 's|for _m in "\$ROOT"/hooks/\*/manifest.tsv; do|for _m in; do|' hooks/fxe/fxe.sh
rp "shim targets" 's|"\$ROOT/contracts/shims.tsv" >>|/dev/null >>|' bin/fx-shim
rp "the two registers" '/decides what ~\/.local\/bin points at/d' contracts/shims.tsv
rp "ship.config commands" 's/^for _k in plan apply verify restore deployed;/for _k in none;/' bin/fx-verify.sh
rp "the suite manifests" 's|"\$ROOT"/contracts/suites\*\.txt ||' contracts/suites.txt
rp "the runner and test-library globs" 's/^for _d in runners tests\/lib;/for _d in none;/' tests/lib/row.sh
rp "every workflow, not only the judged one" 's|for _wp in "\$ROOT"/.github/workflows/\*\.yml; do|for _wp in "$ROOT"/.github/workflows/public-ci.yml; do|' bin/fx-fresh.sh

t_section "a tree with no hook engine keeps its installer and gate rows (an empty engine list once swallowed the seed)"
cp -R "$F" "$T_TMP/noeng"; rm -rf "$T_TMP/noeng/hooks"
_rows="$(sh "$T_TMP/noeng/bin/gate-register-derive.sh" --print 2>/dev/null)"
t_has "an installer's payload is still derived" "$_rows" "bin/fx-shipped.sh${TAB}installed${TAB}derived: shipped by fx-install.sh"
t_has "a gate tool is still derived" "$_rows" "bin/gate-fx.sh${TAB}installed${TAB}derived: the approval gate"
t_done
