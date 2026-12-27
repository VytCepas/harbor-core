#!/usr/bin/env sh
# popup-live.sh (harbor#1902) — a LIVE probe of two things the suites stub: a popup a click opens is listed by `harbor chrome
# tab-list` and reached by `tab-select`, after a script click and a --real one; and `harbor chrome text` masks a Meta App Token.
#   sh tests/access/chrome/popup-live.sh      outside the Claude sandbox: it binds 127.0.0.1 and starts a headless Chrome
# Not a suite. A throwaway blank lane (no profile, never a window) on popup-live.html; nothing leaves this machine.
# Exit 0 all of it held · 1 something did not · 3 skipped (no bunx or python3).
set -eu
ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../../.." && pwd)"
for _t in bunx python3; do command -v "$_t" >/dev/null 2>&1 || { echo "SKIP: no $_t"; exit 3; }; done
unset CLAUDE_CODE_SESSION_ID HARBOR_ACCESS_BROWSER_LANE
HARBOR_ACCESS_BROWSER_SESSION="popup-live-$$"; export HARBOR_ACCESS_BROWSER_SESSION
WD="${TMPDIR:-/tmp}"; WD="${WD%/}/harbor-browser/$HARBOR_ACCESS_BROWSER_SESSION"
PORT="$(python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')" \
  || { echo "FAIL: 127.0.0.1 cannot be bound: run this outside the sandbox"; exit 1; }
python3 -I -m http.server --bind 127.0.0.1 --directory "$ROOT/tests/access/chrome" "$PORT" >/dev/null 2>&1 & SRV=$!
HC() { sh "$ROOT/bin/access-browser-agent.sh" "$@"; }
_done() { HC detach >/dev/null 2>&1 || :; kill "$SRV" 2>/dev/null || :; rm -rf "$WD"; }
trap _done EXIT INT TERM
ref() { HC snapshot --filename=live.yml >/dev/null && sed -n "s/.*button \"$1\".*\[ref=\([a-z0-9]*\)\].*/\1/p" "$WD/live.yml" | head -1; }
sleep 1
HC attach --blank >/dev/null
HC goto "http://127.0.0.1:$PORT/popup-live.html" >/dev/null

T="$(HC text)"
case "$T" in *abcDEF_123*) echo "FAIL: harbor chrome text printed the App Token"; exit 1 ;; esac
case "$T" in *'App Token [REDACTED] end'*) echo "ok: harbor chrome text masks the App Token" ;; *) echo "FAIL: the token line is not in the text: $T"; exit 1 ;; esac

for _how in script real; do
  R="$(ref 'Open consent')"; [ -n "$R" ] || { echo "FAIL: no Open consent button in the snapshot"; exit 1; }
  if [ "$_how" = real ]; then HC click "$R" --real >/dev/null; else HC click "$R" >/dev/null; fi
  L=''; _i=0   # the popup's title is there once it has loaded
  while [ "$_i" -lt 10 ]; do L="$(HC tab-list)"; case "$L" in *'- 1: [consent popup]('*) break ;; esac; sleep 0.5; _i=$((_i + 1)); done
  case "$L" in *'- 1: [consent popup]('*) ;; *) echo "FAIL: a $_how click's popup is not in tab-list: $L"; exit 1 ;; esac
  HC tab-select 1 >/dev/null
  [ -n "$(ref 'Approve fixture')" ] || { echo "FAIL: after tab-select the popup's button is not in the snapshot ($_how click)"; exit 1; }
  HC tab-close 1 >/dev/null
  echo "ok: a $_how click's popup is listed as tab 1, and its button has a ref"
done
