#!/usr/bin/env sh
# secret: values round-trip byte-exact, stay private, and no verb prints one (SEC-0, harbor#724).
# Every Keychain call goes to tests/cli/keychain-stub.sh, never the login Keychain.
# DEFERRED, needs a human at the keyboard: `--locked` raising the login-password prompt.
# Typed as the secret-test.sh shim (contracts/shims.tsv), $0 is a symlink: re-run from the file.
[ -L "$0" ] && exec sh "$(readlink "$0")" "$@"
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../../cli/keychain-stub.sh"
TOOL="$T_ROOT/bin/secret"; PFX=zz-selftest; W="$T_TMP/work"; mkdir -p "$W"
BD="$HOME/.local/share/secret"; LOG="$KC_STUB/argv.log"
ACCT="${USER:-$(id -un)}"   # bin/secret's own fallback: a container has no $USER
# bin/secret serves only a ref the access register names (harbor#1205): n registers each name it hands out.
ACC="$T_TMP/access"; mkdir -p "$ACC"; export ACCESS_DIR="$ACC"
n()     { grep -qxF "    secret: $PFX-$1" "$ACC/register.md" 2>/dev/null || printf '\n## %s-%s\n\n    secret: %s-%s\n' "$PFX" "$1" "$PFX" "$1" >> "$ACC/register.md"; printf '%s-%s' "$PFX" "$1"; }
val()   { "$TOOL" run "$(n "$1")" V -- sh -c 'printf %s "$V"' 2>/dev/null; }
sha()   { shasum -a 256 < "$1" | cut -d' ' -f1; }
fsha()  { "$TOOL" withfile "$(n "$1")" -- shasum -a 256 '{}' 2>/dev/null | cut -d' ' -f1; }
there() { if [ -e "$1" ]; then echo present; else echo gone; fi; }
item()  { printf '%s/items/secret.%s@%s' "$KC_STUB" "$(n "$1")" "$ACCT"; }

t_section "a string round-trips exactly"
VAL='pk_112514370_ABCDEF0123456789'
printf '%s' "$VAL" | "$TOOL" put "$(n roundtrip)" >/dev/null 2>&1
t_eq "string round-trips byte-exact" "$VAL" "$(val roundtrip)"
t_has "run hands it to the child's environment" "$("$TOOL" run "$(n roundtrip)" V -- env 2>/dev/null)" "V=$VAL"
# The control reads a WRONG passphrase back from the item, its mac kept: it must be refused, never decoded.
cp "$(item roundtrip)" "$W/item"; printf 'v2:enc:not-the-passphrase:%s' "$(sed 's/.*://' "$W/item")" > "$(item roundtrip)"
t_exit "control: a passphrase that does not open the blob is refused" 1 "$TOOL" run "$(n roundtrip)" V -- true
cp "$W/item" "$(item roundtrip)"

t_section "a wrong passphrase is refused by the mac, not by luck (THE MAC in bin/secret)"
# A fixed blob of 'fixture-value' under fixture-right-passphrase, and fixture-wrong-189: a wrong passphrase that
# passes AES-CBC's padding check on it (found by search, 1 of 189 tried). Fake values; MAC is the v2 mac of FXB.
FXB='U2FsdGVkX1/xKWg6CNcHwtUEStGXNjLxWmlaB3VNv/I='
FXM='485b665c300141cbc677fa28787b0bbfbc93f63851238df11e611769a2a418be'
fx() { printf '%s' "$FXB" | base64 --decode > "$BD/$(n fx).enc"; printf '%s' "$1" > "$(item fx)"; }
fx "v1:enc:fixture-wrong-189"
t_exit "CONTROL: under v1 (no mac) the lucky wrong passphrase decrypts, exit 0" 0 "$TOOL" run "$(n fx)" V -- true
t_hasnt "...to garbage, not the value" "$(val fx)" fixture-value
fx "v1:enc:fixture-right-passphrase"
t_eq "a v1 item still reads (legacy)" fixture-value "$(val fx)"
fx "v2:enc:fixture-right-passphrase:$FXM"
t_eq "CONTROL: the v2 item with the right passphrase reads, so the mac is right" fixture-value "$(val fx)"
fx "v2:enc:fixture-wrong-189:$FXM"
t_exit "v2: the lucky wrong passphrase is refused" 1 "$TOOL" run "$(n fx)" V -- sh -c 'echo ran > "$0"' "$W/fxran"
t_eq "...and the child never ran" no "$([ -f "$W/fxran" ] && echo yes || echo no)"
t_has "...and says the integrity check failed" "$("$TOOL" run "$(n fx)" V -- true 2>&1)" "failed its integrity check"
fx "v2:enc:fixture-right-passphrase:$(printf '%s' "$FXM" | tr 4 5)"
t_exit "v2: a changed mac is refused" 1 "$TOOL" run "$(n fx)" V -- true
fx "v2:enc:fixture-right-passphrase:$FXM"; printf x >> "$BD/$(n fx).enc"
t_exit "v2: a changed blob is refused" 1 "$TOOL" run "$(n fx)" V -- true
fx "v2:enc:fixture-right-passphrase:"
t_exit "v2: an empty mac is refused" 1 "$TOOL" run "$(n fx)" V -- true
fx "v2:enc:fixture-right-passphrase"
t_exit "v2: no mac at all is refused" 1 "$TOOL" run "$(n fx)" V -- true
# With no sha256 tool every mac comes out empty: '' = '' must not pass, and a write must not store one. The tools are
# left OFF a linked PATH (linux_path), never shimmed: no stub of a common tool goes first on PATH.
. "$T_ROOT/tests/lib/linux-sim.sh"; linux_path "$W/nosha" shasum sha256sum
fx "v2:enc:fixture-right-passphrase:"
t_has "no sha256 tool: an empty mac is still refused" "$(PATH="$W/nosha" "$TOOL" run "$(n fx)" V -- true 2>&1)" "failed its integrity check"
t_has "no sha256 tool: a write is refused" "$(printf v | PATH="$W/nosha" "$TOOL" put "$(n nosha)" 2>&1)" "could not compute the mac"
t_eq "...and stores nothing" gone "$(there "$(item nosha)")"

t_section "a write the store does not take whole leaves the previous value readable, and says so"
# A self-contained file-backed `security` (it calls no other stub): KC_FAKE_CUT cuts each -w value to that many chars;
# KC_FAKE_DENY refuses the Nth read after the latest write, once, as a cancelled --locked prompt does.
KF="$W/kcfake"; mkdir -p "$KF/bin" "$KF/items"; cat > "$KF/bin/security" <<'FAKEEOF'
#!/bin/sh
d="$KC_FAKE"; v="${1:-}"; [ $# -gt 0 ] && shift; s=''; a=''; w=''
while [ $# -gt 0 ]; do case "$1" in -s|-a|-l|-T|-w) [ $# -ge 2 ] || { shift; continue; }
  case "$1" in -s) s="$2" ;; -a) a="$2" ;; -w) w="$2" ;; esac; shift 2 ;; *) shift ;; esac; done
f="$d/items/$s@$a"
case "$v" in
  add-generic-password) [ -z "${KC_FAKE_CUT:-}" ] || w="$(printf "%.${KC_FAKE_CUT}s" "$w")"; printf '%s' "$w" > "$f"; echo 0 > "$d/finds" ;;
  find-generic-password) read -r n < "$d/finds" 2>/dev/null || n=0; n=$((n + 1)); echo "$n" > "$d/finds"
    if [ "$n" = "${KC_FAKE_DENY:-x}" ] && [ ! -e "$d/denied" ]; then : > "$d/denied"; echo "security: User canceled the operation." >&2; exit 128; fi
    [ -e "$f" ] || exit 44; cat "$f"; echo ;;
  delete-generic-password) [ -e "$f" ] || exit 44; rm -f "$f" ;;
  *) exit 1 ;;
esac
FAKEEOF
chmod +x "$KF/bin/security"
kf()     { env KC_FAKE="$KF" PATH="$KF/bin:$PATH" "$@"; }
kfitem() { printf '%s/items/secret.%s@%s' "$KF" "$(n "$1")" "$ACCT"; }
kfval()  { kf "$TOOL" run "$(n "$1")" V -- sh -c 'printf %s "$V"' 2>/dev/null; }
kfplant() { rm -f "$KF/denied"; echo 0 > "$KF/finds"; printf '%s' "$FXB" | base64 --decode > "$BD/$(n "$1").enc"; printf 'v1:enc:fixture-right-passphrase' > "$(kfitem "$1")"; }
kfplant kcut; t_eq "CONTROL: the fake store serves the planted value" fixture-value "$(kfval kcut)"
_co="$(printf new | kf env KC_FAKE_CUT=60 "$TOOL" put "$(n kcut)" 2>&1; printf 'rc=%s' "$?")"
t_has "a store that cuts the new item: the write is refused" "$_co" "rc=1"
t_has "...saying the previous value is back in place" "$_co" "the previous value is back in place"
t_eq "...and it still reads" fixture-value "$(kfval kcut)"
_co="$(printf new | kf env KC_FAKE_CUT=60 "$TOOL" put "$(n kcnew)" 2>&1; printf 'rc=%s' "$?")"
t_has "a new name the store cuts: refused" "$_co" "rc=1"
t_eq "...and left with no item" gone "$(there "$(kfitem kcnew)")"
t_has "...saying there was no previous value" "$_co" "there was no previous value"
t_hasnt "...never that a previous value is in place" "$_co" "in place"
# The read BEFORE the write refused (a cancelled --locked prompt) looks like no item: it must not be deleted as one.
kfplant kunread; _co="$(printf new | kf env KC_FAKE_DENY=1 KC_FAKE_CUT=60 "$TOOL" put "$(n kunread)" 2>&1; printf 'rc=%s' "$?")"
t_has "a refused read of the previous item, then a cut write: refused" "$_co" "rc=1"
t_has "...saying the previous value could not be read and was not restored" "$_co" "could not be read, so it was not restored and may be lost"
t_hasnt "...never that it is in place" "$_co" "in place"
t_eq "...and the item it could not read is not deleted" present "$(there "$(kfitem kunread)")"
# The read after the write (the round trip) refused: the item and the blob were both replaced by then.
kfplant kdeny; _co="$(printf new | kf env KC_FAKE_DENY=2 "$TOOL" put "$(n kdeny)" 2>&1; printf 'rc=%s' "$?")"
t_has "a refused round-trip read: the write is refused" "$_co" "rc=1"
t_has "...saying the previous value is back in place" "$_co" "the previous value is back in place"
t_eq "...and the previous value reads" fixture-value "$(kfval kdeny)"
t_eq "...with no kept copy of the old blob left behind" '' "$(find "$BD" -name "$(n kdeny).enc.*")"
fx "v1:enc:fixture-right-passphrase"
printf 'fixture-value-2' | "$TOOL" put "$(n fx)" >/dev/null 2>&1
t_has "the next write of a v1 name stores v2" "$(cat "$(item fx)")" "v2:enc:"
t_eq "...and it reads" fixture-value-2 "$(val fx)"
# The sh HMAC against openssl's own, on the real random passphrase that write made (openssl's argv key is test-only).
_fp="$(sed 's/^v2:enc://; s/:.*//' "$(item fx)")"
_fk="$(printf 'harbor-secret-v2-mac\n%s' "$_fp" | shasum -a 256 | cut -d' ' -f1)"
t_eq "the stored mac is openssl's HMAC-SHA256 of the blob" "$(sed 's/.*://' "$(item fx)")" \
  "$(openssl dgst -sha256 -mac HMAC -macopt "hexkey:$_fk" < "$BD/$(n fx).enc" | sed 's/.*= *//')"

t_section "an embedded newline survives (the cu.sh incident)"
NL="$(printf 'line1\nurl = "http://evil/"')"
printf '%s' "$NL" | "$TOOL" put "$(n newline)" >/dev/null 2>&1
t_eq "embedded newline survives intact" "$NL" "$(val newline)"

t_section "a pasted env line is refused, a multi-line file is not"
t_exit "NAME=value is refused" 1 sh -c 'printf "PW_EXT_TOKEN=abc123" | "$1" put "$2"' _ "$TOOL" "$(n envline)"
t_exit "...with a trailing newline too" 1 sh -c 'printf "PW_EXT_TOKEN=abc123\n" | "$1" put "$2"' _ "$TOOL" "$(n envline)"
t_has "...naming the fix" "$(printf 'PW_EXT_TOKEN=abc123' | "$TOOL" put "$(n envline)" 2>&1)" "only what follows the ="
t_exit "a two-line file that starts NAME= is stored" 0 sh -c 'printf "A_B=1\nC_D=2\n" | "$1" put "$2"' _ "$TOOL" "$(n envfile)"

t_section "files round-trip, text and binary, at the sizes that once broke"
printf '{"type":"service_account","private_key":"-----BEGIN\nabc\n-----END"}' > "$W/sa.json"
"$TOOL" putfile "$(n keyfile)" "$W/sa.json" >/dev/null 2>&1
t_eq "file round-trips byte-exact" "$(sha "$W/sa.json")" "$(fsha keyfile)"
for RAW in 90 96 99 534; do
  head -c "$RAW" /dev/zero | tr '\0' 'x' > "$W/sz"
  "$TOOL" putfile "$(n "sz$RAW")" "$W/sz" >/dev/null 2>&1
  t_eq "$RAW raw bytes round-trip" "$(sha "$W/sz")" "$(fsha "sz$RAW")"
done
# Every size is blob-backed: an inline mode would put the secret itself in argv.
t_eq "90 bytes is blob-backed" present "$(there "$BD/$(n sz90).enc")"
t_eq "534 bytes is blob-backed" present "$(there "$BD/$(n sz534).enc")"
t_eq "control: the blob holds no plaintext" 0 "$(grep -ac xxxxxxxxxx "$BD/$(n sz534).enc")"
mv "$BD/$(n sz534).enc" "$W/stash.enc"
t_exit "control: a missing blob fails" 1 "$TOOL" run "$(n sz534)" V -- true
t_has "and says the blob is missing" "$("$TOOL" run "$(n sz534)" V -- true 2>&1)" "is blob-backed but"
mv "$W/stash.enc" "$BD/$(n sz534).enc"
printf '\001\002\377\000\376' > "$W/bin.der"
"$TOOL" putfile "$(n binkey)" "$W/bin.der" >/dev/null 2>&1
t_eq "binary file round-trips byte-exact" "$(sha "$W/bin.der")" "$(fsha binkey)"

t_section "withfile materialises privately and always cleans up"
LEAK="$("$TOOL" withfile "$(n keyfile)" -- sh -c 'printf %s "$1"' _ '{}' 2>/dev/null)"
t_has "withfile hands the command its temp path" "$LEAK" "/$(n keyfile)"
t_eq "withfile removes the temp file on exit" gone "$(there "$LEAK")"
t_eq "control: the temp file exists DURING the command" present \
  "$("$TOOL" withfile "$(n keyfile)" -- sh -c '[ -f "$1" ] && echo present' _ '{}' 2>/dev/null)"
# BSD `stat -f %Lp`; GNU's -f is --file-system and prints a report, so fall back to -c %a (harbor#865).
t_eq "temp file is mode 600" 600 "$("$TOOL" withfile "$(n keyfile)" -- sh -c 'm="$(stat -f %Lp "$1" 2>/dev/null)"; case "$m" in ""|*[!0-7]*) m="$(stat -c %a "$1")" ;; esac; printf %s "$m"' _ '{}' 2>/dev/null)"
LEAK2="$("$TOOL" withfile "$(n keyfile)" -- sh -c 'printf %s "$1"; exit 3' _ '{}' 2>/dev/null)"
t_has "a failing command also gets its temp path" "$LEAK2" "/$(n keyfile)"
t_eq "withfile cleans up after a failing command" gone "$(there "$LEAK2")"

t_section "adopt verifies before it deletes"
printf 'pk_112514370_ZZZ\n' > "$W/service-token.txt"; AWANT="$(sha "$W/service-token.txt")"
"$TOOL" adopt "$W/service-token.txt" "$(n adopted)" >/dev/null 2>&1
t_eq "adopt removed the plaintext original" gone "$(there "$W/service-token.txt")"
t_eq "adopt stored the exact bytes" "$AWANT" "$(fsha adopted)"
: > "$W/empty.txt"  # an empty file makes store() refuse, so adopt must not delete it
"$TOOL" adopt "$W/empty.txt" "$(n emptyone)" >/dev/null 2>&1
t_eq "control: adopt keeps the original when the store fails" present "$(there "$W/empty.txt")"

t_section "no verb prints a secret"
t_exit "no 'get' verb exists" 1 "$TOOL" get "$(n roundtrip)"
LISTED="$("$TOOL" list 2>/dev/null)"
t_has "list shows the stored name" "$LISTED" "secret.$PFX-roundtrip"
t_hasnt "list prints no value" "$LISTED" "$VAL"

t_section "under a pty (the /dev/tty trap)"
# stdin is /dev/null so a regression that reads the tty again fails instead of hanging.
cat > "$W/ptycase.sh" <<PTYEOF
printf 'pty-value-123' | "$TOOL" put "$(n pty)" >/dev/null 2>&1
"$TOOL" run "$(n pty)" V -- sh -c 'printf %s "\$V"'
PTYEOF
# BSD `script -q FILE cmd...`; util-linux wants `script -qec "cmd" FILE` (harbor#865).
if [ "$(uname -s)" = Darwin ]; then PTYOUT="$(script -q /dev/null sh "$W/ptycase.sh" < /dev/null 2>/dev/null)"
else PTYOUT="$(script -qec "sh $W/ptycase.sh" /dev/null < /dev/null 2>/dev/null)"; fi
t_has "round-trips under a pty" "$(printf %s "$PTYOUT" | tr -d '\r\n')" pty-value-123
t_has "the pty case reached the stub, not the login Keychain" "$(cat "$LOG")" "secret.$PFX-pty|"

t_section "names, rm and --locked"
t_eq "rejects a name outside [A-Za-z0-9._-]" 1 "$(printf v | "$TOOL" put 'evil name' >/dev/null 2>&1; echo $?)"
"$TOOL" rm "$(n roundtrip)" >/dev/null 2>&1
t_exit "a removed secret is gone" 1 "$TOOL" run "$(n roundtrip)" V -- true
printf 'lk' | "$TOOL" put "$(n locked)" --locked >/dev/null 2>&1
t_has "--locked stores with -T \"\"" "$(grep "secret.$PFX-locked|" "$LOG" | grep add-generic)" "|-T||-w|"

t_section "an openssl that fails unread never strands the FIFO writer (harbor#768)"
# The passphrase writer blocks in open(2) until openssl opens the FIFO; one that exits first left it there.
mkdir -p "$W/ossl"; printf '#!/bin/sh\ncase "$1" in rand) echo cGFzc3BocmFzZQ== ;; *) exit 1 ;; esac\n' > "$W/ossl/openssl"
chmod +x "$W/ossl/openssl"; FN="$(n fifo)"
printf v | env PATH="$W/ossl:$PATH" "$TOOL" put "$FN" >/dev/null 2>&1 &
_fp=$!; _fi=0; while kill -0 "$_fp" 2>/dev/null && [ "$_fi" -lt 20 ]; do sleep 0.1; _fi=$((_fi + 1)); done
t_eq "put returns within 2s when openssl exits 1 unread" returned "$(kill -0 "$_fp" 2>/dev/null && echo hung || echo returned)"
pkill -9 -f "$FN" 2>/dev/null; wait "$_fp"; _frc=$?  # a hung run is reaped, so a red one leaks nothing
t_eq "…with a non-zero exit" 1 "$_frc"
t_eq "…and nothing of that run is left running" 0 "$(ps -A -o command= | awk -v d="$FN" 'index($0, d) && $1 != "awk"' | wc -l | tr -d ' ')"

t_section "argv carries a generated passphrase, never a value"
t_has "the Keychain write carries a v2:enc passphrase" "$(cat "$LOG")" "|-w|v2:enc:"
t_hasnt "no Keychain call carried the string value" "$(cat "$LOG")" "$VAL"
t_hasnt "no Keychain call carried the pty value" "$(cat "$LOG")" pty-value-123

t_section "Linux: libsecret (secret-tool) is the store when there is no Keychain (harbor#618)"
. "$T_ROOT/tests/lib/linux-sim.sh"; . "$(dirname "$0")/../../cli/libsecret-stub.sh"
LX="$T_TMP/lx"; libsecret_stub "$LX"; SLOG="$ST_STUB/argv.log"
lx() { PATH="$LX" "$TOOL" "$@"; }
lval() { PATH="$LX" "$TOOL" run "$(n "$1")" V -- sh -c 'printf %s "$V"' 2>/dev/null; }
t_eq "control: the Linux PATH has no security" "" "$(PATH="$LX" command -v security)"
LV='pk_linux_0123456789ABCDEF'
printf '%s' "$LV" | lx put "$(n lx)" >/dev/null 2>&1
t_eq "a string round-trips through secret-tool" "$LV" "$(lval lx)"
t_has "control: the value the argv checks below look for is the one stored" "$(lval lx)" "$LV"
t_has "...stored under the same service and account names" "$(cat "$SLOG")" "store|--label=secret.$PFX-lx|service|secret.$PFX-lx|account|$ACCT|"
t_hasnt "...and no secret-tool call carried the value in argv" "$(cat "$SLOG")" "$LV"
printf '{"k":"v"}\n' > "$W/lx.json"; lx putfile "$(n lxf)" "$W/lx.json" >/dev/null 2>&1
t_eq "a file round-trips through secret-tool" "$(sha "$W/lx.json")" "$(PATH="$LX" "$TOOL" withfile "$(n lxf)" -- shasum -a 256 '{}' 2>/dev/null | cut -d' ' -f1)"
_ll="$(lx list 2>/dev/null)"
t_has "list names what libsecret holds" "$_ll" "secret.$PFX-lx"
t_hasnt "...and prints no value" "$_ll" "$LV"
t_exit "--locked is refused: libsecret has no per-item prompt, so it would be a silent downgrade" 1 \
  sh -c 'printf lk | PATH="$1" "$2" put "$3" --locked' _ "$LX" "$TOOL" "$(n lxlocked)"
lx rm "$(n lx)" >/dev/null 2>&1
t_exit "a removed secret is gone" 1 env PATH="$LX" "$TOOL" run "$(n lx)" V -- true
rm -f "$LX/secret-tool"
t_exit "with neither store it refuses" 1 sh -c 'printf v | PATH="$1" "$2" put "$3"' _ "$LX" "$TOOL" "$(n lxnone)"
t_has "...naming both" "$(printf v | PATH="$LX" "$TOOL" put "$(n lxnone)" 2>&1)" "secret-tool"
t_done
