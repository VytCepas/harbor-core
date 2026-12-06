#!/usr/bin/env sh
# reconcile-parallel.test.sh (124ey1kjcu0 P6) — bin/status-obligations.sh reconcile reads gh several at a time (GH_PAR), answered
# in row order. Split from reconcile.test.sh, which sits at its 500-line budget; the stubs and helpers are that suite's.
# THE RED-PROOF IS IN THE SUITE: the case runs against the real script (must print ok) and a copy with GH_PAR=1 (must not).
. "$(dirname "$0")/../../lib/core.sh"; t_init

BIN="$T_ROOT/bin/status-obligations.sh"; KINDS="$T_ROOT/contracts/obligation-kinds.tsv"
W="$T_TMP/w"; EV="$W/ev"; OB="$W/ob"; FIX="$W/fix"; STUBS="$T_TMP/stubs"; MUTD="$T_TMP/mut"
NOW=2026-10-06T02:00:00Z; N=0; D=2026-10-06.jsonl; EMPTY='{}'
STUB_FIX="$FIX"; export STUB_FIX

# Poison: the real tools must never run. A stub is reached only through its knob.
for _c in gh claude launchctl; do
  printf '#!/bin/sh\necho %s >> "%s/touched"\nexit 1\n' "$_c" "$T_TMP" > "$T_BIN/$_c"; chmod +x "$T_BIN/$_c"
done
mkdir -p "$STUBS" "$MUTD"
cat > "$STUBS/gh" <<'EOF'
#!/bin/sh
echo "$*" >> "$STUB_FIX/gh.calls"
mkdir -p "$STUB_FIX/inflight"; : > "$STUB_FIX/inflight/$$"; ls "$STUB_FIX/inflight" | wc -l | tr -d ' ' >> "$STUB_FIX/gh.peak"; sleep 1; rm -f "$STUB_FIX/inflight/$$"
[ "$1 $2" = "pr view" ] || exit 2
[ -f "$STUB_FIX/pr-$3" ] || exit 1
cat "$STUB_FIX/pr-$3"
EOF
printf '#!/bin/sh\nexit 1\n' > "$STUBS/claude"; printf '#!/bin/sh\nexit 1\n' > "$STUBS/sessions"
chmod +x "$STUBS"/*
ln -sf "$T_ROOT/bin/library-log.sh" "$MUTD/library-log.sh"; ln -sf "$T_ROOT/bin/library-fs.sh" "$MUTD/library-fs.sh"; ln -sf "$T_ROOT/bin/event-bus.sh" "$MUTD/event-bus.sh"

fresh() { rm -rf "$W"; mkdir -p "$EV" "$OB" "$FIX/sweep"; N=0; }
ev() { N=$((N + 1)); printf '{"id":"e%s","ts":"%s","src":"cli","kind":"%s","subject":"%s","repo":"harbor","cause":"","data":%s}\n' "$N" "$1" "$2" "$3" "${4:-$EMPTY}" >> "$EV/$D"; }
rec() {
  env HARBOR_EVENT_DIR="$EV" HARBOR_STATUS_OBLIGATION_DIR="$OB" HARBOR_STATUS_OBLIGATION_NOW="$NOW" HARBOR_STATUS_OBLIGATION_KINDS="$KINDS" \
    HARBOR_STATUS_OBLIGATION_GH="$STUBS/gh" HARBOR_STATUS_OBLIGATION_CLAUDE="$STUBS/claude" HARBOR_STATUS_OBLIGATION_SESSIONS="$STUBS/sessions" \
    HARBOR_STATUS_OBLIGATION_HOUSEKEEPING="$FIX/sweep/.helm-sweep.jsonl" HARBOR_STATUS_OBLIGATION_TRANSCRIPTS="$FIX/tr" sh "$X" reconcile 2>&1
}
src() { jq -r ".[\"$1\"].$2" "$OB/sources.json"; }
calls() { cat "$FIX/$1.calls" 2>/dev/null | wc -l | tr -d ' '; }
BAD=""
chk() { [ "$3" = "$2" ] || BAD="$BAD [$1: want '$2', got '$3']"; }
verdict() { printf '%s' "${BAD:-ok}"; BAD=""; }

# Twelve one-second reads overlap (a peak above one, never above the cap) and every row still gets its own answer.
case_parallel() { X="$1"; fresh; _i=0
  while [ "$_i" -lt 12 ]; do _i=$((_i + 1)); ev 2026-10-06T01:00:00Z pr.opened "VytCepas/harbor#$_i"; printf MERGED > "$FIX/pr-$_i"; done
  rec >/dev/null
  _peak="$(sort -n "$FIX/gh.peak" 2>/dev/null | tail -n 1)"
  chk "twelve reads, one each" 12 "$(calls gh)"
  chk "every row closed by its own answer" 12 "$(jq -r '[.obligations[] | select(.state == "closed" and .closed_by == "reconcile")] | length' "$OB/current.json")"
  chk "gh-pr answered ok" true "$(src gh-pr ok)"
  [ "${_peak:-0}" -ge 2 ] || BAD="$BAD [the reads did not overlap: peak ${_peak:-none}]"
  [ "${_peak:-0}" -le 6 ] || BAD="$BAD [more than six reads at once: peak $_peak]"
  verdict; }

t_section "gh reads run in parallel, bounded, with the serial answers"
t_eq "the real script" ok "$(case_parallel "$BIN")"
awk -v from='GH_PAR=6 ' -v to='GH_PAR=1 ' 'BEGIN { RS = "\001" } { i = index($0, from); if (i == 0) exit 3; printf "%s%s%s", substr($0, 1, i - 1), to, substr($0, i + length(from)) }' \
  "$BIN" > "$MUTD/status-obligations.sh" && ! cmp -s "$BIN" "$MUTD/status-obligations.sh" \
  || t_fail "mutation target not found or changed nothing: GH_PAR=6"
[ "$(case_parallel "$MUTD/status-obligations.sh")" != ok ] && t_pass || t_fail "RED: serial gh reads still passed the case"

# More live rows than GH_MAX, the oldest of them open for good: the approval (operator-owned) is read first, and the
# cursor brings the youngest pr row round on the next run. Oldest-first alone reads neither, ever.
case_starve() { X="$1"; fresh; _i=0
  while [ "$_i" -lt 30 ]; do _i=$((_i + 1)); ev "2026-10-06T00:$(printf %02d "$_i"):00Z" pr.opened "VytCepas/harbor#$_i" '{"session_id":"s1"}'; printf OPEN > "$FIX/pr-$_i"; done
  printf MERGED > "$FIX/pr-30"
  ev 2026-10-06T01:00:00Z approval.open merge-99 '{"link":"https://github.com/VytCepas/harbor/pull/99"}'; printf MERGED > "$FIX/pr-99"
  rec >/dev/null
  chk "the approval behind 30 open rows is read and closed" closed "$(jq -r '.obligations[] | select(.id == "approval:merge-99") | .state' "$OB/current.json")"
  rec >/dev/null
  chk "the youngest pr row is read on the next run" closed "$(jq -r '.obligations[] | select(.id == "pr:VytCepas/harbor#30") | .state' "$OB/current.json")"
  verdict; }

t_section "more rows than GH_MAX: operator rows first, the rest rotate"
t_eq "the real script" ok "$(case_starve "$BIN")"
awk -v from='gh_pick "$_src" > ' -v to='live_rows "$_src" | head -n "$GH_MAX" > ' 'BEGIN { RS = "\001" } { i = index($0, from); if (i == 0) exit 3; printf "%s%s%s", substr($0, 1, i - 1), to, substr($0, i + length(from)) }' \
  "$BIN" > "$MUTD/status-obligations.sh" && ! cmp -s "$BIN" "$MUTD/status-obligations.sh" \
  || t_fail "mutation target not found or changed nothing: gh_pick"
[ "$(case_starve "$MUTD/status-obligations.sh")" != ok ] && t_pass || t_fail "RED: oldest-first reads still passed the case"

t_section "hermetic: no real gh, claude or launchctl ran"
t_eq "the poison was never touched" no "$([ -e "$T_TMP/touched" ] && echo yes || echo no)"

t_done
