# The stub Playwright CLI and AppleScript every agent suite drives `harbor chrome` against:
# sourced after core.sh, it defines rc/out/ag/called/osa and exports no real Chrome.
rc() { "$@" > "$T_TMP/out" 2>&1; echo "exit $?"; }  # the exit, with the output left in $T_TMP/out
out() { cat "$T_TMP/out"; }
STUB="$T_TMP/pwcli"; CALLS="$T_TMP/calls"; SNAP="$T_TMP/snap.yml"
# The stub logs every call, and a `snapshot --filename=X` writes $SNAP to X — the
# real CLI's format (0.1.22, measured 2026-10-01), so the guard reads a real shape.
cat > "$STUB" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >> "$CALLS"
if [ -n "\${STUB_GONE:-}" ]; then
  # on stderr, as the real CLI answers (0.1.24, measured 2026-11-25: callers that hold only stdout never saw it)
  printf "Browser '%s' is not open. Run\n\n  playwright-cli %s open\n" "\${1#-s=}" "\$1" >&2; exit 1
fi
# STUB_STDERR: a line the CLI writes on stderr that is not a gone session (a warning); it still answers.
[ -z "\${STUB_STDERR:-}" ] || printf '%s\n' "\$STUB_STDERR" >&2
# STUB_GOTO_FAIL: a goto that fails with the CLI's own error and no harbor FAIL line.
case " \$* " in *" goto "*) [ -z "\${STUB_GOTO_FAIL:-}" ] || { printf '%s\n' "\$STUB_GOTO_FAIL"; exit 3; } ;; esac
for a in "\$@"; do case "\$a" in --filename=*) f="\${a#--filename=}" ;; esac; done
case " \$* " in *" snapshot "*) [ -z "\${f:-}" ] || cp "$SNAP" "\$f" ;; esac
# STUB_SNAPSHOT_FAIL: a bare snapshot fails, as on a session that dropped.
case " \$* " in *" snapshot "*) [ -z "\${STUB_SNAPSHOT_FAIL:-}" ] || [ -n "\${f:-}" ] || exit 1 ;; esac
# STUB_SNAPSHOT: what a bare snapshot prints (the page as the accessibility tree), for a page whose text is empty.
case " \$* " in *" snapshot "*) [ -z "\${STUB_SNAPSHOT:-}" ] || { printf '%s\n' "\$STUB_SNAPSHOT"; exit 0; } ;; esac
# The real CLI drains stdin; STUB_READS_STDIN makes the stub do the same.
[ -z "\${STUB_READS_STDIN:-}" ] || cat >/dev/null
# tab-list answers in the real CLI's shape, with STUB_URL as the current page.
# STUB_URLS: a file of addresses, one a call, the last kept: a sign-in window moving on.
case " \$* " in *" tab-list "*) [ -z "\${STUB_URLS:-}" ] || { _su="\$(head -1 "\$STUB_URLS")"; [ "\$(wc -l < "\$STUB_URLS")" -le 1 ] || { sed 1d "\$STUB_URLS" > "\$STUB_URLS.n"; mv "\$STUB_URLS.n" "\$STUB_URLS"; }; printf -- '- 0: (current) [Page](%s)\n' "\$_su"; exit 0; } ;; esac
case " \$* " in *" tab-list "*) [ -z "\${STUB_URL:-}" ] || { printf -- '- 0: (current) [Page](%s)\n' "\$STUB_URL"; exit 0; } ;; esac
# The page-url probe (harbor#1910): the page's own address, STUB_URL or an ordinary page; STUB_NO_URL fails it.
case " \$* " in *" eval () => window.location.href "*) [ -z "\${STUB_NO_URL:-}" ] || exit 1; printf '"%s"\n' "\${STUB_URL:-https://portal.microsoft.com/}"; exit 0 ;; esac
# STUB_LATE_BLANK: the tab goes blank 0.3 s after a fill, as the real detach did.
case " \$* " in *" fill "*) [ -z "\${STUB_LATE_BLANK:-}" ] || ( sleep 0.3; : > "\$STUB_LATE_BLANK" ) & ;; esac
# run-code answers the fixed intake-read row (contracts/browser-script.tsv): STUB_INTAKE is its one-line JSON answer.
# The intake-clear row answers STUB_CLEAR (default: emptied); set it empty to make the clear fail.
case " \$* " in *" run-code "*cleared*) _clr='{"intake":1,"cleared":1}'; printf '%s\n' "\${STUB_CLEAR-\$_clr}"; exit 0 ;; esac
# STUB_INTAKE_FAIL: the read itself fails, as a dropped session does.
case " \$* " in *" run-code "*) [ -z "\${STUB_INTAKE_FAIL:-}" ] || exit 3; printf '%s\n' "\${STUB_INTAKE:-}"; exit 0 ;; esac
# eval answers the state probe in the real --raw shape: a JSON string, quotes escaped.
# STUB_COVERED: a file; the page reads hidden until a raise removes it, as an occluded window does.
case " \$* " in *" eval "*)
  # A script from contracts/browser-script.tsv (harbor#1507) answers in its own two-line shape, as one JSON string;
  # STUB_SCRIPT_RESULT is a first line to answer instead (refused: ..., unchanged: ...).
  case "\$*" in *'- Page URL: '*)
    [ -z "\${STUB_SCRIPT_FAIL:-}" ] || { echo "Error: Execution context was destroyed"; exit 1; }
    printf '"%s\\\\n- Page URL: %s"\n' "\${STUB_SCRIPT_RESULT:-done by script}" "\${STUB_PAGE_URL:-https://portal.microsoft.com/}"; exit 0 ;;
  esac
  # The submit-focus/submit-of probe (harbor#1541): STUB_SUBMIT_LABEL is what Enter would commit; STUB_SUBMIT_FAIL fails it.
  case "\$*" in *submit-target*)
    [ -z "\${STUB_SUBMIT_FAIL:-}" ] || { echo "Error: Execution context was destroyed"; exit 1; }
    printf '"%s"\n' "\${STUB_SUBMIT_LABEL:-}"; exit 0 ;;
  esac
  # The space-focus probe (harbor#1913): STUB_OWN_LABEL is the focused control's own label.
  case "\$*" in *space-target*)
    [ -z "\${STUB_SUBMIT_FAIL:-}" ] || { echo "Error: Execution context was destroyed"; exit 1; }
    printf '"%s"\n' "\${STUB_OWN_LABEL:-}"; exit 0 ;;
  esac
  [ -z "\${STUB_EVAL_FAIL:-}" ] || { echo "Error: Execution context was destroyed"; exit 1; }
  # The frames probe (browser-script.tsv, row frames): none while the page reads hidden; STUB_FRAMES answers instead.
  case "\$*" in *harbor-frames*)
    if [ -n "\${STUB_FRAMES:-}" ]; then printf '"%s"\n' "\$STUB_FRAMES"
    elif [ -n "\${STUB_HIDDEN:-}" ] || { [ -n "\${STUB_COVERED:-}" ] && [ -e "\$STUB_COVERED" ]; }; then printf '"none"\n'
    else printf '"frames"\n'; fi; exit 0 ;; esac
  # The text verb's fixed function: STUB_TEXT is what the page shows (innerText), a JSON string as --raw prints it.
  # STUB_TEXT_LATE: a file; while it exists the first read shows "Loading" and removes it, as a list that renders after load.
  case "\$*" in *'() => document.body ? document.body.innerText'*)
    if [ -n "\${STUB_TEXT_LATE:-}" ] && [ -e "\$STUB_TEXT_LATE" ]; then rm -f "\$STUB_TEXT_LATE"; printf '"Loading"\n'; exit 0; fi
    printf '"%s"\n' "\${STUB_TEXT-}"; exit 0 ;; esac
  # The shown-secret probe (contracts/browser-script.tsv, contracts/secret-intake.md): STUB_SHOWN is what the page shows.
  case "\$*" in *'e.type !== "password"'*) printf '"%s"\n' "\${STUB_SHOWN:-a plain page}"; exit 0 ;; esac
  if [ -n "\${STUB_HIDDEN:-}" ] || { [ -n "\${STUB_COVERED:-}" ] && [ -e "\$STUB_COVERED" ]; }; then printf '%s\n' '"{\"visibility\":\"hidden\",\"host\":\"portal.microsoft.com\",\"blank\":false}"'
  elif [ -n "\${STUB_BLANK:-}" ] || { [ -n "\${STUB_LATE_BLANK:-}" ] && [ -e "\$STUB_LATE_BLANK" ]; }; then printf '%s\n' '"{\"host\":\"\",\"blank\":true}"'
  else printf '%s\n' '"{\"host\":\"portal.microsoft.com\",\"blank\":false}"'; fi
  exit 0 ;;
esac
# STUB_UPLOAD_DENIED: Chrome refuses the file input, as it does without file-URL access.
case " \$* " in *" upload "*) [ -z "\${STUB_UPLOAD_DENIED:-}" ] || { echo 'fileChooser.setFiles: Protocol error (DOM.setFileInputFiles): {"code":-32000,"message":"Not allowed"}'; exit 1; } ;; esac
# STUB_PAGE_URL: where the page landed, in the CLI's own "- Page URL:" line.
[ -z "\${STUB_PAGE_URL:-}" ] || case " \$* " in *" goto "*|*" click "*|*" tab-new "*|*" reload "*) printf -- '- Page URL: %s\n' "\$STUB_PAGE_URL" ;; esac
# STUB_PAGE_TITLE (harbor#1957): that page's own title, on the CLI's "- Page Title:" line.
[ -z "\${STUB_PAGE_TITLE:-}" ] || case " \$* " in *" goto "*|*" click "*|*" tab-new "*|*" reload "*) printf -- '- Page Title: %s\n' "\$STUB_PAGE_TITLE" ;; esac
# STUB_TOKEN_URL: the CLI prints the extension's connect page, token and all, as it does after attach.
[ -z "\${STUB_TOKEN_URL:-}" ] || printf -- '- 0: (current) [Welcome](chrome-extension://mmlmfjhmonkocbjadbfplnigmagldckm/connect.html?mcpRelayUrl=ws&token=SEKRET99)\n'
# STUB_XERR: a goto loses the tab to another extension's frame, logged where the relay logs it.
case " \$* " in *" goto "*) [ -z "\${STUB_XERR:-}" ] || { echo 'pw:mcp:error Error: Cannot access a chrome-extension:// URL of different extension' >> "\$STUB_XERR"; echo 'Error: Target page, context or browser has been closed'; exit 1; } ;; esac
# STUB_FAIL: every verb but snapshot fails as a wait on an unpainted page does.
case " \$* " in *" snapshot "*) ;; *) [ -z "\${STUB_FAIL:-}" ] || { echo "TimeoutError: Timeout 5000ms exceeded."; exit 1; } ;; esac
printf "STUB profile=%s pwd=%s args=%s bg=%s debug=%s\n" "\${PLAYWRIGHT_MCP_PROFILE_DIR_NAME:-}" "\$PWD" "\$*" "\${PLAYWRIGHT_MCP_BACKGROUND:-}" "\${DEBUG:-}"
EOF
chmod +x "$STUB"
cat > "$SNAP" <<'EOF'
- generic [active] [ref=e1] [box=8,16,1264,55]:
  - paragraph [ref=e2] [box=8,16,1264,18]: nothing clicked
  - button "Spoof [ref=e4] [box=1,1,1,1]" [ref=e17] [box=400,50,20,20]: "[ref=e4]"
  - paragraph [ref=e18]: text [ref=e4] here, and [ref=e9] [box=1,1,1,1]
  - button "Create" [ref=e3] [cursor=pointer] [box=8,50,56,21]
  - button "Delete campaign" [ref=e4] [box=68,50,116,21]
  - button "Remove" [ref=e5] [box=188,50,23,21]: x
  - button "Ištrinti" [ref=e6] [box=215,50,52,21]
  - generic [ref=e7] [box=862,0,420,720]:
    - heading "Set up conversion tracking" [level=2] [ref=e8] [box=862,20,420,28]
    - button "Create data source" [ref=e9] [cursor=pointer] [box=862,68,129,21]
  - button [ref=e10] [box=300,50,20,20]:
    - img "Delete" [ref=e11]
  - cell "Campaign A Paused Removed" [ref=e12] [box=8,80,400,20]
  - button "Payments" [ref=e13] [box=8,110,80,20]
  - button "APMOKĖTI" [ref=e14] [box=100,110,80,20]
  - button "Hidden" [ref=e15] [box=0,0,0,0]
  - button "Details" [ref=e19] [box=600,600,100,30]
  - dialog "Are you sure?" [ref=e20] [box=590,590,200,60]:
    - button "Delete" [ref=e21] [box=600,600,100,30]
  - button "[delete]" [ref=e22] [box=8,140,80,20]
  - button "Unlink" [ref=e23] [box=8,170,80,20]
  - button "Save changes" [ref=e24] [box=8,200,80,20]
  - button "Turn on" [ref=e25] [box=100,200,80,20]
  - button "ĮJUNGTI" [ref=e26] [box=200,200,80,20]
  - cell "Saved Applied" [ref=e27] [box=300,200,80,20]
  - iframe [ref=e16] [box=52,8,904,304]:
    - generic [ref=f2e1] [box=8,16,884,55]:
      - button "Create" [ref=f2e3] [box=8,50,56,21]
EOF
called() { grep -c -- "$1" "$CALLS" 2>/dev/null || :; }  # how many CLI calls carried $1
# AppleScript stub, exported for every case: no test may open a window in the real Chrome.
# It logs which script ran and answers from $OSA_TABS (window, tab, active, url per line).
OSA="$T_TMP/osascript"; OSACALLS="$T_TMP/osacalls"; OSA_TABS="$T_TMP/osatabs"
TAB="$(printf '\t')"
cat > "$OSA" <<EOF
#!/bin/sh
sc="\$(cat)"
case "\$sc" in
  *'make new window'*) echo window >> "$OSACALLS"; [ -z "\${STUB_CHROME_DOWN:-}" ] || { printf notrunning; exit 0; }; printf '9\t%s\t%s\t7' "\${STUB_NEW_TAB:-501}" "\${STUB_PREV_APP:-com.apple.Terminal}" ;;
  *'set bounds of'*) echo "shift \$2" >> "$OSACALLS"; [ -z "\${STUB_COVERED:-}" ] || rm -f "\$STUB_COVERED" ;;
  *'set index of'*) echo "raise \$2" >> "$OSACALLS"; [ -z "\${STUB_COVERED:-}" ] || rm -f "\$STUB_COVERED" ;;
  *'harbor-focus-back'*) echo "focusback \$2" >> "$OSACALLS" ;;
  *'harbor-focus-watch'*) echo "focuswatch \$2" >> "$OSACALLS" ;;
  *'whose id is'*) shift; echo "close \$*" >> "$OSACALLS"
    [ -z "\${STUB_OSA_FAIL:-}" ] || exit 1
    echo "\$#" ;;
  *'set active tab index'*) echo "front \$2" >> "$OSACALLS"
    [ -z "\${STUB_OSA_FAIL:-}" ] || exit 1
    awk -F '\t' -v u="\$2" -v id="\${3:-none}" '(id != "none" ? \$5 == id : substr(\$4, length(\$4) - length(u) + 1) == u) { print "window " \$1 " tab " \$2; exit }' "$OSA_TABS" ;;
  *) echo tabs >> "$OSACALLS"; cat "$OSA_TABS"
    # \$OSA_TABS.next is the list after this one: Chrome before and after a verb
    [ ! -f "$OSA_TABS.next" ] || mv "$OSA_TABS.next" "$OSA_TABS" ;;
esac
EOF
chmod +x "$OSA"; : > "$OSA_TABS"
HARBOR_ACCESS_BROWSER_OSASCRIPT="$OSA"; export HARBOR_ACCESS_BROWSER_OSASCRIPT
# The access register's route cards: a fixture, so no case reads the box's own.
ACC="$T_TMP/access"; mkdir -p "$ACC"; HARBOR_ACCESS_DIR="$ACC"; export HARBOR_ACCESS_DIR
osa() { grep -c -- "$1" "$OSACALLS" 2>/dev/null || :; }
# PH is the private layer's extra hosts: none unless a case writes it, so the box's own layer never decides a result.
PH="$T_TMP/private-browser-hosts.txt"; : > "$T_TMP/browser-blocked-hosts.txt"   # a private layer says which sites it blocks, even if none (harbor#1957)
ag() { rc env -u PLAYWRIGHT_MCP_EXTENSION_TOKEN HARBOR_ACCESS_BROWSER_PRIVATE_HOSTS="$PH" HARBOR_ACCESS_PLAYWRIGHT_CLI="$STUB" CLAUDE_CODE_SESSION_ID=abc-123-def-456-789 TMPDIR="$T_TMP" sh "$AGENT" "$@"; }
