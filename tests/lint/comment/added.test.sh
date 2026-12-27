#!/usr/bin/env sh
# bin/lint-comment.sh (harbor#978): header line 2 and the comment rule, on added lines only.
. "$(dirname "$0")/../../lib/core.sh"; t_init
LC="$T_ROOT/bin/lint-comment.sh"
G="$T_TMP/repo"; mkdir -p "$G/bin" "$G/standards/naming"
git -C "$G" init -q -b main
printf '#!/usr/bin/env sh\n# legacy.sh (harbor#1) — old\n# a\n# b\n# c\n# d\n# e\nx=1\n' > "$G/bin/legacy.sh"
printf 'id\tmode\n' > "$G/standards/naming/controls.tsv"
git -C "$G" add -A && git -C "$G" -c user.email=t@e.invalid -c user.name=t commit -q -m base
git -C "$G" checkout -q -b feature
printf '#!/usr/bin/env sh\n# good.sh (harbor#2) — fine\nx=1\n' > "$G/bin/good.sh"
printf '#!/usr/bin/env sh\n# whatever it does\nx=1\n' > "$G/bin/nohead.sh"
printf '#!/usr/bin/env sh\n# other.sh (harbor#2) — wrong name\nx=1\n' > "$G/bin/wrongname.sh"
printf '// good.ts (harbor#3) — ts header\nexport const x = 1\n' > "$G/bin/good.ts"
printf '#!/usr/bin/env sh\n# hdrblock.sh (harbor#2) — ok\n# h3\n# h4\n# h5\n# h6\nx=1\n' > "$G/bin/hdrblock.sh"
{ printf '#!/usr/bin/env sh\n# late.sh (harbor#2) — ok\n'; i=0; while [ $i -lt 8 ]; do echo x=1; i=$((i+1)); done; printf '# a\n# b\n# c\n# d\n'; } > "$G/bin/late.sh"
{ cat "$G/bin/legacy.sh"; printf 'y=1\n# one\n# two\n# three\n# four\nz=2\n# ok1\n# ok2\nw=3\n'; } > "$G/bin/legacy.new"; mv "$G/bin/legacy.new" "$G/bin/legacy.sh"
git -C "$G" add -A && git -C "$G" -c user.email=t@e.invalid -c user.name=t commit -q -m branch
out="$(sh "$LC" --root "$G" --base main 2>&1)"
t_has "an added 4-line comment block is flagged" "$out" "[lint.comment-added] bin/legacy.sh:10"
t_hasnt "a 2-line added block is not" "$out" "legacy.sh:15"
t_hasnt "the untouched legacy 5-line block is not" "$out" "legacy.sh:3"
t_has "an added file without the line-2 header is flagged" "$out" "[lint.file-header] bin/nohead.sh:2"
t_has "a header naming another file is flagged" "$out" "[lint.file-header] bin/wrongname.sh:2"
t_hasnt "a compliant sh header passes" "$out" "bin/good.sh"
t_hasnt "a compliant ts header passes" "$out" "bin/good.ts"
t_has "a 4-line block in a new file below its header is flagged" "$out" "[lint.comment-added] bin/late.sh:11"
t_hasnt "a new file's own header block is exempt from the run rule" "$out" "hdrblock.sh"
t_exit "warn findings exit 0" 0 sh "$LC" --root "$G" --base main
t_exit "no base is unchecked, never clean" 3 sh "$LC" --root "$G" --base no-such-ref
printf 'id\tmode\nlint.comment-added\tblock\n' > "$G/standards/naming/controls.tsv"
t_exit "a block row makes the run fail" 1 sh "$LC" --root "$G" --base main
printf 'id\tmode\nlint.comment-added\tshadow\nlint.file-header\tshadow\n' > "$G/standards/naming/controls.tsv"
t_eq "shadow prints nothing" "" "$(sh "$LC" --root "$G" --base main 2>&1 | grep -c 'WARN\|FAIL' | grep -v '^0$')"
# --- comment policy (harbor#1833, D-105): every language, comment-ok, excuse comments beside a suppression ---
G2="$T_TMP/repo2"; mkdir -p "$G2/bin" "$G2/standards/naming"
git -C "$G2" init -q -b main
for f in long.go okblock.py longblock.py long.tsx excuse.py excuse.go skip.py; do printf 'x\nx\nx\nx\n' > "$G2/$f"; done
for f in directives excuse cited plain describes trailing trailing-ok; do printf '#!/usr/bin/env sh\n# %s.sh (harbor#2) — fixture\nx=1\nx=2\n' "$f" > "$G2/bin/$f.sh"; done
printf 'id\tmode\n' > "$G2/standards/naming/controls.tsv"
git -C "$G2" add -A && git -C "$G2" -c user.email=t@e.invalid -c user.name=t commit -q -m base
git -C "$G2" checkout -q -b feature
ap() { printf "$2" >> "$G2/$1"; }
ap long.go '// a\n// b\n// c\n// d\nfunc f() {}\n'
ap okblock.py '# comment-ok: a protocol table\n# b\n# c\n# d\ny = 2\n'
ap longblock.py '# a\n# b\n# c\n# d\ny = 2\n'
ap long.tsx '// a\n// b\n// c\n// d\n'
ap bin/directives.sh '# shellcheck disable=SC1\n# shellcheck disable=SC2\n# shellcheck disable=SC3\n# shellcheck disable=SC4\nx=1\n'
ap bin/excuse.sh '# workaround: shellcheck is wrong about this\n# shellcheck disable=SC2086\nrm $x\n'
ap bin/cited.sh '# workaround: shellcheck is wrong here (harbor#12)\n# shellcheck disable=SC2086\nrm $x\n'
ap bin/describes.sh '# a check that reports a test it skipped, then ignores nothing\nfoo || :  # it prints its own skip line\n'
ap bin/plain.sh '# hack to keep the loop short\ny=2\n'
ap excuse.py 'x = f()  # noqa: E501\n# for now we ignore the lint\ny = g()  # type: ignore\n'
ap excuse.go 'func g() {\n\t// temporary workaround: the API does not return an error\n\t//nolint:errcheck\n\tf()\n}\n'
ap skip.py 'def test_a():\n    pass\n# TODO fix later\n@pytest.mark.skip\ndef test_b():\n    pass\n'
ap bin/trailing.sh 'foo || true  # ignore the failure for now\n'
ap bin/trailing-ok.sh 'foo || true  # best effort: the log may be gone (harbor#9)\n'
printf '#!/usr/bin/env sh\n# usage.sh (harbor#2) — fixture\n# u1\n# u2\n# u3\n# u4\nx=1\nx=2\nx=3\n' > "$G2/bin/usage.sh"
git -C "$G2" add -A && git -C "$G2" -c user.email=t@e.invalid -c user.name=t commit -q -m branch
out2="$(sh "$LC" --root "$G2" --base main 2>&1)"
t_has "a 4-line Go comment block is flagged" "$out2" "[lint.comment-added] long.go:5"
t_has "a 4-line tsx comment block is flagged" "$out2" "[lint.comment-added] long.tsx:5"
t_has "a 4-line python block is flagged" "$out2" "[lint.comment-added] longblock.py:5"
t_hasnt "comment-ok: lets a long block through" "$out2" "okblock.py"
t_hasnt "a usage block opening at line 3 is not judged for length" "$out2" "usage.sh"
t_hasnt "linter directives are not prose and do not count as a run" "$out2" "directives.sh"
t_has "a workaround comment beside a shellcheck disable is an excuse" "$out2" "[lint.comment-excuse] bin/excuse.sh:5"
t_hasnt "the same comment with an issue ref passes" "$out2" "cited.sh"
t_hasnt "a hack comment with no suppression beside it passes" "$out2" "plain.sh"
t_hasnt "prose that merely mentions skipping is not an excuse" "$out2" "describes.sh"
t_has "a 'for now' comment beside a type: ignore is an excuse" "$out2" "[lint.comment-excuse] excuse.py:6"
t_has "a 'temporary' comment beside nolint is an excuse" "$out2" "[lint.comment-excuse] excuse.go:6"
t_has "a TODO comment above a skip mark is an excuse" "$out2" "[lint.comment-excuse] skip.py:7"
t_has "a trailing 'ignore for now' on a || true is an excuse" "$out2" "[lint.comment-excuse] bin/trailing.sh:5"
t_hasnt "a trailing why with an issue ref passes" "$out2" "trailing-ok.sh"
G3="$T_TMP/repo3"; mkdir -p "$G3/bin" "$G3/standards/naming"; git -C "$G3" init -q -b main
printf 'x\nx\nx\nx\n' > "$G3/bin/a.sh"; printf 'x\nx\nx\nx\n' > "$G3/bin/u.sh"; printf 'id\tmode\n' > "$G3/standards/naming/controls.tsv"
git -C "$G3" add -A && git -C "$G3" -c user.email=t@e.invalid -c user.name=t commit -q -m base; git -C "$G3" checkout -q -b f
printf '# remove the temporary dir\nrm -rf d || true\nz=1\n# TODO tidy\ny=$(limit.skip(3))\nw=1\nw=2\nfoo || true #ignore the failure for now\n# pragmatic one\n# pragmatic two\n# pragmatic three\n# pragmatic four\n' >> "$G3/bin/a.sh"
printf '# u1\n# u2\n# u3\n# u4\n' > "$G3/bin/u.sh.new"; { sed -n 1p "$G3/bin/u.sh"; cat "$G3/bin/u.sh.new"; sed -n 2,4p "$G3/bin/u.sh"; } > "$G3/bin/u2"; mv "$G3/bin/u2" "$G3/bin/u.sh"; rm "$G3/bin/u.sh.new"
git -C "$G3" add -A && git -C "$G3" -c user.email=t@e.invalid -c user.name=t commit -q -m branch
out3="$(sh "$LC" --root "$G3" --base main 2>&1)"
t_hasnt "'temporary dir' is not an excuse" "$out3" "a.sh:5"
t_hasnt "limit.skip( is not a skip mark" "$out3" "a.sh:8"
t_has "a trailing #ignore for now with no space is an excuse" "$out3" "[lint.comment-excuse] bin/a.sh:12"
t_has "'pragmatic' lines are prose, so four are a run" "$out3" "[lint.comment-added] bin/a.sh:13"
t_hasnt "a usage block opening at line 2 of an existing file is not judged" "$out3" "u.sh"
t_exit "warn findings still exit 0" 0 sh "$LC" --root "$G2" --base main
printf 'id\tmode\nlint.comment-excuse\tblock\n' > "$G2/standards/naming/controls.tsv"
t_exit "a block row on the excuse rule fails the run" 1 sh "$LC" --root "$G2" --base main
printf 'id\tmode\nlint.comment-excuse\tshadow\n' > "$G2/standards/naming/controls.tsv"
t_hasnt "shadow (the off switch) prints no excuse finding" "$(sh "$LC" --root "$G2" --base main 2>&1)" "lint.comment-excuse"
LR="$T_TMP/redlog"; : > "$LR"; LINT_REDLOG="$LR" sh "$LC" --root "$G2" --base main >/dev/null 2>&1
t_has "shadow still records the rule id in the red log" "$(cat "$LR")" "lint.comment-excuse"
t_has "--commit judges one commit alone" "$(sh "$LC" --root "$G2" --commit HEAD 2>&1)" "[lint.comment-added] long.go:5"
t_has "--census counts comment and code lines per language" "$(sh "$LC" --root "$G2" --census 2>&1)" "py    "
i=0; { while [ $i -lt 60 ]; do echo "x=$i"; i=$((i + 1)); done; echo '# workaround for the broken tool'; } > "$G2/dense.sh"
git -C "$G2" add -A && git -C "$G2" -c user.email=t@e.invalid -c user.name=t commit -q -m dense
t_has "--census --top names the densest file" "$(sh "$LC" --root "$G2" --census --top 3 2>&1)" "dense.sh"
t_done
