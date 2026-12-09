#!/usr/bin/env sh
# eval-hook-latency (harbor#1290, #1706) — how long a hook takes, measured the way the harness runs it: the
# wired command under /bin/sh -c with the event's JSON on stdin. A hook past its timeout is skipped (fail-open),
# or with onFailure block it blocks the call, so latency is a failure path of every guard.
#
#   sh bin/eval-hook-latency.sh hooks [--runs N] [--dir CFG] [--registry F] [--derive] [--samples F]   every wired hook vs its budget
#   sh bin/eval-hook-latency.sh hook-stats [--registry F] [--derive] < samples             the verdict on saved samples
#   sh bin/eval-hook-latency.sh run  [--runs N] [--tree DIR] [--budget-ms MS]   the destroy snapshot's added cost
#   sh bin/eval-hook-latency.sh stats [--budget-ms MS] < "<arm> <ms>" lines     summarise saved samples
#
# `hooks` installs every installer into a temp config dir (or reads --dir), times each wired command N times
# (default 5) on a fixture project after one warm-up, and holds each to its row in contracts/hook-latency.tsv
# [check:eval.hook-latency]. --derive prints the rows instead; --samples FILE keeps the raw samples.
# `run` clones this checkout (or takes --tree), dirties it, then alternates two arms on the same tree: ON,
# and OFF, which is the shipped switch <git dir>/harbor-snapshot-off. Added latency = p50(ON) - p50(OFF).
# Exit 1: over budget. Exit 2: could not measure.
set -u
DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
GUARD="$DIR/admission-destroy.sh"
. "$DIR/library-log.sh"
log_init eval-hook-latency

usage() { sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; }
die() { # <message> [fix]
  log_fail "$1"; log_fix "${2:-sh bin/eval-hook-latency.sh --help}"; log_end >/dev/null; exit 2
}

# stats: stdin "<arm> <ms>" -> a note per arm, then the added-latency verdict; returns 1 over budget.
stats() { # <budget-ms>
  _sd="$(mktemp -d "${TMPDIR:-/tmp}/eval-hook-latency.XXXXXX")" || die "no temp dir"
  sort -k1,1 -k2,2n | awk -v budget="$1" '
    function pick(arr, n, q,   i) { i = int(q * (n - 1) + 0.5) + 1; return arr[i] }
    { n[$1]++; v[$1, n[$1]] = $2 }
    END {
      for (a in n) {
        for (i = 1; i <= n[a]; i++) s[i] = v[a, i]
        p50[a] = pick(s, n[a], 0.5); p95[a] = pick(s, n[a], 0.95)
        printf "ARM\t%-4s n=%d  min=%.1f  p50=%.1f  p95=%.1f  max=%.1f ms\n", a, n[a], s[1], p50[a], p95[a], s[n[a]]
      }
      if (!("on" in n) || !("off" in n)) { print "NOARM"; exit }
      d = p50["on"] - p50["off"]
      printf "VERDICT\tadded p50 = %.1f ms (on - off), budget < %s ms: %s\n", d, budget, (d < budget + 0) ? "WITHIN" : "OVER"
    }' > "$_sd/out"
  grep -q '^NOARM' "$_sd/out" && { rm -rf "$_sd"; die "stats needs both an on and an off arm"; }
  log_head "stats"
  while IFS="$(printf '\t')" read -r _k _m; do
    case "$_k" in
      ARM) log_note "$_m" ;;
      VERDICT) case "$_m" in
        *WITHIN) log_ok "$_m" ;;
        *) log_fail "$_m"
           log_fix "see harbor#1290: the snapshot's cost is process spawns plus add -A; shave them in admission-destroy.sh (a human-gated change), or re-run on a quiet box" ;;
      esac ;;
    esac
  done < "$_sd/out"
  rm -rf "$_sd"
  log_end
}

run() { # <runs> <tree|-> <budget-ms>
  command -v perl >/dev/null 2>&1 || die "perl is the clock (Time::HiRes); none on PATH" "install perl"
  command -v jq >/dev/null 2>&1 || die "jq is needed to build the hook payload" "$(pkg_hint jq)"
  _w="$(mktemp -d "${TMPDIR:-/tmp}/eval-hook-latency.XXXXXX")" || die "no temp dir"
  trap 'chmod -R u+w "$_w" 2>/dev/null; rm -rf "$_w"' EXIT
  trap 'exit 130' INT TERM HUP
  # The hook writes its decision log under HOME/CLAUDE_CONFIG_DIR: keep the real ones out of the benchmark.
  mkdir -p "$_w/home" "$_w/cfg"
  if [ "$2" = - ]; then
    git clone -q --local "$DIR/.." "$_w/tree" 2>/dev/null || die "could not clone $DIR/.."
    T="$_w/tree"
  else
    T="$2"
  fi
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  _gd="$(git -C "$T" rev-parse --absolute-git-dir 2>/dev/null)" || die "$T is not a git worktree" "pass --tree <a git worktree>"
  _tracked="$(git -C "$T" ls-files | head -n 1)"
  [ -n "$_tracked" ] || die "$T has no tracked file to discard" "pass --tree <a git worktree with files>"
  # The tree a discard would find: tracked edits, a staged edit and untracked files.
  if [ "$2" = - ]; then
    git -C "$T" ls-files | head -n 3 | while IFS= read -r _f; do printf '\nbench edit\n' >> "$T/$_f"; done
    git -C "$T" add -- "$(git -C "$T" ls-files | sed -n 2p)"
    printf 'bench untracked\n' > "$T/bench-untracked-1.txt"; printf 'bench untracked\n' > "$T/bench-untracked-2.txt"
  fi
  _files="$(git -C "$T" ls-files | wc -l | tr -d ' ')"
  jq -n --arg c "git checkout -- $_tracked" --arg d "$T" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' > "$_w/payload"
  _off="$_gd/harbor-snapshot-off"; rm -f "$_off"

  # one timed hook run -> milliseconds on stdout. The clock starts after perl is up and stops at waitpid.
  _time1() {
    HOME="$_w/home" CLAUDE_CONFIG_DIR="$_w/cfg" perl -MTime::HiRes=time -e '
      my ($g, $in) = @ARGV; my $t0 = time; my $pid = fork();
      if (!$pid) { open(STDIN, "<", $in) or exit 126; open(STDOUT, ">", "/dev/null"); open(STDERR, ">", "/dev/null"); exec("/bin/sh", $g); exit 127 }
      waitpid($pid, 0); printf "%.1f\n", (time - $t0) * 1000' "$GUARD" "$_w/payload"
  }
  _snaps() { git -C "$T" for-each-ref refs/snapshots/ | wc -l | tr -d ' '; }
  _clear() { git -C "$T" for-each-ref --format='delete %(refname)' refs/snapshots/ | git -C "$T" update-ref --stdin; }

  # A benchmark of a step that did not run measures nothing: each arm must do what its name says.
  _clear; _time1 >/dev/null
  [ "$(_snaps)" = 1 ] || die "the ON arm took $(_snaps) snapshots, expected 1: the tree is clean or the hook did not reach the snapshot" \
    "pass --tree <a worktree with uncommitted changes>"
  _clear; : > "$_off"; _time1 >/dev/null
  [ "$(_snaps)" = 0 ] || die "the OFF arm still took a snapshot: the harbor-snapshot-off switch no longer works" \
    "check _snap_take in bin/admission-destroy.sh (harbor#1290)"
  rm -f "$_off"; _clear

  log_head "run"
  log_note "tree: $_files files, $(git -C "$T" status --porcelain | wc -l | tr -d ' ') uncommitted; load: $(uptime | sed 's/.*load averages*: //')"
  _i=0
  : > "$_w/samples"
  while [ "$_i" -lt "$1" ]; do
    _clear; printf 'on %s\n' "$(_time1)" >> "$_w/samples"
    _clear; : > "$_off"; printf 'off %s\n' "$(_time1)" >> "$_w/samples"; rm -f "$_off"
    _i=$((_i + 1))
  done
  _clear
  stats "$3" < "$_w/samples"
}

# ── hooks: every hook the installers wire, timed as the harness runs it, against contracts/hook-latency.tsv ──
# The wiring is read from a settings.json the installers wrote into a temp config dir (tests/admission/baseline
# B9c's install), never from the box's own: the real hooks would write the real logs.
_install() { # <cfg> -> the four installers' wiring in <cfg>/settings.json
  mkdir -p "$_w/pi/templates/base/dot_agents/hooks"
  printf '{"permissions":{"allow":[],"deny":[]}}\n' > "$1/settings.json"
  printf '%s\n' '# is_symlink (harbor#813 stub)' 'import json' \
    'print(json.dumps({"hookSpecificOutput": {"hookEventName": "PreToolUse", "permissionDecision": "ask"}}))' \
    > "$_w/pi/templates/base/dot_agents/hooks/prod_guard.py"
  # The installers B9c runs, in its order, each told its target twice (it refuses a differing CLAUDE_CONFIG_DIR).
  # HARBOR_ADMISSION_BINARY=0: the sh admission-bash guard, never the Go twin, whose wiring depends on a go toolchain
  # matching go.mod being on the runner; the sh guard is the fallback every box can run and the slower of the two.
  for _in in admission-install deploy-runtime-install context-injection-install prod-guard-install; do
    case "$_in" in admission-install) _ex="--with-b6 --with-stop-gate" ;; *) _ex= ;; esac
    # shellcheck disable=SC2086 # _ex is two flags or none
    CLAUDE_CONFIG_DIR="$1" HARBOR_ADMISSION_BINARY=0 PROJECT_INIT_SRC="$_w/pi" sh "$DIR/$_in.sh" --apply --dir "$1" $_ex \
      >> "$_w/install.log" 2>&1 || die "the sandbox install failed at $_in: $(tail -n 3 "$_w/install.log" | tr '\n' ' ')"
  done
}

# One row per binding: key (event TAB hook TAB tool) TAB timeout TAB command. `hook` is the command's words
# with paths cut to basenames; `tool` the one tool the payload names, picked from the matcher (Bash first).
_wired() { # <settings.json>
  jq -r '.hooks // {} | to_entries[] | .key as $e | .value[]? | (.matcher // "") as $m | .hooks[]?
    | select(.type == "command" and .async != true) | [$e, $m, ((.timeout // 600) | tostring), .command] | @tsv' "$1" \
  | awk -F'\t' 'BEGIN { OFS = "\t"; tools["PreToolUse"]; tools["PostToolUse"]; tools["PostToolUseFailure"]; tools["PermissionRequest"] }
    { n = split($4, w, " "); h = ""
      for (i = 1; i <= n; i++) { x = w[i]; gsub(/"/, "", x); if (i == 1 && x == "/bin/sh") continue
        sub(/.*\//, "", x); h = h (h == "" ? "" : " ") x }
      t = "-"
      if ($1 in tools) { k = split($2, alt, "|"); t = ""
        for (i = 1; i <= k; i++) if (alt[i] == "Bash") t = "Bash"
        for (i = 1; i <= k && t == ""; i++) if (alt[i] ~ /^[A-Za-z]+$/) t = alt[i]
        if (t == "") t = (alt[1] ~ /^mcp__/) ? "mcp__harbor__probe" : "Bash" }
      print $1, h, t, $3, $4 }' | awk -F'\t' '!s[$1 FS $2 FS $3]++'
}

# The payload a real session would send at <event> for <tool>, on the fixture project and transcript.
_payload() { # <event> <tool> <project> <transcript>
  jq -cn --arg e "$1" --arg t "$2" --arg c "$3" --arg x "$4" '
    ({Bash: {command: "git status", description: "status"}, Monitor: {command: "git status", description: "status"},
      Write: {file_path: ($c + "/notes.txt"), content: "hello\n"}, Read: {file_path: ($c + "/a.txt")},
      Edit: {file_path: ($c + "/a.txt"), old_string: "one", new_string: "two"},
      MultiEdit: {file_path: ($c + "/a.txt"), edits: [{old_string: "one", new_string: "two"}]},
      NotebookEdit: {notebook_path: ($c + "/n.ipynb"), new_source: "x"}, Grep: {pattern: "one", path: $c},
      WebFetch: {url: "https://example.com/", prompt: "summary"}, WebSearch: {query: "example"},
      Task: {description: "probe", prompt: "probe", subagent_type: "general-purpose"},
      Agent: {description: "probe", prompt: "probe", subagent_type: "general-purpose"}}[$t] // {}) as $in
    | {session_id: "hook-latency", transcript_path: $x, cwd: $c, hook_event_name: $e, permission_mode: "default"}
    + (if $t == "-" then {} else {tool_name: $t, tool_input: $in, tool_use_id: "toolu_probe"} end)
    + ({PostToolUse: {tool_response: {stdout: "ok", stderr: "", interrupted: false}},
        PostToolUseFailure: {error: "Exit code 1", is_interrupt: false},
        UserPromptSubmit: {prompt: "run the tests"}, SessionStart: {source: "startup"}, SessionEnd: {reason: "other"},
        Stop: {stop_hook_active: false, last_assistant_message: "Done."},
        SubagentStart: {agent_id: "a1", agent_type: "general-purpose"},
        SubagentStop: {agent_id: "a1", agent_type: "general-purpose", stop_hook_active: false, last_assistant_message: "Done."},
        PreCompact: {trigger: "manual", custom_instructions: ""}}[$e] // {})'
}

# One timed run -> milliseconds, "timeout" past <cap> s (the whole process group is killed), or "norun:<rc>" when the
# command never ran (126: cwd or payload unreadable, or not executable; 127: not found). A hook's own exit (0, or 2
# for a block) is its answer and still a sample. Clock as `run`'s.
_time_cmd() { # <cap-s> <cwd> <payload-file> <command>
  perl -MTime::HiRes=time -e '
    my ($cap, $cwd, $in, $cmd) = @ARGV; my $t0 = time; my $pid = fork() // exit 2;
    if (!$pid) { setpgrp; chdir $cwd or exit 126; open(STDIN, "<", $in) or exit 126; open(STDOUT, ">", "/dev/null");
      open(STDERR, ">", "/dev/null"); exec("/bin/sh", "-c", $cmd); exit 127 }
    my $dead = 0; $SIG{ALRM} = sub { kill "-KILL", $pid; $dead = 1 }; alarm $cap;
    1 while waitpid($pid, 0) == -1 && $!{EINTR}; alarm 0;
    my $rc = $? & 127 ? 128 + ($? & 127) : $? >> 8;
    if ($dead) { print "timeout\n" } elsif ($rc == 126 || $rc == 127) { print "norun:$rc\n" } else { printf "%.1f\n", (time - $t0) * 1000 }' "$@"
}

# A run is cut at its timeout or at 60 s, whichever is first: past 60 s every budget here is blown already.
_cap() { if [ "$1" -lt 60 ]; then echo "$1"; else echo 60; fi; }

# hook-stats: stdin "<event> <hook> <tool> <timeout-s> <cal|hook> <ms|timeout>" (TAB-separated) -> one line per
# hook, then the verdict against the registry; with <derive> 1, the registry rows instead. The unit is the
# calibration: x = p50(hook) / p50(every cal sample of the run), so a runner twice as busy moves both sides.
# Returns 1 when a hook is over its budget, timed out, or has no row, or a row names a hook nothing wires.
HEADROOM=3   # a budget is 3 x the p95 measured, in calibration units, capped at half the timeout; see contracts/hook-latency.tsv
hook_stats() { # <registry> <derive 0|1>
  _sd="$(mktemp -d "${TMPDIR:-/tmp}/eval-hook-latency.XXXXXX")" || die "no temp dir"
  cat > "$_sd/samples"
  if [ "$2" = 1 ]; then : > "$_sd/reg"; else grep -vE '^[[:space:]]*(#|$)' "$1" | sed 1d > "$_sd/reg"; fi
  awk -F'\t' -v derive="$2" -v k="$HEADROOM" '
    function pick(arr, n, q,   i) { i = int(q * (n - 1) + 0.5) + 1; return arr[i] }
    function sorted(src, n, dst,   i, j, t) { for (i = 1; i <= n; i++) dst[i] = src[i]
      for (i = 2; i <= n; i++) { t = dst[i]; for (j = i - 1; j >= 1 && dst[j] > t; j--) dst[j + 1] = dst[j]; dst[j + 1] = t } }
    FILENAME == ARGV[1] { if (NF >= 8) { key = $1 FS $2 FS $3; R[key] = $7; RTO[key] = $4 }; next }
    { key = $1 FS $2 FS $3
      if ($5 == "cal") { if ($6 ~ /^[0-9.]+$/) C[++nc] = $6; next }
      if (!(key in N)) { order[++nk] = key; TO[key] = $4 }
      if ($6 == "timeout") { TOUT[key]++; next }
      if ($6 ~ /^norun/) { NORUN[key] = $6; next }
      N[key]++; V[key, N[key]] = $6 }
    END {
      if (nc == 0) { print "NOCAL"; exit }
      sorted(C, nc, cs); cal = pick(cs, nc, 0.5)
      printf "CAL\t%.1f\t%d\n", cal, nc
      for (i = 1; i <= nk; i++) { key = order[i]; n = N[key] + 0
        split("", src); for (j = 1; j <= n; j++) src[j] = V[key, j]
        if (n) { sorted(src, n, s); p50 = pick(s, n, 0.5); p95 = pick(s, n, 0.95) } else { p50 = p95 = -1 }
        x = (n ? p50 / cal : -1)
        if (NORUN[key] != "") { printf "NORUN\t%s\t%s\n", key, NORUN[key]; continue }
        if (derive && TOUT[key]) { printf "TIMEOUT\t%s\t%s\t%d\n", key, TO[key], TOUT[key]; continue }
        if (derive) { b = int(k * p95 / cal + 0.999); c = int(TO[key] * 500 / cal); if (b > c) b = c; if (b < 2) b = 2
          printf "ROW\t%s\t%s\t%.0f\t%.0f\t%d\t%.0f\n", key, TO[key], p50, p95, b, b * cal; continue }
        if (TOUT[key]) { printf "TIMEOUT\t%s\t%s\t%d\n", key, TO[key], TOUT[key]; continue }
        if (!(key in R)) { printf "NOROW\t%s\t%.0f\t%.1f\n", key, p50, x; continue }
        seen[key] = 1
        if (RTO[key] != TO[key]) { printf "RETIMED\t%s\t%s\t%s\n", key, RTO[key], TO[key]; continue }
        printf "%s\t%s\t%.0f\t%.0f\t%.1f\t%s\t%s\n", (x <= R[key] ? "WITHIN" : "OVER"), key, p50, p95, x, R[key], TO[key] }
      if (!derive) for (key in R) if (!(key in seen) && !(key in N)) printf "STALE\t%s\n", key }' "$_sd/reg" "$_sd/samples" > "$_sd/out" \
    || { rm -rf "$_sd"; die "the verdict could not be computed (awk failed): no verdict is a red, never a green"; }
  # gawk reserves RT (record terminator): an array of that name was fatal on Linux and read as an empty, green verdict.
  grep -q '^NOCAL' "$_sd/out" && { rm -rf "$_sd"; die "no calibration sample: nothing to scale the hooks by"; }
  if [ "$2" = 1 ] && grep -qE '^(TIMEOUT|NORUN)' "$_sd/out"; then
    awk -F'\t' '$1 == "TIMEOUT" { print $2 " " $3 " (" $4 ") hit the cut" } $1 == "NORUN" { print $2 " " $3 " (" $4 ") did not run" }' "$_sd/out" > "$_sd/t"
    _t="$(paste -sd';' "$_sd/t")"; rm -rf "$_sd"
    die "no budget is derived from a hook that hit its cut or did not run: $_t" "find where the hook blocks or why it cannot start, then derive again"
  fi
  if [ "$2" = 1 ]; then
    _cal="$(awk -F'\t' '$1 == "CAL" { print $2 }' "$_sd/out")"
    printf '# derived %s on %s: calibration p50 %s ms\n' "$(date +%Y-%m-%d)" "$(uname -sm)" "$_cal"
    printf 'event\thook\ttool\ttimeout_s\tp50_ms\tp95_ms\tbudget_x\tbudget_ms\n'
    awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "ROW" { print $2, $3, $4, $5, $6, $7, $8, $9 }' "$_sd/out"
    rm -rf "$_sd"; return 0
  fi
  log_head "hooks"
  log_note "$(awk -F'\t' '$1 == "CAL" { printf "calibration (sh + jq on the payload): p50 %s ms over %s samples", $2, $3 }' "$_sd/out")"
  while IFS='	' read -r _v _e _h _t _a _b _c _d _f; do
    case "$_v" in
      WITHIN) log_ok "[check:eval.hook-latency] $_e $_h ($_t): p50 $_a ms, p95 $_b ms, ${_c}x of budget ${_d}x (timeout ${_f} s)" ;;
      OVER) log_fail "[check:eval.hook-latency] $_e $_h ($_t): p50 $_a ms is ${_c}x the calibration, over its budget ${_d}x (timeout ${_f} s)"
            log_fix "find what the hook started doing (git log -p on it), or re-derive its row: sh bin/eval-hook-latency.sh hooks --derive" ;;
      TIMEOUT) log_fail "[check:eval.hook-latency] $_e $_h ($_t): $_b run(s) hit the cut (timeout $_a s, at most 60 s): the harness would skip it"
               log_fix "find where the hook blocks: run it by hand with the payload from sh bin/eval-hook-latency.sh hooks" ;;
      NORUN) log_fail "[check:eval.hook-latency] $_e $_h ($_t) did not run ($_a): a fast sample of a hook that never started is no sample"
             log_fix "run the wired command by hand from the temp install: sh bin/eval-hook-latency.sh hooks --samples <file>, then read the command"
      ;;
      NOROW) log_fail "[check:eval.hook-latency] $_e $_h ($_t) is wired and has no budget (p50 $_a ms, ${_b}x)"
             log_fix "add its row from: sh bin/eval-hook-latency.sh hooks --derive" ;;
      RETIMED) log_fail "[check:eval.hook-latency] $_e $_h ($_t): the registry says timeout $_a s, the wiring $_b s"
               log_fix "re-derive the row: sh bin/eval-hook-latency.sh hooks --derive" ;;
      STALE) log_fail "[check:eval.hook-latency] $_e $_h ($_t) has a budget and nothing wires it"
             log_fix "delete its row from contracts/hook-latency.tsv" ;;
    esac
  done < "$_sd/out"
  rm -rf "$_sd"
  log_end
}

hooks() { # <cfg|-> <runs> <registry> <derive 0|1>
  command -v perl >/dev/null 2>&1 || die "perl is the clock (Time::HiRes); none on PATH" "install perl"
  command -v jq >/dev/null 2>&1 || die "jq reads the wiring and builds the payloads" "$(pkg_hint jq)"
  _w="$(mktemp -d "${TMPDIR:-/tmp}/eval-hook-latency.XXXXXX")" || die "no temp dir"
  trap 'chmod -R u+w "$_w" 2>/dev/null; rm -rf "$_w"' EXIT
  trap 'exit 130' INT TERM HUP
  if [ "$1" = - ]; then
    # The hooks write under HOME and the config dir: both are the temp dir's, so the box's logs stay out.
    mkdir -p "$_w/home" "$_w/cfg"; HOME="$_w/home"; CLAUDE_CONFIG_DIR="$_w/cfg"; export HOME CLAUDE_CONFIG_DIR
    _install "$_w/cfg"; _cfg="$_w/cfg"
  else
    _cfg="$1"; [ -f "$_cfg/settings.json" ] || die "no $_cfg/settings.json" "pass --dir <a config dir an installer wrote>"
  fi
  [ "$4" = 1 ] || [ -f "$3" ] || die "no registry $3" "sh bin/eval-hook-latency.sh hooks --derive"
  _wired "$_cfg/settings.json" > "$_w/wired"
  [ -s "$_w/wired" ] || die "$_cfg/settings.json wires no command hook"
  # The fixture: a clean git project with one commit, and a two-line transcript.
  _p="$_w/proj"; mkdir -p "$_p"
  git -C "$_p" -c init.defaultBranch=main init -q && printf 'one\n' > "$_p/a.txt" \
    && git -C "$_p" add a.txt && git -C "$_p" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm init \
    || die "could not build the fixture project"
  _tx="$_w/transcript.jsonl"
  printf '%s\n' '{"type":"user","message":{"role":"user","content":"run the tests"}}' \
    '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done."}]}}' > "$_tx"
  # The calibration: one sh that starts one jq on the same payload, the floor every hook here stands on.
  # Sampled beside every hook run, so a busy runner slows both and the ratio holds (the verdict uses it).
  _cal='jq -c . >/dev/null'
  _i=0; : > "$_w/samples"
  while IFS='	' read -r _ev _hk _tl _to _cmd; do
    _i=$((_i + 1)); _payload "$_ev" "$_tl" "$_p" "$_tx" > "$_w/in.$_i"
    # A file the command names that is not there: the hook never runs, whatever its shell exits (dash says 2 for a
    # script it cannot open, the code a hook blocks with), so it is marked before it is timed.
    _miss=""; set -f   # split the command into words, never glob them
    for _wd in $_cmd; do
      _wd="$(printf '%s' "$_wd" | tr -d '"')"
      case "$_wd" in /*) [ -e "$_wd" ] || _miss="${_miss:-$_wd}" ;; esac
    done; set +f
    [ -z "$_miss" ] || { : > "$_w/miss.$_i"; continue; }
    _time_cmd "$(_cap "$_to")" "$_p" "$_w/in.$_i" "$_cmd" >/dev/null   # a warm-up, untimed: first-run caches are not the steady state
  done < "$_w/wired"
  _r=0
  while [ "$_r" -lt "$2" ]; do
    _i=0
    while IFS='	' read -r _ev _hk _tl _to _cmd; do
      _i=$((_i + 1))
      printf '%s\t%s\t%s\t%s\tcal\t%s\n' "$_ev" "$_hk" "$_tl" "$_to" "$(_time_cmd 30 "$_p" "$_w/in.$_i" "$_cal")" >> "$_w/samples"
      if [ -e "$_w/miss.$_i" ]; then _ms=norun:missing; else _ms="$(_time_cmd "$(_cap "$_to")" "$_p" "$_w/in.$_i" "$_cmd")"; fi
      printf '%s\t%s\t%s\t%s\thook\t%s\n' "$_ev" "$_hk" "$_tl" "$_to" "$_ms" >> "$_w/samples"
    done < "$_w/wired"
    _r=$((_r + 1))
  done
  [ -z "$SAMPLES" ] || cp "$_w/samples" "$SAMPLES" || die "could not write --samples $SAMPLES"
  hook_stats "$3" "$4" < "$_w/samples"
}

cmd="${1:-}"; [ "$#" -gt 0 ] && shift
RUNS=; TREE=-; BUDGET=50; CFGDIR=-; SAMPLES=; REGISTRY="$DIR/../contracts/hook-latency.tsv"; DERIVE=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --runs) RUNS="${2:-}"; shift 2 ;;
    --dir) CFGDIR="${2:-}"; shift 2 ;;
    --registry) REGISTRY="${2:-}"; shift 2 ;;
    --derive) DERIVE=1; shift ;;
    --samples) SAMPLES="${2:-}"; shift 2 ;;
    --tree) TREE="${2:-}"; shift 2 ;;
    --budget-ms) BUDGET="${2:-}"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
case "$cmd" in -h|--help) usage; exit 0 ;; esac
[ -n "$RUNS" ] || { [ "$cmd" = hooks ] && RUNS=5 || RUNS=100; }
case "$RUNS" in ''|*[!0-9]*|0) die "--runs wants a positive integer" ;; esac
case "$BUDGET" in ''|*[!0-9]*) die "--budget-ms wants an integer" ;; esac
[ -n "$TREE" ] || die "--tree wants a directory"
[ -n "$CFGDIR" ] || die "--dir wants a directory"
case "$cmd" in
  run) [ -f "$GUARD" ] || die "no $GUARD"; run "$RUNS" "$TREE" "$BUDGET" ;;
  stats) stats "$BUDGET" ;;
  hooks) hooks "$CFGDIR" "$RUNS" "$REGISTRY" "$DERIVE" ;;
  hook-stats) hook_stats "$REGISTRY" "$DERIVE" ;;
  *) usage; exit 2 ;;
esac
