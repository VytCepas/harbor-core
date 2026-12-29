// access-browser-tracker.mjs (harbor#1768) — what a blank lane never sends: the trackers in contracts/browser-tracker.txt,
// beacons and CSP reports, so a visit to a client's live site leaves no session in the client's analytics or ad accounts.
// `harbor chrome attach --blank` names it as the CLI's init page, which every tab runs before its first navigation. An error
// here fails every call in the lane, and without the marker goto refuses a client site: closed both ways.
import * as fs from 'node:fs';
import { fileURLToPath } from 'node:url';

// The installed copy keeps its lists under bin/, a checkout beside bin/ (harbor#1925: a deploy left the blank lane with no list).
const LIST = ['./contracts/browser-tracker.txt', '../contracts/browser-tracker.txt'].map((p) => fileURLToPath(new URL(p, import.meta.url)))
  .find((p) => fs.existsSync(p)) ?? fileURLToPath(new URL('../contracts/browser-tracker.txt', import.meta.url));

// A line is `host`, `host/path prefix` (both admit subdomains) or `~regex` over path and query on any host.
function load(file = LIST) {
  const rules = { hosts: [], prefixes: [], patterns: [] };
  for (const raw of fs.readFileSync(file, 'utf8').split('\n')) {
    const l = raw.trim();
    if (!l || l.startsWith('#')) continue;
    const cut = l.indexOf('/');
    if (l.startsWith('~')) rules.patterns.push(new RegExp(l.slice(1), 'i'));
    else if (cut > 0) rules.prefixes.push([l.slice(0, cut), l.slice(cut)]);
    else rules.hosts.push(l);
  }
  if (!rules.hosts.length || !rules.patterns.length) throw new Error(`${file} holds no tracker list`);
  return rules;
}
const under = (h, host) => h === host || h.endsWith('.' + host);

// Why a request is blocked, or '' to let it go. A page the agent opens is never blocked: only what a page sends.
// `from` is the open page's host: a vendor's own site still loads its own files.
function blocked(rules, url, { topLevel = false, type = '', from = '' } = {}) {
  if (topLevel) return '';
  if (type === 'ping' || type === 'cspviolationreport') return 'beacon';
  let u;
  try { u = new URL(url); } catch { return ''; }
  if (!/^(https?|wss?):$/.test(u.protocol)) return '';
  const h = u.hostname.toLowerCase().replace(/\.$/, ''), p = u.pathname + u.search;   // a trailing dot names the same host
  if (rules.hosts.some((x) => under(h, x) && !under(from, x))) return 'host';
  if (rules.prefixes.some(([x, pre]) => under(h, x) && p.startsWith(pre))) return 'prefix';
  if (rules.patterns.some((re) => re.test(p))) return 'pattern';
  return '';
}

function topLevel(request) {
  if (!request.isNavigationRequest()) return false;
  try { return request.frame().parentFrame() === null; } catch { return false; }   // no frame yet: judged like any other request
}

function pageHost(request) {
  try { return new URL(request.frame().page().mainFrame().url()).hostname.toLowerCase(); } catch { return ''; }
}

const routed = new WeakMap();
// The init page for a lane; the marker file is what goto reads before it opens a client's site.
function init(marker) {
  return async ({ page }) => {
    const ctx = page.context();
    if (!routed.has(ctx)) {
      routed.set(ctx, (async () => {
        const rules = load();
        await ctx.route('**/*', (route) => {
          const r = route.request();
          return blocked(rules, r.url(), { topLevel: topLevel(r), type: r.resourceType(), from: pageHost(r) }) ? route.abort('blockedbyclient') : route.fallback();
        });
        // No route sees a shared worker's requests (an analytics hit from one got out, 2026-12-11), so a page finds no such thing.
        await ctx.addInitScript('delete globalThis.SharedWorker');
        await ctx.routeWebSocket((u) => blocked(rules, String(u)) !== '', (ws) => ws.close());
      })());
    }
    try { await routed.get(ctx); } catch (e) { fs.rmSync(marker, { force: true }); throw e; }
    fs.writeFileSync(marker, 'trackers blocked\n');
  };
}
export { load, blocked, init };
