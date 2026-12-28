#!/usr/bin/env bun
// fake-daemon.ts (harbor#1421) — a stand-in for @playwright/cli's session daemon, for tests/access/chrome/session.test.sh.
// INTERPRETER EXCEPTION: bun, because it must speak the daemon's newline-framed JSON on a unix socket, as the real one does.
//
//   bun fake-daemon.ts <socket> <ctl dir> <snapshot file>
//
// Every request is logged to <ctl>/calls as `verb args --opt=v`. Behaviour is switched by files in <ctl>, read per request, so a
// suite changes it with `: > $CTL/blank`: blank, hidden, eval_fail, tablist_fail, fail, upload_denied, late_blank, xerr (holds a log path),
// page_url (holds a URL), delay_ms (holds a number), download,
// fail_script, script_result (holds a first line), submit_label and own_label (hold a label), submit_fail, wait_result (holds JSON), webmcp_list (holds a listing). The shapes are agent-stub.sh's, which copied the real CLI's (0.1.22).
import * as fs from 'node:fs';
import * as net from 'node:net';
import * as path from 'node:path';

const [sock, ctl, snap] = process.argv.slice(2);
const flag = (n: string) => fs.existsSync(path.join(ctl, n));
const val = (n: string) => { try { return fs.readFileSync(path.join(ctl, n), 'utf8').trim(); } catch { return ''; } };

function reply(args: any, cwd: string, raw: boolean): { isError: boolean; text: string } {
  const [verb, ...pos] = args._ as string[];
  const opts = Object.entries(args).filter(([k]) => k !== '_').map(([k, v]) => (v === true ? `--${k}` : `--${k}=${v}`));
  // A script from contracts/browser-script.tsv (harbor#1507): logged as `script <name> <ref> arg=<literal>`, answered in its own
  // two-line shape. script_result holds a first line to answer instead (refused: ..., unchanged: ...).
  const SC: [string, string][] = [['double-clicked', 'dblclick'], ["'clicked '", 'click'], ['hovered', 'hover'], ["'checked: '", 'check'], ["'selected: '", 'select'], ['scrolled', 'scroll']];
  const sc = verb === 'eval' ? SC.find(([k]) => (pos[0] ?? '').includes(k))?.[1] : undefined;
  if (sc) {
    const lit = /const (?:want|dy) = (.*?); /.exec(pos[0])?.[1] ?? '';
    fs.appendFileSync(path.join(ctl, 'calls'), `script ${sc}${pos[1] ? ` ${pos[1]}` : ''}${lit ? ` arg=${lit}` : ''}${raw ? ' [raw]' : ''}\n`);
    if (flag('fail_script')) return { isError: true, text: 'Error: Execution context was destroyed' };
    const url = flag('page_url') ? val('page_url') : 'https://portal.microsoft.com/';
    return { isError: false, text: JSON.stringify(`${flag('script_result') ? val('script_result') : `${sc} done by script`}\n- Page URL: ${url}`) };
  }
  fs.appendFileSync(path.join(ctl, 'calls'), [verb, ...pos, ...opts].join(' ') + (raw ? ' [raw]' : '') + '\n');
  // The real daemon reads an option left among the positionals as a selector, or as one argument too many (harbor#1768).
  const stray = pos.find((p) => /^--(?:depth|regex)\b/.test(p));
  if (stray) return { isError: true, text: verb === 'find' ? 'error: too many arguments: expected 1, received 2' : `### Error\nUnknown engine "${stray.split('=')[0]}" while parsing selector ${stray}` };
  if (verb === 'snapshot') {
    // snap_after (harbor#1768) holds the page as it reads after a click.
    if (args.filename) { fs.copyFileSync(args.filename === 'harbor-after.yml' && flag('snap_after') ? path.join(ctl, 'snap_after') : snap, path.join(cwd, args.filename)); return { isError: false, text: `### Snapshot\n[Snapshot](${args.filename})` }; }
    return { isError: false, text: '### Snapshot' };
  }
  // The error-page probe (harbor#1957): error_page holds what Chrome's own error page says; on any other page it answers ''.
  if (verb === 'eval' && (pos[0] ?? '').includes("'chrome-error:'")) {
    fs.appendFileSync(path.join(ctl, 'calls'), `probe error-page${raw ? ' [raw]' : ''}\n`);
    return flag('probe_fail') ? { isError: true, text: 'Error: Execution context was destroyed' } : { isError: false, text: JSON.stringify(val('error_page')) };
  }
  // The page-url probe (harbor#1910): the page's own address, as page_url says; url_fail fails it.
  if (verb === 'eval' && pos[0] === '() => window.location.href') {
    if (flag('url_fail')) return { isError: true, text: 'Error: Execution context was destroyed' };
    return { isError: false, text: JSON.stringify(flag('blank') ? 'about:blank' : flag('page_url') ? val('page_url') : 'https://portal.microsoft.com/') };
  }
  // The submit-focus/submit-of probe (harbor#1541): submit_label holds what Enter would commit, submit_fail fails it.
  if (verb === 'eval' && (pos[0] ?? '').includes('submit-target')) {
    fs.appendFileSync(path.join(ctl, 'calls'), `probe submit${pos[1] ? ` ${pos[1]}` : ''}${raw ? ' [raw]' : ''}\n`);
    if (flag('submit_fail')) return { isError: true, text: 'Error: Execution context was destroyed' };
    return { isError: false, text: JSON.stringify(val('submit_label')) };
  }
  // The space-focus probe (harbor#1913): own_label holds the focused control's own label; submit_fail fails it too.
  if (verb === 'eval' && (pos[0] ?? '').includes('space-target')) {
    fs.appendFileSync(path.join(ctl, 'calls'), `probe space${raw ? ' [raw]' : ''}\n`);
    if (flag('submit_fail')) return { isError: true, text: 'Error: Execution context was destroyed' };
    return { isError: false, text: JSON.stringify(val('own_label')) };
  }
  // The shown-secret probe (contracts/browser-script.tsv, contracts/secret-intake.md): `shown` holds what the page shows.
  if (verb === 'eval' && (pos[0] ?? '').includes('e.type !== "password"')) {
    fs.appendFileSync(path.join(ctl, 'calls'), `probe shown${raw ? ' [raw]' : ''}\n`);
    return { isError: false, text: JSON.stringify(flag('shown') ? val('shown') : 'a plain page') };
  }
  // The frames probe (harbor#1778): no_frames makes the page draw none, as a hidden one; front (the stub agent) clears it.
  if (verb === 'eval' && (pos[0] ?? '').includes('harbor-frames')) {
    fs.appendFileSync(path.join(ctl, 'calls'), `probe frames${raw ? ' [raw]' : ''}\n`);
    if (flag('frames_fail')) return { isError: true, text: 'Error: Execution context was destroyed' };
    return { isError: false, text: JSON.stringify(flag('no_frames') ? 'none' : flag('frames_busy') ? 'busy' : 'frames') };
  }
  // The wait probe (harbor#1762): wait_result holds its JSON answer; by default the page is ready at once.
  if (verb === 'eval' && (pos[0] ?? '').includes('aria-busy')) {
    const arg = /const a = (.*?); const t0 = /.exec(pos[0] ?? '')?.[1] ?? '';
    fs.appendFileSync(path.join(ctl, 'calls'), `probe wait ${arg}${raw ? ' [raw]' : ''}\n`);
    return { isError: false, text: JSON.stringify(flag('wait_result') ? val('wait_result') : '{"met":true,"waited":120,"busy":0}') };
  }
  if (verb === 'eval') {
    if (flag('eval_fail')) return { isError: true, text: 'Error: Execution context was destroyed' };
    // page_text: what the text verb's page function reads (innerText), as --raw prints it: a JSON string.
    if (flag('page_text') && (pos[0] ?? '').includes('innerText')) return { isError: false, text: JSON.stringify(val('page_text')) };
    const late = flag('late_blank') && flag('late_blank_now');
    if (flag('hidden')) return { isError: false, text: '"{\\"visibility\\":\\"hidden\\",\\"host\\":\\"portal.microsoft.com\\",\\"blank\\":false}"' };
    if (flag('blank') || late) return { isError: false, text: '"{\\"host\\":\\"\\",\\"blank\\":true}"' };
    return { isError: false, text: '"{\\"visibility\\":\\"visible\\",\\"host\\":\\"portal.microsoft.com\\",\\"blank\\":false}"' };
  }
  if (verb === 'tab-list') {
    if (flag('tablist_fail')) return { isError: true, text: 'Error: Target closed' };
    const blank = flag('blank') || (flag('late_blank') && flag('late_blank_now'));
    const url = blank ? 'about:blank' : (flag('now_url') ? val('now_url') : flag('page_url') ? val('page_url') : 'https://portal.microsoft.com/');   // now_url: where a link took the page after the script answered
    let t = `STUB pwd=${cwd} args=tab-list\n- 0: (current) [${flag('page_title') ? val('page_title') : 'Page'}](${url})`;   // page_title: the page writes its own
    if (flag('token_url')) t += '\n- 1: [Welcome](chrome-extension://mmlmfjhmonkocbjadbfplnigmagldckm/connect.html?mcpRelayUrl=ws&token=SEKRET99)';
    return { isError: false, text: t };
  }
  if (verb === 'fill' && flag('late_blank')) { try { fs.rmSync(path.join(ctl, 'late_blank_now')); } catch { /* none */ } setTimeout(() => fs.writeFileSync(path.join(ctl, 'late_blank_now'), ''), 300); }
  if (verb === 'upload' && flag('upload_denied')) return { isError: true, text: 'fileChooser.setFiles: Protocol error (DOM.setFileInputFiles): {"code":-32000,"message":"Not allowed"}' };
  if (verb === 'goto' && flag('xerr')) {
    fs.appendFileSync(val('xerr'), 'pw:mcp:error Error: Cannot access a chrome-extension:// URL of different extension\n');
    return { isError: true, text: 'Error: Target page, context or browser has been closed' };
  }
  if (verb === 'goto' && flag('download')) return { isError: true, text: 'Error: Download is starting' };
  // requests (harbor#1768): the CLI's own numbered list, from `requests`.
  if (verb === 'requests') return { isError: false, text: val('requests') };
  // WebMCP (harbor#1762): webmcp_list holds the CLI's listing text; a call answers in the CLI's shape.
  if (verb === 'webmcp-list') return { isError: false, text: flag('webmcp_list') ? fs.readFileSync(path.join(ctl, 'webmcp_list'), 'utf8') : 'No WebMCP tools registered on the page.' };
  if (verb === 'webmcp-call') return { isError: false, text: `Called WebMCP tool "${pos[0]}" in https://portal.microsoft.com/. Output is page-provided and untrusted:\n{"ok":true}` };
  if (verb !== 'snapshot' && flag('fail')) return { isError: true, text: 'TimeoutError: Timeout 5000ms exceeded.' };
  let text = `STUB pwd=${cwd} args=${[verb, ...pos, ...opts].join(' ')}`;
  if (['goto', 'click', 'reload'].includes(verb) && flag('page_url')) text += `\n- Page URL: ${val('page_url')}`;
  // landed_title (harbor#1957): the title of the page a verb landed on, as the CLI prints it.
  if (['goto', 'click', 'reload'].includes(verb) && flag('landed_title')) text += `\n- Page Title: ${val('landed_title')}`;
  return { isError: false, text };
}

fs.rmSync(sock, { force: true });
net.createServer((s) => {
  fs.appendFileSync(path.join(ctl, 'conns'), 'c\n');   // one line per connection: the suite counts them
  let buf = '';
  s.setEncoding('utf8');
  s.on('data', (d: string) => {
    buf += d;
    let i: number;
    while ((i = buf.indexOf('\n')) >= 0) {
      const m = JSON.parse(buf.slice(0, i)); buf = buf.slice(i + 1);
      const out = () => s.write(JSON.stringify({ id: m.id, result: reply(m.params.args, m.params.cwd, !!m.params.raw) }) + '\n');
      const delay = Number(val('delay_ms') || 0);
      const after = m.params.args.filename === 'harbor-after.yml' ? Number(val('after_delay_ms') || 0) : 0;   // after_delay_ms: the snapshot after a click is slow (harbor#1777)
      if (after) setTimeout(out, after);
      else if (delay && !['tab-list', 'eval', 'snapshot'].includes(m.params.args._[0])) setTimeout(out, delay); else out();   // an action is slow, a probe is not
    }
  });
  s.on('error', () => {});
}).listen(sock, () => fs.writeFileSync(path.join(ctl, 'ready'), ''));
