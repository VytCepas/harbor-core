#!/usr/bin/env sh
# tests/lib/row.sh <guard> <row.json> <out> <fixture-root> — one table row, for t_table's workers.
# Writes the verdict on line 1 and the reason text after it (a block's reason is its stderr); a guard
# still running at $T_ROW_SECS (default 60) is killed with every child it forked, under bash or dash,
# and reads `timeout`, so a loop cannot hang the suite (harbor#768). A pad is words, not one token:
# a single 33 KB token costs guard-egress ~5 s of CPU (quadratic -o scan), >60 s under CI load (harbor#1092).
# {j} expands to nothing: it splits a token-shaped literal in a row so no scanner sees it in the tracked file (harbor#1149).
# T_TWIN=<binary> (t_table sets it for admission-bash.sh, D6): the same stdin, env and cwd also go to it, and <out>.twin says
# whether exit code, stdout and stderr were byte-identical. The comparison and its one named exception: tests/admission/bash-binary/drift.test.sh.
. "$(dirname "$0")/../admission/helper/lib.sh"
_g="$1"; _o="$3"
_root="$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)"
_row="$(jq -c --arg home "$HOME" --arg cfg "${CLAUDE_CONFIG_DIR:-}" --arg tmp "$4" --arg root "$_root" '
  walk(if type == "string" then gsub("\\{home\\}"; $home) | gsub("\\{cfg\\}"; $cfg) | gsub("\\{tmp\\}"; $tmp)
       | gsub("\\{root\\}"; $root) | gsub("\\{j\\}"; "") else . end)' "$2")"
_fx="$(printf '%s' "$_row" | jq -r '.fixture // ""')"
[ -z "$_fx" ] || _g="$4/fx-$_fx/$(basename "$_g")"
printf '%s' "$_row" | jq -c '
  (if .pad then " # " + (("xxxxxxx " * (.pad / 8 | ceil))[:.pad]) else "" end) as $pad
  | (if .input then {tool_name: .tool, tool_input: .input}
     elif .tool then {tool_name: .tool, tool_input: {file_path: .path}}
     else {tool_name: "Bash", tool_input: {command: (.cmd + $pad)}} end) as $base
  | (.ctx // {}) + $base' > "$_o.in"
set --
while IFS= read -r _kv; do [ -z "$_kv" ] || set -- "$@" "$_kv"; done <<EOF
$(printf '%s' "$_row" | jq -r '.env // {} | to_entries[] | "\(.key)=\(.value)"')
EOF
# harbor#768: dash has no tty here, refuses `set -m` and makes no group, so the timeout falls back to
# the tree: each generation is stopped before its children are listed, then all of it is killed.
_kill_tree() { # <root pid>
  _kt_all=" $1 "; _kt_new="$1"
  while [ -n "$_kt_new" ]; do
    kill -STOP $_kt_new 2>/dev/null
    _kt_new=$(ps -A -o pid= -o ppid= 2>/dev/null | awk -v all="$_kt_all" \
      'index(all, " " $2 " ") && !index(all, " " $1 " ") { printf "%s ", $1 }')
    _kt_all="$_kt_all$_kt_new"
  done
  kill -9 $_kt_all 2>/dev/null
}
# Own process group, so a timeout also kills the guard's children. Bash only: dash in the background of a real terminal
# answers `set -m` by stopping its whole group (SIGTTIN), before the timeout below exists; it takes the tree instead.
[ -z "${BASH_VERSION:-}" ] || set -m 2>/dev/null
# Under a twin, SIGPIPE at its default for both sides: ignored (git hooks, hosted runners), the sh guard's `printf | grep -q`
# adds "Broken pipe" or "I/O error" the binary never prints (harbor#1677). sh cannot reset a signal ignored on entry, and
# BSD env has no --default-signal, so perl does it there. Without a twin, plain `env`, as before.
if [ -z "${T_TWIN:-}" ]; then set -- env "$@"
elif env --default-signal=PIPE true 2>/dev/null; then set -- env --default-signal=PIPE "$@"
else set -- perl -e '$SIG{PIPE} = "DEFAULT"; exec @ARGV; exit 127' env "$@"; fi
{ "$@" sh "$_g" < "$_o.in" > "$_o.raw" 2> "$_o.err" & } 2>/dev/null; _gp=$!  # before the fork: bash 3.2 can warn from the child
set +m
( trap 'kill $_s 2>/dev/null; exit' TERM; sleep "${T_ROW_SECS:-60}" & _s=$!; wait $_s
  : > "$_o.late"; kill -9 -"$_gp" 2>/dev/null || _kill_tree "$_gp" ) > /dev/null 2>&1 & _wd=$!
{ wait "$_gp"; } 2>/dev/null; _rc=$?; kill "$_wd" 2>/dev/null
_out="$(cat "$_o.raw")"
{ if [ -e "$_o.late" ]; then echo timeout; else t_fold "$_rc" "$_out"; fi
  if [ "$_rc" = 2 ]; then cat "$_o.err"
  else printf '%s' "$_out" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null; fi
} > "$_o"
if [ -n "${T_TWIN:-}" ]; then
  _same() { # <sh-rc> <sh-out> <sh-err>: 0 iff the twin answered the same; GNU awk's escape-sequence warnings are dropped
    [ "$1" = "$_tr" ] && cmp -s "$2" "$_o.go.out" || return 1
    cmp -s "$3" "$_o.go.err" && return 0
    grep -q '^awk: warning: escape sequence ' "$3" 2>/dev/null || return 1
    { grep -v '^awk: warning: escape sequence ' "$3" || :; } > "$3-gawk"; cmp -s "$3-gawk" "$_o.go.err"
  }
  if [ -n "$_fx" ]; then echo "skip: fixture $_fx varies the sh guard's own tree" > "$_o.twin"
  elif [ -e "$_o.late" ]; then echo "skip: timeout" > "$_o.twin"
  else
    "$@" "$T_TWIN" < "$_o.in" > "$_o.go.out" 2> "$_o.go.err"; _tr=$?
    _ts="$_rc"; _tf="$_o"
    # The wrapper's own retry (admission-hook.sh): bash 3.2's printf interrupted by a signal exits 1 with no verdict.
    if ! _same "$_ts" "$_o.raw" "$_o.err" && grep -q 'Interrupted system call' "$_o.err" 2>/dev/null; then
      "$@" sh "$_g" < "$_o.in" > "$_o.sh2.raw" 2> "$_o.sh2.err"; _ts=$?; _tf="$_o.sh2"
    fi
    if _same "$_ts" "$_tf.raw" "$_tf.err"; then echo same > "$_o.twin"
    else printf 'differ\n  sh rc=%s out=%s err=%s\n  go rc=%s out=%s err=%s\n' "$_ts" "$(head -c 200 "$_tf.raw")" "$(head -c 300 "$_tf.err")" \
           "$_tr" "$(head -c 200 "$_o.go.out")" "$(head -c 300 "$_o.go.err")" > "$_o.twin"; fi
  fi
  rm -f "$_o.go.out" "$_o.go.err" "$_o.err-gawk" "$_o.sh2.raw" "$_o.sh2.err" "$_o.sh2.err-gawk"
fi
rm -f "$_o.in" "$_o.raw" "$_o.err"
