#!/usr/bin/env python3
# eval-guard-sample.py (harbor#1851) — how often is each blocking rule wrong? The worker of bin/eval-guard-sample.sh; run that.
# INTERPRETER EXCEPTION: python3, for seeded sampling and the Wilson interval over JSON transcripts; standard library only.
"""

Blocks come from the transcripts (a refused tool call is a tool_result error naming its rule), keyed by tool-use id. The
labels file holds verdicts by id, never command text: `block <id> <verdict> <rule> <class> <date> <note>` (tab-separated).
verdict: queued | false-positive | correct-block | unclear. eval-replay reads only `rule` and `record` rows and skips these.
"""
import argparse
import concurrent.futures
import datetime
import json
import math
import os
import random
import re
import subprocess
import sys
import time

# The refusal shapes a transcript carries: the floor, the admission control, an injected context rule, and the ask guard (which names the
# ask rule it matched, not one id, so every such denial is `ask-rule`).
RULE_RX = re.compile(r"HELM FLOOR \[(\w+):([\w-]+)\]|control:admission\.([\w-]+)|\[context:([\w-]+)\]|(ask rule `|agent edits of this file)")
PREFILTER = ["HELM FLOOR [", "control:admission.", "[context:", "ask rule `", "agent edits of this file"]
# Files a rule's logic or its fixtures live in; the last commit touching a line that names the rule is its change date.
RULE_PATHS = ["bin", "hooks", "context-rules", "fixtures/injection-rule"]
VERDICTS = {"queued", "false-positive", "correct-block", "unclear"}


# What could not be read, by kind: a report built on part of the transcripts must say so (a silent gap reads as a complete count).
UNREAD = {"directories": 0, "files": 0, "grep batches": 0}


def die(msg, fix, code=2):
    print(f"[check:eval.guard-sample] FAIL: {msg}\n  fix: {fix}", file=sys.stderr)
    sys.exit(code)


def day(ts):
    return (ts or "")[:10]


def wilson(k, n, z=1.96):
    if n == 0:
        return None
    p = k / n
    d = 1 + z * z / n
    c = (p + z * z / (2 * n)) / d
    h = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / d
    return max(0.0, c - h), min(1.0, c + h)


def transcripts(root, days, now):
    out = []
    def bad(e):
        UNREAD["directories"] += 1

    for dp, _, fs in os.walk(root, onerror=bad):
        for fn in fs:
            if fn.endswith(".jsonl"):
                p = os.path.join(dp, fn)
                try:
                    if now - os.stat(p).st_mtime <= days * 86400:
                        out.append(p)
                except OSError:
                    UNREAD["files"] += 1
    return out


def prefilter(files):
    """Files holding a refusal marker. Fixed-string grep over batches, in parallel: parsing 9 GB of JSON would not finish."""
    args = [a for m in PREFILTER for a in ("-e", m)]
    env = dict(os.environ, LC_ALL="C")

    def run(batch):
        try:
            r = subprocess.run(["grep", "-lF", *args, *batch], capture_output=True, text=True, env=env)
        except OSError:
            UNREAD["grep batches"] += 1
            return []
        if r.returncode > 1:  # 1 is "no match"; 2 is an error (some file unreadable, or grep itself failed)
            UNREAD["grep batches"] += 1
        return [x for x in r.stdout.split("\n") if x]

    batches = [files[i:i + 40] for i in range(0, len(files), 40)]
    hits = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as ex:
        for h in ex.map(run, batches):
            hits += h
    return sorted(hits)


def text_of(content):
    if isinstance(content, list):
        return " ".join(x.get("text", "") for x in content if isinstance(x, dict))
    return content if isinstance(content, str) else ""


def scan(files, cutoff):
    """-> {tool_use_id: {id, ts, rule, file}} for every refused call newer than the cutoff day."""
    blocks = {}
    for f in files:
        try:
            fh = open(f, errors="replace")
        except OSError:
            UNREAD["files"] += 1
            continue
        with fh:
            for line in fh:
                if '"tool_result"' not in line or not any(m in line for m in PREFILTER):
                    continue
                try:
                    j = json.loads(line)
                except ValueError:
                    continue
                c = (j.get("message") or {}).get("content")
                if j.get("type") != "user" or not isinstance(c, list):
                    continue
                ts = j.get("timestamp", "")
                if day(ts) < cutoff:
                    continue
                for b in c:
                    if b.get("type") != "tool_result" or not b.get("is_error") or not b.get("tool_use_id"):
                        continue
                    s = text_of(b.get("content"))
                    if not s.lstrip().startswith("PreToolUse"):
                        continue
                    m = RULE_RX.search(s)
                    if m:
                        rule = m.group(2) or m.group(3) or m.group(4) or "ask-rule"
                        blocks.setdefault(b["tool_use_id"], dict(id=b["tool_use_id"], ts=ts, rule=rule, file=f, why=clip(s[m.start():m.start() + 700], 700)))
    return blocks


def commands(picked):
    """-> {id: (tool, input)} for the sampled ids only; text stays in memory and goes to the reader's terminal."""
    want = {}
    for b in picked:
        want.setdefault(b["file"], set()).add(b["id"])
    out = {}
    for f, ids in want.items():
        try:
            fh = open(f, errors="replace")
        except OSError:
            UNREAD["files"] += 1
            continue
        with fh:
            for line in fh:
                if '"tool_use"' not in line:
                    continue
                try:
                    j = json.loads(line)
                except ValueError:
                    continue
                c = (j.get("message") or {}).get("content")
                if j.get("type") != "assistant" or not isinstance(c, list):
                    continue
                for b in c:
                    if b.get("type") == "tool_use" and b.get("id") in ids:
                        out[b["id"]] = (b.get("name", "?"), b.get("input"))
    return out


def read_labels(path):
    rows = {}
    try:
        fh = open(path)
    except OSError:
        return rows
    with fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            f = line.split("\t")
            if len(f) >= 3 and f[0] == "block":
                f += [""] * (7 - len(f))
                if f[2] in VERDICTS:
                    rows[f[1]] = dict(id=f[1], verdict=f[2], rule=f[3], cls=f[4], date=f[5], note=f[6])
    return rows


def changed_dates(path, repo, rules):
    """rule -> YYYY-MM-DD of the last change. A file (rule TAB date) wins; else git: the last commit with a diff line naming the rule."""
    out = {}
    if path:
        with open(path) as fh:
            for line in fh:
                f = line.rstrip("\n").split("\t")
                if len(f) >= 2 and not line.startswith("#"):
                    out[f[0]] = f[1]
        return out
    for r in rules:
        try:
            p = subprocess.run(["git", "-C", repo, "log", "-1", "--format=%cs", "-G", re.escape(r), "--", *RULE_PATHS],
                               capture_output=True, text=True, timeout=60)
        except (OSError, subprocess.SubprocessError):
            out[r] = "unknown"
            continue
        if p.returncode != 0:
            out[r] = "unknown"  # git could not answer: that is not "never changed"
        elif p.stdout.strip():
            out[r] = p.stdout.strip()
    bad = sorted(r for r, d in out.items() if d == "unknown")
    if bad:
        print(f"[check:eval.guard-sample] WARN: git could not give the last change date of {', '.join(bad)} (repo {repo}); "
              "all their blocks are counted as since the change", file=sys.stderr)
    return out


def clip(v, n):
    s = v if isinstance(v, str) else json.dumps(v, ensure_ascii=False)
    s = " ".join(s.split())
    return s if len(s) <= n else s[:n] + "…"


def main():
    ap = argparse.ArgumentParser(prog="eval-guard-sample")
    mode = ap.add_mutually_exclusive_group(required=True)
    mode.add_argument("--queue", action="store_true")
    mode.add_argument("--report", action="store_true")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--per-rule", type=int, default=20)
    ap.add_argument("--days", type=int, default=30)
    ap.add_argument("--rule", action="append", default=[])
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--include-old", action="store_true", help="queue blocks from before the rule's last change too")
    ap.add_argument("--width", type=int, default=500)
    ap.add_argument("--labels")
    ap.add_argument("--projects")
    ap.add_argument("--changes")
    ap.add_argument("--repo")
    a = ap.parse_args()
    cfg = os.environ.get("CLAUDE_CONFIG_DIR") or os.path.expanduser("~/.claude")
    labels_path = a.labels or os.path.join(cfg, ".helm-replay", "labels.tsv")
    projects = a.projects or os.path.join(cfg, "projects")
    repo = a.repo or os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    if not os.path.isdir(projects):
        die(f"no transcript directory at {projects}", "pass --projects <dir>")
    now = float(os.environ.get("HARBOR_TEST_NOW") or time.time())
    cutoff = day(datetime.datetime.fromtimestamp(now - a.days * 86400, datetime.timezone.utc).isoformat())
    found = transcripts(projects, a.days, now)
    if not found and not any(UNREAD.values()):
        die(f"no transcripts under {projects} in the last {a.days} days", "pass --projects <dir> or a larger --days")
    files = prefilter(found)
    blocks = scan(files, cutoff)
    if a.rule:
        blocks = {k: v for k, v in blocks.items() if v["rule"] in a.rule}
    labels = read_labels(labels_path)
    rules = sorted({b["rule"] for b in blocks.values()})
    gaps = ", ".join(f"{n} {k}" for k, n in UNREAD.items() if n)
    if gaps:
        print(f"[check:eval.guard-sample] WARN: not read: {gaps}; the counts below are incomplete", file=sys.stderr)
    print(f"[check:eval.guard-sample] {len(blocks)} blocks over {len(rules)} rules in {len(files)} transcripts, last {a.days} days", file=sys.stderr)

    changes = changed_dates(a.changes, repo, rules)
    if a.queue:
        queue = []
        for r in rules:
            # A block from before the rule's last change says nothing about the rule as it is now: not queued unless asked.
            cd = "" if changes.get(r) == "unknown" else changes.get(r, "")
            fresh = lambda b: a.include_old or not cd or day(b["ts"]) >= cd
            pool = sorted((b for b in blocks.values() if b["rule"] == r and b["id"] not in labels and fresh(b)), key=lambda b: b["id"])
            random.Random(f"{a.seed}:{r}").shuffle(pool)
            queue += pool[:a.per_rule]
        cmds = commands(queue)
        if UNREAD["files"] > 0 and not gaps:
            print(f"[check:eval.guard-sample] WARN: not read: {UNREAD['files']} files while fetching commands", file=sys.stderr)
        for b in queue:
            tool, inp = cmds.get(b["id"], ("?", None))
            body = inp.get("command") if isinstance(inp, dict) and isinstance(inp.get("command"), str) else inp
            print(f"{b['rule']}\t{b['id']}\t{day(b['ts'])}\t{tool}\t{clip(body, a.width)}\t{b['why']}")
        if a.apply and queue:
            os.makedirs(os.path.dirname(labels_path), exist_ok=True)
            with open(labels_path, "a") as fh:
                for b in queue:
                    fh.write(f"block\t{b['id']}\tqueued\t{b['rule']}\t-\t{day(b['ts'])}\t\n")
            print(f"[check:eval.guard-sample] {len(queue)} queued rows appended to {labels_path}", file=sys.stderr)
        return 0

    judged = {k: v for k, v in labels.items() if v["verdict"] != "queued" and (not a.rule or v["rule"] in a.rule)}
    print("rule\tblocks\tchanged\twrong\tjudged\tshare\tinterval95\tunclear\tunreviewed\told_wrong\told_judged")
    stat = []
    for r in sorted(set(rules) | {v["rule"] for v in judged.values()}):
        shown = changes.get(r, "") or "-"
        ch = "" if shown == "unknown" else shown
        pop = [b for b in blocks.values() if b["rule"] == r]
        old = lambda d: bool(ch) and bool(d) and d < ch
        unrev = [b for b in pop if b["id"] not in judged and not old(day(b["ts"]))]
        mine = [v for v in judged.values() if v["rule"] == r]
        new = [v for v in mine if not old(v["date"])]
        prior = [v for v in mine if old(v["date"])]
        k = sum(v["verdict"] == "false-positive" for v in new)
        n = k + sum(v["verdict"] == "correct-block" for v in new)
        ok = sum(v["verdict"] == "false-positive" for v in prior)
        on = ok + sum(v["verdict"] == "correct-block" for v in prior)
        w = wilson(k, n)
        share = f"{100 * k / n:.0f}%" if n else "n/a"
        iv = f"{100 * w[0]:.0f}-{100 * w[1]:.0f}%" if w else "n/a"
        unclear = sum(v["verdict"] == "unclear" for v in new)
        stat.append((len(pop), f"{r}\t{len(pop)}\t{shown}\t{k}\t{n}\t{share}\t{iv}\t{unclear}\t{len(unrev)}\t{ok}\t{on}"))
    for _, row in sorted(stat, key=lambda s: -s[0]):
        print(row)
    print("[check:eval.guard-sample] share = wrong / (wrong + correct) among blocks judged since the rule last changed; interval is Wilson 95% and "
          "assumes the judged blocks are a random draw; unreviewed counts blocks since the change nobody judged; old_* are judged blocks from before the change, kept apart.",
          file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main())
