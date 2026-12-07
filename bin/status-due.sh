#!/usr/bin/env sh
# status-due.sh (harbor#293, statusline surfaces) — `harbor due`: the manual jobs that are due, most overdue first, each with the exact command to type.
# The registry is contracts/manual-jobs.tsv (id TAB cadence TAB command TAB why; cadence <N>h or <N>d; `#` comments), the
# stamp per run is <cache>/manual-runs/<id>.json = {"id":..,"at":<epoch>,"rc":<exit code>}. `harbor run <id>` writes it.
# Reads two kinds of file and starts nothing but `sort` and one formatter: no network, no per-job process. With a private layer's manual-jobs.tsv present
# it also runs `check-manual-run.sh --private-rows` once, which owns the row format, so a row is judged here as `harbor run` judges it.
# THE PRIVATE LAYER'S ROWS (harbor#1630): <layer>/manual-jobs.tsv (id, cadence, script and arguments, why; see check-manual-run.sh) is read after core's, from the
# installed copy (<config dir>/bin/manual-jobs-private.tsv, or the one beside this script once installed) and, from a checkout with no installed copy, from the live layer. A row core refuses (it shadows a core id, or does
# not parse) is not listed and is said: text `registry unreadable: private manual-jobs.tsv line N: <why>`, exit 3. Absent is no private jobs, said nowhere.
# HARBOR_STATUS_DUE_REGISTRY, when set, names the ONLY registry read: no private file is looked for.
#
# USAGE:  status-due.sh [--json | --print]        --print is the default
# DUE:    no stamp = never run; rc 1 = `exit` (the job ran and reported something: check-run.sh exits 1 for findings); any other rc != 0
#         = `failed` (cannot be a finding); otherwise at + cadence <= now. A stamp that does not parse is `unreadable`
#         and is listed (running the job rewrites it); the statusline stays silent for it.
# ORDER:  never run, then unreadable, then by seconds overdue (a failed run counts from when it failed), then registry order.
# SUGGEST: a fresh ci-runners-suggest.json adds one last row, state `suggest` (id runners-up, command `harbor runners up --apply`).
# JSON:   an array, [] when nothing is due: {id, command, why, cadence, state: never|unreadable|exit|failed|overdue|suggest|registry-unreadable, due ("overdue 3d"),
#         last ("ok 5d ago"), overdue_s (null for never and unreadable), last_at (epoch or null), last_rc (int or null)}.
# EXIT:   0 when it read the registry, even with jobs due (a due job is a suggestion, not a fault); 3 when the registry is missing or
#         unreadable (the output says so: text `registry unreadable: <why>`, json one row of state registry-unreadable first); 2 usage.
# ENV:    HARBOR_STATUS_DUE_REGISTRY=<file> the registry (default: ../contracts/manual-jobs.tsv beside this script, then
#         manual-jobs.tsv beside this script once installed); a file that is not there is exit 3, never "nothing due".
#         HARBOR_SCOPE_PRIVATE=<dir> the private layer a checkout run reads manual-jobs.tsv from (default ${PORT_ROOT:-$HOME/port}/harbor-private).
#         HARBOR_SCOPE_CACHE_DIR / CLAUDE_CONFIG_DIR place the stamps; HARBOR_TEST_NOW=<epoch> freezes the clock.
# The statusline token (bin/status-fleet-glyph.sh, `DUE <id> ·<age>`) reads the same two files by the same rules, inline.
set -eu
case "$0" in */*) _d="${0%/*}" ;; *) _d=. ;; esac
. "$_d/library-log.sh"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2; log_init status-due

MODE=print
case "${1:-}" in
  --json) MODE=json ;;
  --print|'') ;;
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;;
  *) log_fail "unknown option $1"; log_fix "sh $0 --help"; log_end || :; exit 2 ;;
esac

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
CACHE_DIR="${HARBOR_SCOPE_CACHE_DIR:-$CFG/cache}"
NOW="${HARBOR_TEST_NOW:-$(date +%s)}"
case "$NOW" in ''|*[!0-9]*) log_fail "HARBOR_TEST_NOW is not an epoch"; log_fix "unset HARBOR_TEST_NOW"; log_end || :; exit 2 ;; esac
TAB="$(printf '\t')"

REG="${HARBOR_STATUS_DUE_REGISTRY:-}"
if [ -z "$REG" ]; then
  for _c in "$_d/../contracts/manual-jobs.tsv" "$_d/manual-jobs.tsv"; do
    if [ -f "$_c" ]; then REG="$_c"; break; fi
  done
fi
# A registry that is not there is not a clean box: say so (REGBAD is why), exit 3 below. The statusline stays silent for it by design.
REGBAD=""; RC=0
if [ -z "$REG" ]; then REGBAD="no manual-jobs.tsv found beside this script (../contracts/ or the installed copy)"
elif [ ! -f "$REG" ] || [ ! -r "$REG" ]; then REGBAD="$REG is missing or unreadable"; fi

# The private layer's rows, normalised to the registry's columns (the command is always `harbor run <id>`). Same file rule as check-manual-run.sh.
PRIVNORM=""; PRIVBAD=""
if [ -z "${HARBOR_STATUS_DUE_REGISTRY:-}" ] && [ -z "$REGBAD" ]; then
  if [ -f "$_d/../contracts/manual-jobs.tsv" ]; then
    if [ -f "$CFG/bin/manual-jobs-private.tsv" ]; then _pf="$CFG/bin/manual-jobs-private.tsv"
    else _pf="${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}/manual-jobs.tsv"; fi
  else _pf="$_d/manual-jobs-private.tsv"; fi
  if [ -e "$_pf" ]; then
    if [ -f "$_d/check-manual-run.sh" ] && _pr="$(sh "$_d/check-manual-run.sh" --private-rows --file "$_pf" 2>/dev/null)"; then
      PRIVNORM="$(printf '%s\n' "$_pr" | awk -F'\t' '$1 == "ok" { printf "%s\t%s\tharbor run %s\t%s\n", $2, $3, $2, $5 }')"
      PRIVBAD="$(printf '%s\n' "$_pr" | awk -F'\t' '$1 == "bad" { printf "%sline %s: %s", (n++ ? "; " : "private manual-jobs.tsv: "), $2, $3 }')"
    else PRIVBAD="private manual-jobs.tsv exists but could not be checked (check-manual-run.sh --private-rows did not answer)"; fi
  fi
fi

dur() { # <seconds> — sets _D: Nm under an hour, Nh under a day, Nd
  if [ "$1" -lt 3600 ]; then _D="$(($1 / 60))m"; elif [ "$1" -lt 86400 ]; then _D="$(($1 / 3600))h"; else _D="$(($1 / 86400))d"; fi
}

# One line per due job: sortkey TAB registry line TAB id TAB state TAB overdue_s TAB at TAB rc TAB cadence TAB due text TAB last text TAB command TAB why
ROWS=""; LN=0
if [ -z "$REGBAD" ]; then
  while IFS="$TAB" read -r id cad cmd why || [ -n "${id:-}" ]; do
    case "${id:-}" in ''|'#'*) continue ;; esac
    LN=$((LN + 1))
    case "$id" in *[!A-Za-z0-9._-]*) continue ;; esac
    case "${cad:-}" in
      *[hd]) _n="${cad%?}"; _u="${cad#"$_n"}" ;;
      *) continue ;;
    esac
    case "$_n" in ''|*[!0-9]*) continue ;; esac
    [ "$_n" -gt 0 ] || continue
    if [ "$_u" = h ]; then _cs=$((_n * 3600)); else _cs=$((_n * 86400)); fi
    [ -n "${cmd:-}" ] || cmd="harbor run $id"

    # The stamp: read without a fork, spaces dropped, then checked field by field. Anything off is `unreadable`.
    _sf="$CACHE_DIR/manual-runs/$id.json"
    state=""; ovr=""; at=""; rc=""; key=""
    if [ ! -e "$_sf" ]; then
      state=never; key=9999999999
    else
      _s=""
      if [ -r "$_sf" ]; then
        _l=""; while IFS= read -r _l || [ -n "${_l:-}" ]; do _s="$_s$_l"; done < "$_sf" 2>/dev/null || _s=""
      fi
      while :; do case "$_s" in *" "*) _s="${_s%% *}${_s#* }" ;; *) break ;; esac; done
      case "$_s" in
        "{"*"}")
          case "$_s" in *"\"id\":\"$id\""*) _ok=1 ;; *) _ok=0 ;; esac
          _t="${_s#*\"at\":}"; at="${_t%%[!0-9]*}"
          _t="${_s#*\"rc\":}"; rc="${_t%%[!0-9-]*}"
          case "$_s" in *\"at\":*) ;; *) _ok=0 ;; esac
          case "$_s" in *\"rc\":*) ;; *) _ok=0 ;; esac
          case "$at" in ''|*[!0-9]*) _ok=0 ;; esac
          [ "${#at}" -le 12 ] || _ok=0
          case "$rc" in ''|-|*[!0-9-]*|?*-*) _ok=0 ;; esac
          [ "${#rc}" -le 6 ] || _ok=0
          if [ "$_ok" = 1 ] && [ "$at" -le "$NOW" ]; then
            if [ "$rc" -ne 0 ]; then
              if [ "$rc" -eq 1 ]; then state=exit; else state=failed; fi
              ovr=$((NOW - at))
            elif [ $((at + _cs)) -le "$NOW" ]; then state=overdue; ovr=$((NOW - at - _cs))
            fi
          else
            state=unreadable; key=9999999998; at=""; rc=""
          fi ;;
        *) state=unreadable; key=9999999998; at=""; rc="" ;;
      esac
    fi
    [ -n "$state" ] || continue
    [ -z "$ovr" ] || key="$ovr"
    case "$state" in
      never)      _dt="never run"; _lt="no run yet" ;;
      unreadable) _dt="stamp unreadable"; _lt="unknown" ;;
      exit)       dur "$ovr"; _dt="exit $rc $_D ago"; dur $((NOW - at)); _lt="exit $rc $_D ago" ;;
      failed)     dur "$ovr"; _dt="failed $_D ago"; dur $((NOW - at)); _lt="failed (exit $rc) $_D ago" ;;
      *)          dur "$ovr"; _dt="overdue $_D"; dur $((NOW - at)); _lt="ok $_D ago" ;;
    esac
    ROWS="$ROWS$key$TAB$LN$TAB$id$TAB$state$TAB$ovr$TAB$at$TAB$rc$TAB$_n$_u$TAB$_dt$TAB$_lt$TAB$cmd$TAB${why:-}
"
  done <<EOF_ROWS
$(cat "$REG")
$PRIVNORM
EOF_ROWS
fi

BADMSG="$REGBAD"; [ -z "$PRIVBAD" ] || BADMSG="${BADMSG:+$BADMSG; }$PRIVBAD"
if [ -n "$BADMSG" ]; then
  ROWS="${ROWS}99999999999${TAB}0${TAB}registry${TAB}registry-unreadable${TAB}${TAB}${TAB}${TAB}${TAB}registry unreadable${TAB}n/a${TAB}${TAB}${BADMSG}
"
  RC=3
fi

# The runners suggestion (ci-runners-suggest.json, written by bin/ci-runners.sh): one extra row after the jobs, state `suggest`, when the file is a
# fresh (900s), read (unread false) object with suggest up. The command is spelled here from the verb, never taken from the file; the
# statusline token reads the same file by the same rules (tests/status/statusline/due.test.sh holds the two together).
if [ -f "$CACHE_DIR/ci-runners-suggest.json" ] && command -v jq >/dev/null 2>&1; then
  _sg="$(jq -r --argjson now "$NOW" '
      if type == "object" and (.at | type) == "number" and .at >= 0 and .at == (.at | floor) and .at <= $now and ($now - .at) <= 900
         and .unread == false and .suggest == "up"
      then [.suggest, ((.text // "") | tostring | gsub("[\t\n\r]"; " "))] | join("\t") else empty end' "$CACHE_DIR/ci-runners-suggest.json" 2>/dev/null || true)"
  if [ -n "$_sg" ]; then
    _sgt="${_sg#*"$TAB"}"; _sgw="jobs wait while the runners are off"
    LN=$((LN + 1))
    ROWS="$ROWS-1$TAB$LN${TAB}runners-up${TAB}suggest$TAB$TAB$TAB${TAB}${TAB}suggested${TAB}n/a${TAB}harbor runners up --apply$TAB${_sgt:-$_sgw}
"
  fi
fi

SORTED=""
if [ -n "$ROWS" ]; then
  SORTED="$(printf '%s' "$ROWS" | sort -t "$TAB" -k1,1nr -k2,2n)"
fi

if [ "$MODE" = json ]; then
  if [ -z "$SORTED" ]; then printf '[]\n'; exit 0; fi
  printf '%s\n' "$SORTED" | jq -R -s --argjson now "$NOW" '
    def num: if . == "" then null else tonumber end;
    split("\n") | map(select(length > 0) | split("\t")) | map({
      id: .[2], command: .[10], why: (.[11] // ""), cadence: (if .[7] == "" then null else .[7] end), state: .[3],
      due: .[8], last: .[9],
      overdue_s: (.[4] | num), last_at: (.[5] | num), last_rc: (.[6] | num)})'
  [ "$RC" = 0 ] || { log_fail "registry unreadable: $BADMSG"; log_fix "restore contracts/manual-jobs.tsv, or point HARBOR_STATUS_DUE_REGISTRY at it; a private row: fix the layer's manual-jobs.tsv"; log_end || :; }
  exit "$RC"
fi

if [ -z "$SORTED" ]; then printf 'nothing due\n'; exit 0; fi
printf '%s\n' "$SORTED" | awk -F'\t' '
  { n++; id[n] = $3; st[n] = $4; due[n] = $9; last[n] = $10; cmd[n] = $11; why[n] = $12
    if ($4 == "registry-unreadable") bad = $12; else if ($4 != "suggest") jobs++ }
  END {
    if (bad != "") printf "registry unreadable: %s\n", bad
    if (jobs > 0) printf "%d manual job%s due, most overdue first\n", jobs, (jobs == 1 ? "" : "s")
    else if (bad == "") print "nothing due"
    for (i = 1; i <= n; i++) {
      if (st[i] == "registry-unreadable") continue
      printf "  %-22s %-18s last: %s\n", id[i], due[i], last[i]
      printf "    run: %s%s\n", cmd[i], (why[i] != "" ? "    # " why[i] : "")
    }
  }'
[ "$RC" = 0 ] || { log_fail "registry unreadable: $BADMSG"; log_fix "restore contracts/manual-jobs.tsv, or point HARBOR_STATUS_DUE_REGISTRY at it; a private row: fix the layer's manual-jobs.tsv"; log_end || :; }
exit "$RC"
