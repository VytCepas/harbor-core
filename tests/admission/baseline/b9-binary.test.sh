#!/usr/bin/env sh
# floor suite, B9 binary part (D6): admission-hook.sh runs a binary guard, an executable file not named *.sh, as
# itself, and keeps every fail-closed path. Real Go binaries, built here from go/admission-bash and two three-line
# programs (one exits 1, one panics); a missing binary must deny, never fall back to its sh twin. No Go: SKIP.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/fixture.sh"

t_section "B9 binary guards (D6)"
HK="$CFG/bin/admission-hook.sh"
BW="$TMP/binaryguards"; mkdir -p "$BW"
wrap() { printf '%s' "$2" | CLAUDE_CONFIG_DIR="$CFG" sh "$HK" "$1" >/dev/null 2>&1; echo $?; }
_gob="$(command -v go 2>/dev/null || :)"
[ -n "$_gob" ] || for _g in /usr/local/go/bin/go /opt/homebrew/bin/go; do [ -x "$_g" ] && _gob="$_g" && break; done
if [ -n "$_gob" ]; then
  _gobuild() { (cd "$1" && GOTOOLCHAIN=local CGO_ENABLED=0 "$_gob" build -trimpath -o "$2" . >/dev/null 2>&1); }
  _goprog() { # <dir> <main body>
    mkdir -p "$1"; printf 'module p\n\ngo 1.22\n' > "$1/go.mod"
    printf 'package main\n\nimport "os"\n\nfunc main() { _ = os.Args; %s }\n' "$2" > "$1/main.go"
  }
  _gobuild "$T_ROOT/go/admission-bash" "$BW/admission-bash"
  _goprog "$BW/src-exit1" 'os.Stderr.WriteString("no verdict\n"); os.Exit(1)'; _gobuild "$BW/src-exit1" "$BW/exit-one"
  _goprog "$BW/src-panic" 'panic("guard bug")'; _gobuild "$BW/src-panic" "$BW/panics"
  t_eq "B9 the binary guards were built" yes "$([ -x "$BW/admission-bash" ] && [ -x "$BW/exit-one" ] && [ -x "$BW/panics" ] && echo yes || echo no)"
  wrap_err() { printf '%s' "$2" | CLAUDE_CONFIG_DIR="$CFG" sh "$HK" "$1" 2>&1 >/dev/null; }
  t_eq "B9 a binary guard's allow passes through" 0 "$(wrap "$BW/admission-bash" "$(bash_j 'git status')")"
  t_eq "B9 a binary guard's deny passes through" 2 "$(wrap "$BW/admission-bash" "$CATA")"
  t_has "B9 ...with the binary's own reason" "$(wrap_err "$BW/admission-bash" "$CATA")" 'HELM FLOOR [bash:pipe-to-shell]: BLOCKED'
  t_eq "B9 a binary guard exiting 1 denies" 2 "$(wrap "$BW/exit-one" "$(bash_j 'git status')")"
  t_has "B9 ...as no verdict" "$(wrap_err "$BW/exit-one" "$(bash_j 'git status')")" 'exit-one exited 1 without a verdict'
  t_eq "B9 a binary guard that panics denies" 2 "$(wrap "$BW/panics" "$(bash_j 'git status')")"
  t_eq "B9 the fixture has the sh guard and no binary beside it" yes \
    "$([ -s "$CFG/bin/admission-bash.sh" ] && [ ! -e "$CFG/bin/admission-bash" ] && echo yes || echo no)"
  t_eq "B9 a missing binary guard denies, never falls back to its sh twin" 2 "$(wrap "$CFG/bin/admission-bash" "$(bash_j 'git status')")"
  t_has "B9 ...as a missing guard" "$(wrap_err "$CFG/bin/admission-bash" "$(bash_j 'git status')")" 'guard missing or empty'
  # The installer's self-check runs both guards with SIGPIPE at its default, BSD env included (harbor#1677). The sh twin in this
  # copy reports an ignored SIGPIPE on stderr, which the binary never does, so an inherited ignore fails the self-check.
  SG="$TMP/sigroot"; mkdir -p "$SG/bin" "$SG/go" "$SG/fixtures" "$SG/standards/naming" "$SG/cfg/bin"
  cp "$T_ROOT"/bin/*.sh "$T_ROOT"/bin/*.awk "$SG/bin/"; cp -R "$T_ROOT/go/admission-bash" "$SG/go/"
  cp "$T_ROOT/fixtures/admission-corpus.jsonl" "$SG/fixtures/"; cp "$T_ROOT/standards/naming/controls.tsv" "$SG/standards/naming/"
  { sed -n 1p "$SG/bin/admission-bash.sh"; printf '%s\n' "perl -e 'print STDERR \"SIGPIPE ignored\\n\" if ((\$SIG{PIPE} // \"\") eq \"IGNORE\")'"; sed 1d "$SG/bin/admission-bash.sh"; } > "$SG/ab.sh"
  cp "$SG/ab.sh" "$SG/bin/admission-bash.sh"; printf '{}\n' > "$SG/cfg/settings.json"
  _sgo="$(env -u CLAUDE_CONFIG_DIR HARBOR_ADMISSION_BINARY=1 perl -e '$SIG{PIPE} = "IGNORE"; exec @ARGV; exit 127' sh "$SG/bin/admission-install.sh" --dir "$SG/cfg" --apply 2>&1 || true)"
  case "$_sgo" in
    *'and go.mod pins'*) echo "  SKIP: B9 SIGPIPE self-check — this host's Go is not the toolchain go.mod pins, so the installer builds no binary" ;;
    *) t_has "B9 the install self-check resets an ignored SIGPIPE, so the binary is built and wired" "$_sgo" 'Go binary built'
       t_hasnt "B9 ...and the self-check finds no difference from the sh guard" "$_sgo" 'self-check found a difference' ;;
  esac
else
  echo "  SKIP: B9 binary-guard arm — no Go toolchain on this host to build one"
fi
t_done
