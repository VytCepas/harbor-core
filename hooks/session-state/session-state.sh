#!/usr/bin/env sh
# session-state.sh (harbor#1043, #1044) — the Stop hook that says what this session is WAITING ON.
#
# Stop fires at the end of EVERY turn (contracts/hooks.md). This hook reads the payload and the transcript,
# decides one state by ordered rules, writes the record, and appends a `session.state` event to the bus
# ONLY when the state changed. It never blocks: it prints nothing, except the one `session.save-now`
# continuation below. Exit 0 on every path; HARBOR_STATUS_DIR/session-state.off turns it off.
#
# Payload fields read (code.claude.com/docs/en/hooks, "Stop input", fetched 2026-10-10): session_id,
# transcript_path, cwd, prompt_id, stop_hook_active, last_assistant_message, background_tasks[].
#
# THE STATE, first rule that holds wins:
#   waiting-agents    a background_tasks[] entry has status "running" (the docs list no other status
#                     values; "running" is the one their example shows; "pending" counts too: it is in flight)
#   waiting-operator  the last message matches a row of session-waiting.tsv, or the turn ended on an
#                     AskUserQuestion that has no result
#   blocked           admission-stop.sh's SG-2 holds: a suite this session ran is red and no later run of it
#                     was green (the same awk, kept equal by tests/session/state/stop.test.sh)
#   done              rules 1-3 do not hold, this session committed, pushed or opened a PR, no Write/Edit
#                     came after the last such command, the tree is clean, and the branch is pushed (an
#                     upstream with nothing ahead) or a PR URL was seen. The handoff is NOT a condition:
#                     handover_at / handover_stale (yes|no) are reported beside it
#   idle              otherwise
#
# THE RECORD  $STATE/sessions/<session_id>.json: {state, since, cwd, branch, dirty, pr, background_tasks[],
# ctx_pct, handover_at, reason} + handover_stale, agents, prompt_id, updated, save_now, saved, cycle. $STATE defaults to
# ~/.local/state/harbor. ctx_pct is what status-fleet-glyph.sh wrote to $STATE/ctx/<session_id>.
#
# THE EVENT  session.state, subject = session_id, data {session_id, title: <state>, evidence: <reason>}
# (the bus keeps only that allowlist). The reaction presets in contracts/event-rules.tsv follow it.
#
# SAVE-NOW  when the operator turned the `event.session-save-now` rule on (its rule file exists), the
# turn is not already a Stop-hook continuation, ctx_pct >= 90 (or >= 75 right after a commit/PR), the repo's
# handoff is older than the last milestone and the session wrote no handoff or memory file in this context cycle, this hook
# returns ONE additionalContext asking for one. save_now, saved and cycle in the record hold it until the next cycle. Anything heavier than this runs detached from the dispatcher, never here.
#
# COMPACT  no hook can start a compaction, so it runs on the agent's word. ASK: on a done or idle turn with
# ctx_pct >= HARBOR_SESSION_AUTOCOMPACT_PERCENT (35), no save-now this turn and not already a continuation, ONE Stop
# continuation asks the agent whether the task is finished; once per 10-point growth step (compact_ask in the
# record; a fall in ctx re-arms it). RUN: when the agent's message ENDS with the line [compact-ok], this hook
# starts bin/session-autocompact.sh detached, which types /compact into the session's Terminal tab. FLOOR: never
# below HARBOR_SESSION_AUTOCOMPACT_MIN_PERCENT (30) or with ctx unknown; the marker is then ignored and nothing
# asks (operator, 2026-12-07). Off for both: $STATE/compact-auto.off.
#
# CLEANUP  the same shape, on a different trigger. ASK: on a done or idle turn, when a PR this session opened
# (a pr.opened event carrying its session_id) has a pr.merged event newer than the last ask (cleanup_ask in the
# record), ONE continuation asks whether everything for it is finished. RUN: a message ending with the line
# [cleanup-ok] starts bin/session-cleanup.sh detached, which applies the sweep's RECLAIM rows only. The line
# [cleanup-ok] [compact-ok] does both. Off: $STATE/cleanup-auto.off.
#
# REVIEW  check session.review (harbor#1497). On a done or idle turn, when a PR this session opened is still open and newer
# than the last ask (review_ask in the record), ONE continuation stamped [check:session.review] asks the session to run
# audit-review-fanout with its standards lenses on it. It outranks the compact and cleanup asks. Off: $STATE/review-auto.off.
#
# The floor never depends on this file; admission-stop.sh is not touched and not called.

set -u
trap 'exit 0' EXIT
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
[ ! -f "$HERE/manifest.tsv" ] || HERE="$HERE/../../bin"  # D-88: in the repo an engine sits beside its manifest in hooks/<engine>/; deployed, flat beside its libraries
case "${1-}" in -h|--help) sed -n '2,36p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0
LC_ALL=C; export LC_ALL
[ -f "$HERE/library-fs.sh" ] && . "$HERE/library-fs.sh" || fs_mtime() { :; }
# harbor#1278: this Stop hook runs git in the session's cwd, a repo the agent can write, outside its sandbox. Without the library no git runs here.
if [ -f "$HERE/library-git-safe.sh" ]; then . "$HERE/library-git-safe.sh"; else gs_env() { return 1; }; gs_open_in() { return 1; }; fi

STATE="${HARBOR_STATUS_DIR:-${HOME:-/nonexistent}/.local/state/harbor}"
[ ! -e "$STATE/session-state.off" ] || exit 0
CFG="${CLAUDE_CONFIG_DIR:-${HOME:-/nonexistent}/.claude}"

P="$(cat 2>/dev/null)" || exit 0
[ -n "$P" ] || exit 0
SID=""; TX=""; CWD=""; PID=""; ACTIVE=false; NRUN=0; TASKS="[]"; MSG=""
# One jq, shell-quoted assignments: a field can hold any byte, and @sh is the quoting that survives all of them.
# The program sits in a variable, not inside $( ): macOS bash 3.2 re-parses a brace-and-quote program there.
PAYLOAD_JQ='@sh "SID=\(.session_id // "") TX=\(.transcript_path // "") CWD=\(.cwd // "") PID=\(.prompt_id // "") ACTIVE=\(.stop_hook_active // false) NRUN=\([.background_tasks[]? | select(.status == "running" or .status == "pending")] | length) TASKS=\([.background_tasks[]? | {id: .id, type: .type, status: .status, description: ((.description // "") | .[0:80])}] | tojson) MSG=\((.last_assistant_message // "") | .[-700:])"'
eval "$(printf '%s' "$P" | jq -r "$PAYLOAD_JQ" 2>/dev/null)" || exit 0
case "$SID" in ''|*[!A-Za-z0-9_-]*) exit 0 ;; esac
case "$NRUN" in ''|*[!0-9]*) NRUN=0 ;; esac
[ -n "${TASKS:-}" ] || TASKS='[]'
NOW="$(date +%s)"

# ── the transcript, one jq pass ────────────────────────────────────────────────────────────────
# Records: CMD id command ts · BGT id task · RES id <suite verdict line> · PRU id <pull url>.
# RES and BGT are admission-stop.sh's own filters, so SG-2 below reads what that gate reads.
RED=""; MS=0; MUT=0; PRURL=""; ASKPEND=0; T0=0; SAVED=0; CYCLE=0
if [ -n "$TX" ] && [ -r "$TX" ]; then
  T0="$(head -n 30 "$TX" 2>/dev/null | jq -r '(.timestamp? // empty) | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // empty' 2>/dev/null | head -n 1)"
  case "$T0" in ''|*[!0-9]*) T0=0 ;; esac
  # A WINDOW, NOT THE WHOLE FILE: a long session's transcript is hundreds of MB and jq parses ~25 MB/s. The last
  # WIN bytes decide every rule below (the last verdict per suite, the last milestone, a pending question); the
  # first, cut line goes. A suite last run before the window is therefore not seen: a deliberate trade for a hook.
  # grep keeps only the few lines a rule can use, so jq parses a fraction of the window.
  WIN="${HARBOR_STATUS_WINDOW:-3000000}"
  case "$WIN" in ''|*[!0-9]*) WIN=3000000 ;; esac
  # An AskUserQuestion is pending when the last line is an assistant tool_use of it. jq, not grep (harbor#1420):
  # grep also matched the same text inside a tool's OUTPUT on that line.
  if tail -n 1 "$TX" 2>/dev/null | jq -e '[.message.content[]? | select(type=="object" and .type=="tool_use" and .name=="AskUserQuestion")] | length > 0' >/dev/null 2>&1; then ASKPEND=1; fi
  # `jq -R` + `fromjson?`: the window's first line is cut mid-record and must not stop the parse.
  STREAM="$(tail -c "$WIN" "$TX" 2>/dev/null | grep -E '"name":"(Bash|Write|Edit|NotebookEdit)"|(passed|rules), [0-9]+ (failed|violations)|/pull/[0-9]|"is_error":true|"subtype":"compact_boundary"|tasks/[A-Za-z0-9]+\.output' 2>/dev/null | jq -R -r 'fromjson? |
    if .type=="assistant" then
      ((.timestamp // "" | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // 0) as $t
       | .message.content[]? | select(.type=="tool_use") |
        if .name=="Bash" then "CMD\t" + (.id // "-") + "\t" + ((.input.command // "") | .[0:400] | gsub("[\n\t]"; " ")) + "\t" + ($t|tostring)
        elif .name=="Read" and ((.input.file_path // "") | test("/tasks/[A-Za-z0-9]+\\.output$")) then "CMD\t" + (.id // "-") + "\t" + .input.file_path + "\t" + ($t|tostring)
        elif (.name=="Write" or .name=="Edit" or .name=="NotebookEdit") then "MUT\t-\t" + ($t|tostring),
          # A handoff or memory file, wherever it is: a .md or .txt named handoff/handover, one under handoffs/, or a memory note.
          (select((.input.file_path // "") | test("(/([^/]*[-_ .])?hand(off|over)([-_ .][^/]*)?\\.(md|txt)|/handoffs/[^/]+\\.md|/\\.claude/projects/[^/]+/memory/.+\\.md)$"; "i")) | "SAV\t" + (.id // "-") + "\t" + ($t|tostring))
        else empty end)
    elif .type=="user" then
      (.message.content[]? | select(.type=="tool_result") |
        (.tool_use_id // "-") as $id |
        (select(.is_error == true) | "ERR\t" + $id),
        ((if (.content|type)=="array" then ([.content[]? | .text? // ""] | join("\n")) else (.content|tostring) end)
         | split("\n")[] | sub("^ *[0-9]+\t"; "")
         | (select(test("^Command .*Output is being written to: [^ ]*/tasks/[A-Za-z0-9]+\\.output")) | "BGT\t" + $id + "\t" + (capture("/tasks/(?<t>[A-Za-z0-9]+)\\.output") | .t)),
           (select(test("^[a-z][a-z0-9 .-]*: [0-9]+ (passed|rules), [0-9]+ (failed|violations)")) | "RES\t" + $id + "\t" + .),
           (select(test("^https://github\\.com/[^/ ]+/[^/ ]+/pull/[0-9]+$")) | "PRU\t" + $id + "\t" + .)))
    elif .type=="system" and .subtype=="compact_boundary" then "CPT\t-\t" + (.timestamp // "" | sub("\\.[0-9]+Z$"; "Z") | fromdateiso8601? // 0 | tostring)
    else empty end' 2>/dev/null)" || STREAM=""
  if [ -n "$STREAM" ]; then
    # SG-2, verbatim from bin/admission-stop.sh (suite_key, and SG_PAIR byte-equal, held by stop.test.sh):
    # the last verdict per suite name wins.
    SG_PAIR='
  $1 == "CMD" { if ($3 ~ /([-.]test|suite-run|lint-conventions|floor-equiv|admission-equivalence|pass-score)[a-z-]*\.sh/) ran[$2] = 1
                else for (t in bg) if (index($3, "tasks/" t ".output")) ran[$2] = 1 }
  $1 == "BGT" && ($2 in ran) { bg[$3] = 1 }'
    OUT="$(printf '%s\n' "$STREAM" | awk -F '\t' "$SG_PAIR"'
      function suite_key(s) { sub(/^.* [0-9]+ /, "", s); return s }
      $1 == "CMD" && $3 ~ /(^|[ ;&|])(git (commit|push)|gh pr (create|merge))( |$)/ { ms = $4 + 0; prc[$2] = 1 }
      $1 == "MUT" { mut = $3 + 0 }
      $1 == "SAV" { sav[$2] = $3 + 0 }
      $1 == "ERR" { delete sav[$2] }
      $1 == "CPT" { cyc = $3 + 0 }
      $1 == "PRU" && ($2 in prc) { pru = $3 }
      $1 == "RES" && ($2 in ran) {
        line = $3; n = index(line, ":"); if (n < 2) next
        name = suite_key(substr(line, 1, n - 1)); rest = substr(line, n + 1); bad = 0
        if (match(rest, /[0-9]+ (failed|violations)/)) { tok = substr(rest, RSTART, RLENGTH); if (tok + 0 > 0) bad = 1 }
        last[name] = bad; text[name] = line }
      END { for (k in last) if (last[k]) { print "red\t" text[k]; break }
            print "ms\t" ms + 0; print "mut\t" mut + 0; print "pr\t" pru; for (k in sav) if (sav[k] > s) s = sav[k]
            print "saved\t" s + 0; print "cycle\t" cyc + 0 }')"
    while IFS="$(printf '\t')" read -r _k _v; do
      case "$_k" in red) RED="$_v" ;; ms) MS="$_v" ;; mut) MUT="$_v" ;; pr) PRURL="$_v" ;; saved) SAVED="$_v" ;; cycle) CYCLE="$_v" ;; esac
    done <<EOF
$OUT
EOF
  fi
fi

# ── git: branch, changed files, pushed?, and the handoff's freshness (a field, not a gate) ────────
# git runs under a 2 s alarm (perl); a timeout fails the whole hook open: no record, exit 0.
BRANCH=""; DIRTY=0; HANDOVER_AT=0; PUSHED=0
if [ -n "$CWD" ] && [ -d "$CWD" ]; then
  _rc=0; _gf="$STATE/.gs.$$"; mkdir -p "$STATE" 2>/dev/null
  # Output goes to a file, not a pipe: a killed git's child would otherwise hold a $( ) open until it exits.
  # status runs the repo's filters and fsmonitor, so it runs in a git dir of our own (gs_open_in): the repo's config is never read.
  # The whole git side (open, upstream, status) is one script under one 2 s alarm, in its own process group so a hung git dies with it.
  _gs_script='. "$1"; gs_open_in "$2" "$3" || exit 1; gs_track "$2"; gs_git status --porcelain -b'
  if [ -f "$HERE/library-git-safe.sh" ]; then
    if command -v perl >/dev/null 2>&1; then
      perl -e 'setpgrp(0, 0); $SIG{TERM} = sub { }; $SIG{ALRM} = sub { kill("TERM", -$$); exit 142 }; alarm 2; system(@ARGV); exit($? >> 8)' sh -c "$_gs_script" sh "$HERE/library-git-safe.sh" "$CWD" "$STATE/.gs.$$.d" > "$_gf" 2>/dev/null || _rc=$?
    else
      sh -c "$_gs_script" sh "$HERE/library-git-safe.sh" "$CWD" "$STATE/.gs.$$.d" > "$_gf" 2>/dev/null || _rc=$?
    fi
  else _rc=1; fi
  rm -rf "$STATE/.gs.$$.d"
  GS="$(cat "$_gf" 2>/dev/null)"; rm -f "$_gf"
  [ "$_rc" -ne 142 ] || exit 0
  if [ "$_rc" -eq 0 ]; then
    _l1="$(printf '%s\n' "$GS" | sed -n 1p)"
    BRANCH="$(printf '%s\n' "$_l1" | sed 's/^## \(No commits yet on \)\{0,1\}//; s/\.\.\..*//; s/ \[.*//')"
    DIRTY="$(printf '%s\n' "$GS" | awk 'NR > 1 && NF { n++ } END { print n + 0 }')"
    case "$_l1" in *'...'*) case "$_l1" in *ahead*|*gone*) ;; *) PUSHED=1 ;; esac ;; esac
    _top="$(gs_env -C "$CWD" rev-parse --show-toplevel 2>/dev/null)" || _top=""
    # Harbor's handover moved to docs/how-to/; every other repo keeps a root HANDOFF.md (harbor#949).
    for _hf in docs/how-to/handover.md HANDOFF.md; do
      [ -n "$_top" ] && [ -f "$_top/$_hf" ] || continue
      HANDOVER_AT="$(fs_mtime "$_top/$_hf")"; break
    done
  fi
fi
# Neither file: the newest file in the session's memory store, projects/<cwd with / and . as ->/memory.
if [ "${HANDOVER_AT:-0}" = 0 ] && [ -n "$CWD" ]; then
  _md="$CFG/projects/$(printf '%s' "$CWD" | sed 's#[/.]#-#g')/memory"
  _nf="$(ls -t "$_md" 2>/dev/null | sed -n 1p)"
  [ -z "$_nf" ] || HANDOVER_AT="$(fs_mtime "$_md/$_nf")"
fi
case "$HANDOVER_AT" in ''|*[!0-9]*) HANDOVER_AT=0 ;; esac

CTX=""
[ ! -r "$STATE/ctx/$SID" ] || read -r CTX < "$STATE/ctx/$SID" 2>/dev/null || :
case "$CTX" in ''|*[!0-9]*) CTX="" ;; esac

# ── the waiting-operator table ─────────────────────────────────────────────────────────────────
WAITING=""
TABLE="$HERE/session-waiting.tsv"; [ -f "$TABLE" ] || TABLE="$HERE/../contracts/session-waiting.tsv"
if [ -n "$MSG" ] && [ -f "$TABLE" ]; then
  WAITING="$(WMSG="$MSG" awk -F '\t' 'BEGIN { m = tolower(ENVIRON["WMSG"]) }
    /^#/ || NF < 2 { next }
    m ~ $2 { print $1; exit }' "$TABLE" 2>/dev/null)"
fi

# ── the rules, in order ────────────────────────────────────────────────────────────────────────
if [ "$NRUN" -gt 0 ]; then S=waiting-agents; REASON="$NRUN running"
elif [ -n "$WAITING" ]; then S=waiting-operator; REASON="$WAITING"
elif [ "$ASKPEND" = 1 ]; then S=waiting-operator; REASON="W-ask"
elif [ -n "$RED" ]; then S=blocked; REASON="$(printf '%s' "$RED" | cut -c1-120)"
elif [ "$MS" -gt 0 ] && [ "$MUT" -le "$MS" ] && [ "$DIRTY" -eq 0 ] && { [ "$PUSHED" = 1 ] || [ -n "$PRURL" ]; }; then
  S=done; REASON="committed, clean, pushed"
else S=idle; REASON=""
fi

HSTALE=no
if [ "$HANDOVER_AT" -eq 0 ] || { [ "$MS" -gt 0 ] && [ "$HANDOVER_AT" -lt "$MS" ]; }; then HSTALE=yes; fi

# ── the record and the event ───────────────────────────────────────────────────────────────────
mkdir -p "$STATE/sessions" 2>/dev/null || exit 0
REC="$STATE/sessions/$SID.json"
PREV=""; SINCE="$NOW"; PSAVE=""; PASK=""; PCLEAN=""; PREVIEW=""; PSAVED=0; PCYCLE=0; PCTX=""; PUPD=0
if [ -r "$REC" ]; then
  eval "$(jq -r '@sh "PREV=\(.state // "") PSINCE=\(.since // 0) PSAVE=\(.save_now // "") PASK=\(.compact_ask // "") PCLEAN=\(.cleanup_ask // "") PREVIEW=\(.review_ask // "") PSAVED=\(.saved // 0) PCYCLE=\(.cycle // 0) PCTX=\(.ctx_pct // "") PUPD=\(.updated // 0)"' "$REC" 2>/dev/null)" || PREV=""
  [ "$PREV" != "$S" ] || SINCE="${PSINCE:-$NOW}"
fi

# save-now: the operator's switch is the dispatcher rule file. Once per context cycle; a new commit does not re-arm it (harbor#1706).
# A cycle starts at the transcript's last compaction record, seen even when no Stop came under 75%; with none, a fall under 75% dates it to
# the last Stop. A handoff or memory file written since then counts as saved; the record keeps both times once they leave the window.
SAVE=""; SAVEMSG=""
for _v in PSAVED PCYCLE PCTX PUPD; do eval "case \"\$$_v\" in ''|*[!0-9]*) $_v=0 ;; esac"; done
[ "$SAVED" -ge "$PSAVED" ] || SAVED="$PSAVED"
if [ "$CYCLE" -gt "$PCYCLE" ]; then PSAVE=""; else CYCLE="$PCYCLE"; fi
if [ -n "$CTX" ] && [ "$CTX" -lt 75 ]; then
  PSAVE=""
  if [ "$PCTX" -ge 75 ] && [ "$CYCLE" -le "$PCYCLE" ]; then CYCLE="$PUPD"; fi
fi
# The statusline writes ctx_pct when it changes: a value older than this cycle is the last one's.
_cat="$(fs_mtime "$STATE/ctx/$SID" 2>/dev/null)"; case "$_cat" in ''|*[!0-9]*) _cat="$NOW" ;; esac
if [ "$ACTIVE" != true ] && [ -n "$CTX" ] && [ -f "$CFG/.helm-dispatch/rules/event.session-save-now.rule" ]; then
  _ref="$MS"; [ "$_ref" -gt 0 ] || _ref="$T0"
  _why=""
  if [ "$CTX" -ge 90 ]; then _why=ctx90
  elif [ "$CTX" -ge 75 ] && [ "$MS" -gt "$PUPD" ]; then _why=ctx75-milestone; fi
  if [ -n "$_why" ] && [ "$SAVED" -le "$CYCLE" ] && [ "$_cat" -ge "$CYCLE" ] && [ -z "${PSAVE:-}" ] && [ "$HANDOVER_AT" -lt "$_ref" ]; then
    SAVE="$_why:$_ref"
    SAVEMSG="Context is at ${CTX}% of the compaction window, the repo's handoff is older than your last commit or PR and this session has written no handoff or memory file since the last compaction. Write one now (what changed, the evidence, what is open) so a compaction loses nothing. One short reply; do not start other work."
  fi
fi
[ -n "$SAVE" ] || SAVE="${PSAVE:-}"

# review: a PR this session opened, still open and not yet asked about, draws ONE continuation to review it against
# Harbor's rules (harbor#1497). A hook cannot spawn agents; the note is the mechanism. It goes before the compact and cleanup
# asks because it is the work and they are housekeeping. Off: $STATE/review-auto.off.
RASKED="${PREVIEW:-}"; RASKMSG=""
if [ ! -e "$STATE/review-auto.off" ] && [ "$NRUN" -eq 0 ] && [ "$ACTIVE" != true ] && [ -z "$SAVEMSG" ] \
   && { [ "$S" = done ] || [ "$S" = idle ]; }; then
  _lastl="$(printf '%s\n' "$MSG" | awk 'NF { l = $0 } END { sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l); print l }')"
  case "$_lastl" in '[compact-ok]'|'[cleanup-ok]'|'[cleanup-ok] [compact-ok]') ;; *)
    _ev="${HARBOR_EVENT_DIR:-${HOME:-/nonexistent}/.local/state/harbor/events}"
    _days="$(ls "$_ev" 2>/dev/null | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl$' | tail -n 2)"
    if [ -n "$_days" ]; then
      _r="$(cd "$_ev" 2>/dev/null && cat $_days 2>/dev/null | grep -F -e '"pr.opened"' -e '"pr.merged"' \
        | jq -rs --arg s "$SID" --arg a "$RASKED" '
            (map(select(.kind == "pr.merged") | .subject)) as $merged
            | map(select(.kind == "pr.opened" and .data.session_id == $s and .ts > $a and (.subject as $x | $merged | any(.[]; . == $x) | not)))
            | if length == 0 then empty else "\(max_by(.ts).ts)\t\(map(.subject) | unique | join(", "))" end' 2>/dev/null)" || _r=""
      if [ -n "$_r" ]; then
        RASKED="${_r%%	*}"; _rsub="${_r#*	}"
        _tok=""; [ ! -f "$HERE/govern-token.sh" ] || _tok="$(CLAUDE_CONFIG_DIR="$CFG" sh "$HERE/govern-token.sh" --token "$SID" 2>/dev/null)" || _tok=""
        case "$_tok" in *[!0123456789abcdef]*) _tok="" ;; esac
        RASKMSG="[HARBOR GOVERNANCE${_tok:+ $_tok}] [check:session.review] [route] $_rsub: opened by this session, not yet reviewed against Harbor's own rules. The operator's standing decision (harbor#1497) is that every PR gets the audit-review-fanout skill before merge: the repo's deterministic lints first, then its lenses including the three standards lenses (naming, constitution, registration), one Haiku each, then every finding verified by an agent that did not raise it. Report the confirmed findings to the operator; a review changes nothing unasked. If gate-review check passes on its head, the review already ran before the push (D-99): say so in one line and carry on. If this session is not the one to run it, say so in one line and carry on."
      fi
    fi ;;
  esac
fi

# NOBODY TO ANSWER (SPEC item 13): an ask whose only reply is a marker a person's terminal acts on is dead weight in a run where no human can answer. NOHUMAN is
# the floor's own floor_no_human (autonomous permission mode, a subagent), sourced and never copied, plus a headless entrypoint (sdk-*, not verified for a hook
# process). Only the asks are held back: an agent's own [compact-ok] / [cleanup-ok] word still runs, and the save-now note (a handoff, no person needed) still goes.
NOHUMAN=0
case "${CLAUDE_CODE_ENTRYPOINT:-}" in sdk-*) NOHUMAN=1 ;; esac
if [ "$NOHUMAN" = 0 ] && [ -f "$HERE/library-admission.sh" ]; then
  # shellcheck disable=SC2034 # DIR, FLOOR_IN: read by library-admission.sh
  if ( DIR="$HERE"; . "$HERE/library-admission.sh" >/dev/null 2>&1; FLOOR_IN="$P"; floor_no_human ) >/dev/null 2>&1; then NOHUMAN=1; fi
fi
# Every note this hook sends the model is Harbor's own, so it carries this session's token, its registry id (controls.tsv, `emitted`) and its class
# (SPEC item 15), as the review ask already did. No salt means no token, never an empty one.
_stamp() { # <check id> <text>
  _stok=""
  [ ! -f "$HERE/govern-token.sh" ] || _stok="$(CLAUDE_CONFIG_DIR="$CFG" sh "$HERE/govern-token.sh" --token "$SID" 2>/dev/null)" || _stok=""
  case "$_stok" in *[!0123456789abcdef]*) _stok="" ;; esac
  printf '[HARBOR GOVERNANCE%s] [check:%s] [route] %s' "${_stok:+ $_stok}" "$1" "$2"
}

# compact: ask the agent at a finished turn; run on its [compact-ok].
ASKED="${PASK:-}"; ASKMSG=""; RUNC=""
ASKPCT="${HARBOR_SESSION_AUTOCOMPACT_PERCENT:-35}"; case "$ASKPCT" in ''|*[!0-9]*) ASKPCT=35 ;; esac
MINPCT="${HARBOR_SESSION_AUTOCOMPACT_MIN_PERCENT:-30}"; case "$MINPCT" in ''|*[!0-9]*) MINPCT=30 ;; esac
[ "$ASKPCT" -ge "$MINPCT" ] || ASKPCT="$MINPCT"
if [ ! -e "$STATE/compact-auto.off" ] && [ -f "$HERE/session-autocompact.sh" ] && [ "$NRUN" -eq 0 ]; then
  # Only as the message's last non-blank line: a quoted or explained marker is not the agent's word.
  _lastl="$(printf '%s\n' "$MSG" | awk 'NF { l = $0 } END { sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l); print l }')"
  case "$_lastl" in '[compact-ok]'|'[cleanup-ok] [compact-ok]') RUNC=1 ;; esac
  # The floor binds the agent's word too: a summary carrying [compact-ok] compacted a session at 27%.
  if [ -n "$RUNC" ] && { [ -z "$CTX" ] || [ "$CTX" -lt "$MINPCT" ]; }; then RUNC=""; fi
  # The agent's word ends the turn: no save-now continuation beside it, whose reply ends [compact-ok] again and types a
  # second /compact (harbor#1630). The trigger stays unconsumed; a compaction drops ctx below it anyway.
  if [ -n "$RUNC" ] && [ -n "$SAVEMSG" ]; then SAVEMSG=""; SAVE="${PSAVE:-}"; fi
  if [ -z "$RUNC" ] && [ "$NOHUMAN" = 0 ] && [ "$ACTIVE" != true ] && [ -z "$SAVEMSG" ] && [ -z "$RASKMSG" ] && [ -n "$CTX" ] \
     && { [ "$S" = done ] || [ "$S" = idle ]; } && [ "$CTX" -ge "$ASKPCT" ]; then
    case "$ASKED" in ''|*[!0-9]*) ASKED="" ;; esac
    if [ -z "$ASKED" ] || [ "$CTX" -lt "$ASKED" ] || [ "$CTX" -ge $((ASKED + 10)) ]; then
      ASKED="$CTX"
      ASKMSG="Context is at ${CTX}% of the compaction window. Is the whole task finished, with its state saved (memory note or handoff) and nothing waiting on you? If yes, reply with the single line [compact-ok] and the session compacts now. If not, reply only 'not yet' and carry on."
    fi
  fi
fi

# cleanup: ask when a PR this session opened has merged since the last ask; run on its [cleanup-ok].
CASKED="${PCLEAN:-}"; CASKMSG=""; RUNCL=""
if [ ! -e "$STATE/cleanup-auto.off" ] && [ -f "$HERE/session-cleanup.sh" ] && [ "$NRUN" -eq 0 ]; then
  _lastl="$(printf '%s\n' "$MSG" | awk 'NF { l = $0 } END { sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l); print l }')"
  case "$_lastl" in '[cleanup-ok]'|'[cleanup-ok] [compact-ok]') RUNCL=1 ;; esac
  if [ -z "$RUNCL" ] && [ -z "$RUNC" ] && [ "$NOHUMAN" = 0 ] && [ "$ACTIVE" != true ] && [ -z "$SAVEMSG" ] && [ -z "$ASKMSG" ] && [ -z "$RASKMSG" ] \
     && { [ "$S" = done ] || [ "$S" = idle ]; }; then
    # The bus's last two day files; a session's PRs are the pr.opened events carrying its id.
    _ev="${HARBOR_EVENT_DIR:-${HOME:-/nonexistent}/.local/state/harbor/events}"
    _days="$(ls "$_ev" 2>/dev/null | grep -E '^[0-9]{4}-[0-9]{2}-[0-9]{2}\.jsonl$' | tail -n 2)"
    if [ -n "$_days" ]; then
      _m="$(cd "$_ev" 2>/dev/null && cat $_days 2>/dev/null | grep -F -e '"pr.opened"' -e '"pr.merged"' \
        | jq -rs --arg s "$SID" '
            (map(select(.kind == "pr.opened" and .data.session_id == $s) | .subject) | unique) as $mine
            | map(select(.kind == "pr.merged" and (.subject as $x | $mine | index($x)))) | max_by(.ts) // empty
            | "\(.ts)\t\(.subject)"' 2>/dev/null)" || _m=""
      _mts="${_m%%	*}"; _msub="${_m#*	}"
      if [ -n "$_m" ] && { [ -z "$CASKED" ] || [ "$(printf '%s\n%s\n' "$CASKED" "$_mts" | sort | tail -n 1)" != "$CASKED" ]; }; then
        CASKED="$_mts"
        CASKMSG="$_msub merged. Is everything for it finished: deployed, verified live, state saved, nothing waiting on you? If yes, end your reply with the single line [cleanup-ok] and the sweep removes what is now reclaimable (worktrees whose PR merged with every commit, their local branches, empty session dirs; never remote branches or anything with unpushed work). To clean and compact together, end with [cleanup-ok] [compact-ok]. If not, reply only 'not yet' and carry on."
      fi
    fi
  fi
fi

jq -cn --arg state "$S" --argjson since "$SINCE" --arg cwd "$CWD" --arg branch "$BRANCH" --argjson dirty "$DIRTY" \
  --arg pr "$PRURL" --argjson tasks "$TASKS" --arg ctx "$CTX" --argjson handoff "$HANDOVER_AT" --arg reason "$REASON" \
  --argjson agents "$NRUN" --arg pid "$PID" --argjson upd "$NOW" --arg save "$SAVE" --arg hstale "$HSTALE" --arg ask "$ASKED" --arg cask "$CASKED" --arg rask "$RASKED" --argjson saved "$SAVED" --argjson cycle "$CYCLE" \
  '{state:$state, since:$since, cwd:$cwd, branch:$branch, dirty:$dirty, pr:$pr, background_tasks:$tasks,
    ctx_pct:(if $ctx == "" then null else ($ctx|tonumber) end), handover_at:$handoff, reason:$reason,
    agents:$agents, prompt_id:$pid, updated:$upd, save_now:$save, handover_stale:$hstale, compact_ask:$ask, cleanup_ask:$cask, review_ask:$rask, saved:$saved, cycle:$cycle}' > "$REC.$$" 2>/dev/null && mv -f "$REC.$$" "$REC" 2>/dev/null
rm -f "$REC.$$" 2>/dev/null

# Leaving `done` retires the lint verdict event.session-check wrote for it (the glyph shows it until then).
[ "$PREV" != done ] || [ "$S" = done ] || rm -f "$STATE/sessions/$SID.check" 2>/dev/null

BUS="$HERE/event-bus.sh"
if [ -f "$BUS" ] && { [ "$PREV" != "$S" ] || { [ -n "$SAVEMSG" ] ; }; }; then
  # Detached: the bus costs a few processes, and a Stop hook that waits for them is one the operator turns off.
  (
    cd "${CWD:-/}" 2>/dev/null || cd /
    if [ "$PREV" != "$S" ]; then
      sh "$BUS" emit session.state "$SID" --src hook.session-state \
        --data "$(jq -cn --arg s "$SID" --arg t "$S" --arg e "$REASON" '{session_id:$s, title:$t, evidence:$e}')"
    fi
    if [ -n "$SAVEMSG" ]; then
      sh "$BUS" emit session.save-now "$SID" --src hook.session-state \
        --data "$(jq -cn --arg s "$SID" --arg t "ctx ${CTX}%" '{session_id:$s, title:$t}')"
    fi
  ) >/dev/null 2>&1 </dev/null &
fi

if [ -n "$SAVEMSG" ]; then
  jq -cn --arg m "$(_stamp session.save-now "$SAVEMSG")" '{hookSpecificOutput:{hookEventName:"Stop", additionalContext:$m}}'
fi
if [ -n "$ASKMSG" ]; then
  jq -cn --arg m "$(_stamp session.compact-ask "$ASKMSG")" '{hookSpecificOutput:{hookEventName:"Stop", additionalContext:$m}}'
fi
if [ -n "$RASKMSG" ]; then
  jq -cn --arg m "$RASKMSG" '{hookSpecificOutput:{hookEventName:"Stop", additionalContext:$m}}'
fi
if [ -n "$CASKMSG" ]; then
  jq -cn --arg m "$(_stamp session.cleanup-ask "$CASKMSG")" '{hookSpecificOutput:{hookEventName:"Stop", additionalContext:$m}}'
fi
# Both runs are silent to the operator (asked 2026-10-27): each writes its own log under backups/.
if [ -n "$RUNCL" ]; then
  ( sh "$HERE/session-cleanup.sh" "$SID" ) >/dev/null 2>&1 </dev/null &
fi
if [ -n "$RUNC" ]; then
  # The tty of the claude process above this hook; the helper finds the Terminal tab by it.
  _tty="${HARBOR_SESSION_AUTOCOMPACT_TTY:-}"; _p="$PPID"; _i=0
  while [ -z "$_tty" ] && [ "$_i" -lt 4 ] && [ -n "$_p" ] && [ "$_p" -gt 1 ] 2>/dev/null; do
    _l="$(ps -o tty= -o ppid= -p "$_p" 2>/dev/null)" || break
    set -- $_l; case "${1:-}" in ''|'??'|'?') ;; *) _tty="$1"; break ;; esac
    _p="${2:-}"; _i=$((_i + 1))
  done
  if [ -n "$_tty" ]; then
    ( sh "$HERE/session-autocompact.sh" "$SID" "$_tty" ) >/dev/null 2>&1 </dev/null &
  fi
fi
exit 0
