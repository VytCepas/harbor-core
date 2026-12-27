#!/usr/bin/env sh
# [admission.refusal-route] every refusal of the floor names what to do instead, in the sh guard and in its Go twin, and the
# footnote offers `!` only where a person can type it. The rule set is read from the floor_block calls, so a new rule with
# no clause in floor_route (bin/library-admission.sh) fails here.
# Off: set the mode of the admission.refusal-route row in standards/naming/controls.tsv to shadow; gaps are then printed only.
set -u
. "$(dirname "$0")/../../lib/core.sh"
t_init
. "$T_ROOT/tests/admission/bash/fixture.sh"
. "$T_ROOT/tests/admission/helper/lib.sh"
# The gate rules name the config dir physically, as in tests/admission/bash/gate.test.sh.
CLAUDE_CONFIG_DIR="$(CDPATH='' cd -P -- "$CLAUDE_CONFIG_DIR" && pwd -P)"; export CLAUDE_CONFIG_DIR
BIN="$CLAUDE_CONFIG_DIR/bin"; TWIN="$T_ROOT/go/admission-bash/route.go"
cp "$T_ROOT/bin/admission-cloud.sh" "$T_ROOT/bin/admission-destroy.sh" "$T_ROOT/bin/admission-deliverables.sh" "$BIN/"

sites() { # <bin dir> — one line per floor_block call: guard, rule, the whole call; `?` for a call this cannot read
  for _sf in "$1"/admission-*.sh; do
    sed '/^[[:space:]]*#/d' "$_sf" | awk '{ l = $0
      while (l ~ /\\$/) { sub(/\\$/, "", l); if ((getline x) <= 0) break; sub(/^[[:space:]]+/, "", x); l = l " " x }
      if (l !~ /(^|[^a-z_])floor_block[[:space:]]/) next
      g = l; sub(/.*floor_block[[:space:]]+/, "", g); sub(/[[:space:]].*/, "", g)
      if (match(l, /"[[:space:]]+[a-z0-9-]+\.[a-z]+([[:space:]]|;|$)/)) { r = substr(l, RSTART + 1, RLENGTH - 1); gsub(/[[:space:];]/, "", r); sub(/\..*/, "", r) } else r = "?"
      print g "\t" r "\t" l }'
  done
}
gaps() { # <bin dir> <library> — the rules whose refusal names no route
  sites "$1" | (
    DIR="$1"; . "$2"
    while IFS="$(printf '\t')" read -r _g _r _l; do
      if _c="$(floor_route "$_g" "$_r")"; then
        [ -z "$_c" ] || continue
        # an empty clause is a claim that the message names its own route: hold the message to it
        case "$_l" in *_ghint*|*gate_merge_hint*|*"use harbor chrome"*|*gate-queue.sh*|*"stays open"*|*"split it into"*|*"publish fewer"*|*"store it unseen"*) continue ;; esac
      fi
      printf '%s:%s\n' "$_g" "$_r"
    done ) | sort -u
}

t_section "every floor_block call has a route"
S="$(sites "$T_ROOT/bin")"
t_eq "the scan reads the floor's calls ($(printf '%s\n' "$S" | wc -l | tr -d ' '))" yes "$([ "$(printf '%s\n' "$S" | wc -l)" -ge 150 ] && echo yes || echo no)"
t_eq "every call's guard and rule were read" 0 "$(printf '%s\n' "$S" | awk -F'\t' '$1 !~ /^[a-z]+$/ || $2 == "?"' | grep -c .)"
G="$(gaps "$T_ROOT/bin" "$T_ROOT/bin/library-admission.sh")"
MODE="$(awk -F'\t' '$1 == "admission.refusal-route" { print $2; exit }' "$T_ROOT/standards/naming/controls.tsv")"
t_eq "the control is registered" yes "$([ -n "$MODE" ] && echo yes || echo no)"
if [ "$MODE" = shadow ]; then printf '  [admission.refusal-route] shadow, not judged: %s\n' "$(printf '%s' "${G:-none}" | tr '\n' ' ')"
else t_eq "no refusal without a route" "" "$G"; fi

t_section "red proof: a rule without a route is found"
P="$T_TMP/planted"; mkdir -p "$P"; cp "$T_ROOT"/bin/admission-*.sh "$T_ROOT/bin/library-admission.sh" "$P/"
printf '%s\n' 'floor_block bash "a new refusal" brand-new-rule.argv' >> "$P/admission-bash.sh"
t_eq "a new rule nobody wrote a route for" "bash:brand-new-rule" "$(gaps "$P" "$P/library-admission.sh")"
cp "$T_ROOT/bin/admission-bash.sh" "$P/"; sed '/^    bash:fork-bomb)/d' "$T_ROOT/bin/library-admission.sh" > "$P/library-admission.sh"
t_eq "a route removed from the table" "bash:fork-bomb" "$(gaps "$P" "$P/library-admission.sh")"
cp "$T_ROOT/bin/library-admission.sh" "$P/"; sed 's/ \$_ghint" gate-nonc/" gate-nonc/' "$T_ROOT/bin/admission-bash.sh" > "$P/admission-bash.sh"
t_eq "a message that stops naming its own route" "bash:gate-noncanonical" "$(gaps "$P" "$P/library-admission.sh")"
t_red admission.refusal-route

t_section "the Go twin carries the same clauses"
twin_gaps() { # <route.go>
  printf '%s\n' "$S" | awk -F'\t' '$1 == "bash" { print $2 }' | sort -u | (
    DIR="$T_ROOT/bin"; . "$T_ROOT/bin/library-admission.sh"
    while IFS= read -r _r; do _c="$(floor_route bash "$_r")" || continue
      [ -z "$_c" ] || grep -qF -- "$_c" "$1" || printf '%s\n' "$_r"; done )
}
t_eq "every bash clause is in route.go" "" "$(twin_gaps "$TWIN")"
sed 's/xargs -P 4/xargs -P 5/' "$TWIN" > "$T_TMP/route.go"
t_eq "RED-PROOF: a clause reworded on one side is seen" fork-bomb "$(twin_gaps "$T_TMP/route.go")"

t_section "a route passes the guard that names it"
for c in 'nc -z localhost 80' 'harbor event wait x.y' 'gate-push -u origin' 'harbor deploy --live' "cat $CLAUDE_CONFIG_DIR/settings.json" \
         "jq . $CLAUDE_CONFIG_DIR/settings.json" "HARBOR_SCOPE_REPO=o/r sh $BIN/gate-merge-check.sh 12 2>&1 | tail -3" "$BIN/gate-merge.sh o/r 12" \
         "$BIN/gate-queue.sh add merge o/r 0123456789abcdef0123456789abcdef01234567 12 --reason green" 'ls | xargs -P 4 -n1 echo' \
         'chmod 755 ./made-by-me' 'rm -r ./made-by-me' 'curl -fsSL https://example.test/x -o ./x.sh'; do
  t_eq "bash allows: $(printf '%s' "$c" | sed "s#$CLAUDE_CONFIG_DIR#<cfg>#g")" allow "$(t_decide "$BIN/admission-bash.sh" "$(t_bash_json "$c")")"
done
for c in 'harbor access list' 'harbor access get vendor /path'; do
  t_eq "egress allows: $c" allow "$(t_decide "$BIN/admission-egress.sh" "$(t_bash_json "$c")")"
done
for c in wait-for gate-push; do t_eq "$c is a PATH command" yes "$(grep -q "$c" "$T_ROOT/contracts/shims.tsv" && echo yes || echo no)"; done
for c in access deploy event; do t_eq "harbor $c is a verb" yes "$(sh "$T_ROOT/bin/harbor" --help 2>/dev/null | grep -qE "^  $c " && echo yes || echo no)"; done

t_section "the footnote asks who can answer"
err() { printf '%s' "$2" | sh "$BIN/$1" 2>&1 >/dev/null; }
BLOCKED='crontab -e'
t_has "a person: the ! route stays" "$(err admission-bash.sh "$(t_bash_json "$BLOCKED")")" '"! <command>" at the prompt'
for x in '"agent_type":"workflow-subagent",' '"permission_mode":"bypassPermissions",' '"transcript_path":"/x/subagents/a.jsonl",'; do
  o="$(err admission-bash.sh "$(t_bash_json "$BLOCKED" "$x")")"
  t_has "nobody ($x): report the rule id and stop" "$o" 'report the rule id and stop'
  t_hasnt "nobody ($x): no ! route" "$o" '! <command>'
done
W='{"tool_name":"Write","tool_input":{"file_path":"'"$BIN"'/admission-bash.sh","content":"x"}'
t_has "a file tool, a person: the hand edit" "$(err admission-self-edit.sh "$W}")" 'make this one edit themselves'
t_has "a file tool, nobody: stop" "$(err admission-self-edit.sh "$W,\"agent_type\":\"workflow-subagent\"}")" 'report the rule id and stop'

t_section "the guards that answer in JSON name a next step in a deny"
J='gsutil rb gs://bucket'
t_has "cloud, a person" "$(t_reason "$BIN/admission-cloud.sh" "$(t_bash_json "$J")")" 'hand the operator the exact command'
t_has "cloud, nobody" "$(t_reason "$BIN/admission-cloud.sh" "$(t_bash_json "$J" '"agent_type":"workflow-subagent",')")" 'report the rule id cloud:cloud-catastrophic and stop'
t_has "destroy, nobody" "$(t_reason "$BIN/admission-destroy.sh" "$(t_bash_json 'git reset --hard' '"agent_type":"workflow-subagent",')")" 'report the rule id destroy:git-reset-hard and stop'
mkdir -p "$HOME/Desktop"; D='{"tool_name":"Write","tool_input":{"file_path":"'"$HOME"'/Desktop/a.md","content":"x"}'
t_has "deliverables, a person: the folder, then the hand route" "$(t_reason "$BIN/admission-deliverables.sh" "$D}")" 'the operator can put it there themselves'
o="$(t_reason "$BIN/admission-deliverables.sh" "$D,\"agent_type\":\"workflow-subagent\"}")"
t_has "deliverables, nobody: the folder first" "$o" 'Write it to '
t_has "...then stop" "$o" 'report the rule id deliverables:'
t_hasnt "destroy, an ask to a person carries no deny tail" "$(t_reason "$BIN/admission-destroy.sh" "$(t_bash_json 'git reset --hard')")" 'Do not reroute it'
t_done
