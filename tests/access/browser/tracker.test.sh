#!/usr/bin/env sh
# bin/access-browser-tracker.mjs and contracts/browser-tracker.txt (harbor#1768): what a blank lane never sends, and what it
# still loads; and the init page it hands the CLI, against a stub browser context.
REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears it
. "$(dirname "$0")/../../lib/core.sh"; t_init
if ! command -v bun >/dev/null 2>&1; then
  echo "  SKIP trackers: bun is not installed"
  t_section "bun is absent: only an image that does not promise it may skip"
  t_eq "HARBOR_TEST_REQUIRE_BUN is off where bun is absent" 0 "$REQ_BUN"
  t_done; exit 0
fi
M="$T_ROOT/bin/access-browser-tracker.mjs"
why() { U="$1" F="${2:-}" T="${3:-fetch}" N="${4:-0}" bun -e 'const t = await import(process.argv[1]); const e = process.env;
  console.log(t.blocked(t.load(), e.U, { from: e.F, type: e.T, topLevel: e.N === "1" }) || "sent");' "$M" 2>&1; }

t_section "a tracker's request is blocked"
while read -r _w _u; do t_eq "$_u" "$_w" "$(why "$_u" www.shop.example)"; done <<'EOF'
host https://www.googletagmanager.com/gtm.js?id=GTM-AB12
host https://region1.google-analytics.com/g/collect?v=2&tid=G-AB12
host wss://ws.hotjar.com/x
host https://lt.hit.gemius.pl/_1/rexdot.js
prefix https://www.facebook.com/tr/?id=1&ev=PageView
pattern https://sst.shop.example/g/collect?v=2&tid=G-AB12
pattern https://www.shop.example/collect?v=1&tid=UA-123-1
pattern https://www.shop.example/a1b2?v=2&tid=G-AB12
pattern https://www.shop.example/load/gtm.js?id=x
pattern https://www.google.lt/pagead/1p-user-list/1/
pattern https://www.shop.example/.well-known/shopify/monorail/v1/produce
EOF
t_eq "a trailing dot names the same host" host "$(why https://www.google-analytics.com./collect www.shop.example)"
t_eq "a beacon to any host is blocked" beacon "$(why https://www.shop.example/x www.shop.example ping)"

t_section "what a page needs still loads"
for _u in https://www.shop.example/ https://www.shop.example/tr/prekes https://cdn.shop.example/app.js?id=5 https://fonts.googleapis.com/css2 \
  https://www.facebook.com/ads/library/ https://www.facebook.com/trends https://www.shop.example/api/collect/items https://www.shop.example/landing data:image/png,x; do
  t_eq "$_u" sent "$(why "$_u" www.shop.example)"
done
t_eq "a page the agent opens is never blocked" sent "$(why 'https://www.googletagmanager.com/gtm.js?id=GTM-AB12' '' document 1)"
t_eq "a vendor's own site loads its own files" sent "$(why https://static.hotjar.com/site.css www.hotjar.com)"
t_eq "...and no other vendor's" host "$(why https://static.hotjar.com/site.css www.criteo.com)"

t_section "the init page: routes set before the marker, and no marker when they fail"
init() { MK="$T_TMP/marker" bun -e 'const t = await import(process.argv[1]); let routed = 0;
  const ctx = { route: async () => { routed++; if (process.env.FAIL) throw new Error("no route"); }, routeWebSocket: async () => {}, addInitScript: async () => {} };
  const f = t.init(process.env.MK), page = { context: () => ctx };
  try { await f({ page }); await f({ page }); console.log("routed", routed); } catch (e) { console.log("threw", e.message); }' "$M" 2>&1; }
t_eq "two tabs of one browser set the routes once" "routed 1" "$(init)"
t_eq "...and the marker is there" yes "$([ -e "$T_TMP/marker" ] && echo yes)"
t_eq "routes that fail throw" "threw no route" "$(FAIL=1; export FAIL; init)"
t_eq "...and take the marker away" no "$([ -e "$T_TMP/marker" ] && echo yes || echo no)"
t_section "the route and the socket the init page sets: a tracker is aborted, the rest goes on"
act() { MK="$T_TMP/marker" U="$1" NAV="${2:-0}" bun -e 'const t = await import(process.argv[1]); let route, ws; const e = process.env;
  const ctx = { route: async (_, h) => { route = h; }, routeWebSocket: async (m) => { ws = m; }, addInitScript: async (c) => { if (c === "delete globalThis.SharedWorker") console.log("no shared workers"); } };
  const top = { url: () => "https://www.shop.example/", parentFrame: () => null };
  const page = { context: () => ctx, mainFrame: () => top };
  const frame = e.NAV === "sub" ? { parentFrame: () => top, page: () => page } : { parentFrame: () => null, page: () => page };
  await t.init(e.MK)({ page });
  const req = { url: () => e.U, resourceType: () => "fetch", isNavigationRequest: () => e.NAV !== "0", frame: () => { if (e.NAV === "none") throw new Error("no frame"); return frame; } };
  await route({ request: () => req, abort: async (w) => console.log("abort", w), fallback: async () => console.log("sent") });
  console.log("socket", ws(new URL(e.U)));' "$M" 2>&1 | paste -sd ' ' -; }
GA='https://www.google-analytics.com/g/collect?tid=G-AB12'
t_eq "a tracker's request" "no shared workers abort blockedbyclient socket true" "$(act "$GA")"
t_eq "a page's own request" "no shared workers sent socket false" "$(act https://www.shop.example/app.js)"
t_eq "a tracker in an iframe" "no shared workers abort blockedbyclient socket true" "$(act "$GA" sub)"
t_eq "a tracker the agent opens as the page" "no shared workers sent socket true" "$(act "$GA" top)"
t_eq "a navigation with no frame to read is judged like any request" "no shared workers abort blockedbyclient socket true" "$(act "$GA" none)"

printf '# empty\n' > "$T_TMP/empty.txt"
t_has "an empty list is an error, never nothing to block" "$(bun -e 'const t = await import(process.argv[1]); try { t.load(process.argv[2]); console.log("loaded"); } catch (e) { console.log(e.message); }' "$M" "$T_TMP/empty.txt" 2>&1)" "holds no tracker list"
t_done
