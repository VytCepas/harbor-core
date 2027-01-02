#!/usr/bin/env sh
# max-lane.test.sh (harbor#1980) — the max lane of bin/gate-review.sh (D-111). A head that no review covers passes only when both hold: the
# session runs at max effort, and the operator's switch file exists. Its commit status says that nobody reviewed it. A reviewed head is told
# as before, and a review that left something confirmed unfixed still stops its head.
. "$(dirname "$0")/../../lib/core.sh"; t_init
Q="$T_TMP/q"; ST="$HOME/.local/state/harbor"; SHIM="$T_TMP/shim"; mkdir -p "$Q/bin" "$ST" "$SHIM"
for _f in gate-review.sh library-log.sh library-gate.sh status-tasks.sh library-fs.sh; do cp "$T_ROOT/bin/$_f" "$Q/bin/"; done
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s/gh.log"\n' "$T_TMP" > "$SHIM/gh"; chmod +x "$SHIM/gh"; : > "$T_TMP/gh.log"
q() { git -C "$Q" -c user.name=t -c user.email=t@t.invalid "$@"; }
q init -q -b main; q remote add origin https://github.com/acme/widgets.git; q add -A; q commit -qm base; q update-ref refs/remotes/origin/main HEAD
q checkout -qb topic; echo x > "$Q/a.c"; q add -A; q commit -qm code
# gr <effort> <args>: gate-review in a session of that effort; the output on stdout, the exit code in $T_TMP/rc
gr() { _e="$1"; shift; ( cd "$Q" && env PATH="$SHIM:$PATH" CLAUDE_EFFORT="$_e" HARBOR_GATE_REVIEW_EVIDENCE=off HARBOR_GATE_REVIEW_PLAN=off \
  sh bin/gate-review.sh "$@" 2>&1; echo $? > "$T_TMP/rc" ); }
rc() { gr "$@" >/dev/null; cat "$T_TMP/rc"; }
on() { : > "$ST/max-lane.on"; }; off() { rm -f "$ST/max-lane.on"; }
posted() { grep -c 'statuses/' "$T_TMP/gh.log" || :; }

t_section "both are needed: max effort, and the operator's switch"
off; t_eq "max effort alone: refused as before" 1 "$(rc max check)"
on; for _e in high xhigh low '' MAX maximum; do t_eq "the switch at effort '$_e': refused as before" 1 "$(rc "$_e" check)"; done
t_eq "max effort and the switch: the head passes" 0 "$(rc max check)"
t_has "...and is told as not reviewed" "$(gr max check)" "NOT REVIEWED"

t_section "the switch is the operator's own folder, not one a session names"
off; mkdir -p "$T_TMP/own"; : > "$T_TMP/own/max-lane.on"; export HARBOR_STATUS_DIR="$T_TMP/own"
t_eq "a switch under HARBOR_STATUS_DIR: refused" 1 "$(rc max check)"
t_eq "...and nothing is posted" 1 "$(rc max post)"; unset HARBOR_STATUS_DIR

t_section "the status on GitHub says that nobody reviewed the head"
off; t_eq "without the lane nothing is posted" 1 "$(rc max post)"
t_eq "...and GitHub is never called" 0 "$(posted)"
on; t_eq "in the lane the status is set" 0 "$(rc max post)"
t_has "...as agent-review success, which the merge gate reads" "$(cat "$T_TMP/gh.log")" "-f state=success -f context=agent-review"
t_has "...with the truth in its description" "$(cat "$T_TMP/gh.log")" "-f description=NOT REVIEWED"

t_section "a review keeps its say"
gr max record 2 'two confirmed, not fixed' >/dev/null
t_eq "confirmed and unfixed: stopped in the lane too" 1 "$(rc max check)"
t_eq "...and no status for it" 1 "$(rc max post)"
REC="$Q/.git/gate-review/$(q rev-parse HEAD)"; cp "$REC" "$T_TMP/rec"
: > "$REC"; t_eq "an empty record says nothing about the findings: stopped" 1 "$(rc max check)"
printf 'v2\t1\t\tsummary\t-\n' > "$REC"; t_eq "a record with no count: stopped" 1 "$(rc max check)"
cp "$T_TMP/rec" "$REC"; chmod 000 "$REC"; t_eq "a record nobody can read: stopped" 1 "$(rc max check)"; chmod 600 "$REC"
gr max record 0 'fixed' >/dev/null; : > "$T_TMP/gh.log"
t_has "a reviewed head is told as reviewed" "$(gr max check)" "reviewed at"
gr max post >/dev/null
t_has "...and its status names the review" "$(cat "$T_TMP/gh.log")" "-f description=reviewed at"
off; t_eq "...with the lane off as well" 0 "$(rc high check)"
t_done
