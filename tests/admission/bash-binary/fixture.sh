#!/usr/bin/env sh
# Shared by the drift suites (drift, drift-two to drift-five), split for CI time (harbor#1706): each builds the binary
# and the corpus, then drift_compare compares every fifth payload, so each part draws on every source the corpus holds.
# What it checks and its one named exception: drift.test.sh. Sourced after t_init.
GOSRC="$T_ROOT/go/admission-bash"
GO="$(command -v go 2>/dev/null || :)"
[ -n "$GO" ] || for _g in /usr/local/go/bin/go /opt/homebrew/bin/go; do [ -x "$_g" ] && GO="$_g" && break; done
JOBS=4
# SIGPIPE at its default for both sides: a hosted runner or a git hook starts it ignored, and the sh side's `printf | grep -q`
# then adds "I/O error" (dash, harbor#1677) or "Broken pipe" (bash 3.2). sh cannot reset it; GNU env can, else perl.
GNUENV=""; env --default-signal=PIPE true 2>/dev/null && GNUENV=1
sigdfl() { if [ -n "$GNUENV" ]; then env --default-signal=PIPE "$@"; else perl -e '$SIG{PIPE} = "DEFAULT"; exec @ARGV; exit 127' "$@"; fi; }

t_section "the binary builds from the source in the repo"
# A missing toolchain is a FAIL, not a skip: a skipped drift check is a drift check that never runs (CI has Go).
t_eq "a Go toolchain is on this host" yes "$([ -n "$GO" ] && echo yes || echo no)"
[ -n "$GO" ] || t_done
R="$T_TMP/root"; mkdir -p "$R/bin" "$R/standards/naming"
cp "$T_ROOT"/bin/*.sh "$T_ROOT"/bin/*.awk "$R/bin/"
cp "$T_ROOT/standards/naming/controls.tsv" "$R/standards/naming/"
_bo="$(cd "$GOSRC" && GOTOOLCHAIN=local GOFLAGS= CGO_ENABLED=0 "$GO" build -trimpath -o "$R/bin/admission-bash" . 2>&1)"
t_eq "go build succeeds ($_bo)" yes "$([ -x "$R/bin/admission-bash" ] && echo yes || echo no)"
[ -x "$R/bin/admission-bash" ] || t_done

# ── the corpus, as PreToolUse payloads, one per line, first source wins ─────
C="$T_TMP/corpus.jsonl"; : > "$C.raw"
rows() { # <file>
  jq -c '
    def fileinput($t; $p): if $t == "Write" then {file_path: $p, content: "hello\n"}
      elif ($t == "Edit" or $t == "MultiEdit") then {file_path: $p, old_string: "a", new_string: "b"}
      else {file_path: $p} end;
    (if (.tool_name? != null) and (.tool_input? != null) then {tool_name, tool_input}
     elif (.cmd? | type) == "string" then {tool_name: "Bash", tool_input: {command: .cmd}}
     elif (.command? | type) == "string" then {tool_name: "Bash", tool_input: {command: .command}}
     elif (.tool? != null) and (.path? != null) then {tool_name: .tool, tool_input: fileinput(.tool; .path)}
     elif (.tool? != null) and (.input? != null) then {tool_name: .tool, tool_input: .input}
     else empty end) + {hook_event_name: "PreToolUse"}' "$1" >> "$C.raw" 2>/dev/null || :
}
# Tables t_table runs against admission-bash.sh (tests/admission/bash/, guards/bash.config, benign via t_shared) compare
# each row there (tests/lib/table.sh); only their rows the twin skips or shapes otherwise (fixture, env, ctx, pad, {root},
# {j}, a file tool) come here. Every other guard's table reaches the sh guard only here, so it all stays.
TW="$T_TMP/twin-other.jsonl"
for f in $(find "$T_ROOT/tests/admission/bash" -name '*.jsonl' | LC_ALL=C sort) "$T_ROOT/tests/guards/bash.config.jsonl" "$T_ROOT/tests/guards/benign.jsonl"; do
  jq -c 'select(.fixture or .env or .ctx or .pad or .tool or (tostring | test("\\{(root|j)\\}")))' "$f"
done > "$TW"
for f in "$T_ROOT/fixtures/admission-corpus.jsonl" \
         $(find "$T_ROOT/tests/admission" -path "$T_ROOT/tests/admission/bash" -prune -o -name '*.jsonl' -print | LC_ALL=C sort) \
         $(for g in cloud destroy deliverables egress selfedit; do echo "$T_ROOT/tests/guards/$g.jsonl"; done) "$TW"; do
  [ -f "$f" ] && rows "$f"
done
for f in "$T_ROOT"/fixtures/pretooluse-*-real.json; do [ -f "$f" ] && jq -c . "$f" >> "$C.raw"; done
# One stage the placeholders name: {home} {cfg} {tmp}, as the fixtures' own runners fill them.
S="$T_TMP/stage"; mkdir -p "$S/home" "$S/tmp" "$S/work"
awk '!seen[$0]++' "$C.raw" | sed -e "s|{home}|$S/home|g" -e "s|{cfg}|$S|g" -e "s|{tmp}|$S/tmp|g" > "$C"
N="$(wc -l < "$C" | tr -d ' ')"
t_eq "the corpus holds more than 1000 payloads ($N)" yes "$([ "$N" -gt 1000 ] && echo yes || echo no)"

# ── one payload through one implementation: <impl> <n> <out-dir> ───────────
O="$T_TMP/out"; mkdir -p "$O/p"
i=0; while IFS= read -r row; do i=$((i + 1)); printf '%s\n' "$row" > "$O/p/$i.json"; done < "$C"
fire() { # <sh|go> <n> <dir> [guard-root]
  _r="${4:-$R}"
  if [ "$1" = sh ]; then set -- "$1" "$2" "$3" /bin/sh "$_r/bin/admission-bash.sh"; else set -- "$1" "$2" "$3" "$_r/bin/admission-bash"; fi
  _k="$1"; _n="$2"; _d="$3"; shift 3
  ( cd "$S/work" && sigdfl env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$S/home" CLAUDE_CONFIG_DIR="$S" TMPDIR="$S/tmp" \
      "$@" < "$O/p/$_n.json" > "$_d/$_n.$_k.out" 2> "$_d/$_n.$_k.err" ); printf '%s' "$?" > "$_d/$_n.$_k.rc"
}
same() { # <n> <dir>: 0 iff both implementations agree on all three
  cmp -s "$2/$1.sh.rc" "$2/$1.go.rc" && cmp -s "$2/$1.sh.out" "$2/$1.go.out" || return 1
  cmp -s "$2/$1.sh.err" "$2/$1.go.err" && return 0
  grep -q '^awk: warning: escape sequence ' "$2/$1.sh.err" 2>/dev/null || return 1
  grep -v '^awk: warning: escape sequence ' "$2/$1.sh.err" > "$2/$1.sh.err-gawk" || :
  cmp -s "$2/$1.sh.err-gawk" "$2/$1.go.err"
}
worker() { # <payload-list> <k> <jobs> <dir> [guard-root]: lines k+1, k+1+jobs, ... of the list
  awk -v k="$2" -v n="$3" '(NR - 1) % n == k' "$1" | while IFS= read -r _j; do
    fire sh "$_j" "$4" "${5:-}"; fire go "$_j" "$4" "${5:-}"
    # The wrapper's own retry (admission-hook.sh): a bash 3.2 builtin printf interrupted by a signal exits 1 with no
    # verdict; it is retried there, so it is retried here rather than read as drift.
    if ! same "$_j" "$4" && grep -q 'Interrupted system call' "$4/$_j.sh.err" 2>/dev/null; then fire sh "$_j" "$4" "${5:-}"; fi
  done
}

# drift_compare <part> <parts>: the section "every payload" over payloads part, part+parts, part+2*parts, ... in batches of 100.
# Strided, not cut in runs: the corpus is grouped by source, and a run of one source can hold almost no denies.
drift_compare() {
t_section "every payload: identical exit code, stdout and stderr (part $1 of $2: every ${2}th payload)"
D="$T_TMP/d"; mkdir -p "$D"; DIFF="$T_TMP/diff.list"; : > "$DIFF"; BL="$T_TMP/batch.list"
B=100; _cnt=0; j="$1"
while [ "$j" -le "$N" ]; do  # a line per batch: the runner cuts a suite whose log stops growing for 900 s
  : > "$BL"; _n=0; _first="$j"
  while [ "$j" -le "$N" ] && [ "$_n" -lt "$B" ]; do printf '%s\n' "$j" >> "$BL"; _n=$((_n + 1)); _last="$j"; j=$((j + $2)); done
  k=0; while [ "$k" -lt "$JOBS" ]; do worker "$BL" "$k" "$JOBS" "$D" & k=$((k + 1)); done; wait
  nd=0
  while IFS= read -r _p; do
    if ! same "$_p" "$D"; then nd=$((nd + 1)); printf '%s\n' "$_p" >> "$DIFF"; fi
  done < "$BL"
  t_eq "payloads $_first-$_last (every ${2}th): no difference" 0 "$nd"
  echo "  .. $_n payloads of $_first-$_last of $N compared"
  _cnt=$((_cnt + _n))
done
# The first differences, in full, so a red run names its payload and both outputs.
head -5 "$DIFF" | while IFS= read -r j; do
  printf '  DRIFT payload %s: %s\n' "$j" "$(head -c 300 "$O/p/$j.json")" >&2
  printf '    sh rc=%s err=%s\n    go rc=%s err=%s\n' "$(cat "$D/$j.sh.rc")" "$(head -c 300 "$D/$j.sh.err")" \
    "$(cat "$D/$j.go.rc")" "$(head -c 300 "$D/$j.go.err")" >&2
done
NB="$(awk '$0 == "2" { n++ } END { print n + 0 }' "$D"/*.sh.rc)"  # each .rc file is one code with no newline
# The unsplit suite wanted over 100 denies of all N payloads; a part wants its pro-rata share of that, so the parts together still do.
t_eq "this part of the corpus exercises denies (sh blocked $NB of $_cnt; over 100 of $N, pro rata)" yes "$([ $((NB * N)) -gt $((100 * _cnt)) ] && echo yes || echo no)"
}
