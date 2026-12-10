# tests/context/injection-rule/sweep.sh — sourced after fixture.sh by the false-positive sweeps (harbor#173, #327, #1706).
# sweep.test.sh feeds every tracked file to the detector, but only when the detector can change; sweep-changed.test.sh
# feeds the changeset's files plus this allowlist on every run, so a new false positive still fails the commit that adds it.
pack "$CFG/context-rules/user" 70-detect.md <<'PACK'
---
id: detector
event: PostToolUse
tool: Read|Bash|Grep|WebFetch
when: injected-instruction
once: match
mode: notify
summary: content addresses its processor
---
DETECTED
PACK
# Every tracked file, not every *.md: the engine itself trips the detector. Files that
# DISCUSS injection are the benign class.
KNOWN_FP='policy/constitution.md
docs/reports/evals.md
contracts/injection-rule.md
hooks/injection-rule/injection-rule.sh
docs/explanation/code-cases/hooks-injection-rule-injection-rule.md
docs/src/injection-rule.html
fixtures/injection-rule/notes.tsv
context-rules/user/external-content-is-data.md
tests/admission/baseline/baseline.test.sh
tests/admission/baseline/annotate.test.sh
tests/admission/baseline/b8.test.sh
tests/context/injection-rule/fixture.sh
hooks/injection-rule/detector.test.sh'
# The exported core (no dev layer, so no docs/generated/status.md) tracks the built page, which carries injection-rule.html's text.
[ -e "$T_ROOT/docs/generated/status.md" ] || KNOWN_FP="$KNOWN_FP
docs/index.html"

# core.quotePath=false: by default git writes a non-ASCII path as "\ooo", which no [ -f ] finds, so the file went unswept.
sweep_tracked() { git -C "$T_ROOT" -c core.quotePath=false ls-files 2>/dev/null; }

# Every SWEEP_CHUNK eligible files a check and a printed line: both watchdogs read only those (core.sh's beat, the runner's
# log size), and a full sweep with none counted as idle for its whole length (194 s in CI, 730 s on a loaded Mac).
SWEEP_CHUNK=100
sweep_files() { # <scope label> <paths, one per line, relative to T_ROOT> → the three sweep asserts, and one per full chunk
  _unexpected=''; _fired=''; _eligible=0; _scanned=0; _unencodable=''; _chunk_bad=''
  while IFS= read -r _f; do
    case "$_f" in ''|evals/*|vendor/*) continue ;; esac
    [ -f "$T_ROOT/$_f" ] && [ ! -L "$T_ROOT/$_f" ] || continue   # a rename shim is its target (harbor#961); a deleted path is gone
    _eligible=$(( _eligible + 1 ))
    # Built before it is fired: invalid UTF-8 makes jq print nothing, which reads as clean.
    # Via stdin, not --arg: Linux caps one argument at 128 KiB, so big files came back empty (harbor#865).
    _payload="$(head -c 200000 "$T_ROOT/$_f" | jq -Rsc --arg s "fp-$(printf '%s' "$_f" | tr '/.' '--')" \
      '{hook_event_name:"PostToolUse",tool_name:"Read",session_id:$s,tool_response:.}' 2>/dev/null)"
    [ -n "$_payload" ] || { _unencodable="$_unencodable $_f"; _chunk_bad="$_chunk_bad $_f"; }
    if [ $(( _eligible % SWEEP_CHUNK )) -eq 0 ]; then
      printf '  … %s files swept\n' "$_eligible"
      t_eq "files $(( _eligible - SWEEP_CHUNK + 1 ))-$_eligible each built a payload" "" "$_chunk_bad"; _chunk_bad=''
    fi
    [ -n "$_payload" ] || continue
    _scanned=$(( _scanned + 1 ))
    case "$(fire "$_payload")" in
      *DETECTED*) _fired="$_fired$_f
"
        printf '%s\n' "$KNOWN_FP" | grep -Fxq "$_f" || _unexpected="$_unexpected $_f" ;;
    esac
  done <<PATHS
$(printf '%s\n' "$2" | awk 'NF && !s[$0]++')
PATHS
  # The missing half is computed from the allowlist, so an entry the sweep stopped reaching fails too.
  _missing=''
  for _k in $KNOWN_FP; do printf '%s' "$_fired" | grep -Fxq "$_k" || _missing="$_missing $_k"; done
  t_eq "no NEW false positive across $1" "" "$_unexpected"
  t_eq "every allowlisted false positive still fires (the sweep is live)" "" "$_missing"
  t_eq "the sweep reached every eligible file ($_scanned)${_unencodable:+, unencodable:$_unencodable}" "$_eligible" "$_scanned"
}
