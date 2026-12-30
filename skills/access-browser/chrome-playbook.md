# `harbor chrome` playbook — rules, recovery, dead ends, recipes

The working half of row 4. `SKILL.md` says when to reach for `harbor chrome`; the
contract (`contracts/browser-routing.md`, row 4) says what each verb may do. This page
is what was learned driving the operator's Chrome: how to keep control of a tab, what
each failure means, what has already been tried and failed, and step-by-step tasks.

## Rules

1. **One window, one tab, closed after.** `attach` opens a window on `about:blank`
   and the extension connects to that tab; it is the session's tab. Work in it with
   `goto`. Never leave a tab or window behind: `detach` closes exactly the tabs this
   session opened (attach's, `tab-new`'s) and nothing of the operator's.
2. **Parallel work is a lane, not a tab.** Two agents in one session each set their own
   `HARBOR_ACCESS_BROWSER_LANE` and `attach`: a window each. Two tabs in one window cannot both
   show, so one goes `hidden` and its clicks time out. `tab-new` is for a second page
   in the same lane that only gets read.
3. **Never take the operator's focus.** `attach` hands focus straight back to the app
   they were in; `front` shows the tab and never activates Chrome. A window fully
   covered by another, same-size one reads `hidden` just like a minimised one (macOS
   occlusion), so `front` raises harbor's window only when the page still reads
   `hidden`, then hands focus back.
4. **The operator is in the same browser.** A tab that switched, a banner that went,
   an input that emptied is, most of the time, the operator. Before blaming a bug or
   a session, ask whether the operator did it, and prefer evidence the operator
   cannot produce: the relay log, Chrome's own error, a repeat.
5. **`state` before and after anything that matters.** It prints visibility, focus,
   host, `blank` and `online`. `hidden` means nothing will paint; `blank: true` means the
   tab is gone; `online: false` stalls react-query apps on a blank page.
6. **Every input verb is checked.** A lost tab or a hidden tab is a refusal, never a
   silent success. Read the refusal's `fix:` line; it names the next command.
7. **Clicks run by script, so a covered window still takes them.** `click`, `hover`, `check`,
   `uncheck`, `select` and `scroll <px>|<ref>` dispatch on the element and need no paint. When the
   page ignores one (`unchanged:`), or for a popup, a file chooser or a drag, use the verb's
   `--real` form, which waits for the tab to show. Never ask the operator to click our own tab.
8. **Writes are the operator's to name.** Saving a data source, a setting, an
   invite: ask in chat first, unless the operator named that write this turn.
9. **One field, one call when timing matters.** `fill <ref> <text> --submit` sends
   Enter in the same call; a second call comes too late after a detach.

## Fewer calls, faster reads (harbor#1507)

Every tool call pays ~3 s of hooks and permission checks around a browser action of milliseconds (measured
2026-11-11). So:

- **`steps` for a known sequence.** `mcp__harbor_chrome__steps` with
  `steps: [{"verb": "goto", "args": ["<https url>"]}, {"verb": "fill", "args": ["e12", "x"]}, {"verb": "snapshot"}]`
  runs them in one call, every guard per step, and stops at the first failure. Refs from a snapshot inside the
  same steps are not known to you yet, so take the snapshot in one call and act on its refs in the next.
- **`text` to read, not `screenshot` or `snapshot`.** `text` is the page's visible text; `text <ref>` one
  element's. A screenshot is for layout and canvas apps.
- **A page that needs no login: the blank lane.** `attach` with `lane: "web"` and args `["--blank"]` (no profile, never signed in; `--headless` is its old name), then
  the usual verbs with the same lane; `detach` when done. Same host allow-list plus clients' live sites and dev servers, trackers blocked; no Connect, no window.
- **A dropped relay re-attaches by itself** once, with the registered token, and reopens the last page. After
  an input verb it asks for a fresh snapshot: refs do not survive the reload.
- **Sheets: write through the Google Sheets connector**, never the grid (pack 67 says so when a sheet opens).

## Signing in — the operator's click, never harbor's

Harbor never fills a password and never picks an entry in a password manager (LastPass,
NordPass, any of them). That is signing in with credentials, and it stays the operator's
act. It is also out of reach: a password manager's dropdown is that extension's own frame,
which Chrome lets no other extension drive, and its arrival drops the tab.

1. A `goto`, `tab-new`, `reload` or `click` that lands on a sign-in page is refused:
   `signed out: <app> sent this session to a sign-in page … sign in as <account> (<card>)`.
   The account is the `primary` line of the route card that lists the app's host in
   `ui-hosts:` (point 2 under the list below). No card means no account is named; never guess one.
2. Tell the operator in one line: the app, and the account to pick in their password
   manager.
3. In the agent Chrome (the default): `signin <app url>` opens its one window, `wait-signin` (default 300 s, at most
   900) waits until the operator has signed in there or closed it, then `signin --done` and `attach` again. With
   `attach --operator`, `wait-signin` alone: it watches the tab through Chrome itself, so it still works while the password manager's frame has dropped the
   connection. Signed in, it carries on in the same tab, or, if the connection dropped,
   closes that tab, attaches afresh and opens the page the sign-in reached.
4. **Then check the account inside the app** before any work: the business, ad account or
   advertiser switcher shows which one is active. Switching it is a navigation click and
   is harbor's to do. The route card's `reaches:` line names the right one.

An account picker (Google's chooser, LinkedIn's) is a sign-in page too: the operator picks.

**The agent profile, and what a sign-in needs (harbor#1617).**

1. *Which attach.* Plain `attach` is the signed-in agent profile, already without a window. `attach --blank` is no profile: never
   signed in, so every login looks lost in it. "Run headless" means plain `attach`, never `--blank` (`--headless` is the old
   name of `--blank` and prints a notice).
2. *Which account.* The account named in a `signed out` stop is the `primary` one of the card whose `ui-hosts:` lists the host
   (exactly, else a parent domain it lists); only when no card lists it does harbor read card prose.
3. *A login that needs a window.* A card with `session: show-only` holds a login that does not survive a headless profile copy:
   `goto`/`tab-new` on its host refuses with `harbor chrome attach --show --ui='<why>'`.
   A bot challenge is not such a login: a window that passes it answers for a person who is not there (harbor#1957).
4. *Is the card's login live?* `verify <card>` goes to the card's `check:`/`role-check:` url in this session and prints per check
   `pass`, `FAIL missing <literal>` or `login-wall`. It navigates and reads; it never clicks or fills.
5. *Several sign-ins in one sitting.* `signin --cards a,b,c` opens the first card's check url, the operator signs in, you run
   `signin --next` (it closes that window and opens the next); each step and `signin --done` print the cookie names the host holds and
   whether each is persistent (never a value), or `no new cookies for <host>` when the window wrote nothing.

**The operator signs in inside harbor's tab, not their own.** Some apps keep the session per
tab: one data-pipeline app sent harbor's fresh tab to `/login` minutes after the operator
signed in elsewhere (2026-10-17). When `goto` reports `the tab was lost on load: another
extension put a frame in the page`, the password manager injected on the sign-in form before
the operator acted. The fix is the operator's, once per host, and then the loop works:

1. Operator: `chrome://extensions` → the password manager → **Details** → **Site access:
   On click** (or on-click for that host). The operator then fills from the toolbar icon.
2. `harbor chrome attach`, `goto <app>/login`: the `signed out` refusal now keeps the tab.
3. `harbor chrome wait-signin` in the background; the operator fills from the icon in harbor's
   window. Verified end to end 2026-10-17 (the app's route card has the host): signed in, the
   session drove the tab.

**Any page with a password field loses the tab, not only sign-in.** A connector's settings form
(an `API Token` field) dropped harbor's tab on load even with On click set (2026-10-17). Inputs
sent after that land on the fallback blank tab and report success, so `harbor chrome tabs`
after every navigation to a settings form. Such an edit goes to the operator, with the exact
field and value.

## Recovery — symptom, cause, command

| the verb says | what happened | do |
|---|---|---|
| `the tab is hidden … timed out` | a `--real` verb, or one not scripted, on a tab Chrome is not painting (another tab in front, the window covered or minimised) | through the MCP server a click already ran `front` and retried; else the scripted form (no `--real`), or `harbor chrome front` then the verb again |
| `… by script: unchanged:` / `refused:` | the page ignored the script's events, the element is disabled, or a select is not native | the verb with `--real` (it needs the tab shown); for a custom select, click it, then click the option |
| `front: … still hidden` | the window is minimised again or on another Space | the operator brings it up; never minimise a harbor window |
| `signed out: … sign in as …` | the app sent the tab to sign-in | the refusal's own fix line: in the agent Chrome `signin <app url>`, `wait-signin`, `signin --done`, `attach` |
| `the tab was lost on load: another extension put a frame in the page` (from `goto`) | a sign-in page whose password field a password manager fills: Outbrain, Eskimi, every pass | the operator signs in to that host in Chrome, then `attach` and `goto` again |
| `the tab was lost: another extension put a frame in the page` (after an input verb) | another extension (usually a password manager's autofill, on a password field the page just revealed) put its frame in the page; Chrome lets no extension debug another's, and the re-attach fails | the operator sets that extension's **Site access** to *On click* for the host (`chrome://extensions` → Details). Then `harbor chrome goto <url>` |
| `the tab was lost: Chrome detached …` (no extension named) | a frame on an unknown scheme, or the page navigated to sign-in | `harbor chrome goto <url>`; signed out → the operator signs in first |
| `snapshot` is two lines (`status`, `alert`) | not proof of anything: a lost tab gives it, and so does an app fully rendered whose UI exposes no accessibility tree (2026-10-17) | `screenshot` decides. Lost: `harbor chrome tabs`, `state`. Rendered: work from the screenshot with `mousemove <x> <y>`, `mousedown`, `mouseup`, `type` |
| `no Chrome is connected … All controlled tabs detached` | the relay closed with its last tab | `harbor chrome attach` |
| every verb: `does not handle the modal state` / `[File chooser]` | a click opened a file chooser and it is still pending | `harbor chrome upload <file>`; there is no cancel, so otherwise `detach` then `attach` |
| `upload refused by Chrome: … no access to file URLs` | Chrome lets an extension fill a file input only with *Allow access to file URLs* | the operator's switch, on the Playwright Extension's Details page |
| `front` says `0 Chrome tabs show this session's URL` | the page rewrote its URL since the CLI looked | `front` marks the tab with `#harbor-<session>` and finds the mark; if it still fails, `harbor chrome tabs` |

To see the whole browser: `harbor chrome tabs` (`=` marks this session's tab; anyone
else's tab shows its host only, since a path can be a message thread).
To see why the relay dropped: `harbor chrome status` (its `relay` line), then the
`.err` beside it, where `pw:mcp:error` lines carry Chrome's own reason.

## Dead ends — measured, do not retry

| tried | result | date |
|---|---|---|
| a Commerce Manager feed URL typed into its field: whole, char by char, after `Home`, without the scheme | with the scheme the tab is lost 0.3–1.5 s later; without it Meta refuses the value and Next stays disabled | 2026-10-14 |
| the same URL into a plain search box | no loss: the trigger is the password field the feed form reveals, not the URL | 2026-10-14 |
| `fill --submit` on the feed URL | Enter goes out 36 ms after the text; the tab is still lost 1.5 s later, and the wizard is one URL, so whether it advanced is unreadable | 2026-10-14 |
| any browser on a site of the blocked list (ad platforms, social networks, shop admins) | refused by design, on every route: the site bars AI agents (`contracts/browser-blocked-hosts.txt`, harbor#1957) | 2026-12-28 |
| `upload` with the extension lacking file-URL access | Chrome: `DOM.setFileInputFiles … Not allowed` | 2026-10-14 |
| `upload` with no file, to cancel a chooser | the CLI requires a file | 2026-10-14 |
| moving the controlled tab to another window (AppleScript `move`) | the extension detaches; open the window before `attach` instead | 2026-10-14 |
| attaching to a new window's New Tab page | it is another extension's page when one replaces New Tab; the first `goto` lost the tab 3 of 3. `attach` opens `about:blank` now | 2026-10-14 |
| many lanes attaching at once | every lane's tab landed in one window and all but one went `hidden`; attaches now take turns on a lock | 2026-10-14 |
| `timeout` around a verb | not on this Mac (exit 127); a hung verb is waited out or the next `goto` recovers it | 2026-10-14 |
| blaming the CLI version, a covered window, or the extension's host access | ruled out: 0.1.22 is the newest; a covered window stays `visible`; YouTube and Facebook help pages, full of cross-site frames, keep the tab | 2026-10-14 |
| harbor driving a password manager to sign in | refused by rule: signing in with credentials is the operator's; and Chrome lets no extension drive another's frame | 2026-10-14 |
| a catalog write through the Graph API on `fb-system-user-token` | not attempted: its scopes carry no `catalog_management` | 2026-10-14 |
| reading the Chrome profile (`Secure Preferences`, `Extensions/`) from a session | macOS refuses (`Operation not permitted`); the extension list is not readable from here | 2026-10-14 |

## Recipes

### Meta Commerce Manager — a scheduled data feed goes through the API

Until 2026-12-28 this was a recipe for the website. Meta bars automated access to it, so no browser here opens it
(harbor#1957). The same feed is a call to the Marketing API with a system user whose token carries `catalog_management`:

1. The system user is on the catalogue: `GET /<catalog_id>?fields=name,product_count` answers. A permission error means the
   client has not shared it yet; that is an ask to a person, not a reason to open the site.
2. `POST /<catalog_id>/product_feeds` with `name`, `default_currency` and `update_schedule`
   (`{"interval":"DAILY","hour":4,"url":"<https feed url>"}`; `HOURLY`, `WEEKLY` and `MONTHLY` too). `update_schedule` deletes
   nothing; `schedule` deletes every item missing from the next file. If only that one fits, stop and tell the operator.
   (developers.facebook.com/docs/marketing-api/reference/product-feed, read 2026-12-28)
3. It is a write: the operator names it, or ask.
4. Verify on the catalogue, not on the call's answer: `GET /<feed_id>/uploads` shows the run, and `product_count` and every
   other feed's count are what they were, plus the new items.

A one-off file is `POST /<feed_id>/uploads` with `url` or `file`, and `update_only=true` so that a short file deletes nothing.
