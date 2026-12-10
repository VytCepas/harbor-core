# tests/lib/table.sh — run a guard's JSONL case tables (harbor#667). Source after core.sh.
#   t_table  <guard-path> <rows.jsonl>   asserts each row's verdict (`want`)
#   t_msgs   <guard-path> <rows.jsonl>   asserts each row's reason text (`has` / `hasnt`)
#   t_shared <guard-path> <name>         the shared shapes + benign corpus for one guard
#   T_VERDICT_LOG=<file> makes t_table append `suite TAB row TAB verdict` per row: the before/after replay of harbor#1030
#   Against admission-bash.sh, t_table also asserts its Go twin answers each row byte for byte (D6): _t_twin below.
# Rows run on $T_JOBS workers (default 3); assertions then run in row order. T_SMOKE=1 runs the
# first row per rule and verdict only, for pre-commit; its summary says it is not a full run.
T_JOBS="${T_JOBS:-3}"
T_TODO=0

_t_run_rows() { # <guard-path> <rows.jsonl> [twin binary] — fills $_tw/in and $_tw/out
  _tw="$T_TMP/rows.$(basename "$2" .jsonl).$$"; rm -rf "$_tw"; mkdir -p "$_tw/in" "$_tw/out"
  _gd="$(dirname "$1")"
  for _fx in nonorm copy member; do
    mkdir -p "$T_TMP/fx-$_fx"; cp "$1" "$_gd/library-admission.sh" "$T_TMP/fx-$_fx/" 2>/dev/null
  done
  cp "$_gd/admission-normalize.awk" "$T_TMP/fx-copy/" 2>/dev/null
  cp "$_gd/admission-normalize.awk" "$T_TMP/fx-member/" 2>/dev/null
  : > "$T_TMP/fx-member/harbor-member-mode"   # "fixture":"member": the guard as a member laptop runs it (harbor#1278)
  jq -c -s 'if env.T_SMOKE == "1" then reduce .[] as $r ({seen: {}, out: []};  # smoke: first row per rule and verdict
      ([$r.rule, $r.want] | tojson) as $k | if $r.rule != null and .seen[$k] then . else .seen[$k] = true | .out += [$r] end) | .out
    else . end | .[]' "$2" | awk -v d="$_tw/in" '{ f = sprintf("%s/%04d", d, NR); print > f; close(f) }'
  ls "$_tw/in" | T_TWIN="${3:-}" xargs -P "$T_JOBS" -I{} sh "$T_ROOT/tests/lib/row.sh" "$1" "$_tw/in/{}" "$_tw/out/{}" "$T_TMP"
}

# The twin gets each row's stdin, env and cwd too (tests/lib/row.sh), so the sh guard runs once per row and drift
# (tests/admission/bash-binary/) keeps only the payloads no such table holds. T_TWIN=<binary> sets one for any guard.
_t_twin() { # <guard-path> — sets $_ttw to the twin, or empty; builds the Go one once per suite, places it for this table
  _ttw="${T_TWIN:-}"; _tpl=""; [ -z "$_ttw" ] || return 0
  [ "$(basename "$1")" = admission-bash.sh ] || return 0
  # Beside the sh guard, as an install puts it: it reads admission-decide.sh and controls.tsv by its own path. Only while
  # the rows run: admission-install.sh refuses an unpinned binary beside a sh wiring, and integrity and verify read it.
  # NOTE: a guard dir with no library-git-safe.sh (the bash fixture's) runs plain git in sh, hardened git in the binary.
  _tb="$(dirname "$1")/admission-bash"
  if [ -e "$_tb" ]; then _ttw="$_tb"; return 0; fi   # the floor's own binary: compared, never removed
  if [ ! -x "$T_TMP/twin/admission-bash" ]; then
    # A missing toolchain or a failed build is a FAIL, not a skip: a skipped drift check is one that never runs (CI has Go).
    _tgo="$(command -v go 2>/dev/null || :)"
    [ -n "$_tgo" ] || for _g in /usr/local/go/bin/go /opt/homebrew/bin/go; do [ -x "$_g" ] && _tgo="$_g" && break; done
    mkdir -p "$T_TMP/twin"
    _tbo="$( [ -n "$_tgo" ] || { echo "no Go toolchain"; exit 1; }
      cd "$T_ROOT/go/admission-bash" && GOTOOLCHAIN=local GOFLAGS= CGO_ENABLED=0 "$_tgo" build -trimpath -o "$T_TMP/twin/admission-bash" . 2>&1)"
    [ -x "$T_TMP/twin/admission-bash" ] || { t_fail "the Go twin of admission-bash.sh builds (D6): $_tbo"; return 0; }
  fi
  _tdw=""; [ -w "$(dirname "$1")" ] || { _tdw=1; chmod u+w "$(dirname "$1")"; }   # a hardened floor dir is 0500
  cp "$T_TMP/twin/admission-bash" "$_tb"; [ -z "$_tdw" ] || chmod u-w "$(dirname "$1")"
  [ -x "$_tb" ] || { t_fail "the Go twin could not be placed beside $1"; return 0; }
  _ttw="$_tb"; _tpl="$_tb"
}

_t_twin_unplace() { # right after the rows: the placed twin leaves the floor (an interrupted suite loses it with $T_TMP)
  [ -n "${_tpl:-}" ] || return 0
  _tdw=""; [ -w "$(dirname "$_tpl")" ] || { _tdw=1; chmod u+w "$(dirname "$_tpl")"; }
  rm -f "$_tpl"; [ -z "$_tdw" ] || chmod u-w "$(dirname "$_tpl")"
  [ ! -e "$_tpl" ] || t_fail "the Go twin placed at $_tpl could not be removed"
}

_t_twin_check() { # <twin> — after t_table's rows: every row the twin answered must match the sh guard byte for byte
  _tn=0; _td=0; _tk=0; : > "$_tw/twin.diff"
  for _tt in "$_tw"/out/*.twin; do
    [ -f "$_tt" ] || continue
    case "$(head -1 "$_tt")" in
      same) _tn=$((_tn + 1)) ;;
      skip:*) _tk=$((_tk + 1)) ;;
      *) _tn=$((_tn + 1)); _td=$((_td + 1)); _ti="${_tt%.twin}"; _ti="$_tw/in/${_ti##*/}"
         printf '  DRIFT row %s: %s\n%s\n' "$(jq -r .id "$_ti")" "$(head -c 300 "$_ti")" "$(sed 1d "$_tt")" >> "$_tw/twin.diff" ;;
    esac
  done
  _tm=$(( $(ls "$_tw/in" | wc -l) - _tn - _tk ))  # a row with no .twin is a worker that died: never read as a match
  t_eq "the twin $(basename "$1") answered every row ($_tn compared, $_tk skipped)" "0 missing, some compared" \
    "$_tm missing, $([ "$_tn" -gt 0 ] && echo some || echo none) compared"
  t_eq "every row: identical exit code, stdout and stderr from $(basename "$1")" 0 "$_td"
  printf '  .. twin %s: %s rows compared, %s skipped, %s differ\n' "$(basename "$1")" "$_tn" "$_tk" "$_td"
  [ "$_td" = 0 ] || head -40 "$_tw/twin.diff" >&2
}

t_table() { # <guard-path> <rows.jsonl> [section title]
  t_section "${3:-$(basename "$2")}"
  _t_twin "$1"
  _t_run_rows "$1" "$2" "$_ttw"; _t_twin_unplace
  jq -r '@sh "_tf=\(input_filename) _id=\(.id) _want=\(.want) _todo=\(.todo // "")"' "$_tw"/in/* > "$_tw/rows.sh"  # one jq, not one per row
  while IFS= read -r _tl; do
    eval "$_tl"; _tg=""; _to="${_tf%/in/*}/out/${_tf##*/}"
    [ ! -f "$_to" ] || IFS= read -r _tg < "$_to"
    t_eq "$_id" "$_want" "$_tg"
    # T_VERDICT_LOG=<file>: every row's got-verdict as `suite TAB row TAB verdict`, so a before/after run of the corpus can be diffed (harbor#1030)
    [ -z "${T_VERDICT_LOG:-}" ] || printf '%s\t%s\t%s\n' "$T_SELF" "$_id" "$_tg" >> "$T_VERDICT_LOG"
    [ -z "$_todo" ] || { T_TODO=$((T_TODO + 1)); printf '  todo: %s — today %s, should be %s\n' "$_id" "$_want" "$_todo"; }
  done < "$_tw/rows.sh"
  [ -z "$_ttw" ] || _t_twin_check "$_ttw"
}

t_msgs() { # <guard-path> <rows.jsonl> [section title]
  t_section "${3:-$(basename "$2")}"
  _t_run_rows "$1" "$2"
  for _ti in "$_tw"/in/*; do
    _tn="$(basename "$_ti")"
    eval "$(jq -r '@sh "_id=\(.id) _has=\(.has // "") _hasnt=\(.hasnt // "")"' "$_ti")"
    _txt="$(sed 1d "$_tw/out/$_tn" 2>/dev/null)"
    [ -z "$_has" ] || t_has "$_id" "$_txt" "$_has"
    [ -z "$_hasnt" ] || t_hasnt "$_id" "$_txt" "$_hasnt"
  done
}

t_shared() { # <guard-path> <name> — rows built from guards.jsonl, shapes.jsonl, benign.jsonl, exemptions.jsonl
  _sd="$T_ROOT/tests/guards"
  jq -c -n --arg g "$2" -f "$T_ROOT/tests/lib/shared.jq" \
    --slurpfile reg "$_sd/guards.jsonl" --slurpfile shapes "$_sd/shapes.jsonl" \
    --slurpfile benign "$_sd/benign.jsonl" --slurpfile ex "$_sd/exemptions.jsonl" \
    > "$T_TMP/shared.jsonl" || { t_fail "shared rows for $2 could not be built"; return; }
  t_table "$1" "$T_TMP/shared.jsonl" "shared shapes + benign corpus ($2)"
}
