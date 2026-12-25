#!/usr/bin/env sh
# hidden-character.test.sh (harbor#484) — lint.hidden-character: one fixture per character of the set goes red with its file, line and code point;
# the characters beside the set, a binary and an explicit exempt row stay quiet. Fixtures are built from numbers.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/checks/lint-fixture.sh"
ID=lint.hidden-character; R="$TMP/r"
# u8 <decimal code point> — its UTF-8 bytes on stdout.
u8() {
  if [ "$1" -lt 128 ]; then set -- "$1"
  elif [ "$1" -lt 2048 ]; then set -- $((192 + $1 / 64)) $((128 + $1 % 64))
  elif [ "$1" -lt 65536 ]; then set -- $((224 + $1 / 4096)) $((128 + $1 / 64 % 64)) $((128 + $1 % 64))
  else set -- $((240 + $1 / 262144)) $((128 + $1 / 4096 % 64)) $((128 + $1 / 64 % 64)) $((128 + $1 % 64)); fi
  for _b in "$@"; do printf "\\$(printf '%03o' "$_b")"; done
}
mk() { rm -rf "$R"; mkdir -p "$R/contracts"; git init -q "$R"; }
add() { git -C "$R" add -A; }
exempt() { printf 'path\tcodepoints\twhy\n%s\t%s\t%s\n' "$1" "$2" "$3" > "$R/contracts/hidden-character-exempt.tsv"; }
found() { advs "$ID" "$R" | sed -n 's/.*\] \([^ ]*\) \(U+[0-9A-F]*\) .*/\1 \2/p' | LC_ALL=C sort; }
range() { _i=$1; while [ "$_i" -le "$2" ]; do printf '%s\n' "$_i"; _i=$((_i + 1)); done; }
SET="$(range 0 8; range 11 31; range 128 159; echo 173; echo 1564; range 8203 8207; range 8234 8238; echo 8288; range 8294 8297; echo 65279; range 917504 917631)"

t_section "one fixture per character, each reported with file, line and code point"
mk; : > "$TMP/want"
for c in $SET; do
  h="$(printf '%04X' "$c")"; { printf 'first\nplain '; u8 "$c"; printf ' text\n'; } > "$R/c$h.md"
  printf 'c%s.md:2 U+%s\n' "$h" "$h" >> "$TMP/want"
done
add; found > "$TMP/got"
t_eq "the set is 208 characters" 208 "$(wc -l < "$TMP/want" | tr -d ' ')"
LC_ALL=C sort "$TMP/want" > "$TMP/sorted"
t_eq "every one is reported, and nothing else" "" "$(diff "$TMP/sorted" "$TMP/got")"

t_section "neighbours of the set, ordinary non-ASCII text and tab stay quiet"
mk; { printf 'tab\there\nĄžuolas — “quoted” café 日本語\n'; for c in 127 160 172 174 1563 1565 8202 8208 8233 8239 8287 8289 8293 8298 65278 917632; do u8 "$c"; printf '\n'; done; } > "$R/ok.md"; add
t_eq "nothing reported" "" "$(found)"

t_section "one line per code point and line; a NUL in a text file is found"
mk; { u8 8203; u8 8203; printf 'x\000y\n'; } > "$R/a b.sh"; add
out="$(advs "$ID" "$R")"
t_has "the path with a space" "$out" "a b.sh:1 U+200B"
t_eq "NUL and the doubled character: two findings" 2 "$(printf '%s\n' "$out" | grep -c 'a b.sh:1')"

t_section "a binary is skipped only when its bytes and its extension both say so"
mk; printf 'x\000\342\200\213' > "$R/data.db"; printf 'x\000\342\200\213' > "$R/sneaky.md"; printf 'x\342\200\213\n' > "$R/plain.db"; add
out="$(found)"
t_hasnt "a binary .db" "$out" "data.db"
t_has "git calls it binary, the extension is text" "$out" "sneaky.md:1 U+200B"
t_has "a binary extension over plain text" "$out" "plain.db:1 U+200B"

t_section "an explicit row allows that file and that code point, and nothing wider"
mk; { u8 8203; printf '\n'; u8 8238; printf '\n'; } > "$R/plant.sh"; { u8 8203; printf '\n'; } > "$R/other.sh"
exempt plant.sh U+200B "a test plants one"; add
out="$(found)"
t_hasnt "the allowed code point" "$out" "plant.sh:1"
t_has "another code point in the same file" "$out" "plant.sh:2 U+202E"
t_has "the same code point in another file" "$out" "other.sh:1 U+200B"

t_section "a zero width joiner inside an emoji sequence is ordinary text, and nowhere else"
# u <code points> — their bytes, one line.
u() { for _c in "$@"; do u8 "$_c"; done; printf '\n'; }
mk; { u 128105 8205 128187; u 10084 65039 8205 128293; u 127987 65039 8205 127752; u 128105 8205 9877 65039; u 128104 127995 8205 128187; } > "$R/emoji.md"; add
t_eq "profession, heart on fire, flag, a three-byte follower, a skin tone" "" "$(found)"
mk; { u 97 8205 98; u 128105 8205 98; u 97 8205 128187; u 8205 128187; u 128105 8204 128187; u 128105 8205 8205 128187; } > "$R/z.md"; add
out="$(found)"
for c in "1 U+200D" "2 U+200D" "3 U+200D" "4 U+200D" "5 U+200C" "6 U+200D"; do t_has "reported: line $c" "$out" "z.md:$c"; done

t_section "a second list in the dev layer is read beside the first, and may be absent"
mk; mkdir -p "$R/evals"; { u 8203; } > "$R/evals/case.md"; { u 8203; } > "$R/core.md"
exempt core.md U+200B "planted"; printf 'path\tcodepoints\twhy\nevals/case.md\tU+200B\tplanted\n' > "$R/evals/hidden-character-exempt.txt"; add
t_eq "both lists allow" "" "$(found)"
printf 'clean\n' > "$R/evals/case.md"
t_has "a stale row names its own list" "$(advs "$ID" "$R")" "the dev-layer list allows U+200B in evals/case.md"
rm -rf "$R/evals"; add
t_eq "an export without evals/ is clean" "" "$(advs "$ID" "$R")"

t_section "a row with nothing to allow, or with no reason, is a finding"
mk; printf 'clean\n' > "$R/plant.sh"; exempt plant.sh U+200B "old"; add
t_has "stale" "$(advs "$ID" "$R")" "allows U+200B in plant.sh, which holds none"
mk; { u8 8203; } > "$R/plant.sh"; exempt plant.sh U+200B ""; add
t_has "no reason" "$(advs "$ID" "$R")" "the row for plant.sh has no reason"

t_section "the linter exempts none of its own source"
mk; mkdir -p "$R/bin"; { cat "$LINT"; u8 8203; printf '\n'; } > "$R/bin/lint-conventions.sh"; add
t_has "a character planted in it is found" "$(found)" "bin/lint-conventions.sh:"
t_eq "no exempt row names it" 0 "$(grep -c '^bin/lint-conventions' "$T_ROOT/contracts/hidden-character-exempt.tsv")"

t_section "untracked files are not judged; a tree without git says so"
mk; { u8 8203; } > "$R/loose.md"
t_eq "untracked" "" "$(found)"
rm -rf "$R/.git"
t_has "no git is a note, not a clean result" "$(advs "$ID" "$R")" "NO file was scanned"

t_section "a scan that could not run is no clean tree"
mk; { u8 8203; } > "$R/a.md"; add
t_has "no temp file" "$(TMPDIR="$TMP/none" viol "$ID" "$R")" "no file was judged"
mkdir -p "$TMP/awk"; printf '#!/bin/sh\ncase "$*" in *dev=*) exit 2 ;; esac\nexec %s "$@"\n' "$(command -v awk)" > "$TMP/awk/awk"; chmod 0755 "$TMP/awk/awk"
t_has "awk fails" "$(PATH="$TMP/awk:$PATH" viol "$ID" "$R")" "no file was judged"
t_red lint.hidden-character
t_done
