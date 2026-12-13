// access-chrome-read.ts (harbor#1768) — what access-chrome-mcp.ts makes of a page it has read: the change a click made, and
// the requests a page of ours sent. Pure functions on text, so tests/access/chrome/read.test.sh runs them with no browser.
// INTERPRETER EXCEPTION: bun (TypeScript), as the server that imports it.

// ── what a click changed: two accessibility snapshots, one before and one after ─────────────────────────────────────
// A ref stays with its element across snapshots (live, 2026-12-11), so a line is the same by ref first, else by its words (a
// list drawn again has new refs). The reply carries the refs, so the next click needs no snapshot or find in between.
const SHOW_MAX = 30, LINE_MAX = 180, GONE_MAX = 6;
const NAMELESS = /^(generic|group|list|listitem|img|table|rowgroup|row|paragraph|region|navigation|main|banner|contentinfo)$/;
const TEXTISH = /^(generic|text|paragraph|cell|gridcell|strong|emphasis|term|definition|time|code)\b/;
const CELL = /^(cell|gridcell|rowheader|columnheader)\b/;
type Line = { ind: number; ref: string; words: string; pointer: boolean };
const ATTR = /\s*\[(?:ref|box|cursor|active)(?:=[^\]]*)?\]/g;
function parse(text: string[]): Line[] {
  const out: Line[] = [];
  for (const l of text) {
    const m = /^( *)- (.*)$/.exec(l);
    if (!m || m[2].startsWith('/url:')) continue;
    // A line YAML has to quote comes whole in single quotes, its own doubled: - 'button "Period: May" [ref=e2]':
    const q = /^'(.*)'(:?.*)$/.exec(m[2]);
    if (q) m[2] = q[1].replace(/''/g, "'") + q[2];
    // Attributes are read before the colon and outside the quotes: a page that writes "[ref=e1]" in a name or a text cannot
    // pass it off as one.
    const h = /^((?:[^":]|"(?:[^"\\]|\\.)*"|:(?=\S))*)(?::\s*(.*))?$/.exec(m[2]);
    const parts = (h ? h[1] : m[2]).split(/("(?:[^"\\]|\\.)*")/), said = h?.[2] ?? '';
    const plain = parts.filter((_, i) => i % 2 === 0).join('');
    const head = parts.map((p, i) => (i % 2 === 0 ? p.replace(ATTR, '') : p)).join('');
    const words = `${head.trim()}${said ? `: ${said}` : ''}`.replace(/\s+/g, ' ').trim();
    out.push({ ind: m[1].length, ref: /\[ref=([a-z0-9]+)\]/.exec(plain)?.[1] ?? '', words, pointer: plain.includes('[cursor=pointer]') });
  }
  return out;
}
// A key shown once must not reach the reply of the click that showed it (contracts/secret-intake.md); a long code is hidden.
const CREDENTIAL = /api[ _-]?key|access[ _-]?key|private[ _-]?key|licen[cs]e key|secret|token|passw|passphrase|credential|recovery code|one-time code|slaptažod/i;
// A code is mixed case with a digit, 20 hex digits, or 32 unbroken letters and digits: a slug (always-on-2026-insights) and a UUID are neither.
const hideCodes = (s: string) => s.replace(/\b(?=[0-9a-f]*[0-9])(?=[0-9a-f]*[a-f])[0-9a-f]{20,}\b/gi, '[long code hidden]').replace(/[A-Za-z0-9_+=-]{24,}/g, (c) => ((/[0-9]/.test(c) && /[A-Z]/.test(c) && /[a-z]/.test(c)) || (/[A-Za-z0-9]{32,}/.test(c) && /[0-9]/.test(c) && /[A-Za-z]/.test(c)) ? '[long code hidden]' : c));
// What the page wrote, as shown: a code hidden, and nothing in it that reads as one of this reply's own refs.
const plainly = (s: string) => hideCodes(s).replace(/\[((?:ref=)?(?:f[0-9]+)?e[0-9]+)\]/g, '($1)');
const cut = (s: string) => (s.length > LINE_MAX ? s.slice(0, LINE_MAX) + '…' : s);

export function pageChange(before: string[], after: string[], label = ''): string {
  const a = parse(before), b = parse(after);
  const oldRef = new Map(a.filter((l) => l.ref).map((l) => [l.ref, l]));
  const left = new Map<string, number>();   // before-lines no after-line has claimed, by their words
  const bump = (m: Map<string, number>, k: string, n: number) => m.set(k, (m.get(k) ?? 0) + n);
  for (const l of a) bump(left, l.words, 1);
  const mark: ('' | '+' | '~')[] = b.map(() => '+');
  b.forEach((l, i) => {
    const o = l.ref ? oldRef.get(l.ref) : undefined;
    if (!o) return;
    mark[i] = o.words === l.words ? '' : '~';
    bump(left, o.words, -1);
  });
  // The rest by their words: drawn again, so not new. With more of them than before, none can be told from the new one by name,
  // so the ones shown carry no ref.
  const pool = new Map<string, number[]>();
  b.forEach((l, i) => { if (mark[i] !== '+') return; const at = pool.get(l.words); if (at) at.push(i); else pool.set(l.words, [i]); });
  const unsure = new Set<number>();
  const named = (w: string) => !NAMELESS.test(w);
  let redrawn = 0;   // same words, new ref: a ref read before the click no longer reaches it
  for (const [w, at] of pool) {
    const n = Math.min(at.length, Math.max(0, left.get(w) ?? 0));
    if (!n) continue;
    for (const i of at.slice(0, n)) { mark[i] = ''; if (b[i].ref && named(w)) redrawn++; }
    for (const i of at.slice(n)) unsure.add(i);
    bump(left, w, -n);
  }
  const again = redrawn ? `\n${redrawn} element(s) were drawn again, so refs read before are stale: name a target by --text=, or find it again` : '';
  const gone = [...left].filter(([w, n]) => n > 0 && named(w)).flatMap(([w, n]) => Array<string>(n).fill(w));
  const shown: number[] = [];
  const path: { ind: number; words: string }[] = [];   // the shown lines above this one
  b.forEach((l, i) => {
    while (path.length && path[path.length - 1].ind >= l.ind) path.pop();
    if (mark[i] === '' || (!named(l.words) && !l.pointer)) return;
    const txt = /^[a-z]+(?: "(.*)"|: (.*))/.exec(l.words);
    const said = txt?.[1] ?? txt?.[2] ?? '';
    if (said && TEXTISH.test(l.words) && path.some((p) => p.words.includes(said))) return;   // a row's name already says its cells
    shown.push(i); path.push({ ind: l.ind, words: l.words });
  });
  if (!shown.length && !gone.length) {
    const seq = (x: Line[]) => x.filter((l) => named(l.words)).map((l) => l.words).join('\n');
    if (seq(a) !== seq(b)) return 'changed on the page: the same content in a new order' + again;
    return again ? 'changed on the page: the same words' + again : 'changed on the page: nothing yet (a slow part may still be loading: wait --ready, or wait --text=<what should show>)';
  }
  // A cell alone says no more than a number: its row is shown instead, once, whole.
  const rowOf = (i: number): number => {
    if (!CELL.test(b[i].words)) return -1;
    let k = i - 1; while (k >= 0 && b[k].ind >= b[i].ind) k--;
    return k >= 0 && /^row\b/.test(b[k].words) ? k : -1;
  };
  // The words around a change tell a credential too: a revealed key is a bare line under a heading that names it.
  const near = new Set<number>(); for (const i of shown) for (let k = i - 3; k <= i + 3; k++) if (b[k]) near.add(k);
  for (const i of shown) { const r = rowOf(i); if (r >= 0) for (let k = r; b[k] && (k === r || b[k].ind > b[r].ind); k++) near.add(k); }
  if (CREDENTIAL.test(label) || gone.some((w) => CREDENTIAL.test(w)) || [...near].some((i) => CREDENTIAL.test(b[i].words))) {
    return 'changed on the page: not shown, because it mentions a credential (a key shown once: harbor chrome intake)';
  }
  const out: string[] = [];
  const kept = b.length - mark.filter((m) => m === '+').length;
  const fresh = b.length > 20 && kept < b.length * 0.3;
  let list = shown;
  if (fresh) {   // another page: its outline, not its first lines, which are the navigation bar
    out.push(`changed on the page: almost all of it (${b.length} lines); its headings and dialogs:`);
    const heads = shown.filter((i) => /^(heading|dialog|alertdialog|alert|status|tab)\b/.test(b[i].words));
    if (heads.length) list = heads;
  } else out.push('changed on the page (+ new, ~ changed; a ref here can be clicked as it is):');
  const base = Math.min(...list.slice(0, SHOW_MAX).map((i) => b[i].ind));
  const rows = new Set<number>(), says = (w: string) => /^[a-z]+(?: "(.*?)"(?: \[.*)?|: (.*))$/.exec(w);
  let lines = 0, more = 0;
  for (const i of list) {
    const l = b[i], at = rowOf(i), pad = ' '.repeat(Math.max(0, Math.min(l.ind - base, 12)));
    if (at >= 0 && rows.has(at)) continue;
    if (at >= 0) rows.add(at);
    if (lines++ >= SHOW_MAX) { more++; continue; }
    if (at < 0) { out.push(`${mark[i]} ${pad}${cut(plainly(l.words))}${l.ref && !unsure.has(i) ? ` [${l.ref}]` : ''}`); continue; }
    const cells: string[] = [];
    for (let k = at + 1; k < b.length && b[k].ind > b[at].ind; k++) if (CELL.test(b[k].words)) { const s = says(b[k].words); cells.push(s?.[1] ?? s?.[2] ?? ''); }
    out.push(`${mark[i]} ${pad}row: ${cut(plainly(cells.join(' | ')))}`);
  }
  if (more) out.push(`… and ${more} more: harbor chrome find <text>`);
  if (gone.length && !fresh) out.push(`- gone: ${gone.slice(0, GONE_MAX).map((w) => cut(plainly(w)).slice(0, 60)).join(' | ')}${gone.length > GONE_MAX ? ` | and ${gone.length - GONE_MAX} more` : ''}`);
  return out.join('\n') + again;
}

// ── the requests a page of ours sent: method, path and status, never a query, a header or a body ────────────────────
const REQ_MAX = 200;
export function networkLines(text: string, ours: (host: string) => boolean, pageHost: string, want = ''): string {
  const rows: string[] = []; let other = 0, hidden = 0, odd = 0;
  for (const line of text.split('\n')) {
    const s = /^Note: (\d+) static request/.exec(line); if (s) { hidden = Number(s[1]); continue; }
    const m = /^\d+\. \[([A-Z]+)\] (\S+)(?: => \[(\d{3}|FAILED)\](?: (.*))?)?$/.exec(line); if (!m) { if (/^\d+\. /.test(line)) odd++; continue; }
    let u: URL; try { u = new URL(m[2]); } catch { other++; continue; }
    if (!/^https?:$/.test(u.protocol) || !(u.host === pageHost || ours(u.hostname))) { other++; continue; }
    const where = (u.host === pageHost ? '' : u.host) + hideCodes(u.pathname.slice(0, 200)) + (u.search ? '?…' : '');
    if (want && !where.includes(want)) continue;
    const why = m[3] === 'FAILED' ? ` ${(m[4] ?? '').replace(/[^\w:. -]/g, '').slice(0, 60)}` : '';
    rows.push(`${m[3] ?? 'pending'} ${m[1]} ${where}${why}`);
  }
  const out = rows.slice(-REQ_MAX);
  if (rows.length > REQ_MAX) out.unshift(`(the newest ${REQ_MAX} of ${rows.length})`);
  const note = [other ? `${other} to other hosts` : '', hidden ? `${hidden} static files that loaded` : '', odd ? `${odd} lines harbor could not read` : ''].filter(Boolean).join(', ');
  return (out.join('\n') || 'no requests to our own hosts' + (want ? ` matching ${want}` : '') + ' since the page loaded') + (note ? `\nnot listed: ${note}` : '');
}
