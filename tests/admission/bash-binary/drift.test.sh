#!/usr/bin/env sh
# The Go admission-bash binary and bin/admission-bash.sh cannot drift (D6): every payload of the
# repo's own corpora goes to both, from one disposable guard tree under one env, and exit code, stdout and stderr must
# be byte-identical. Then one rule is changed in the sh copy only, and the same comparison must see it.
# Corpora, none added here: fixtures/admission-corpus.jsonl, pretooluse-*-real.json, the tables no t_table twins (fixture.sh).
# ONE NAMED EXCEPTION: GNU awk warns on stderr when the sh guard hands it a `-v` value with an escape it does not know
# (`awk: warning: escape sequence \`\.' treated as plain \`.'`), then reads it exactly as BWK awk does. The binary does not
# print that tool noise, so those lines alone are dropped from the sh side's stderr; everything else stays byte-exact.
# Measured on gawk 5.2.1: 84 of 4,181 payloads carried it, and none of them differed in anything else.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/admission/bash-binary/fixture.sh"   # the binary, the corpus, fire/same/worker, drift_compare
drift_compare 1 5   # split for CI time (harbor#1706): drift-two to drift-five compare the other fifths; the rule below is learned from this one

t_section "a rule changed in one implementation only is seen"
# The rule the most payloads fire, read back from the sh guard's own stderr; its message is reworded in a COPY of
# the sh guard, so only that tree's sh side changes. Every payload it fired on must now differ.
RULE="$(cat "$D"/*.sh.err 2>/dev/null | sed -n 's/^HELM FLOOR \[bash:\([a-z0-9-]*\)\]: BLOCKED.*/\1/p' | sort | uniq -c | sort -rn | awk 'NR == 1 { print $2 }')"
t_eq "a firing rule was learned ($RULE)" yes "$([ -n "$RULE" ] && echo yes || echo no)"
M="$T_TMP/mutant"; mkdir -p "$M/bin" "$M/standards"; cp "$R"/bin/* "$M/bin/"; cp -R "$R/standards/naming" "$M/standards/"
# The message that fired most for that rule picks the site: a rule's first site may be a variant no payload reaches.
MSG="$(cat "$D"/*.sh.err 2>/dev/null | sed -n "s/^HELM FLOOR \[bash:$RULE\]: BLOCKED — //p" | sort | uniq -c | sort -rn | awk 'NR == 1 { sub(/^ *[0-9]+ /, ""); print }')"
_rt="$(DIR="$R/bin"; . "$R/bin/library-admission.sh"; floor_route bash "$RULE")" || _rt=""   # the clause floor_block appends is not in the call site
MSG="${MSG%": $_rt"}"
awk -v r="$RULE" -v m="floor_block bash \"$MSG\"" '!done && index($0, m) && index($0, " " r ".") { sub(/floor_block bash "/, "floor_block bash \"MUTANT "); done = 1 } { print }' \
  "$R/bin/admission-bash.sh" > "$M/bin/admission-bash.sh"
t_eq "the mutant differs from the guard in one line" 1 "$(diff "$R/bin/admission-bash.sh" "$M/bin/admission-bash.sh" | grep -c '^>' || :)"
MD="$T_TMP/md"; mkdir -p "$MD"; hit=0; seen=0; moved=0
for f in $(grep -l "HELM FLOOR \[bash:$RULE\]" "$D"/*.sh.err 2>/dev/null | head -12); do
  j="${f##*/}"; j="${j%%.*}"
  fire sh "$j" "$MD" "$M"; fire go "$j" "$MD" "$M"; seen=$((seen + 1))
  # Only the payloads that fire the reworded call site can move; the rest of that rule's sites are its other shapes.
  if grep -q '^HELM FLOOR \[bash:'"$RULE"'\]: BLOCKED — MUTANT ' "$MD/$j.sh.err" 2>/dev/null; then
    moved=$((moved + 1)); same "$j" "$MD" || hit=$((hit + 1))
  fi
done
t_eq "the mutant's payloads were replayed" yes "$([ "$seen" -gt 0 ] && echo yes || echo no)"
t_eq "the reworded site fired on some of them ($moved)" yes "$([ "$moved" -gt 0 ] && echo yes || echo no)"
t_eq "each payload the reworded site fired on is seen as drift" "$moved" "$hit"
t_done
