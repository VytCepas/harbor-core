#!/usr/bin/env sh
# route-lib.sh - sourced by the route-*, hold-* and index-first packs beside it; not a pack (no .md), never run alone.
#
# One reading of a call, shared, so the packs cannot disagree about what was typed:
#   hl_init            read the payload once; the engine's exported fields when HARBOR_CONTEXT_FIELDS is 1 (no jq fork)
#   hl_more            the fields the engine does not export (transcript, permission mode, agent type, url, file path)
#   hl_segs            one line per command-position segment: <word><TAB><arg1> <arg2> ... Heredoc bodies and quoted text
#                      are data, by the FLOOR'S OWN PARSER (floor_seg_load in bin/library-admission.sh), never a second
#                      parser. No parser beside the packs means no segments, so every pack stays silent (fail-open).
#   hl_root            the harbor checkout a note may name: ${PORT_ROOT:-~/port}/harbor, else HARBOR_SCOPE_REPO
#   hl_tool <name> <rel>   print the command that runs an owner here: the PATH name when `command -v` finds it, else
#                      `sh <checkout>/<rel>`; fail (print nothing) when neither resolves, so the pack stays silent
#   hl_other <script>  0 iff the sibling pack script would speak for this same payload (one note per call, not two)
#   hl_writes <dir>    the files a Bash call writes, one line each: <n> TAB <absolute path>, and the text it adds in $HL_WD/<n>
#                      (bash-writes.awk beside this file says what it reads and what it leaves silent). Non-zero: it could not run.
#                      HL_WD is the engine's own reading of this call when it made one (HARBOR_CONTEXT_WRITES, harbor#1934), else <dir>.
#                      A bound it hit is said on stderr, which the engine shows under --explain
#   hl_once <id> <path>    0 the first time this session a pack speaks about a path: the engine's own `once: match` key for a
#                      Write of that path, so a file draws one note however it is written (the engine keys a Bash call on its command)
#   hl_operator_here   0 iff somebody attends this run and it stands in the workspace root's tree, or above it: the two
#                      session-start notes meant for the operator are silent otherwise (DE-46)
#   hl_no_human        0 iff nobody can answer a prompt in this run
#   hl_question_yes    0 iff the operator answered "Yes" to an AskUserQuestion quoting this exact command, under 30 min ago,
#                      and no run of that command has completed since: the yes an asked hold takes, one run per yes (harbor/D-102)
#   hl_route <id> <text>   print the note, or the hold, as the registry row decides: the pack prints the deny sentinel
#                      and the engine downgrades it to a note while the controls.tsv row is warn or shadow. The script
#                      never decides its own mode.
#
# POSIX sh. FAIL-OPEN: no payload, no jq (where it is needed) or no parser prints nothing and exits 0.

hl_init() {
  HL_P="$(cat)"
  [ -n "$HL_P" ] || exit 0
  HL_TP=''; HL_PM=''; HL_AT=''; HL_URL=''; HL_FP=''; HL_MORED=0
  if [ "${HARBOR_CONTEXT_FIELDS:-}" = 1 ]; then
    HL_TOOL="${HARBOR_CONTEXT_TOOL:-}"; HL_CMD="${HARBOR_CONTEXT_COMMAND:-}"; HL_CWD="${HARBOR_CONTEXT_CWD:-}"
  else
    command -v jq >/dev/null 2>&1 || exit 0
    # shellcheck disable=SC2034 # HL_TOOL: read by the rule scripts that source this
    HL_TOOL="$(printf '%s' "$HL_P" | jq -r '.tool_name // empty | strings' 2>/dev/null)" || exit 0
    HL_CMD="$(printf '%s' "$HL_P" | jq -r '.tool_input.command // empty | strings' 2>/dev/null)" || exit 0
    # shellcheck disable=SC2034 # HL_CWD: read by the rule scripts that source this
    HL_CWD="$(printf '%s' "$HL_P" | jq -r '.cwd // empty | strings' 2>/dev/null)" || exit 0
  fi
  HL_DIR=.
  case "$0" in */*) HL_DIR="${0%/*}" ;; esac
}

hl_more() {
  [ "$HL_MORED" = 1 ] && return 0
  HL_MORED=1
  command -v jq >/dev/null 2>&1 || return 0
  _us="$(printf '\037')"
  _f="$(printf '%s' "$HL_P" | jq -r --arg us "$_us" '[(.transcript_path // ""), (.permission_mode // ""), (.agent_type // ""),
        (.tool_input.url // ""), (.tool_input.file_path // "")] | map(tostring) | join($us)' 2>/dev/null)" || return 0
  # shellcheck disable=SC2034 # HL_URL, HL_FP: read by the rule scripts that source this
  IFS="$_us" read -r HL_TP HL_PM HL_AT HL_URL HL_FP <<HLEOF
$_f
HLEOF
}

hl_segs() {
  [ -n "${HL_CMD:-}" ] || return 0
  _L=''
  # HL_LIB: the suites' seam only. The hook's environment is the harness's, not the agent's, so a session cannot set it for a live hook.
  for _c in "${HL_LIB:-}" "$HL_DIR/../bin/library-admission.sh" "$HL_DIR/../../bin/library-admission.sh"; do
    if [ -f "$_c" ]; then _L="$_c"; break; fi
  done
  [ -n "$_L" ] || return 0
  ( DIR="${_L%/*}"; . "$_L" >/dev/null 2>&1
    floor_seg_load "$HL_CMD"
    printf '%s\n' "${FLOOR_SEGS:-}" | awk '
      function sid(s) { return substr(s, 1, index(s, ":") - 1) + 0 }
      function val(s) { return substr(s, index(s, ":") + 1) }
      /^SEGC:/ { s = substr($0, 6); i = sid(s); C[i] = val(s); if (i > M) M = i }
      /^SEGA:/ { s = substr($0, 6); i = sid(s); A[i] = (i in A) ? A[i] " " val(s) : val(s) }
      /^SEGR:/ { s = substr($0, 6); i = sid(s); r = val(s)
                 if (substr(r, 1, 3) == "<<:") { d = substr(r, 4); sub(/^-/, "", d); H[i] = d } }
      END { delim = ""
            for (i = 1; i <= M; i++) { if (!(i in C)) continue
              if (delim != "") { if (C[i] == delim) delim = ""; continue }
              if (i in H) delim = H[i]
              w = C[i]; sub(/.*\//, "", w); printf "%s\t%s\n", w, A[i] } }' ) 2>/dev/null || :
}

hl_writes() { # <dir>
  HL_WD="${HARBOR_CONTEXT_WRITES:-}"
  if [ -n "$HL_WD" ]; then _hl_named < "$HL_WD/paths"; return; fi
  HL_WD="$1"
  [ -f "$HL_DIR/bash-writes.awk" ] || return 1
  [ "${#HL_CMD}" -le 262144 ] || { printf 'bash-writes: not read: a command past 256 KB\n' >&2; return 0; }
  _bw="$(printf '%s\n' "$HL_CMD" | LC_ALL=C BW_CWD="${HL_CWD:-$PWD}" BW_DIR="$1" awk -f "$HL_DIR/bash-writes.awk" 2>/dev/null)" || return 1
  [ -z "$_bw" ] || printf '%s\n' "$_bw" | _hl_named
}
_hl_named() { # the parser's lines -> those that name a file
  while IFS= read -r _bl; do
    case "$_bl" in 0[!0-9]*) printf 'bash-writes: stopped at %s; what came before it was read\n' "${_bl#??}" >&2 ;; '?'*) ;; *) printf '%s\n' "$_bl" ;; esac
  done
}

hl_once() { # <pack id> <path>; no ledger (no session id, --explain) speaks every time, as the engine does
  [ -n "${HARBOR_CONTEXT_LEDGER:-}" ] || return 0
  _k="$(printf '%s' "$2" | cksum)"; _k="$1:${_k% *}${_k#* }"
  if [ -f "$HARBOR_CONTEXT_LEDGER" ] && grep -qxF "$_k" "$HARBOR_CONTEXT_LEDGER" 2>/dev/null; then return 1; fi
  printf '%s\n' "$_k" >> "$HARBOR_CONTEXT_LEDGER" 2>/dev/null || :
}

hl_harbor_tree() { # 0 iff the call stands in a Harbor checkout, whose suites have their own runner; every other repo runs its tests its own way
  _d="${HL_CWD:-$PWD}"
  while [ -n "$_d" ] && [ "$_d" != / ]; do
    if [ -f "$_d/bin/test-suite-run.sh" ] && [ -f "$_d/contracts/suites.txt" ]; then return 0; fi
    _d="${_d%/*}"
  done
  return 1
}

hl_operator_here() {
  [ "${HARBOR_CONTEXT_NO_HUMAN:-}" != 1 ] || return 1
  case "${CLAUDE_CODE_ENTRYPOINT:-}" in sdk-*) return 1 ;; esac   # claude -p and the SDK, the test session-title-missing makes
  _h="${HOME:-/nonexistent}"
  _w="$(CDPATH='' cd -P -- "${PORT_ROOT:-$_h/port}" 2>/dev/null && pwd -P)" || return 0   # no such folder: cannot tell, so speak
  _c="$(pwd -P)"
  case "$_c/" in "$_w"/*) return 0 ;; esac
  case "$_w/" in "${_c%/}"/*) return 0 ;; esac   # a session at the home folder spans every project: the case the pointer was built for (E7)
  return 1
}

hl_root() {
  _r="${PORT_ROOT:-$HOME/port}/harbor"
  if [ ! -d "$_r" ] && [ -n "${HARBOR_SCOPE_REPO:-}" ]; then _r="$HARBOR_SCOPE_REPO"; fi
  printf '%s' "$_r"
}

# <name> <rel> -> prints the command prefix, status 1 when the owner does not resolve on this box.
hl_tool() {
  if command -v "$1" >/dev/null 2>&1; then printf '%s' "$1"; return 0; fi
  _p="$(hl_root)/$2"
  [ -f "$_p" ] || return 1
  printf 'sh %s' "$(printf '%s' "$_p" | sed "s#^$HOME#~#")"
}

hl_other() { # <sibling script>: its answer for this payload, so only one of two packs speaks
  [ -f "$HL_DIR/$1" ] || return 1
  [ -n "$(printf '%s' "$HL_P" | HARBOR_CONTEXT_LEDGER='' sh "$HL_DIR/$1" 2>/dev/null)" ]   # asked, not spoken: no ledger, so hl_once spends nothing
}

hl_no_human() {
  case "${HARBOR_CONTEXT_NO_HUMAN:-}" in 1) return 0 ;; 0) return 1 ;; esac
  # The engine did not say: the floor's own three tests (floor_no_human, bin/library-admission.sh); doubt means a human is there.
  hl_more
  case "${HL_PM:-}" in bypassPermissions|dangerouslySkipPermissions) return 0 ;; esac
  case "${HL_TP:-}" in */subagents/*) return 0 ;; esac
  case "${HL_AT:-}" in *subagent*|*workflow*) return 0 ;; esac
  return 1
}

# The floor's own reading (floor_question_yes in bin/library-admission.sh, found as hl_segs finds it), never a second copy:
# the operator's AskUserQuestion yes to exactly this command between backticks, one completed run per yes. No library: no yes.
hl_question_yes() {
  hl_more
  [ -n "${HL_TP:-}" ] && [ -f "$HL_TP" ] && [ -n "${HL_CMD:-}" ] || return 1
  _L=''
  for _c in "${HL_LIB:-}" "$HL_DIR/../bin/library-admission.sh" "$HL_DIR/../../bin/library-admission.sh"; do
    if [ -f "$_c" ]; then _L="$_c"; break; fi
  done
  [ -n "$_L" ] || return 1
  # shellcheck disable=SC2034 # DIR: read by library-admission.sh
  ( DIR="${_L%/*}"; . "$_L" >/dev/null 2>&1 && floor_question_yes "$HL_TP" "$HL_CMD" ) 2>/dev/null
}

# <id> <text>: the text is written once and reads right as a note (warn) and as a hold (block).
# No row, or a register that did not arrive, means a note: a missing file must never deny a call.
hl_route() {
  if [ "${HARBOR_CONTEXT_MODE:-}" = block ]; then printf 'HARBOR-DECISION deny: %s\n' "$2"; else printf '%s\n' "$2"; fi
}
