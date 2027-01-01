#!/usr/bin/env python3
"""access-chrome-mcp.py (harbor#1301, #555 P4) — `harbor chrome` as a local MCP server, `harbor_chrome`.
INTERPRETER EXCEPTION: python3, because an MCP server is a JSON-RPC loop over stdio, not a shell job; stdlib only.

  claude mcp add --scope user harbor_chrome -- python3 -I ~/.claude/bin/access-chrome-mcp.py

Register the INSTALLED copy (bin/deploy-runtime-install.sh ships it and what it loads), never a checkout: the server runs
outside the confinement, so a file a session can edit would run unconfined; drift.wall reports such a registration.

Why a server: a confined Bash command cannot reach the operator's logged-in Chrome (allowLocalBinding stays off), and
an MCP server runs outside the confinement, so sessions drive Chrome through these tools and never through localhost.
Each tool is one `harbor chrome` verb (mcp__harbor_chrome__<verb>, hyphens as underscores), so each has its own
permission entry; there is no server-wide allow. The tool runs bin/access-browser-agent.sh BESIDE THIS FILE with an argument
list, never a shell string, so every guardrail of the CLI (the verb allowlist, the host allowlist read from
contracts/browser-agent-hosts.txt, the private layer's lists and the operator's own yeses, the upload and filename checks) is the
one that decides. A project's settings `env` reaches this process too, so the CLI runs under /bin/sh with a fixed PATH
(for intake also this file's own folder, last) and only the locale, HOME, TMPDIR and session variables passed on: the CLI's
own test seams (HARBOR_ACCESS_PLAYWRIGHT_CLI, the private host list) cannot be set from a repo.
The CLI names its browser session from CLAUDE_CODE_SESSION_ID; without it this process names one per parent session
(mcp-<ppid>), so two sessions never share a page. `harbor chrome` on the CLI stays for the operator's own terminal.

harbor#1421: this file is now the launcher. Beside it, access-chrome-mcp.ts is the server (one process and one daemon
connection for the whole session instead of a process chain per call); main() replaces this process with it, under the same
scrubbed environment, so the registration above does not change. Without bun or the .ts file the loop below is the server,
as it was, one `access-browser-agent.sh` per call."""
import json, os, shutil, subprocess, sys

HERE = os.path.dirname(os.path.realpath(__file__))
AGENT = os.path.join(HERE, 'access-browser-agent.sh')
PROTOCOLS = ('2025-06-18', '2025-03-26', '2024-11-05')
OUT_MAX = 100000
LONG = {'attach': 900, 'wait-signin': 900, 'verify': 300}   # both wait on the operator: a click in Chrome, a sign-in
VERBS = {
    'attach': 'start the AGENT Chrome: plain attach = the signed-in agent profile, already without a window; --blank = no profile, never signed in. '
              'A separate Chrome on a copy of the agent profile, never the operator\'s own Chrome '
              '(args ["--show"] in a window, ["--blank"] no profile, ["--headless"] the old name of --blank, ["--operator"] their own Chrome, only when they ask)',
    'signin': 'open one window of the agent Chrome for the operator to sign in once (args: [url], ["--cards", "a,b,c"], ["--next"] or ["--done"]); '
              'each step prints the cookie names the host holds and whether each is persistent',
    'verify': 'check a route card against this session\'s browser (args: [card]): each `check:`/`role-check:` goto url, its `expect:` literals: '
              'pass, FAIL missing <literal> or login-wall; read-only',
    'status': 'this session\'s browser name, pin, profile and workdir',
    'state': 'the page\'s own visibility, focus and load state',
    'timing': 'the page\'s own clock as JSON (no args): navigation timing, the latest LCP, now, and every own-origin resource '
              'as {path, initiatorType, startTime, responseEnd, duration, transferSize}, in whole ms; for a prod-vs-rebuild timing parity check',
    'vitals': 'how the page performed since it loaded, from its own performance timeline, as JSON (no args): fcp, lcp and its element, cls, '
              'blocking time after first paint, the longest tasks and animation frames, and the slowest interactions',
    'text': 'the visible text of the page, or of one element (args: [] or [ref])',
    'doctor': 'is harbor chrome ready on this box',
    'detach': 'release the operator\'s Chrome; always run it when done',
    'tabs': 'every Chrome tab by window, query strings cut; = marks this session\'s page',
    'front': 'make this session\'s tab the visible one, then give focus back',
    'wait-signin': 'wait (args: [seconds], default 300) while the operator signs in',
    'hosts': 'the host allowlist goto and tab_new read: core, then the private layer',
    'goto': 'open one url (args: [url]): https on an allowed host; in a blank lane only, also a dev server at http://localhost:<port> or http://127.0.0.1:<port> (1024-65535)',
    'tab-new': 'open a tab (args: [] or [url] on an allowed host; a dev server in a blank lane only)',
    'tab-list': 'this session\'s tabs', 'tab-select': 'select a tab (args: [index])', 'tab-close': 'close a tab (args: [index])',
    'snapshot': 'the page as an accessibility tree with refs', 'find': 'find on the page (args: [text])',
    'screenshot': 'a screenshot (args: [] or [--filename=<bare name>]); it lands in the session workdir',
    'pdf': 'the page as a PDF (args: [--filename=<bare name>])',
    'go-back': 'history back', 'go-forward': 'history forward', 'reload': 'reload the page',
    'console': 'the page console', 'resize': 'resize the viewport (args: [width, height])',
    'click': 'click a ref by script, which works on a covered window (args: [ref]); --real for the Playwright click ([ref, button], --modifiers=<key>), --force for a press at its box',
    'dblclick': 'double-click a ref by script; --real for the Playwright one',
    'hover': 'hover a ref by script; --real for the Playwright one', 'fill': 'fill a field (args: [ref, text], --submit)', 'type': 'type text (args: [text], --submit)',
    'select': 'select options of a native <select> by script (args: [ref, value, ...]); --real for the Playwright one', 'check': 'check a ref by script; --real for the Playwright one', 'uncheck': 'uncheck a ref by script; --real for the Playwright one',
    'scroll': 'scroll at once, on a covered window too (args: [pixels] the page, [pixels, ref] that element, [ref] into view)',
    'drag': 'drag (args: [from-ref, to-ref])', 'press': 'press a key (args: [key])',
    'keydown': 'key down (args: [key])', 'keyup': 'key up (args: [key])',
    'mousemove': 'move the mouse (args: [x, y])', 'mousedown': 'mouse down', 'mouseup': 'mouse up',
    'mousewheel': 'scroll (args: [dx, dy])', 'dialog-accept': 'accept the open dialog', 'dialog-dismiss': 'dismiss the open dialog',
    'upload': 'upload files (args: absolute paths) after a click opened the file chooser',
    'intake': 'store a key shown once, unseen (args: [ref of the page\'s Copy, "add"|"rotate", access entry id, add flags...]): clicks the Copy, '
              'reads this headless Chrome\'s own clipboard (or the field at ref) into harbor access --value-stdin; never the macOS clipboard',
    'confirm-click': "click a ref the operator approves in Claude Code's permission dialog (args as click): for a click that "
                     'changes a live system (Turn on, Apply, Publish, Delete, Pay, Generate token), which click refuses or the classifier denies',
}
# confirm-click (harbor#1488) is click with the CLI's per-call confirm set on its ref, and only while settings.json names it in
# permissions.allow (D-97, 2026-12-07: the operator's standing yes) or permissions.ask (the dialog); with neither it refuses.
CONFIRM_TOOL = 'mcp__harbor_chrome__confirm_click'
SETTINGS = os.path.join(os.path.expanduser('~'), '.claude', 'settings.json')

def ask_rule_present():
    try:
        with open(SETTINGS) as f: perms = json.load(f).get('permissions') or {}
        lists = [perms.get('allow') or [], perms.get('ask') or []]
    except (OSError, ValueError, AttributeError): return False
    return any(isinstance(l, list) and CONFIRM_TOOL in l for l in lists)
SCHEMA = {'type': 'object', 'additionalProperties': False, 'properties': {
    'args': {'type': 'array', 'items': {'type': 'string'}, 'description': 'the verb\'s arguments, as harbor chrome takes them'},
    'lane': {'type': 'string', 'description': 'a parallel agent\'s own browser session: 1-12 of a-z0-9'}}}

def tool_name(verb): return verb.replace('-', '_')
TOOLS = {tool_name(v): v for v in VERBS}

KEEP = ('HOME', 'USER', 'LOGNAME', 'LANG', 'LC_ALL', 'LC_CTYPE', 'TMPDIR', 'TERM', 'CLAUDE_CODE_SESSION_ID')
PATH = '/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin'

def session_env():
    env = {k: os.environ[k] for k in KEEP if os.environ.get(k)}
    env['PATH'] = PATH
    env['HARBOR_ACCESS_ENFORCE'] = '1'   # an agent's call: the shell agent refuses --operator, enforces api first and headless
    if not env.get('CLAUDE_CODE_SESSION_ID'):
        env['HARBOR_ACCESS_BROWSER_SESSION'] = 'mcp-%d' % os.getppid()
    return env

def call(name, arguments):
    verb = TOOLS.get(name)
    if verb is None: return 'unknown tool: %s' % name, True
    if not isinstance(arguments, dict): return 'arguments must be an object', True
    args = arguments.get('args', [])
    if not isinstance(args, list) or not all(isinstance(a, str) for a in args): return 'args must be a list of strings', True
    env = session_env()
    # A key's test starts one of the tools installed beside this file (secret, a pack's own): last, so no name shadows the
    # system's, and never ~/.local/bin, whose links lead into a checkout a session can edit (harbor#1969).
    if verb == 'intake': env['PATH'] = PATH + ':' + HERE
    if verb == 'confirm-click':
        if not ask_rule_present():
            return ('  FAIL: confirm_click refused: settings.json has no permissions.allow or permissions.ask rule for %s, so no decision about it is on record\n'
                    '  fix: operator: sh bin/admission-deny.sh --apply --live (it adds the allow rule, D-97), then restart the session' % CONFIRM_TOOL), True
        refs = [a for a in args if a and not a.startswith('-')]
        if not refs: return 'confirm_click takes a snapshot ref', True
        env['HARBOR_ACCESS_BROWSER_CONFIRM'] = refs[0]   # the CLI checks it names this target
        verb = 'click'
    lane = arguments.get('lane')
    if lane is not None:
        if not isinstance(lane, str): return 'lane must be a string', True
        env['HARBOR_ACCESS_BROWSER_LANE'] = lane   # access-browser-agent.sh validates it
    try:
        r = subprocess.run(['/bin/sh', AGENT, verb] + args, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                           text=True, timeout=LONG.get(verb, 180))
    except subprocess.TimeoutExpired:
        return 'harbor chrome %s did not finish within %d s' % (verb, LONG.get(verb, 180)), True
    except OSError as e:
        return 'harbor chrome could not start: %s' % e, True
    text = r.stdout
    if r.returncode != 0: text = (text + ('\n' if text else '') + r.stderr).strip() or 'exit %d' % r.returncode
    return text[:OUT_MAX], r.returncode != 0

def handle(msg):
    mid, method, params = msg.get('id'), msg.get('method'), msg.get('params') or {}
    if mid is None: return None   # a notification: initialized, cancelled
    if not isinstance(method, str): return {'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32600, 'message': 'invalid request'}}
    if not isinstance(params, dict): return {'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32602, 'message': 'params must be an object'}}
    if method == 'initialize':
        want = params.get('protocolVersion')
        result = {'protocolVersion': want if want in PROTOCOLS else PROTOCOLS[0], 'capabilities': {'tools': {}},
                  'serverInfo': {'name': 'harbor_chrome', 'version': '1'}}
    elif method == 'ping': result = {}
    elif method == 'tools/list':
        result = {'tools': [{'name': tool_name(v), 'description': 'harbor chrome %s: %s' % (v, d), 'inputSchema': SCHEMA}
                            for v, d in VERBS.items()]}
    elif method == 'tools/call':
        name = params.get('name')
        if not isinstance(name, str): return {'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32602, 'message': 'name must be a string'}}
        text, err = call(name, params.get('arguments') or {})
        result = {'content': [{'type': 'text', 'text': text}], 'isError': err}
    else:
        return {'jsonrpc': '2.0', 'id': mid, 'error': {'code': -32601, 'message': 'method not found: %s' % method}}
    return {'jsonrpc': '2.0', 'id': mid, 'result': result}

def fallback(why):   # one line, on stderr: stdout is the protocol
    print('harbor_chrome: serving from the python loop: %s' % why, file=sys.stderr, flush=True)

def exec_bun():   # the session server, in place of this process; returns only when it cannot
    ts = os.path.join(HERE, 'access-chrome-mcp.ts')
    bun = shutil.which('bun', path=PATH + ':' + os.path.expanduser('~/.bun/bin'))
    if bun is None: return fallback('bun was not found')
    if not os.path.isfile(ts): return fallback('access-chrome-mcp.ts is missing beside this file')
    # bun runs a bunfig.toml preload and loads .env from its working directory, which a confined session can write (harbor#1895)
    was = None
    try:
        was = os.getcwd()
        os.chdir('/')
        os.execve(bun, [bun, '--config=/dev/null', '--no-env-file', ts], session_env())
    except OSError as e:
        if was: os.chdir(was)
        fallback('bun did not start (%s)' % e.strerror)

def main():
    exec_bun()
    for line in sys.stdin:
        line = line.strip()
        if not line: continue
        try: msg = json.loads(line)
        except ValueError:
            out = {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32700, 'message': 'parse error'}}
        else:
            try:
                out = handle(msg) if isinstance(msg, dict) else {'jsonrpc': '2.0', 'id': None, 'error': {'code': -32600, 'message': 'invalid request'}}
            except Exception as e:   # one bad request must not end the session's browser tools
                out = {'jsonrpc': '2.0', 'id': msg.get('id') if isinstance(msg, dict) else None,
                       'error': {'code': -32603, 'message': 'internal error: %s' % type(e).__name__}}
        if out is not None:
            sys.stdout.write(json.dumps(out) + '\n'); sys.stdout.flush()

if __name__ == '__main__':
    main()
