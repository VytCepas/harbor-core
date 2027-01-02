#!/usr/bin/env sh
# idea's output follows contracts/logging.md (harbor#771): stdout is `idea -l`'s pool and only that; every status
# line is log-lib's, on stderr; a FAIL is followed by its fix and the run ends with the summary. The log repo is a
# throwaway with no remote and no token, so nothing is pushed.
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/idea"; L="$T_TMP/log"; mkdir -p "$L"
git -C "$L" init -q; git -C "$L" config user.email t@t; git -C "$L" config user.name t; git -C "$L" config commit.gpgsign false
# The visibility check (harbor#1849) asks GitHub through curl: this stub answers $FAKE_HTTP (nothing by default) so no run touches the network.
printf '#!/bin/sh\nprintf %%s "$FAKE_HTTP"\n' > "$T_BIN/curl"; chmod +x "$T_BIN/curl"
run() { env HARBOR_MEMORY_LOG_DIR="$L" HARBOR_MEMORY_LOG_TOKEN_FILE="$T_TMP/no-token" IDEA_NO_SCAN=1 sh "$TOOL" "$@" >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?"; }
OUT() { cat "$T_TMP/out"; }; ERR() { cat "$T_TMP/err"; }
after_fail() { awk '/^  FAIL:/ { f = 1; next } f { print; exit }' "$T_TMP/err"; }

t_section "an empty pool: a note on the log, nothing on stdout"
t_eq "-l exits 0" "exit 0" "$(run -l)"
t_eq "stdout is empty" "" "$(OUT)"
t_has "the note" "$(ERR)" "  note: pool is empty"
t_eq "the summary ends it" "idea: 0 ok, 0 failed, 0 warnings" "$(ERR | tail -1)"

t_section "a log repo with no GitHub origin: committed locally, and no repo name is assumed (harbor#1149)"
t_eq "exit 0" "exit 0" "$(run 'no origin yet')"
t_has "the WARN says why" "$(ERR)" "  WARN: the log repo has no GitHub origin — committed locally"
t_eq "HARBOR_MEMORY_LOG_REPO still names one" "exit 0" "$(HARBOR_MEMORY_LOG_REPO=o/log run 'named')"
t_has "...so the push goes on to want the token" "$(ERR)" "  WARN: no token — committed locally"
git -C "$L" remote add origin https://github.com/o/log.git

t_section "an idea with no token: recorded (ok), committed locally (WARN), exit 0"
t_eq "exit 0" "exit 0" "$(run 'try the thing')"
t_eq "stdout is empty" "" "$(OUT)"
t_has "the id is an ok line" "$(ERR)" "  ok: i-0003 recorded"
t_has "the missing token is a WARN" "$(ERR)" "  WARN: no token — committed locally"
t_eq "the summary" "idea: 1 ok, 0 failed, 1 warnings" "$(ERR | tail -1)"
t_eq "no legacy 'idea: ' prefix line is left" 0 "$(ERR | grep -c '^idea: [^0-9]')"
t_eq "-n stays local, as a note" "exit 0" "$(run -n 'second')"
t_has "the note" "$(ERR)" "  note: local only (-n)"

t_section "-l prints the pool on stdout and logs nothing"
t_eq "exit 0" "exit 0" "$(run -l)"
t_has "the pool is data" "$(OUT)" "i-0002"
t_eq "nothing is logged" "" "$(ERR)"

t_section "a refusal: FAIL, its fix, the summary, exit 1, nothing on stdout"
t_eq "an unknown flag exits 1" "exit 1" "$(run -x)"
t_eq "stdout is empty" "" "$(OUT)"
t_has "the FAIL names it" "$(ERR)" "  FAIL: unknown flag: -x"
t_eq "the next line is its fix" "  fix: idea -h" "$(after_fail)"
t_eq "the summary ends it" "idea: 0 ok, 1 failed, 0 warnings" "$(ERR | tail -1)"
t_eq "no idea given exits 1" "exit 1" "$(run)"
t_has "its fix shows the usage" "$(after_fail)" '  fix: idea "the idea"'
t_eq "a missing log repo exits 1" "exit 1" "$(env HARBOR_MEMORY_LOG_DIR="$T_TMP/none" sh "$TOOL" x >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?")"
t_has "the FAIL names the path" "$(ERR)" "  FAIL: no log repo at $T_TMP/none"
t_has "with a none-automatic fix" "$(after_fail)" "  fix: none automatic — see"

t_section "the fail-closed secret gate: no scanner is a FAIL with its fix, and the pool is untouched"
BEFORE="$(cat "$L/IDEAS.md")"
t_eq "exit 1" "exit 1" "$(env PATH="/usr/bin:/bin" HARBOR_MEMORY_LOG_DIR="$L" HARBOR_MEMORY_LOG_TOKEN_FILE="$T_TMP/no-token" sh "$TOOL" 'third' >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?")"
t_has "the FAIL" "$(ERR)" "  FAIL: gitleaks missing — blocked (fail-closed)"
t_has "its fix installs it, in this host's package manager" "$(after_fail)" "  fix: $(. "$T_ROOT/bin/library-log.sh"; pkg_hint gitleaks)"
# A PATH dir that makes this host answer as Linux with apt-get (harbor#618): uname says Linux, apt-get exists.
lx_stub() { # <dir>
  mkdir -p "$1"; printf '#!/bin/sh\necho Linux\n' > "$1/uname"; printf '#!/bin/sh\nexit 0\n' > "$1/apt-get"; chmod +x "$1/uname" "$1/apt-get"
}
lx_stub "$T_TMP/lx"
t_eq "Linux: exit 1" "exit 1" "$(env PATH="$T_TMP/lx:/usr/bin:/bin" HARBOR_MEMORY_LOG_DIR="$L" HARBOR_MEMORY_LOG_TOKEN_FILE="$T_TMP/no-token" sh "$TOOL" 'fourth' >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?")"
t_has "Linux: gitleaks has no apt package, so the fix names its releases" "$(after_fail)" "  fix: see https://github.com/gitleaks/gitleaks/releases"
t_hasnt "Linux: and never says brew" "$(ERR)" brew
t_eq "the pool is byte-for-byte unchanged" "$BEFORE" "$(cat "$L/IDEAS.md")"

t_section "the token comes from the store as worklog-token, as a header, never the URL (harbor#1205)"
# git's network verbs are recorded, never run; everything else is the real git. The store stub serves FAKE_STORE.
RGIT="$(command -v git)"; GLOG="$T_TMP/git.calls"; SBIN="$T_TMP/sbin"; mkdir -p "$SBIN"
printf '#!/bin/sh\ncase " $* " in *" push "*|*" pull "*) printf "%%s\\n" "$*" >> "%s"; exit 0 ;; esac\nexec "%s" "$@"\n' "$GLOG" "$RGIT" > "$SBIN/git"
printf '#!/bin/sh\n[ "$1" = run ] && [ -f "$FAKE_STORE" ] || exit 1\nv="$(cat "$FAKE_STORE")"; export "$3=$v"; shift 4; exec "$@"\n' > "$T_TMP/secret"
chmod +x "$SBIN/git"; printf 'store-token\n' > "$T_TMP/store"
_ok_hdr="Authorization: Basic $(printf 'x-access-token:%s' store-token | base64 | tr -d '\n')"
t_eq "exit 0" "exit 0" "$(PATH="$SBIN:$PATH" HARBOR_ACCESS_SECRET_BIN="$T_TMP/secret" FAKE_STORE="$T_TMP/store" run 'from the store')"
t_has "pushed" "$(ERR)" "  ok: pushed"
t_has "the push carried the store's token as the header" "$(grep ' push ' "$GLOG")" "$_ok_hdr"
t_hasnt "...and the URL carries no credential" "$(grep ' push ' "$GLOG")" "store-token@"

t_section "a plaintext token file is never read: nothing is pushed, and the fix moves it into the store (harbor#1205)"
printf 'file-token\n' > "$T_TMP/legacy"; : > "$GLOG"
_lrun() { env PATH="$SBIN:$PATH" HARBOR_ACCESS_SECRET_BIN="$T_TMP/secret" FAKE_STORE="$T_TMP/no-store" HARBOR_MEMORY_LOG_DIR="$L" \
  HARBOR_MEMORY_LOG_TOKEN_FILE="$T_TMP/legacy" IDEA_NO_SCAN=1 sh "$TOOL" "$@" >"$T_TMP/out" 2>"$T_TMP/err"; echo "exit $?"; }
t_eq "exit 0" "exit 0" "$(_lrun 'from a file')"
t_has "the missing token is a WARN" "$(ERR)" "  WARN: no token — committed locally"
t_has "...whose fix adopts the file into the store" "$(ERR)" "adopt $T_TMP/legacy worklog-token"
t_eq "...and no push or pull carried a credential" 0 "$(grep -c Authorization "$GLOG")"

t_section "a work-log repo seen public is committed but not pushed, as the Stop hook does (harbor#1849)"
_vs="$CLAUDE_CONFIG_DIR/.worklog-visibility"; : > "$GLOG"; _n0="$(git -C "$L" rev-list --count HEAD)"
t_eq "exit 0" "exit 0" "$(PATH="$SBIN:$PATH" HARBOR_ACCESS_SECRET_BIN="$T_TMP/secret" FAKE_STORE="$T_TMP/store" FAKE_HTTP=200 run 'public log')"
t_has "the WARN says it is public and not pushed" "$(ERR)" "  WARN: o/log is PUBLIC — committed locally, NOT pushed"
t_has "...and names the fix" "$(ERR)" "gh repo edit o/log --visibility private"
t_eq "...the commit is kept" "$((_n0 + 1))" "$(git -C "$L" rev-list --count HEAD)"
t_eq "...and nothing was pushed" 0 "$(grep -c ' push ' "$GLOG")"
t_eq "a later 403 still holds once the repo was seen public" 0 "$(touch -t 202001010000 "$_vs"; PATH="$SBIN:$PATH" HARBOR_ACCESS_SECRET_BIN="$T_TMP/secret" FAKE_STORE="$T_TMP/store" FAKE_HTTP=403 run 'still public' >/dev/null; grep -c ' push ' "$GLOG")"
touch -t 202001010000 "$_vs"
t_eq "a 404 clears it and pushes" "exit 0" "$(PATH="$SBIN:$PATH" HARBOR_ACCESS_SECRET_BIN="$T_TMP/secret" FAKE_STORE="$T_TMP/store" FAKE_HTTP=404 run 'private again')"
t_has "...the push goes ahead" "$(ERR)" "  ok: pushed"
t_done
