#!/usr/bin/env sh
# Shared by the drift suites (drift, drift-two to drift-five), split for CI time (harbor#1706): each builds the binary
# and the corpus, then drift_compare compares its fifth of the 100-payload batches, whose edges are the unsplit suite's.
# What it checks and its one named exception: drift.test.sh. Sourced after t_init.
GOSRC="$T_ROOT/go/admission-bash"
GO="$(command -v go 2>/dev/null || :)"
[ -n "$GO" ] || for _g in /usr/local/go/bin/go /opt/homebrew/bin/go; do [ -x "$_g" ] && GO="$_g" && break; done
JOBS=4
# SIGPIPE at its default for both sides: a hosted runner starts jobs with it ignored, and then dash's `printf | grep -q`
# reports "printf: I/O error" on the sh side only (seen on harbor#1677). GNU env can reset it; BSD env cannot and need not.
SIGDFL=""; env --default-signal=PIPE true 2>/dev/null && SIGDFL="--default-signal=PIPE"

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
for f in "$T_ROOT/fixtures/admission-corpus.jsonl" $(find "$T_ROOT/tests/admission" -name '*.jsonl' | LC_ALL=C sort) \
         $(for g in bash.config benign cloud destroy deliverables egress selfedit; do echo "$T_ROOT/tests/guards/$g.jsonl"; done); do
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
  ( cd "$S/work" && env $SIGDFL -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$S/home" CLAUDE_CONFIG_DIR="$S" TMPDIR="$S/tmp" \
      "$@" < "$O/p/$_n.json" > "$_d/$_n.$_k.out" 2> "$_d/$_n.$_k.err" ); printf '%s' "$?" > "$_d/$_n.$_k.rc"
}
same() { # <n> <dir>: 0 iff both implementations agree on all three
  cmp -s "$2/$1.sh.rc" "$2/$1.go.rc" && cmp -s "$2/$1.sh.out" "$2/$1.go.out" || return 1
  cmp -s "$2/$1.sh.err" "$2/$1.go.err" && return 0
  grep -q '^awk: warning: escape sequence ' "$2/$1.sh.err" 2>/dev/null || return 1
  grep -v '^awk: warning: escape sequence ' "$2/$1.sh.err" > "$2/$1.sh.err-gawk" || :
  cmp -s "$2/$1.sh.err-gawk" "$2/$1.go.err"
}
worker() { # <first> <last> <k> <jobs> <dir> [guard-root]
  _j="$1"; while [ "$_j" -le "$2" ]; do
    if [ $((_j % $4)) -eq "$3" ]; then
      fire sh "$_j" "$5" "${6:-}"; fire go "$_j" "$5" "${6:-}"
      # The wrapper's own retry (admission-hook.sh): a bash 3.2 builtin printf interrupted by a signal exits 1 with no
      # verdict; it is retried there, so it is retried here rather than read as drift.
      if ! same "$_j" "$5" && grep -q 'Interrupted system call' "$5/$_j.sh.err" 2>/dev/null; then fire sh "$_j" "$5" "${6:-}"; fi
    fi
    _j=$((_j + 1))
  done
}

# drift_compare <part> <parts>: the section "every payload" over batches (part-1)*nb/parts+1 .. part*nb/parts, nb = ceil(N/100)
drift_compare() {
t_section "every payload: identical exit code, stdout and stderr (batches part $1 of $2)"
D="$T_TMP/d"; mkdir -p "$D"; DIFF="$T_TMP/diff.list"; : > "$DIFF"
B=100; _nb=$(( (N + B - 1) / B )); first=$(( ($1 - 1) * _nb / $2 * B + 1 )); _end=$(( $1 * _nb / $2 * B )); [ "$_end" -le "$N" ] || _end="$N"; _cnt=$((_end - first + 1))  # a line per batch: the runner cuts a suite whose log stops growing for 900 s
while [ "$first" -le "$_end" ]; do
  last=$((first + B - 1)); [ "$last" -le "$_end" ] || last="$_end"
  k=0; while [ "$k" -lt "$JOBS" ]; do worker "$first" "$last" "$k" "$JOBS" "$D" & k=$((k + 1)); done; wait
  nd=0; j="$first"
  while [ "$j" -le "$last" ]; do
    if ! same "$j" "$D"; then nd=$((nd + 1)); printf '%s\n' "$j" >> "$DIFF"; fi
    j=$((j + 1))
  done
  t_eq "payloads $first-$last: no difference" 0 "$nd"
  echo "  .. payloads $first-$last of $N compared"
  first=$((last + 1))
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
