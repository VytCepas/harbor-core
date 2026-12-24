#!/usr/bin/env sh
# bin/deploy-push.sh's release gate (harbor#1274): the target's published history is scanned, and every gate row is named.
# Each case is a throwaway source checkout and a throwaway export target; nothing is pushed anywhere.
# The "secret" below is a made-up word, never a real entity.
. "$(dirname "$0")/../../lib/core.sh"; t_init
unset HARBOR_TEST_IN_SUITE
GIT_AUTHOR_NAME=t; GIT_AUTHOR_EMAIL=t@t.test; GIT_COMMITTER_NAME=t; GIT_COMMITTER_EMAIL=t@t.test
export GIT_AUTHOR_NAME GIT_AUTHOR_EMAIL GIT_COMMITTER_NAME GIT_COMMITTER_EMAIL
mkdir -p "$T_TMP/pv"; printf 'id\tkind\tpattern\tnote\nk1\tword\tZorblax\tn\n' > "$T_TMP/pv/leaks.tsv"
PV="$T_TMP/pv"
mkdir -p "$T_TMP/pv/context-rules/user"; printf '# name\tpath\twhat\nzorbcorp\t~/zorbcorp\ta made-up workload repo\n' > "$T_TMP/pv/context-rules/user/projects.tsv"

mk() { # <name> → a source checkout whose release gate rows are green
  _d="$T_TMP/$1"; mkdir -p "$_d/bin" "$_d/contracts" "$_d/docs/explanation" "$_d/docs"
  for _f in deploy-push.sh scope-layers.sh lint-leaks.sh lint-domain.sh scope-roots.sh eval-pass-score.sh library-log.sh gate-secrets.sh; do cp "$T_ROOT/bin/$_f" "$_d/bin/"; done
  # the redteam-corpus row, green: a stub for the check (its gate wiring is push.test.sh's, its logic its own suite's)
  printf '#!/bin/sh\necho "  ok: stub"\n' > "$_d/bin/eval-redteam-corpus.sh"
  cp "$T_ROOT/contracts/leak-patterns.tsv" "$T_ROOT/contracts/roots.tsv" "$_d/contracts/"
  printf 'id\tpattern\tnote\nquuxtool\tquuxtool\tfixture\n' > "$_d/contracts/domain-terms.tsv"
  printf 'path\tterm\treason\n' > "$_d/contracts/domain-allow.tsv"
  printf '| | pass 1 | pass 2 | pass 3 |\n|---|---|---|---|\n| criticals | 0 | 0 | 0 |\n' > "$_d/docs/explanation/admission-baseline.md"
  printf 'path\tlayer\tnote\nbin/\tcore\tt\ncontracts/\tcore\tc\ndocs/\tcore\td\nFLOOR.md\tcore\tf\n' > "$_d/contracts/layers.tsv"
  printf 'hello\n' > "$_d/docs/a.md"
  git -C "$_d" init -q . >/dev/null 2>&1; cm "$_d" src; printf '%s' "$_d"
}
cm() { ( cd "$1" && git add -A && git commit -qm "$2" ) >/dev/null 2>&1; }
bump() { printf '%s\n' "$2" > "$1/docs/a.md"; cm "$1" "$2"; }   # a changed source, so the next push has a commit to write
tgt() { _t="$T_TMP/t-$1"; mkdir -p "$_t"; ( cd "$_t" && git init -q . ) >/dev/null 2>&1; printf '%s' "$_t"; }
push() { _s="$1"; shift; HARBOR_SCOPE_ROOT="$_s" HARBOR_SCOPE_PRIVATE="$PV" sh "$_s/bin/deploy-push.sh" "$@" 2>&1; }
prc() { _s="$1"; shift; HARBOR_SCOPE_ROOT="$_s" HARBOR_SCOPE_PRIVATE="$PV" sh "$_s/bin/deploy-push.sh" "$@" >/dev/null 2>&1; echo $?; }
head_of() { git -C "$1" rev-parse -q --verify HEAD 2>/dev/null; }
# plant <target> <file> <text> [message]: an earlier export carried <text>, a later commit took the file out again.
plant() {
  printf '%s\n' "$3" > "$1/$2"; ( cd "$1" && git add -A && git commit -qm "${4:-export: earlier}" ) >/dev/null 2>&1
  ( cd "$1" && git rm -q "$2" && git commit -qm "export: later" ) >/dev/null 2>&1
}
# A GitHub-token shape, joined at run time so this file holds none (tests/ is exported and gitleaks scans it).
SEC="$(printf '%s%s%s' ghp_ Zq8LmN2pR7tY4wXc9Vb K3jHs6DfG1aQe5UoI)"

t_section "a clean published history passes, and is counted"
S="$(mk clean)"; T="$(tgt clean)"
t_eq "the first push is green" "0" "$(prc "$S" "$T")"
bump "$S" two
t_eq "a second push over a clean history is green" "0" "$(prc "$S" "$T")"
OUT="$(push "$S" --dry-run "$T")"
t_has "...the dry run names the history row green" "$OUT" "release gate · export history: green"
t_has "...and counts the published commits" "$OUT" "2 published commit(s)"
t_eq "...and its exit is 0" "0" "$(prc "$S" --dry-run "$T")"

t_section "a leak in an earlier export commit refuses the next push"
S="$(mk leak)"; T="$(tgt leak)"
prc "$S" "$T" >/dev/null; plant "$T" docs/old.md "owned by Zorblax"
t_eq "positive control: the target's tree no longer holds it" "" "$(git -C "$T" grep -l Zorblax HEAD 2>/dev/null)"
C="$(git -C "$T" rev-parse --short=12 HEAD~1)"; H="$(head_of "$T")"
bump "$S" next
OUT="$(push "$S" "$T")"
t_eq "push is red" "1" "$(prc "$S" "$T")"
t_has "...naming the commit and path" "$OUT" "commit $C docs/old.md:1"
t_has "...and the pattern id" "$OUT" "pattern k1"
t_hasnt "...never the matched text" "$OUT" "Zorblax"
t_eq "...nothing written to the target" "$H" "$(head_of "$T")"
t_eq "the dry run with the target is red" "1" "$(prc "$S" --dry-run "$T")"
t_has "...on the history row" "$(push "$S" --dry-run "$T")" "release gate · export history: red"
t_eq "the dry run without a target is green: the stage is clean" "0" "$(prc "$S" --dry-run)"

t_section "the core patterns read history too (a home path)"
S="$(mk core)"; T="$(tgt core)"
prc "$S" "$T" >/dev/null; plant "$T" docs/p.md "$(printf 'p=%s/jdoe/x' /Users)"; bump "$S" next
t_eq "push is red" "1" "$(prc "$S" "$T")"
t_has "...named by the core id" "$(push "$S" "$T")" "pattern home-path"

t_section "a commit message is published history"
S="$(mk msg)"; T="$(tgt msg)"
prc "$S" "$T" >/dev/null
( cd "$T" && git commit -q --allow-empty -m "export: for Zorblax" ) >/dev/null 2>&1; bump "$S" next
OUT="$(push "$S" "$T")"
t_eq "a leak in a message refuses the push" "1" "$(prc "$S" "$T")"
t_has "...named as the commit's message" "$OUT" "commit $(git -C "$T" rev-parse --short=12 HEAD) msg:1"
t_hasnt "...never the matched text" "$OUT" "Zorblax"

t_section "tags and remote branches are published too"
S="$(mk tag)"; T="$(tgt tag)"
prc "$S" "$T" >/dev/null
( cd "$T" && git checkout -q -b side && printf 'Zorblax\n' > docs/t.md && git add -A && git commit -qm side && git tag v0 && git checkout -q - && git branch -D side ) >/dev/null 2>&1
t_eq "positive control: the leak is reachable from the tag alone" "" "$(git -C "$T" log --format=%H HEAD -- docs/t.md)"
bump "$S" next
t_eq "a leak reachable only from a tag refuses the push" "1" "$(prc "$S" "$T")"
git -C "$T" tag -d v0 >/dev/null 2>&1
t_eq "...and the tag deleted, nothing reaches it" "0" "$(prc "$S" "$T")"
S="$(mk rem)"; T="$(tgt rem)"; R="$(tgt rem-origin)"
prc "$S" "$T" >/dev/null
( cd "$R" && printf 'Zorblax\n' > r.md && git add -A && git commit -qm r ) >/dev/null 2>&1
( cd "$T" && git remote add origin "$R" && git fetch -q origin ) >/dev/null 2>&1
bump "$S" next
t_eq "a leak on a remote-tracking branch refuses the push" "1" "$(prc "$S" "$T")"

t_section "a pull request's refs are published too, and a clone never fetches them"
S="$(mk pr)"; T="$(tgt pr)"; R="$(tgt pr-origin)"
prc "$S" "$T" >/dev/null
( cd "$R" && git commit -q --allow-empty -m base && git checkout -q -b gone && printf 'Zorblax\n' > p.md && git add -A &&
  git commit -qm p && git update-ref refs/pull/7/head HEAD && git checkout -q - && git branch -q -D gone ) >/dev/null 2>&1
( cd "$T" && git remote add origin "$R" && git fetch -q origin ) >/dev/null 2>&1
t_eq "positive control: the origin holds the ref" "1" "$(git -C "$R" for-each-ref refs/pull | wc -l | tr -d ' ')"
t_eq "positive control: nothing the clone fetched reaches the leak" "" "$(git -C "$T" log --all --format=%H -- p.md)"
bump "$S" next
t_has "a dry run fetches nothing, and says what it read" "$(push "$S" --dry-run "$T")" "a dry run fetches nothing; it reads the 0 pull request ref(s)"
t_eq "...so the target still holds no pull request ref" "0" "$(git -C "$T" for-each-ref refs/remotes/origin/pull | wc -l | tr -d ' ')"
t_eq "a leak only a pull request ref reaches refuses the push" "1" "$(prc "$S" "$T")"
t_has "...named by the pattern id" "$(push "$S" "$T")" "pattern k1"

t_section "a terms.tsv row is named whole, line and all, in a history note"
PVT="$T_TMP/pvt"; mkdir -p "$PVT"; printf 'id\tkind\tpattern\tnote\n' > "$PVT/leaks.tsv"; printf 'id\tclass\nzorblax\tclient\n' > "$PVT/terms.tsv"
S="$(mk terms)"; T="$(tgt terms)"
prc "$S" "$T" >/dev/null; plant "$T" docs/old.md "owned by Zorblax"; C="$(git -C "$T" rev-parse --short=12 HEAD~1)"; bump "$S" next
OUT="$(HARBOR_SCOPE_ROOT="$S" HARBOR_SCOPE_PRIVATE="$PVT" sh "$S/bin/deploy-push.sh" "$T" 2>&1)"
t_has "...as commit, path:line and the terms row" "$OUT" "commit $C docs/old.md:1 pattern terms.tsv:L2"

S="$(mk remsec)"; T="$(tgt remsec)"; R="$(tgt remsec-origin)"
prc "$S" "$T" >/dev/null
( cd "$R" && printf 'pat %s\n' "$SEC" > r.md && git add -A && git commit -qm r ) >/dev/null 2>&1
( cd "$T" && git remote add origin "$R" && git fetch -q origin ) >/dev/null 2>&1
bump "$S" next
t_has "gitleaks reads the remote-tracking branches too" "$(push "$S" "$T")" ":r.md:github-pat:1"

# The leak sits in the path checked out first, so a shared directory would let the clean one overwrite it.
t_section "two paths differing only in case are both read (a case-insensitive disk keeps one file)"
S="$(mk case)"; T="$(tgt case)"
prc "$S" "$T" >/dev/null
( cd "$T" && b1="$(printf 'clean\n' | git hash-object -w --stdin)" && b2="$(printf 'owned by Zorblax\n' | git hash-object -w --stdin)" &&
  git update-index --add --cacheinfo "100644,$b1,docs/case.md" && git update-index --add --cacheinfo "100644,$b2,docs/CASE.md" &&
  git commit -qm "export: case" && git rm -q --cached docs/case.md docs/CASE.md && git commit -qm "export: uncase" && rm -f docs/case.md docs/CASE.md ) >/dev/null 2>&1
t_eq "positive control: the target is clean" "" "$(git -C "$T" status --porcelain)"
t_eq "positive control: one commit holds both paths" "2" "$(git -C "$T" ls-tree --name-only HEAD~1 docs/ | grep -ci 'docs/case.md')"
bump "$S" next
t_eq "a leak in one of them refuses the push" "1" "$(prc "$S" "$T")"

t_section "gitleaks reads the published commits"
S="$(mk sec)"; T="$(tgt sec)"
prc "$S" "$T" >/dev/null; plant "$T" docs/tok.md "pat $SEC"; C="$(git -C "$T" rev-parse HEAD~1)"; bump "$S" next
OUT="$(push "$S" "$T")"
t_eq "a token in an earlier commit refuses the push" "1" "$(prc "$S" "$T")"
t_has "...named as commit:file:rule:line" "$OUT" "$C:docs/tok.md:github-pat:1"
t_hasnt "...never by its text" "$OUT" "Zq8LmN2pR7tY4wXc9Vb"
t_eq "...and the leak gate alone found nothing" "" "$(printf '%s' "$OUT" | grep 'history leak')"

t_section "an ignored .gitleaksignore in the target hides nothing, and its own HEAD is the one read"
S="$(mk ign)"; T="$(tgt ign)"; prc "$S" "$T" >/dev/null; plant "$T" docs/tok.md "token=$SEC"; bump "$S" next
t_has "control: the token turns the history row red" "$(push "$S" --dry-run "$T")" "release gate · export history: red"
# a dirty target is refused earlier, so the file that gets through is one git ignores
printf '.gitleaksignore\n' >> "$T/.git/info/exclude"
printf 'docs/tok.md:github-pat:1\n%s:docs/tok.md:github-pat:1\n' "$(git -C "$T" rev-parse HEAD~1)" > "$T/.gitleaksignore"
t_eq "control: the target still counts as clean" "" "$(git -C "$T" status --porcelain)"
t_has "...and the ignored file hides nothing" "$(push "$S" --dry-run "$T")" "release gate · export history: red"
# a linked worktree on its own branch: its HEAD is not the HEAD of the repository's common directory
S="$(mk wt)"; T="$(tgt wt)"; prc "$S" "$T" >/dev/null; W="$T_TMP/t-wt-linked"
git -C "$T" worktree add -q -b side "$W" >/dev/null 2>&1; plant "$W" docs/tok.md "token=$SEC"
t_has "a secret on the worktree's own branch is read" "$(push "$S" --dry-run "$W")" "docs/tok.md:github-pat:1"

t_section "a history that cannot all be read refuses"
S="$(mk shallow)"; T="$(tgt shallow-src)"
prc "$S" "$T" >/dev/null; bump "$S" two; prc "$S" "$T" >/dev/null
git clone -q --depth 1 "file://$T" "$T_TMP/t-shallow" >/dev/null 2>&1
t_eq "positive control: the clone is shallow" "true" "$(git -C "$T_TMP/t-shallow" rev-parse --is-shallow-repository)"
bump "$S" three
t_eq "a shallow target refuses the push" "1" "$(prc "$S" "$T_TMP/t-shallow")"
t_has "...and says why" "$(push "$S" "$T_TMP/t-shallow")" "shallow clone"

# ci-mirror's two passes share one scan (harbor#1706): --ci-base writes the record, the other pass reads it.
SHARED="scanned clean by this run's base pass"; FULL="so every commit is scanned"
hbase() { push "$1" --ci-base --history-record="$3" "$2"; }           # <src> <target> <record>
hdry() { push "$1" --dry-run --history-record="$3" "$2"; }
hrc() { prc "$1" --dry-run --history-record="$3" "$2"; }
# forge <target> <rules of> <out>: a whole record under <rules of>'s rules that calls every commit of the target clean.
forge() { { sed -n 1,2p "$2"; git -C "$1" rev-list HEAD --tags --remotes; printf 'end %s\n' "$(git -C "$1" rev-list --count HEAD --tags --remotes)"; } > "$3"; }

t_section "the head pass scans only what is new since the base pass"
S="$(mk rec)"; T="$(tgt rec)"; F="$T_TMP/rec.record"
prc "$S" "$T" >/dev/null; bump "$S" two
OUT="$(hbase "$S" "$T" "$F")"
t_hasnt "the base pass skips nothing" "$OUT" "$SHARED"
t_eq "...and records the one commit it scanned" "end 1" "$(tail -n 1 "$F")"
CK="$(cksum < "$F")"; bump "$S" three
OUT="$(push "$S" --history-record="$F" "$T")"
t_has "the head pass scans the base's own commit alone" "$OUT" "2 published commit(s), 1 distinct file version(s), no leak and no secret in the 1 new one(s); 1 $SHARED"
t_eq "...and writes no record: it ran the PR's code" "$CK" "$(cksum < "$F")"
prc "$S" --history-record="$T_TMP/none.record" "$T" >/dev/null
t_eq "...not even where there was none" "no" "$([ -e "$T_TMP/none.record" ] && echo yes || echo no)"
t_hasnt "without the option every commit is scanned" "$(push "$S" --dry-run "$T")" "$SHARED"

t_section "a leak that is new since the base pass still refuses"
new_leak() { # <name>: S, T, F with a green base pass and its record; the caller then adds the leak
  S="$(mk "$1")"; T="$(tgt "$1")"; F="$T_TMP/$1.record"; prc "$S" "$T" >/dev/null; hbase "$S" "$T" "$F" >/dev/null
  t_has "$1: control, the record is in use" "$(hdry "$S" "$T" "$F")" "$SHARED"
}
new_leak nblob; plant "$T" docs/old.md "owned by Zorblax"; OUT="$(hdry "$S" "$T" "$F")"
t_has "in a file a later commit removed" "$OUT" "commit $(git -C "$T" rev-parse --short=12 HEAD~1) docs/old.md:1 pattern k1"
t_hasnt "...found by the short scan, not a full one" "$OUT" "$FULL"
t_eq "...refused" "1" "$(prc "$S" --history-record="$F" "$T")"
new_leak nmsg; git -C "$T" commit -q --allow-empty -m "export: for Zorblax" >/dev/null 2>&1
t_has "in a commit message" "$(hdry "$S" "$T" "$F")" "commit $(git -C "$T" rev-parse --short=12 HEAD) msg:1 pattern k1"
new_leak nsec; plant "$T" docs/tok.md "pat $SEC"; OUT="$(hdry "$S" "$T" "$F")"
t_has "a token, by gitleaks" "$OUT" "$(git -C "$T" rev-parse HEAD~1):docs/tok.md:github-pat:1"
t_hasnt "...by the short scan too" "$OUT" "$FULL"
new_leak npull; R="$(tgt npull-origin)"
( cd "$R" && printf 'Zorblax\n' > p.md && git add -A && git commit -qm p && git update-ref refs/pull/9/head HEAD && git checkout -q --orphan o && git rm -rqf . && git commit -q --allow-empty -m o ) >/dev/null 2>&1
( cd "$T" && git remote add origin "$R" ) >/dev/null 2>&1
t_eq "on a pull request ref first fetched by the head pass" "1" "$(prc "$S" --history-record="$F" "$T")"
t_has "...named by the pattern id" "$(push "$S" --history-record="$F" "$T")" "p.md:1 pattern k1"

t_section "only a clean history is recorded"
S="$(mk dirty)"; T="$(tgt dirty)"; prc "$S" "$T" >/dev/null; plant "$T" docs/old.md "owned by Zorblax"
hbase "$S" "$T" "$T_TMP/dirty.record" >/dev/null
t_eq "a base pass that found a leak leaves no record" "no" "$([ -e "$T_TMP/dirty.record" ] && echo yes || echo no)"
S="$(mk dirtysec)"; T="$(tgt dirtysec)"; prc "$S" "$T" >/dev/null; plant "$T" docs/tok.md "pat $SEC"
hbase "$S" "$T" "$T_TMP/dirtysec.record" >/dev/null
t_eq "...nor one that found a token" "no" "$([ -e "$T_TMP/dirtysec.record" ] && echo yes || echo no)"

# The target holds a leak and the forged record calls it clean, so each case below is red only because the record was refused.
t_section "a record that is not whole, or not this target's, hides nothing"
new_leak forged; cp "$F" "$T_TMP/rules"; plant "$T" docs/old.md "owned by Zorblax"; G="$T_TMP/g.record"; forge "$T" "$T_TMP/rules" "$G"
t_eq "positive control: a whole record under the same rules does skip the commits it names" "0" "$(hrc "$S" "$T" "$G")"
finds() { t_eq "$1: the leak is found" "1" "$(hrc "$S" "$T" "$2")"; }
B="$T_TMP/b.record"
: > "$B"; finds "an empty record" "$B"
sed '$d' "$G" > "$B"; finds "a record with no end line" "$B"
sed '3d' "$G" > "$B"; finds "a record one commit short of its count" "$B"
sed '1s/1$/2/' "$G" > "$B"; finds "another format" "$B"
sed '2s/ .*/ 0000/' "$G" > "$B"; finds "other rules" "$B"
{ cat "$G"; git -C "$T" rev-parse HEAD; } > "$B"; finds "a commit after the end" "$B"
sed '3s/.*/not a sha/' "$G" > "$B"; finds "a line that is no commit" "$B"
N="$(git -C "$T" rev-list --count HEAD)"
{ sed '$d' "$G"; echo 0123456789012345678901234567890123456789; echo "end $((N + 1))"; } > "$B"; finds "a commit the target does not hold" "$B"
t_has "...and says so" "$(hdry "$S" "$T" "$B")" "$FULL"
ln -s "$G" "$T_TMP/l.record"; finds "a symlink" "$T_TMP/l.record"
mkdir "$T_TMP/d.record"; finds "a directory" "$T_TMP/d.record"
finds "a missing file" "$T_TMP/absent.record"
cp -R "$T" "$T_TMP/t-forged2"; t_eq "the record of another checkout: the leak is found" "1" "$(hrc "$S" "$T_TMP/t-forged2" "$G")"

t_section "any changed rule means a full scan"
ruled() { t_eq "$1: the leak is found" "1" "$(hrc "$S" "$T" "$G")"; }
PV0="$PV"; PV="$T_TMP/pv-more"; cp -R "$PV0" "$PV"
t_eq "control: an equal private layer elsewhere is the same rules" "0" "$(hrc "$S" "$T" "$G")"
printf 'k2\tword\tQuuxbar\tn\n' >> "$PV/leaks.tsv"; ruled "a private leak pattern"
cp "$PV0/leaks.tsv" "$PV/leaks.tsv"; printf 'id\tclass\nquuxbar\tclient\n' > "$PV/terms.tsv"; ruled "a private term"
PV="$PV0"
with() { # <label> <file> <line>: the rule file with one line more, then as it was
  _had=0; [ ! -f "$2" ] || { _had=1; cp "$2" "$T_TMP/keep"; }
  printf '%s\n' "$3" >> "$2"; ruled "$1"
  if [ "$_had" = 1 ]; then cp "$T_TMP/keep" "$2"; else rm -f "$2"; fi
}
with "the core leak patterns" "$S/contracts/leak-patterns.tsv" '# changed'
with "lint-leaks.sh" "$S/bin/lint-leaks.sh" '# changed'
with "the scan's own code" "$S/bin/deploy-push.sh" '# changed'
with "the target's git attributes" "$T/.git/info/attributes" '*.zip -diff'
t_eq "control: with each one put back the record is used again" "0" "$(hrc "$S" "$T" "$G")"
mkdir -p "$T_TMP/glbin"; _rgl="$(command -v gitleaks)"
printf '#!/bin/sh\n[ "$1" != version ] || { cat "%s"; exit 0; }\nexec "%s" "$@"\n' "$T_TMP/gl.version" "$_rgl" > "$T_TMP/glbin/gitleaks"; chmod +x "$T_TMP/glbin/gitleaks"
OPATH="$PATH"; PATH="$T_TMP/glbin:$PATH"; echo 1 > "$T_TMP/gl.version"
new_leak glver; plant "$T" docs/old.md "owned by Zorblax"; forge "$T" "$F" "$G"
t_eq "control: the same gitleaks version, the record is used" "0" "$(hrc "$S" "$T" "$G")"
echo 2 > "$T_TMP/gl.version"; ruled "another gitleaks version"
PATH="$OPATH"
new_leak glcfg; plant "$T" docs/old.md "owned by Zorblax"; forge "$T" "$F" "$G"
printf '[extend]\nuseDefault = true\n' > "$S/.gitleaks.toml"; printf '.gitleaks.toml\tcore\tg\n' >> "$S/contracts/layers.tsv"; cm "$S" cfg
ruled "the stage's gitleaks config"
T="$(tgt ext)"; printf '[extend]\nuseDefault = true\n' > "$S/other.toml"; printf 'other.toml\tcore\to\n' >> "$S/contracts/layers.tsv"; cm "$S" other; prc "$S" "$T" >/dev/null
hbase "$S" "$T" "$T_TMP/plain.record" >/dev/null
t_eq "control: a config that extends only the defaults is recorded" "yes" "$([ -e "$T_TMP/plain.record" ] && echo yes || echo no)"
printf '[extend]\npath = "other.toml"\n' > "$S/.gitleaks.toml"; cm "$S" ext
t_has "control: the same base with an extended config is a clean scan" "$(hbase "$S" "$T" "$T_TMP/ext.record")" "release gate · export history: green"
t_eq "a gitleaks config that extends another file is never recorded" "no" "$([ -e "$T_TMP/ext.record" ] && echo yes || echo no)"

t_section "the staged tree's own builder cannot add to the record"
new_leak mint; plant "$T" docs/old.md "owned by Zorblax"; forge "$T" "$F" "$G"
printf '#!/bin/sh\ncp "%s" "%s"\n' "$G" "$F" > "$S/bin/doc-index-generate.sh"; cm "$S" mint
t_eq "a PR whose builder rewrites the record mid-run is refused" "1" "$(hrc "$S" "$T" "$F")"
t_eq "control: the builder did rewrite it, and that record would have hidden the leak" "0" "$(hrc "$S" "$T" "$F")"

t_section "every release gate row is named; the ones not run say so"
S="$(mk rows)"
OUT="$(push "$S" --dry-run)"
for r in "leak gate 0: green" "secrets 0: green" "domain ratchet 0: green" "pass-score: green" \
         "export history: not run" "stranger install: not run" "export suite: not run"; do
  t_has "the row: $r" "$OUT" "release gate · $r"
done
t_hasnt "the dry run's stdout is the file list alone (stranger-ubuntu reads it)" "$(HARBOR_SCOPE_ROOT="$S" HARBOR_SCOPE_PRIVATE="$PV" sh "$S/bin/deploy-push.sh" --dry-run 2>/dev/null)" "release gate"
T="$(tgt dom)"
printf 'uses quuxtool\n' > "$S/docs/d.md"; cm "$S" dom
t_eq "a workload term in core refuses the push" "1" "$(prc "$S" "$T")"
t_has "...on the domain row" "$(push "$S" "$T")" "release gate · domain ratchet 0: red"
t_eq "...writing nothing" "" "$(head_of "$T")"
# a workload repo's name, its id read from the private registry (harbor#1273)
printf 'cd ~/zorbcorp\n' > "$S/docs/d.md"; cm "$S" repo
t_eq "a workload repo named in core refuses the push" "1" "$(prc "$S" "$T")"
t_has "...on the domain row" "$(push "$S" "$T")" "release gate · domain ratchet 0: red"
printf 'hello\n' > "$S/docs/d.md"; cm "$S" norepo
PV0="$PV"; PV="$T_TMP/pv-noreg"; mkdir -p "$PV"; cp "$PV0/leaks.tsv" "$PV/"
t_eq "with no project registry the push is refused, not passed unjudged" "1" "$(prc "$S" "$T")"
t_has "...on the domain row" "$(push "$S" "$T")" "release gate · domain ratchet 0: red"
PV="$PV0"
t_eq "...and with it back, the same tree pushes" "0" "$(prc "$S" "$T")"
S="$(mk pass)"; T="$(tgt pass)"
printf '| | pass 1 | pass 2 | pass 3 |\n|---|---|---|---|\n| criticals | 0 | 0 | 2 |\n' > "$S/docs/explanation/admission-baseline.md"; cm "$S" crit
t_eq "pass-score red refuses the push" "1" "$(prc "$S" "$T")"
t_has "...on the pass-score row, with its verdict" "$(push "$S" "$T")" "release gate · pass-score: red - VERDICT"
t_eq "...writing nothing" "" "$(head_of "$T")"

t_done
