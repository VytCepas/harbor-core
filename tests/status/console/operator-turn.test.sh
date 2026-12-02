#!/usr/bin/env sh
# harbor ui's Your turn (harbor#737): the Obligations tab opens with what waits on the operator, by the statusline's YOU rule
# (operator-owned intents and approvals), oldest first, an approval with the gh commands its PR link implies, and no command
# from a link that does not parse. Split from panels.test.sh (test.file-budget). Skips where bun is absent, as it does.
REAL_HOME="$HOME"; UI_BUN="${HARBOR_STATUS_CONSOLE_BUN:-}"; REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears them
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$T_ROOT/tests/lib/linux-sim.sh"; . "$T_ROOT/tests/cli/console-fixture.sh"
[ -n "$UI_BUN" ] || UI_BUN="$(command -v bun 2>/dev/null || true)"
[ -n "$UI_BUN" ] || { [ ! -x "$REAL_HOME/.bun/bin/bun" ] || UI_BUN="$REAL_HOME/.bun/bin/bun"; }
if [ -z "$UI_BUN" ]; then
  echo "  SKIP Your turn: no bun on PATH (the runner image carries it once rebuilt)"
  t_section "bun is absent: only an image that does not promise it may skip"
  t_eq "HARBOR_TEST_REQUIRE_BUN is off where bun is absent" 0 "$REQ_BUN"
  t_done
fi
ui_require_listen "Your turn"
yt_row() { # <id> <kind> <owner> <title> <link> <age_s>
  printf '{"id":"%s","kind":"%s","subject":"%s","repo":"r","owner":"%s","title":"%s","link":"%s","opened_ts":"2026-10-06T00:30:00Z","deadline_ts":"","state":"open","closed_by":"","closed_ts":"","age_s":%s}' "$1" "$2" "$1" "$3" "$4" "$5" "$6"
}
OB_ROWS="[$(yt_row ap-1 approval operator 'approve the young pr' 'https://github.com/acme/widgets/pull/12' 600),$(yt_row in-1 intent operator 'adjudicate the old corpus finding' '' 90000),$(yt_row ap-2 approval session:s-9 'a session approval' 'https://github.com/acme/widgets/pull/13' 50),$(yt_row ap-3 approval operator 'approve a bad link' 'javascript:alert(1)' 300),$(yt_row ap-4 approval operator 'approve a shell-shaped link' 'https://github.com/acme/widgets/pull/9;id' 200)]"
ui_tree 0; ob_set; ui_start yt --idle 300
OB="$(ui_panel "$(ui_get /)" obligations)"
YT="$(printf '%s' "$OB" | tr -d '\n' | sed -n 's/.*\(<h3>Your turn.*\)<h3>Everything open<\/h3>.*/\1/p')"  # the page is one line

t_section "Your turn: the operator's intents and approvals first, with the command an approval needs"
t_has "the tab opens with Your turn, counting four of yours" "$YT" '<h3>Your turn <span class="muted">4</span></h3>'
t_has "an approval of a PR carries its review and merge commands" "$YT" "<code>gh pr review 12 -R acme/widgets --approve &amp;&amp; gh pr merge 12 -R acme/widgets --merge --auto</code>"
t_has "an intent says to read its title, it has no command" "$YT" "<td>adjudicate the old corpus finding</td><td>in-1</td><td><span class=\"muted\">see the title</span></td>"
t_hasnt "a session's approval is not yours" "$YT" "a session approval"
t_eq "only the parseable approval yields a command: the javascript: and shell-tail rows do not" 1 "$(printf '%s' "$YT" | grep -o 'gh pr review' | wc -l | tr -d ' ')"
t_has "...and the row still shows, without one" "$YT" "<td>approve a bad link</td><td>ap-3</td><td><span class=\"muted\">see the title</span></td>"
t_has "a link with a shell tail yields no command, the row says so" "$YT" "ap-4</a></td><td><span class=\"muted\">see the title</span></td>"
t_hasnt "...nor a command for PR 9" "$YT" "gh pr review 9 "
t_has "oldest first: the 25-hour intent comes before the 10-minute approval" "$(printf '%s' "$YT" | grep -o 'adjudicate the old\|approve the young' | tr '\n' ' ')" "adjudicate the old approve the young"
t_has "the headline counts yours first" "$(ui_get /)" 'class="value">4 yours · 5 listed'
t_has "the full list follows, under its own heading" "$OB" "<h3>Everything open</h3>"
ui_stop

t_section "nothing yours: Your turn says so, and the headline does not count it"
OB_ROWS="[$(yt_row ap-2 approval session:s-9 'a session approval' 'https://github.com/acme/widgets/pull/13' 50)]"
ui_tree 0; ob_set; ui_start yt0 --idle 300
PAGE="$(ui_get /)"
t_has "an empty Your turn reads as nothing waiting" "$(ui_panel "$PAGE" obligations)" "<p class=\"status\" data-tone=\"ok\">nothing waits on you</p>"
t_hasnt "...and the headline has no yours count" "$PAGE" "yours ·"
ui_stop
t_done
