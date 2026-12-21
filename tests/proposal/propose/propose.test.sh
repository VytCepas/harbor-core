#!/usr/bin/env sh
# propose.test.sh (harbor#1833, D-104) — bin/proposal-propose.sh, the manual job proposal.propose, against a fixture ledger and
# a throwaway checkout, never the real ones. R1 (warn -> block for a check or admission row with a red proof), R2 (shadow ->
# warn), the numbers (4 fires, 2 sessions, a first fire too recent, an override: no packet), the cap, skip-existing, an
# untouched tree, and a stand-down with no ledger. Red proofs 2026-12-20, each flipped by hand and watched red: the fires
# threshold dropped (1 red), the override test dropped (1), the cap ignored (3), the red_proof test dropped (1).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/proposal-propose.sh"
R="$T_TMP/repo"; mkdir -p "$R/bin" "$R/standards/naming"
cp "$T_ROOT/bin/proposal.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/library-fs.sh" "$R/bin/"
row() { printf '%s\t%s\t%s\tbin/x.sh\t-\truntime\tdetective\texperimental\t-\tfam\t%s\t%s\ttitle of %s\n' "$1" "$2" "$3" "$4" "$5" "$1"; }
{ printf '# controls fixture\n'
  row check.alpha warn check tests/a.test.sh -          # R1 by slug
  row admission.beta warn admission tests/b.test.sh g:beta-rule   # R1 by guard:rule
  row context.gamma shadow injection - gamma            # R2
  row check.noproof warn check - -                      # no red proof: never promoted
  row check.few warn check tests/f.test.sh -            # 4 fires
  row check.twosess warn check tests/t.test.sh -        # 2 sessions
  row check.young warn check tests/y.test.sh -          # first fire 10 days ago
  row check.overridden warn check tests/o.test.sh -     # an override in the window
  row check.blocked block check tests/k.test.sh -       # already block
  row check.delta warn check tests/d.test.sh -          # R1, second by fires; gamma (fewest) is the one the cap holds back
} > "$R/standards/naming/controls.tsv"
git -C "$R" init -q; git -C "$R" config user.email t@t; git -C "$R" config user.name t; git -C "$R" config commit.gpgsign false
printf '/proposals/\n' > "$R/.gitignore"; git -C "$R" add -A >/dev/null; git -C "$R" commit -qm base
CFG="$T_TMP/cfg"; L="$CFG/MEMORY/OBSERVABILITY/host"; mkdir -p "$L"
NOW="$(date -u +%s)"; ts() { date -u -r $((NOW - $1 * 86400)) +%Y-%m-%dT10:00:00Z 2>/dev/null || date -u -d "@$((NOW - $1 * 86400))" +%Y-%m-%dT10:00:00Z; }
rec() { # <guard> <rule> <verdict> <days-ago> <session>
  printf '{"v":1,"ts":"%s","g":"%s","d":"%s","r":"%s","s":"meta","t":"none","h":"-","sk":"%s","c":"-","x":"-"}\n' "$(ts "$4")" "$1" "$3" "$2" "$5"; }
fires() { # <guard> <rule> <verdict> <n> <sessions> <oldest-days>
  _i=0; while [ "$_i" -lt "$4" ]; do rec "$1" "$2" "$3" $(( $6 - _i )) "s$(( _i % $5 ))"; _i=$((_i + 1)); done; }
{ fires session alpha advise 9 4 40; fires g beta-rule deny 7 3 35; fires inject gamma shadow 6 3 30
  fires session noproof advise 9 4 40; fires session few advise 4 4 40; fires session twosess advise 9 2 40
  fires session young advise 9 4 10; fires session overridden advise 9 4 40; rec session overridden override 5 s1
  fires session blocked block 9 4 40; fires session delta advise 8 4 40; rec bash bash-clean allow 3 s1
} > "$L/guard-decisions.jsonl"
run() { CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_REPO="$R" sh "$TOOL" "$@" 2>&1; }
rc() { CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_REPO="$R" sh "$TOOL" "$@" >/dev/null 2>&1; echo $?; }
list() { HARBOR_SCOPE_REPO="$R" sh "$R/bin/proposal.sh" list 2>/dev/null; }

t_section "dry run: candidates, strongest first, nothing written"
D="$(run --dry-run --cap 9)"
t_has "R1 by the row slug" "$D" "check.alpha warn -> block"
t_has "R1 by guard:rule in the emitted cell" "$D" "admission.beta warn -> block"
t_has "R2 shadow -> warn" "$D" "context.gamma shadow -> warn"
for _n in noproof few twosess young overridden blocked; do t_hasnt "no packet: check.$_n" "$D" "check.$_n "; done
t_has "every line carries the check id" "$D" "[check:proposal.propose]"
t_eq "a dry run writes no packet" "no packets" "$(list)"
t_eq "...and exits 1 when it would propose" 1 "$(rc --dry-run)"

t_section "a run writes packets a person reads, and touches nothing else"
t_eq "new packets exit 1" 1 "$(rc)"
t_eq "the cap: three packets" 3 "$(list | grep -c pending)"
t_has "the strongest (most fires) first: alpha" "$(list)" "promote-check-alpha"
t_hasnt "...the fourth (fewest fires) waits" "$(list)" "promote-context-gamma"
t_has "the patch edits one mode cell" "$(cat "$R/proposals/promote-check-alpha/patch.diff")" "+check.alpha	block	check"
t_eq "...one line out, one line in" "1 1" "$(grep -c '^-check' "$R/proposals/promote-check-alpha/patch.diff") $(grep -c '^+check' "$R/proposals/promote-check-alpha/patch.diff")"
t_has "the evidence carries the counts" "$(cat "$R/proposals/promote-check-alpha/evidence.md")" "fires: 9"
t_hasnt "...and no session id" "$(cat "$R/proposals/promote-check-alpha/evidence.md")" "s1"
t_eq "the working tree is untouched" "" "$(git -C "$R" status --porcelain)"
t_has "the next run adds the fourth" "$(run)" "proposed context.gamma"
t_has "...and skips what exists" "$(run --cap 9)" "promote-check-alpha exists"

t_section "stand down, never green, with nothing to read"
t_eq "no ledger: exit 3" 3 "$(CLAUDE_CONFIG_DIR="$T_TMP/empty" HARBOR_SCOPE_REPO="$R" sh "$TOOL" >/dev/null 2>&1; echo $?)"
t_eq "no register: exit 3" 3 "$(CLAUDE_CONFIG_DIR="$CFG" HARBOR_SCOPE_REPO="$T_TMP/nope" sh "$TOOL" >/dev/null 2>&1; echo $?)"
t_eq "a bad number is a usage error" 2 "$(rc --days x)"
t_has "--help shows the synopsis" "$(run --help)" "[--dry-run] [--days N]"
t_eq "...and exits 0" 0 "$(rc --help)"
t_red check.proposal-propose
t_done
