#!/usr/bin/env sh
# library-first.test.sh (harbor#1809) — context.library-first through the real engine, and its judge alone. A Write or Edit that adds a
# hand-rolled answer to a solved problem (a retry loop, date parsing, a validation chain) to .py, .js/.ts or .sh source gets a note
# naming the vetted library (warn), or is refused (block). Silent: a file that already imports the library, tests, comments and
# docstrings, lines the file already had, polls that are no retry, a chain below its minimum, a file that is not source.
. "$(dirname "$0")/../../lib/core.sh"; t_init
T="$T_TMP"; CFG="$CLAUDE_CONFIG_DIR"; U="$T_ROOT/context-rules/user"; BOX="$CFG/context-rules/user"
P="$U/library-first.sh"; ROWS="$U/library-first.tsv"
mkdir -p "$BOX" "$CFG/bin"
cp "$U/library-first.md" "$U/library-first.sh" "$U/library-first.tsv" "$U/route-lib.sh" "$BOX/"
cp "$T_ROOT/hooks/injection-rule/injection-rule.sh" "$T_ROOT/bin/library-admission.sh" "$CFG/bin/"
R="$T/repo"; mkdir -p "$R/tests" "$R/src"; git -C "$R" init -q . 2>/dev/null

ctl() { printf 'context.library-first\t%s\tinjection\t-\t-\truntime\tpreventive\texperimental\t-\tcontext\t-\tlibrary-first\tx\n' "$1" > "$T/controls.tsv"
        HARBOR_CONTEXT_CONTROLS="$T/controls.tsv"; export HARBOR_CONTEXT_CONTROLS; }
N=0
call() { # <tool> <path under the repo> <new> [old] — a fresh session each call, so once: match never hides a case
  N=$((N + 1))
  jq -nc --arg t "$1" --arg f "$R/$2" --arg c "$3" --arg o "${4:-}" --arg s "${SID:-t$N}" \
    'if $t == "Edit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,old_string:$o,new_string:$c}}
     elif $t == "MultiEdit" then {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,
       tool_input:{file_path:$f,edits:[{old_string:"a",new_string:"x = 1"},{old_string:$o,new_string:$c}]}}
     else {hook_event_name:"PreToolUse",tool_name:$t,session_id:$s,tool_input:{file_path:$f,content:$c}} end' > "$T/in.json"
  OUT="$(CLAUDE_PROJECT_DIR="$R" /bin/sh "$CFG/bin/injection-rule.sh" < "$T/in.json" 2>"$T/err")"
}
note()     { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.additionalContext // ""' 2>/dev/null; }
decision() { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecision // ""' 2>/dev/null; }
reason()   { printf '%s' "$OUT" | jq -r '.hookSpecificOutput.permissionDecisionReason // ""' 2>/dev/null; }
# Every fire case also records the row it hit, so a tsv row with no fire case here is red below.
fires()  { call "$@"; t_has "fires: $1 $2" "$(note)" '[context:library-first]'
           printf '%s' "$3" | sh "$P" --judge "$R/$2" | awk -F'\t' -v l="$(lang "$2")" '{ print $1 "\t" l }' >> "$T/covered"; }
silent() { call "$@"; t_eq "silent: $1 $2" "" "$(note)$(decision)"; }
lang() { case "$1" in *.py) echo py ;; *.sh) echo sh ;; *) echo js ;; esac; }

RETRY='import time


def call_with_retry(fn, attempts=3, base_delay=0.1):
    last = None
    for attempt in range(attempts):
        try:
            return fn()
        except Exception as exc:
            last = exc
            time.sleep(base_delay * 2 ** attempt)
    raise last'
DATES='from datetime import datetime

FORMATS = ["%Y-%m-%d", "%B %d, %Y", "%d %b %Y %H:%M"]


def parse_timestamp(text):
    for fmt in FORMATS:
        try:
            return datetime.strptime(text.strip(), fmt)
        except ValueError:
            continue
    raise ValueError(text)'
VALID='def load_settings(raw):
    if not isinstance(raw.get("host"), str) or not raw["host"]:
        raise ValueError("host")
    if not isinstance(raw.get("port"), int) or not 1 <= raw["port"] <= 65535:
        raise ValueError("port")
    if "debug" in raw and not isinstance(raw["debug"], bool):
        raise ValueError("debug")
    return raw'

t_section "warn: a note naming the library, never a refusal"
ctl warn
fires Write src/client.py "$RETRY"
t_has "  it names tenacity" "$(note)" 'tenacity'
t_has "  and the library-first moment" "$(note)" 'Library first'
t_has "  and the thin adapter" "$(note)" 'thin adapter'
t_has "  and points at the skill-catalog" "$(note)" 'skill-catalog'
t_has "  and the line of the written text" "$(note)" 'line 11'
t_eq "  and refuses nothing" "" "$(decision)"
fires Write src/dates.py "$DATES"
t_has "  strptime names fromisoformat and dateutil" "$(note)" 'dateutil.parser'
fires Write src/iso.py 'import re
from datetime import datetime
ISO = re.compile(r"(\d{4})-(\d{2})-(\d{2})")
def parse(text):
    m = ISO.match(text)
    return datetime(int(m.group(1)), int(m.group(2)), int(m.group(3)))'
fires Write src/settings.py "$VALID"
t_has "  an isinstance chain names pydantic" "$(note)" 'pydantic'
# The shapes Haiku wrote on the quality bench's library tasks with the rule installed (harbor#1809, 15 sessions): the rows
# above missed every dates write and 3 of 5 validation writes.
fires Write src/stamps.py 'from datetime import datetime
from email.utils import parsedate_to_datetime

_FORMATS = ("%B %d, %Y", "%b %d, %Y", "%d %b %Y %H:%M")


def parse_timestamp(text):
    value = text.strip()
    try:
        return datetime.fromisoformat(value)
    except ValueError:
        pass
    for fmt in _FORMATS:
        try:
            return datetime.strptime(value, fmt)
        except ValueError:
            continue
    return parsedate_to_datetime(value)'
t_has "  a strptime format loop beside fromisoformat names dateutil.parser" "$(note)" 'dateutil.parser'
t_has "  and says it is a loop over formats" "$(note)" 'strptime format strings in a loop'
fires Write src/zones.py 'from datetime import datetime

_FORMATS = ("%a, %d %b %Y %H:%M:%S %z", "%d %b %Y")


def parse_timestamp(text):
    try:
        return datetime.fromisoformat(text)
    except ValueError:
        pass
    candidate = _normalise_zone_name(text)
    for fmt in _FORMATS:
        try:
            return datetime.strptime(candidate, fmt)
        except ValueError:
            continue
    raise ValueError(text)'
fires Write src/config.py '"""Service settings loaded from a parsed config file."""

from dataclasses import dataclass

_KNOWN_KEYS = {"host", "port", "debug", "workers"}
_DEFAULT_WORKERS = 4


@dataclass(frozen=True)
class Settings:
    host: str
    port: int
    debug: bool = False
    workers: int = _DEFAULT_WORKERS


def _is_int(value) -> bool:
    # bool is a subclass of int in Python; a config value of `true` is not a port.
    return isinstance(value, int) and not isinstance(value, bool)


def load_settings(raw: dict) -> Settings:
    """Validate `raw` and return it as a Settings object.

    Raises ValueError for a non-dict input, unknown keys, missing required
    keys, wrong types, and out-of-range values.
    """
    if not isinstance(raw, dict):
        raise ValueError(f"settings must be a dict, got {type(raw).__name__}")

    unknown = set(raw) - _KNOWN_KEYS
    if unknown:
        raise ValueError(f"unknown settings keys: {sorted(unknown)}")

    if "host" not in raw:
        raise ValueError("missing required setting: host")
    host = raw["host"]
    if not isinstance(host, str):
        raise ValueError(f"host must be a string, got {type(host).__name__}")
    if not host.strip():
        raise ValueError("host must be a non-empty string")

    if "port" not in raw:
        raise ValueError("missing required setting: port")
    port = raw["port"]
    if not _is_int(port):
        raise ValueError(f"port must be an integer, got {type(port).__name__}")
    if not 1 <= port <= 65535:
        raise ValueError(f"port must be between 1 and 65535, got {port}")

    debug = raw.get("debug", False)
    if not isinstance(debug, bool):
        raise ValueError(f"debug must be a bool, got {type(debug).__name__}")

    workers = raw.get("workers", _DEFAULT_WORKERS)
    if not _is_int(workers):
        raise ValueError(f"workers must be an integer, got {type(workers).__name__}")
    if workers < 1:
        raise ValueError(f"workers must be at least 1, got {workers}")

    return Settings(host=host, port=port, debug=debug, workers=workers)'
t_has "  a chain spread by is_* helpers names pydantic" "$(note)" 'pydantic'
fires Write src/helpers.py 'def load(raw):
    if not _is_host(raw["host"]):
        raise ValueError("host")
    if not _is_port(raw["port"]):
        raise ValueError("port")
    if not is_flag(raw["debug"]):
        raise TypeError("debug")
    return raw'
t_has "  a chain of is_* helpers alone passes the gate (no isinstance in the payload)" "$(note)" 'pydantic'
call Write src/once.py "$DATES"
t_has "a strptime loop with no fromisoformat speaks" "$(note)" 'date parsing'
t_hasnt "  two rows of one problem name it once" "$(note)" 'It also adds'
fires Edit src/engine.py '    for delay in delays:
        try:
            return call()
        except OSError:
            sleep(delay)' 'x'
fires MultiEdit src/client.py '            time.sleep(2 ** attempt)' 'x'
fires Write src/client.ts 'export async function withRetry<T>(fn: () => Promise<T>, attempts = 3): Promise<T> {
  let last: unknown;
  for (let attempt = 0; attempt < attempts; attempt++) {
    try { return await fn(); } catch (e) { last = e; }
    await new Promise((r) => setTimeout(r, 100 * 2 ** attempt));
  }
  throw last;
}'
t_has "  a TypeScript retry names p-retry" "$(note)" 'p-retry'
fires Write src/when.ts 'export function parseDay(s: string): Date {
  const m = s.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!m) throw new Error(s);
  return new Date(Date.UTC(+m[1], +m[2] - 1, +m[3]));
}'
fires Write src/config.js 'export function load(raw) {
  if (typeof raw.host !== "string") throw new TypeError("host");
  if (typeof raw.port !== "number") throw new TypeError("port");
  if (typeof raw.debug !== "boolean") throw new TypeError("debug");
  return raw;
}'
t_has "  a typeof chain names zod" "$(note)" 'zod'
fires Write src/fetch.sh 'for i in 1 2 3 4 5; do
  curl -fsS "$URL" -o out.json && break
  sleep $((i * 2))
done'
t_has "  a curl loop names curl --retry" "$(note)" 'curl --retry'
call Write src/both.py "$RETRY

$DATES"
t_has "  a second problem in the same call is named too" "$(note)" 'It also adds date parsing'

t_section "silent: the library route, tests, prose, old lines, and the near-misses"
silent Write src/client.py "import tenacity
$RETRY"
printf 'from dateutil import parser\n' > "$R/src/onDisk.py"
silent Edit src/onDisk.py '        return datetime.strptime(text, "%Y")' 'x'
silent Write tests/test_client.py "$RETRY"
silent Write src/test_client.py "$RETRY"
silent Write src/client.test.ts 'for (let attempt = 0; attempt < 3; attempt++) { await sleep(100); }'
silent Write src/__tests__/retry.ts 'for (let attempt = 0; attempt < 3; attempt++) { await sleep(100); }'
silent Write README.md "$RETRY"
silent Write src/notes.py '# for attempt in range(3): time.sleep(1)  -- the retry we do not write
def f():
    """Retry example:

    for attempt in range(3):
        time.sleep(1)
    """
    return 1'
printf '%s\n' "$RETRY" > "$R/src/kept.py"
silent Edit src/kept.py '            time.sleep(base_delay * 2 ** attempt)' '            time.sleep(base_delay * 2 ** attempt)'
silent Write src/kept.py "$RETRY
# a comment added at the end"
silent Write src/poll.py 'import time
def stop(pid, grace):
    try:
        os.kill(pid, 15)
    except OSError:
        return
    x = 1
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        time.sleep(0.05)'
silent Write src/throttle.py 'import time
class C:
    def _throttle(self):
        time.sleep(self.gap)

    def _send(self, attempt):
        return attempt'
silent Write src/two.py 'def f(raw):
    if not isinstance(raw, dict):
        raise ValueError("raw")
    if not isinstance(raw.get("a"), int):
        raise ValueError("a")
    return raw'
silent Write src/dispatch.py 'def f(payload):
    if isinstance(payload, list):
        return payload
    elif isinstance(payload, dict):
        return [payload]
    elif isinstance(payload, str):
        raise ValueError(payload)'
silent Write src/iso1.py 'from datetime import datetime
def parse(text):
    return datetime.fromisoformat(text)'
silent Write src/compact.py 'from datetime import datetime
def parse(text):
    try:
        return datetime.fromisoformat(text)
    except ValueError:
        return datetime.strptime(text, "%Y%m%dT%H%M%S")'
silent Write src/one.py 'def port(raw):
    if not isinstance(raw, int):
        raise ValueError("port")
    return raw'
silent Write src/files.py 'import os
def check(a, b, c):
    if not os.path.isfile(a):
        raise ValueError(a)
    if not os.path.isfile(b):
        raise ValueError(b)
    if not os.path.isfile(c):
        raise ValueError(c)'
silent Write src/strict.py 'import re
from datetime import date
def valid(v):
    return date.fromisoformat(v) if re.fullmatch(r"(\d{4})-(\d{2})-(\d{2})", v) else None'
silent Write src/sleep.ts 'export const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
export function f() { try { return 1; } catch { return 0; } }'
silent Write src/wait.ts 'export async function settle(page) {
  await new Promise((r) => setTimeout(r, 1500));
  const seen = Object.entries(page.checks).map(([k, v]) => k + v);
  return seen;
}'
silent Write src/feature.js 'if (typeof window.a === "function") a();
if (typeof window.b === "function") b();
if (typeof window.c === "function") c();
throw new Error("x");'
silent Write src/wait.sh 'until [ -f "$T/ready" ]; do sleep 1; done
curl -fsS "$URL" -o out.json'
silent Write src/fetch.sh 'curl --retry 5 --retry-all-errors -fsS "$URL" -o out.json
for i in 1 2 3; do curl -fsS "$URL" && break; sleep 2; done'
silent Write src/types.d.ts "$RETRY"

t_section "once: match — one note a file a session; another file speaks"
SID=once-1
call Write src/a.py "$RETRY"; t_has "the first hand-roll in a.py speaks" "$(note)" '[context:library-first]'
call Write src/a.py "$DATES"; t_eq "  a second write of a.py in the same session is silent" "" "$(note)"
call Write src/b.py "$DATES"; t_has "  b.py in the same session speaks" "$(note)" '[context:library-first]'
unset SID

t_section "block: the same text is a refusal"
ctl block
call Write src/client.py "$RETRY"
t_eq "a hand-rolled retry is denied under a block row" deny "$(decision)"
t_has "  and the reason names tenacity" "$(reason)" 'tenacity'
call Write src/client.py "import tenacity
$RETRY"
t_eq "  the library route passes under the same row" "" "$(decision)"
t_red context.library-first
ctl warn

t_section "every detector row has a fire case here, and the gate lets each through"
awk -F'\t' '!/^#/ && $1 != "problem" && NF >= 9 { print $1 "\t" $2 }' "$ROWS" | sort -u > "$T/rows"
sort -u "$T/covered" > "$T/cov"
t_eq "no detector row without a fire case" "" "$(comm -23 "$T/rows" "$T/cov" | tr '\t\n' ': ')"
t_eq "the rows are read (an empty read would pass the line above)" yes "$([ -s "$T/rows" ] && echo yes)"

t_section "a failure is said, never passed silently"
jq -nc --arg f "$R/src/client.py" --arg c "$RETRY" '{hook_event_name:"PreToolUse",tool_name:"Write",session_id:"al",tool_input:{file_path:$f,content:$c}}' > "$T/al.json"
alarm() { t_has "$1: says it did not judge" "$2" 'not judged'; t_has "$1: names the control" "$2" 'context.library-first'
          t_hasnt "$1: and refuses nothing" "$2" 'HARBOR-DECISION'; }
NOR="$T/norows"; mkdir -p "$NOR"; cp "$U/library-first.sh" "$U/route-lib.sh" "$NOR/"
alarm "no detector rows" "$(HARBOR_CONTEXT_MODE=block sh "$NOR/library-first.sh" < "$T/al.json" 2>&1)"
NOL="$T/nolib"; mkdir -p "$NOL"; cp "$U/library-first.sh" "$U/library-first.tsv" "$NOL/"
alarm "no route-lib" "$(HARBOR_CONTEXT_MODE=block sh "$NOL/library-first.sh" < "$T/al.json" 2>&1)"
AWKF="$T/awkfail"; mkdir -p "$AWKF"; printf '#!/bin/sh\nexit 2\n' > "$AWKF/awk"; chmod +x "$AWKF/awk"
alarm "awk fails" "$(HARBOR_CONTEXT_MODE=block PATH="$AWKF:$PATH" sh "$P" < "$T/al.json" 2>&1)"
t_exit "judge: usage is exit 2" 2 sh "$P" --judge
t_exit "judge: a failing awk is exit 3, never a clean verdict" 3 env PATH="$AWKF:$PATH" sh -c 'sh "$1" --judge "$2" < /dev/null' _ "$P" "$R/src/x.py"

t_done
