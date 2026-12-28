#!/usr/bin/env sh
# tasks.test.sh (harbor#1648) — bin/status-tasks.sh: the PLAN.md task plans the console panel and the statusline token read.
# Every plan lives in a temp root; nothing under ~/Deliverables is read. Red proofs, 2026-11-29, each flipped by hand and watched red:
# done counted from `[ ]` instead of `[x]` (4 red), the session match in token dropped (2), the kind check in parse removed (the
# not-mine line), the malformed exit forced to 0 (the exit-1 line), the slug cap removed (the 24-column line).
. "$(dirname "$0")/../../lib/core.sh"; t_init
TOOL="$T_ROOT/bin/status-tasks.sh"
ROOT="$T_TMP/deliv"
run() { HARBOR_STATUS_TASKS_ROOT="$ROOT" HARBOR_TEST_NOW=1795953600 sh "$TOOL" "$@" 2>&1; }
runs() { _s="$1"; shift; CLAUDE_CODE_SESSION_ID="$_s" HARBOR_STATUS_TASKS_ROOT="$ROOT" HARBOR_TEST_NOW=1795953600 sh "$TOOL" "$@"; }  # <session> <args…>
EXIT() { HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" "$@" >/dev/null 2>&1; echo $?; }
plan() { # <dir> <session> <status> <done> <todo> [title] — a hand-written plan
  mkdir -p "$ROOT/$1"
  { printf -- '---\nkind: task-plan\ntitle: %s\nstatus: %s\nsession: %s\n---\n\n## Checklist\n' "${6:-Plan $1}" "$3" "$2"
    _i=0; while [ "$_i" -lt "$4" ]; do printf -- '- [x] done %s\n' "$_i"; _i=$((_i + 1)); done
    _i=0; while [ "$_i" -lt "$5" ]; do printf -- '- [ ] todo %s\n' "$_i"; _i=$((_i + 1)); done
    printf -- '\n## Validation\n- `sh bin/x.test.sh` → x: 3 passed, 0 failed\n'
  } > "$ROOT/$1/PLAN.md"
}

t_section "new: one folder per task, stamped with the session"
P="$(CLAUDE_CODE_SESSION_ID=abc-123 run new flow-dlt "Flow DLT setup research")"
t_eq "the plan lands in <root>/<day>-<slug>/PLAN.md" "$ROOT/2026-11-29-flow-dlt/PLAN.md" "$P"
t_has "...declares its kind" "$(cat "$P")" "kind: task-plan"
t_has "...carries the session" "$(cat "$P")" "session: abc-123"
t_has "...starts active" "$(cat "$P")" "status: active"
t_has "...with the scope axes" "$(cat "$P")" "- Purpose (the decision this feeds):"
echo "edited by hand" >> "$P"
t_eq "a second new returns the same path" "$P" "$(CLAUDE_CODE_SESSION_ID=abc-123 run new flow-dlt "Other title")"
t_has "...and leaves the plan as it was" "$(cat "$P")" "edited by hand"
t_has "a session id with a shell character is not written" "$(cat "$(CLAUDE_CODE_SESSION_ID='a;b' run new odd-session "T")")" "session: -"
t_exit "an uppercase slug is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" new Flow "T"
t_exit "a slug of 49 characters is refused" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" new "$(printf 'a%.0s' $(seq 1 49))" "T"
t_exit "a slug of 48 characters is accepted" 0 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" new "$(printf 'b%.0s' $(seq 1 48))" "T"
t_exit "an empty title is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" new ok-slug ""
rm -rf "$ROOT"

t_section "list: progress is counted from the checkboxes"
plan 2026-11-01-alpha s1 active 3 8
plan 2026-11-02-beta s2 done 4 0
J="$(run list --json)"
t_eq "an active plan is listed" 1 "$(printf '%s' "$J" | jq length)"
t_eq "...with its done count" 3 "$(printf '%s' "$J" | jq '.[0].done')"
t_eq "...and its total" 11 "$(printf '%s' "$J" | jq '.[0].total')"
t_eq "...and the slug without its date" alpha "$(printf '%s' "$J" | jq -r '.[0].slug')"
t_eq "--all includes the done plan" 2 "$(run list --json --all | jq length)"
t_has "the text view shows d/t" "$(run list)" "3/11"
mkdir -p "$ROOT/notes"; printf '# my own plan\n- [ ] not a task plan\n' > "$ROOT/notes/PLAN.md"
t_eq "a PLAN.md without kind: task-plan is not mine, and is skipped" 1 "$(run list --json | jq length)"
plan 2026-11-03-gamma s3 active 0 1 "Tab	in	title"
t_has "a tab in the title cannot split the row" "$(run list --json | jq -r '.[] | select(.slug == "gamma") | .title')" "Tab in title"
rm -rf "$ROOT"
t_has "an empty root says so" "$(run list)" "no active task plans"
t_exit "...and is not an error" 0 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" list

t_section "a malformed plan is named, never counted as 0/0"
plan 2026-11-04-bad s4 busy 1 1
J="$(run list --json)"
t_eq "an unknown status is malformed" malformed "$(printf '%s' "$J" | jq -r '.[0].state')"
t_has "...with the reason" "$(printf '%s' "$J" | jq -r '.[0].problem')" 'status is "busy"'
t_eq "...and list exits 1" 1 "$(EXIT list)"
rm -rf "$ROOT"; mkdir -p "$ROOT/2026-11-05-empty"
printf -- '---\nkind: task-plan\ntitle: Empty\nstatus: active\n---\n' > "$ROOT/2026-11-05-empty/PLAN.md"
t_has "a plan with no checklist items is malformed" "$(run list)" "MALFORMED: no checklist items"
rm -rf "$ROOT"

t_section "validation: rows of command -> expected outcome, written at scope time (harbor#1833, D-104)"
P="$(CLAUDE_CODE_SESSION_ID=abc-123 HARBOR_STATUS_TASKS_ROOT="$ROOT" HARBOR_TEST_NOW=1798372800 sh "$TOOL" new val-new "Fresh plan")"  # 2026-12-27, after the cut
t_has "new writes a Validation block" "$(cat "$P")" "## Validation"
t_has "...malformed until its rows are written" "$(run list)" "MALFORMED: no Validation rows"
sed 's/^- `<command>` → <expected outcome>$/- `sh bin\/y.test.sh` → y: 0 failed/' "$P" > "$P.t" && mv "$P.t" "$P"
t_hasnt "a filled row makes it well formed" "$(run list)" "MALFORMED"
t_eq "validation prints each row as command TAB expected" "sh bin/y.test.sh	y: 0 failed" "$(run validation "$P")"
rm -rf "$ROOT"
plan 2026-12-22-noval s5 active 1 1
_f="$ROOT/2026-12-22-noval/PLAN.md"; sed '/^## Validation/,$d' "$_f" > "$_f.t" && mv "$_f.t" "$_f"
t_has "a plan with no Validation block is malformed" "$(run list)" "MALFORMED: no Validation rows"
t_eq "...and validation exits 1 on it" 1 "$(EXIT validation "$_f")"
printf -- '\n## Validation\n- run the tests and see\n' >> "$_f"
t_has "a row with no backticked command and arrow does not count" "$(run list)" "MALFORMED: no Validation rows"
rm -rf "$ROOT"; mkdir -p "$ROOT/2026-12-01-old"
printf -- '---\nkind: task-plan\ntitle: Old\nstatus: active\ncreated: 2026-12-01\n---\n\n## Checklist\n- [ ] a\n' > "$ROOT/2026-12-01-old/PLAN.md"
t_hasnt "a plan created before the contract (2026-12-21) is not refused for it" "$(run list)" "MALFORMED"
t_exit "validation of a missing file is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" validation "$ROOT/nope.md"
rm -rf "$ROOT"

t_section "token: only this session's newest active plan"
plan 2026-11-06-mine s-me active 4 7
plan 2026-11-07-theirs s-other active 1 1
plan 2026-11-08-finished s-me done 5 0
t_eq "this session's active plan" "task mine 4/11" "$(runs s-me token s-me)"
t_eq "another session sees only its own" "task theirs 1/2" "$(runs s-other token s-other)"
t_eq "a session with no plan gets nothing" "" "$(runs s-none token s-none)"
t_eq "a session id with a shell character gets nothing" "" "$(runs 'x' token 'x;rm')"
plan 2026-11-09-a-very-long-slug-for-the-statusline-cap s-long active 0 1
t_eq "a long slug is capped at 24 columns" "task a-very-long-slug-for-th… 0/1" "$(runs s-long token s-long)"
t_exit "token with no argument is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" token

t_section "plan: the path of this session's newest active plan, for gate-review's plan check"
t_eq "this session's active plan path" "$ROOT/2026-11-06-mine/PLAN.md" "$(runs s-me plan s-me)"
t_eq "another session's plan is not mine" "$ROOT/2026-11-07-theirs/PLAN.md" "$(runs s-other plan s-other)"
t_eq "a session with no plan gets nothing" "" "$(runs s-none plan s-none)"
t_eq "a session id with a shell character gets nothing" "" "$(runs 'x' plan 'x;rm')"
t_exit "plan with no argument is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" plan
t_exit "an unknown command is a usage error" 2 env HARBOR_STATUS_TASKS_ROOT="$ROOT" sh "$TOOL" frobnicate

t_done
