#!/usr/bin/env sh
# secrets.test.sh (harbor#1895) — gate-push scans the commits a push would publish with gitleaks, before git connects.
# A real git, a real gitleaks, a local bare remote and a repo with no Harbor file in it. The planted token is fake
# and built at run time from parts, so no scanner flags this file. HARBOR_TEST_REQUIRE_GITLEAKS=1: no gitleaks fails.
REQ_GITLEAKS="${HARBOR_TEST_REQUIRE_GITLEAKS:-0}"
. "$(dirname "$0")/../../lib/core.sh"; t_init

if ! command -v gitleaks >/dev/null 2>&1; then
  if [ "$REQ_GITLEAKS" = 0 ]; then
    echo "  skip: gitleaks is not on PATH, so no case ran (HARBOR_TEST_REQUIRE_GITLEAKS=1 makes this a failure)"
    echo "$T_NAME: 0 passed, 0 failed"; exit 0
  fi
  t_section "gitleaks"
  t_eq "gitleaks is absent, so HARBOR_TEST_REQUIRE_GITLEAKS must be off" 0 "$REQ_GITLEAKS"
  t_done; exit
fi

GP="$T_ROOT/bin/gate-push.sh"
BODY=a1B2c3D4e5F6g7H8i9J0k1L2m3N4o5P6q7R8
FAKE="ghp""_$BODY"
mkdir -p "$HOME/.local/state/harbor"; : > "$HOME/.local/state/harbor/push-review.off"
printf '#!/bin/sh\nexit 1\n' > "$T_BIN/gh"; chmod +x "$T_BIN/gh"
HARBOR_GATE_PUSH_SECRETS=block; export HARBOR_GATE_PUSH_SECRETS

g() { git -C "$R" -c user.email=t@t.invalid -c user.name=t "$@"; }
cm() { g add -A -f >/dev/null 2>&1; g commit -q --allow-empty -m "$1" >/dev/null 2>&1; }
# fresh <name>: a repo on branch topic whose remote already holds main
fresh() {
  R="$T_TMP/$1"; REM="$T_TMP/$1.git"
  git init -q --bare -b main "$REM" >/dev/null 2>&1; git init -q -b main "$R" >/dev/null 2>&1
  g remote add origin "$REM"; printf 'one\n' > "$R/a.txt"; cm base
  g push -q origin main >/dev/null 2>&1; g switch -q -c topic
}
plant() { printf 'token = "%s"\n' "$FAKE" > "$R/$1"; }
push() { _o="$(cd "$R" && sh "$GP" origin 2>&1)"; _rc=$?; }
remote_head() { git -C "$REM" rev-parse -q --verify refs/heads/topic 2>/dev/null || echo none; }
refused() { # <label>: exit 1, nothing on the remote, the check named, the value nowhere
  t_eq "$1: refused" 1 "$_rc"
  t_eq "$1: nothing pushed" none "$(remote_head)"
  t_has "$1: names the check" "$_o" "[check:gate.push-secrets]"
  t_hasnt "$1: never prints the value" "$_o" "$BODY"
}
found() { refused "$1"; t_has "$1: names rule, file and line" "$_o" "$2:github-pat:1"; }
t_red check.gate-push-secrets   # the falsifier controls.tsv names for it

t_section "a clean branch pushes"
fresh clean; printf 'two\n' >> "$R/a.txt"; cm two; push
t_eq "exit 0" 0 "$_rc"
t_eq "the remote has the head" "$(g rev-parse HEAD)" "$(remote_head)"
t_has "says what it scanned" "$_o" "[check:gate.push-secrets] no secret in the 1 commit(s)"

t_section "run by a relative path, as 'sh bin/gate-push.sh', it still finds its scanner"
fresh rel; mkdir -p "$R/bin"; cp "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/gate-secrets.sh" "$GP" "$R/bin/"; cm tools
_o="$(cd "$R" && sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "a clean branch pushes" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"

t_section "a secret in an earlier commit of a new branch, deleted by a later one, refuses the push"
fresh earlier; plant s.txt; cm add; BAD="$(g rev-parse HEAD)"; rm "$R/s.txt"; cm remove; push
found "earlier commit" s.txt
t_has "names the commit" "$_o" "$BAD"
t_has "the fix says rotate" "$_o" "rotate"
t_has "...and rewrite the unpushed commit" "$_o" "rewrite"

t_section "what the remote already has is not scanned again"
fresh published; plant s.txt; cm add; g push -q --no-verify origin topic >/dev/null 2>&1
printf 'x\n' >> "$R/a.txt"; cm later; push
t_eq "a later push of a published secret's branch goes through" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"

t_section "cannot scan means no push"
fresh nogl; printf 'x\n' >> "$R/a.txt"; cm x
# every tool gate-push needs, linked; every PATH dir that holds a gitleaks, dropped
mkdir -p "$T_TMP/tools"
for _t in git sh awk sed grep cat mktemp rm cp mv mkdir chmod od tr date find dirname basename readlink uname head tail wc sort cut env; do
  _p="$(command -v "$_t")" && ln -sf "$_p" "$T_TMP/tools/$_t"; done
_np="$T_BIN:$T_TMP/tools"; _ifs="$IFS"; IFS=:
for _d in $PATH; do [ -x "$_d/gitleaks" ] || _np="$_np:$_d"; done; IFS="$_ifs"
_op="$PATH"; PATH="$_np"
command -v gitleaks >/dev/null 2>&1 && _have=yes || _have=no   # dash says 127 where bash says 1
t_eq "control: gitleaks is off PATH" no "$_have"
push; PATH="$_op"
refused "gitleaks missing"; t_has "...says so" "$_o" "gitleaks is not on PATH"
stub() { printf '#!/bin/sh\ncase "$2" in --help) exit 0 ;; esac\necho boom >&2\nexit %s\n' "$1" > "$T_BIN/gitleaks"; chmod +x "$T_BIN/gitleaks"; }
stub 2; push; refused "gitleaks crashed"; t_has "...says it could not scan" "$_o" "could not scan"
stub 1; push; refused "gitleaks exit 1 with no finding"; t_has "...is a crash, not clean" "$_o" "could not scan"
rm -f "$T_BIN/gitleaks"
fresh broken; printf 'gone\n' > "$R/b.txt"; cm b; printf 'b2\n' > "$R/b.txt"; cm b2
_oid="$(g rev-parse HEAD~1:b.txt)"; rm -f "$R/.git/objects/$(printf %.2s "$_oid")/${_oid#??}"
push; refused "an unreadable range"; t_has "...says it could not scan" "$_o" "could not scan"

t_section "the pushed branch cannot switch the scan off"
fresh toml; plant s.txt
printf '[extend]\nuseDefault = true\n[allowlist]\npaths = [".*"]\n' > "$R/.gitleaks.toml"; cm add; push
found "a .gitleaks.toml the branch added" s.txt
fresh ignore; plant s.txt; cm add; printf 's.txt:github-pat:1\n%s:s.txt:github-pat:1\n' "$(g rev-parse HEAD)" > "$R/.gitleaksignore"; cm ig; push
found "a .gitleaksignore the branch added" s.txt
fresh attr; plant s.txt; printf 's.txt -diff\n' > "$R/.gitattributes"; cm add; push
found "a .gitattributes that hides the diff" s.txt
fresh attrbin; plant s.txt; printf 's.txt binary\n' > "$R/.gitattributes"; cm add; push
found "a .gitattributes that calls it binary" s.txt
fresh gitcfg; plant s.txt; cm add; g config color.ui always; g config color.diff always; g config diff.noprefix true; push
found "colour and prefix settings in git config" s.txt
fresh env; plant s.txt; cm add
printf '[extend]\nuseDefault = true\n[allowlist]\npaths = [".*"]\n' > "$T_TMP/all.toml"
GITLEAKS_CONFIG="$T_TMP/all.toml"; export GITLEAKS_CONFIG; push; unset GITLEAKS_CONFIG
found "an inherited GITLEAKS_CONFIG" s.txt

t_section "the default branch's own allowlist is honoured"
# [allowlist] in every case: gitleaks 8.18, which the hosted CI installs, does not know the plural form
fresh allow; g switch -q main
printf '[extend]\nuseDefault = true\n[allowlist]\npaths = ["^fixtures/"]\n' > "$R/.gitleaks.toml"; cm cfg
g push -q origin main >/dev/null 2>&1; g switch -q topic; g merge -q main >/dev/null 2>&1
mkdir -p "$R/fixtures"; plant fixtures/f.txt; cm fx; push
t_eq "an allow-listed path pushes" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"
plant s.txt; cm add; g push -q origin --delete topic >/dev/null 2>&1; push
found "a path it does not list" s.txt

t_section "a secret typed into a merge resolution is found"
fresh merge; printf 'mine\n' > "$R/a.txt"; cm mine
g switch -q main; printf 'theirs\n' > "$R/a.txt"; cm theirs; g push -q origin main >/dev/null 2>&1; g switch -q topic
g merge main >/dev/null 2>&1; plant a.txt; cm merged; push
found "a merge resolution" a.txt

t_section "a range that cannot be narrowed is scanned whole, never skipped"
fresh norefs; plant s.txt; cm add; rm "$R/s.txt"; cm rm; g update-ref -d refs/remotes/origin/main; push
found "no tracking ref" s.txt
fresh pushurl; plant s.txt; cm add; g update-ref refs/remotes/origin/main HEAD
REM="$T_TMP/pushurl-other.git"; git init -q --bare "$REM" >/dev/null 2>&1; g remote set-url --push origin "$REM"; push
found "a push URL that is not the fetch URL" s.txt
fresh deep; plant s.txt; cm add; printf 'y\n' >> "$R/a.txt"; cm y
git clone -q --depth 1 --branch topic "file://$R" "$T_TMP/shallow" >/dev/null 2>&1
R="$T_TMP/shallow"; REM="$T_TMP/shallow.git"; git init -q --bare "$REM" >/dev/null 2>&1
g remote set-url origin "$REM"; g update-ref -d refs/remotes/origin/topic
t_eq "control: the clone is shallow" true "$(g rev-parse --is-shallow-repository)"
push
t_eq "a shallow clone with no tracking ref: refused" 1 "$_rc"
t_has "...its boundary commit is scanned" "$_o" "s.txt:github-pat:1"

t_section "warn mode reports and pushes; off says it skipped"
fresh warn; plant s.txt; cm add
HARBOR_GATE_PUSH_SECRETS=warn; push
t_eq "warn pushes" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"
t_has "...after naming the finding" "$_o" "s.txt:github-pat:1"
t_hasnt "...without the value" "$_o" "$BODY"
plant t.txt; cm t
unset HARBOR_GATE_PUSH_SECRETS; push
_cell="$(awk -F'\t' '$1 == "check.gate-push-secrets" { print $2 }' "$T_ROOT/standards/naming/controls.tsv")"
t_eq "with no override the controls.tsv mode decides ($_cell)" "$([ "$_cell" = warn ] && echo 0 || echo 1)" "$_rc"
t_has "...and the finding is printed" "$_o" "t.txt:github-pat:1"
plant u.txt; cm u; export HARBOR_GATE_PUSH_SECRETS=off; push
t_eq "off pushes" 0 "$_rc"
t_has "...and says the commits were not scanned" "$_o" "skip: [check:gate.push-secrets]"
HARBOR_GATE_PUSH_SECRETS=block; export HARBOR_GATE_PUSH_SECRETS

t_section "every push path scans exactly once"
CALLS="$T_TMP/calls"; _gl="$(command -v gitleaks)"
printf '#!/bin/sh\ncase "$*" in *--report-path*) echo scan >> "%s" ;; esac\nexec "%s" "$@"\n' "$CALLS" "$_gl" > "$T_BIN/gitleaks"
chmod +x "$T_BIN/gitleaks"
scans() { _sn=0; [ ! -f "$CALLS" ] || _sn="$(grep -c . "$CALLS")"; rm -f "$CALLS"; echo "$_sn"; }
fresh p1; printf 'x\n' >> "$R/a.txt"; cm x; push
t_eq "no hook" "0 1" "$_rc $(scans)"
hooked() { # <name>: a repo whose pre-push asks gate-push, as Harbor's does
  fresh "$1"; printf '#!/bin/sh\nsh "%s" check "$@" && exit 0\nexit 0\n' "$GP" > "$R/.git/hooks/pre-push"
  chmod +x "$R/.git/hooks/pre-push"; printf 'x\n' >> "$R/a.txt"; cm x
}
# The verified path records a pass under a key in secrets/, which a session sandbox cannot create; this copy differs from
# gate-push.sh only in that directory's name, so the path runs wherever the suite does.
V="$T_TMP/v/bin"; mkdir -p "$V"; cp "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/gate-secrets.sh" "$V/"
sed 's#/secrets/#/testkey/#g' "$GP" > "$V/gate-push.sh"
verified() { _o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/vcache" sh "$V/gate-push.sh" origin 2>&1)"; _rc=$?; }
hooked p2; printf '#!/bin/sh\nsh "%s" check "$@" && exit 0\nexit 0\n' "$V/gate-push.sh" > "$R/.git/hooks/pre-push"
verified; t_has "control: it took the verified path" "$_o" "pass recorded for"
t_eq "the verified path" "0 1" "$_rc $(scans)"
: > "$T_TMP/nokey"   # a file where the cache directory should be: the key can be neither made nor read
sandboxed() { _o="$(cd "$R" && XDG_CACHE_HOME="$T_TMP/nokey" sh "$GP" "$@" origin 2>&1)"; _rc=$?; }
hooked p3; sandboxed; t_has "control: it took the sandboxed path" "$_o" "out of reach here"
t_eq "inside the sandbox" "0 1" "$_rc $(scans)"
hooked p4; sandboxed --queued "$(date +%s)" "$(g rev-parse HEAD):topic"
t_eq "the queued second start" "0 1" "$_rc $(scans)"
# a copied tree with a stub governor: the first start hands over to --queued, and only one of the two scans
Q="$T_TMP/q/bin"; mkdir -p "$Q"; cp "$T_ROOT"/bin/library-*.sh "$GP" "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/gate-secrets.sh" "$Q/"
printf '#!/bin/sh\nshift; while [ "$1" != -- ]; do shift; done; shift; exec "$@"\n' > "$Q/ci-governor.sh"
hooked p5; printf '# ci-governor.sh\n' >> "$R/.git/hooks/pre-push"
_o="$(cd "$R" && HARBOR_GATE_PREPUSH_FULL=1 XDG_CACHE_HOME="$T_TMP/nokey" sh "$Q/gate-push.sh" origin 2>&1)"; _rc=$?
t_has "control: it did queue" "$_o" "taking one CPU slot"
t_eq "queued for a slot" "0 1" "$_rc $(scans)"
rm -f "$T_BIN/gitleaks"
hooked p6; plant s.txt; cm add; sandboxed
found "the sandboxed path" s.txt
printf '#!/bin/sh\nsh "%s" check "$@" && exit 0\nexit 0\n' "$V/gate-push.sh" > "$R/.git/hooks/pre-push"
verified; found "the verified path" s.txt

# ── review fixes ──────────────────────────────────────────────────────────────
pushed() { t_eq "$1" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"; }
remote_on() { git -C "$REM" -c user.email=t@t.invalid -c user.name=t "$@"; }  # an act on the server itself

t_section "a remote that cannot be listed is a scan that cannot run"
fresh gone; printf 'x\n' >> "$R/a.txt"; cm x; g remote set-url origin "$T_TMP/no-such.git"; push
refused "an unlistable remote"; t_has "...says it could not scan" "$_o" "could not scan"
t_has "...and what to check" "$_o" "git ls-remote origin"

t_section "the allow-list comes from the branch the remote calls HEAD"
fresh trunk; g switch -q -c trunk main
printf '[extend]\nuseDefault = true\n[allowlist]\npaths = ["^fixtures/"]\n' > "$R/.gitleaks.toml"; cm cfg
git -C "$REM" fetch -q "$R" trunk:trunk >/dev/null 2>&1; git -C "$REM" symbolic-ref HEAD refs/heads/trunk
g switch -q topic; g merge -q trunk >/dev/null 2>&1
mkdir -p "$R/fixtures"; plant fixtures/f.txt; cm fx; push
pushed "a default branch that is neither main nor master"
remote_on update-ref refs/heads/trunk "$(remote_on commit-tree 'trunk^{tree}' -p trunk -m on)"
plant fixtures/g.txt; cm g2; _was="$(remote_head)"; push
t_eq "its commit not in this checkout: the default rules" "1 $_was" "$_rc $(remote_head)"
t_has "...and says so" "$_o" "default branch trunk is not in this checkout"

t_section "advertised commits this checkout lacks: the finding says to fetch"
fresh behind; remote_on update-ref refs/heads/main "$(remote_on commit-tree 'main^{tree}' -p main -m on)"
plant s.txt; cm add; push
found "behind the remote" s.txt
t_has "...and says to fetch" "$_o" "are not in this checkout, so more history may be read than the push adds: git fetch origin"

fresh pullref; remote_on update-ref refs/pull/1/merge "$(remote_on commit-tree 'main^{tree}' -p main -m on)"
printf 'x\n' >> "$R/a.txt"; cm x; push
pushed "control: a ref outside branches and tags does not stop the push"
t_hasnt "...and is no reason to fetch, which would not bring it" "$_o" "are not in this checkout"

t_section "a remote name with a space works"
fresh spaced; g config "remote.my remote.url" "$REM"; printf 'x\n' >> "$R/a.txt"; cm x
_o="$(cd "$R" && sh "$GP" "my remote" 2>&1)"; _rc=$?
pushed "a remote named 'my remote'"

t_section "a commit made while the push is judged does not go out unscanned"
_gl="$(command -v gitleaks)"
cat > "$T_TMP/commit-late.sh" <<EOF
printf 'token = "%s"\n' "$FAKE" > "\$1/late.txt"
unset GIT_ATTR_SOURCE
git -C "\$1" add late.txt && git -C "\$1" -c user.email=t@t.invalid -c user.name=t commit -q -m late
EOF
printf '#!/bin/sh\ncase "$*" in *--report-path*) if [ -s "%s" ]; then sh "%s" "$(cat "%s")" >/dev/null 2>&1; : > "%s"; fi ;; esac\nexec "%s" "$@"\n' \
  "$T_TMP/move" "$T_TMP/commit-late.sh" "$T_TMP/move" "$T_TMP/move" "$_gl" > "$T_BIN/gitleaks"; chmod +x "$T_BIN/gitleaks"
moved() { # <label>
  t_eq "$1: refused, nothing sent" "1 none" "$_rc $(remote_head)"
  t_has "$1: says the branch moved" "$_o" "moved"
}
fresh mv1; printf 'x\n' >> "$R/a.txt"; cm x; printf '%s' "$R" > "$T_TMP/move"; push; moved "no hook"
hooked mv2; printf '%s' "$R" > "$T_TMP/move"; sandboxed; moved "inside the sandbox"
rm -f "$T_BIN/gitleaks"
# The verified path's last window is after its checks: a fingerprint command commits there, on its second run.
cat > "$T_TMP/fp.sh" <<EOF
n=\$(cat "$T_TMP/fp.n" 2>/dev/null || echo 0); echo \$((n + 1)) > "$T_TMP/fp.n"
[ "\$n" != 1 ] || sh "$T_TMP/commit-late.sh" "$T_TMP/mv3" >/dev/null 2>&1
echo same
EOF
hooked mv3
printf '#!/bin/sh\n# gate-push: cmd sh "%s"\nsh "%s" check "$@" && exit 0\nexit 0\n' "$T_TMP/fp.sh" "$V/gate-push.sh" > "$R/.git/hooks/pre-push"
verified; moved "the verified path"

t_section "the pushed tree's own register row cannot lower the mode"
tool() { # <dir> <cell>: gate-push and its register, under <dir>
  mkdir -p "$1/bin" "$1/standards/naming"
  cp "$T_ROOT"/bin/library-*.sh "$T_ROOT/bin/gate-review.sh" "$T_ROOT/bin/gate-secrets.sh" "$GP" "$1/bin/"
  printf 'check.gate-push-secrets\t%s\tcheck\n' "$2" > "$1/standards/naming/controls.tsv"
}
selftree() { # <name> <cell>: a repo that is its own tool tree
  fresh "$1"; tool "$R" "$2"; plant s.txt; cm tools
  _o="$(cd "$R" && unset HARBOR_GATE_PUSH_SECRETS && sh bin/gate-push.sh origin 2>&1)"; _rc=$?
}
selftree selfwarn warn; found "its own row says warn" s.txt
selftree selfoff off; found "its own row says off" s.txt
_o="$(cd "$R" && HARBOR_GATE_PUSH_SECRETS=off sh bin/gate-push.sh origin 2>&1)"; _rc=$?
t_eq "the variable still overrides" 0 "$_rc"
t_has "...and the skip names the variable" "$_o" "off (HARBOR_GATE_PUSH_SECRETS)"
tool "$T_TMP/tool" off
fresh rowoff; plant s.txt; cm add; _o="$(cd "$R" && unset HARBOR_GATE_PUSH_SECRETS && sh "$T_TMP/tool/bin/gate-push.sh" origin 2>&1)"; _rc=$?
t_eq "another repo obeys the tool's row" 0 "$_rc"
t_has "...and the skip names the row" "$_o" "off (controls.tsv row check.gate-push-secrets)"

t_section "a git without --diff-merges=remerge still scans, merge resolutions included"
_git="$(command -v git)"; mkdir -p "$T_TMP/oldgit"
printf '#!/bin/sh\nfor a in "$@"; do [ "$a" != --diff-merges=remerge ] || { echo "fatal: unknown value for --diff-merges: remerge" >&2; exit 128; }; done\nexec "%s" "$@"\n' "$_git" > "$T_TMP/oldgit/git"
chmod +x "$T_TMP/oldgit/git"
oldgit() { _o="$(cd "$R" && PATH="$T_TMP/oldgit:$PATH" sh "$GP" origin 2>&1)"; _rc=$?; }
fresh old1; printf 'x\n' >> "$R/a.txt"; cm x; oldgit; pushed "a clean branch on an older git"
fresh old2; printf 'mine\n' > "$R/a.txt"; cm mine
g switch -q main; printf 'theirs\n' > "$R/a.txt"; cm theirs; g switch -q topic
g merge main >/dev/null 2>&1; plant a.txt; cm merged; oldgit; found "a merge resolution on an older git" a.txt

t_section "an interrupted scan leaves no scratch behind"
printf '#!/bin/sh\ncase "$*" in *--report-path*) kill -TERM "$(cat "%s")"; sleep 1 ;; esac\nexec "%s" "$@"\n' "$T_TMP/pid" "$_gl" > "$T_BIN/gitleaks"
chmod +x "$T_BIN/gitleaks"
fresh intr; printf 'x\n' >> "$R/a.txt"; cm x; mkdir -p "$T_TMP/intr-tmp"
( cd "$R" && TMPDIR="$T_TMP/intr-tmp" sh -c 'echo $$ > "$1"; exec sh "$2" origin' run "$T_TMP/pid" "$GP" ) >/dev/null 2>&1; _rc=$?
rm -f "$T_BIN/gitleaks"
t_eq "stopped, nothing sent" "yes none" "$([ "$_rc" != 0 ] && echo yes || echo no) $(remote_head)"
t_eq "no scratch directory left" "" "$(find "$T_TMP/intr-tmp" -name 'gate-push-secrets.*')"

t_section "a remote that asks or stalls cannot hold the push"
printf 'printf "%%s" "${GIT_TERMINAL_PROMPT-unset}" > "%s"\nexit 1\n' "$T_TMP/prompt" > "$T_TMP/ssh-asks.sh"
fresh asks; printf 'x\n' >> "$R/a.txt"; cm x; g remote set-url origin ssh://host.invalid/r.git
_o="$(cd "$R" && GIT_SSH_COMMAND="sh $T_TMP/ssh-asks.sh" sh "$GP" origin 2>&1)"; _rc=$?
t_eq "the listing may not prompt" 0 "$(cat "$T_TMP/prompt")"
printf 'exec sleep 30\n' > "$T_TMP/ssh-stalls.sh"
fresh stalls; printf 'x\n' >> "$R/a.txt"; cm x; g remote set-url origin ssh://host.invalid/r.git
_t0="$(date +%s)"
_o="$(cd "$R" && HARBOR_GATE_PUSH_LS_SECONDS=2 GIT_SSH_COMMAND="sh $T_TMP/ssh-stalls.sh" sh "$GP" origin 2>&1)"; _rc=$?
_t1=$(( $(date +%s) - _t0 ))
t_eq "a stalled listing is given up" yes "$([ "$_t1" -lt 20 ] && echo yes || echo "no, ${_t1}s")"
refused "a stalled remote"; t_has "...as one that cannot be listed" "$_o" "could not list origin"

t_section "anything that is not warn or off blocks"
# rowed <cell> [env value]: a secret, judged by a tool tree whose register row holds <cell>
rowed() {
  _n=$(( ${_n:-0} + 1 )); tool "$T_TMP/rowed$_n" "$1"; fresh "cell$_n"; plant s.txt; cm add
  _o="$(cd "$R" && HARBOR_GATE_PUSH_SECRETS="${2:-}" sh "$T_TMP/rowed$_n/bin/gate-push.sh" origin 2>&1)"; _rc=$?
}
rowed nonsense; found "a garbage register cell" s.txt
rowed ''; found "an empty register cell" s.txt
rowed block nonsense; found "a garbage variable over a block row" s.txt
rowed nonsense nonsense; found "a garbage variable over a garbage row" s.txt
rowed warn nonsense; t_eq "a garbage variable falls through to the row (warn)" 0 "$_rc"

t_section "a scanner that reports an error and exits 0 has not scanned"
printf '#!/bin/sh\ncase "$2" in --help) exit 0 ;; esac\necho "1:00PM ERR [git] fatal: boom" >&2\nexit 0\n' > "$T_BIN/gitleaks"; chmod +x "$T_BIN/gitleaks"
fresh errline; printf 'x\n' >> "$R/a.txt"; cm x; push; rm -f "$T_BIN/gitleaks"
refused "an ERR line with exit 0"; t_has "...says it could not scan" "$_o" "could not scan"

t_section "a first commit is read whatever log.showRoot says"
R="$T_TMP/rootless"; REM="$T_TMP/rootless.git"
git init -q --bare -b main "$REM" >/dev/null 2>&1; git init -q -b topic "$R" >/dev/null 2>&1
g remote add origin "$REM"; g config log.showRoot false; plant s.txt; cm first; push
found "a secret in the root commit" s.txt

t_section "no scratch directory means no push"
fresh noscratch; printf 'x\n' >> "$R/a.txt"; cm x
_o="$(cd "$R" && TMPDIR="$T_TMP/does-not-exist" sh "$GP" origin 2>&1)"; _rc=$?
refused "a TMPDIR that does not exist"; t_has "...says nothing was scanned" "$_o" "nothing was scanned"

t_section "a git step that fails is a scan that cannot run"
# shimmed <two words>: a push under a git that fails any call holding both
shimmed() {
  mkdir -p "$T_TMP/shim-git"
  printf '#!/bin/sh\ncase " $* " in *" %s "*) case " $* " in *" %s "*) exit 1 ;; esac ;; esac\nexec "%s" "$@"\n' "$1" "$2" "$_git" > "$T_TMP/shim-git/git"
  chmod +x "$T_TMP/shim-git/git"
  _o="$(cd "$R" && PATH="$T_TMP/shim-git:$PATH" sh "$GP" origin 2>&1)"; _rc=$?
}
fresh noboundary; printf 'x\n' >> "$R/a.txt"; cm x; shimmed rev-list --boundary
refused "rev-list --boundary fails"; t_has "...says it could not scan" "$_o" "could not scan"

# onmain <name> <file> <line>: the default branch carries <file>, and topic sits on it
onmain() { fresh "$1"; g switch -q main; printf '%s\n' "$3" > "$R/$2"; cm cfg; g push -q origin main >/dev/null 2>&1; g switch -q topic; g merge -q main >/dev/null 2>&1; }
onmain nocat .gitleaks.toml '[extend]
useDefault = true'
printf 'x\n' >> "$R/a.txt"; cm x; shimmed cat-file blob
refused "the allow-list cannot be read"; t_has "...says it could not scan" "$_o" "could not scan"

t_section "the default branch's .gitleaksignore is honoured"
onmain ignmain .gitleaksignore 'f.txt:github-pat:1'
plant f.txt; cm f; push
t_eq "a finding it lists does not refuse" "0 $(g rev-parse HEAD)" "$_rc $(remote_head)"

t_done
