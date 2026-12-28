#!/usr/bin/env sh
# audit-reject-check.sh (harbor#1658) — the weekly live consent-reject check `audit.reject-check-weekly`: walk every client site with
# tagscope's fenced live walk (accept path, then reject path) and report what changed since the last run.
#
#   sh bin/audit-reject-check.sh --config-dir DIR            the weekly run (check-run.sh passes {cfg})
#   sh bin/audit-reject-check.sh --install --config-dir DIR --seed FILE [--ticket ID] [--walk-tool DIR] [--force]
#                                                            seed the per-box config: the site list and the settings
#   sh bin/audit-reject-check.sh --parse WALK_DIR [SITES]    test and re-read mode: the verdict of each walked site (host, state,
#                                                            detail) from a walk dir's logs; SITES defaults to WALK_DIR/sites.tsv,
#                                                            the copy of the list a weekly run leaves in its output dir
#   sh bin/audit-reject-check.sh --judge PRIOR WALK TODAY    final state rows and the delta lines against a prior state (tests)
#   sh bin/audit-reject-check.sh --fence WALK_TOOL_DIR       exit 0 when the checkout may be walked, else 2 and why (tests)
#
# EXIT, for a `wrap` row of contracts/scheduled-checks.tsv: 0 nothing new (clean, cleared or standing) · 1 a site newly fails its
# reject, newly has no reject control, or fails with a tracking host it did not before · 2 the run refused or judged nothing, and
# said why (stood-down).
#
# PER-BOX CONFIG, never in the tree (client domains stay out of the repo). <config dir>/reject-check.d/:
#   sites.tsv     brand TAB host TAB urls   the walk list; urls are space-separated https pages, a reject needs at least 4
#   settings.tsv  key TAB value             walk_tool_dir (the checkout to walk; required), ticket (the task the delta comment goes to),
#                                           out_root (default ~/Deliverables), control_timeout and walk_timeout in seconds
#
# WHAT IT WALKS. The tagscope main checkout, as the operator's user, unattended. So it refuses unless that checkout is on branch
# main, has no edit to the code the walk runs, carries the fence fix of tagscope PR 125 (read from tagscope's own code, never a
# date) and passes `just control` (the fence's own test, which must run first: no live walk without it). The walk is headless, and
# one consent record per run lands in each site's CMP log.
#
# VERDICT PER SITE, from the reject walk's log (tagscope prints REJECT PASS / REJECT FAIL with one `third party after reject:` or
# `vendor cookie after reject:` line each, and says `no banner answered with reject` when no reject control was found):
#   PASS · FAIL (detail = the tracking hosts and vendor cookies after the reject) · NOREJECT (a CMP with no reject control we found)
#   NOLOOK (the page or the walk errored: nothing judged) · NOTRUN (fewer than 4 pages: no reject walk)
# The delta is per site against the last run's state.tsv: NEW (now FAIL or NOREJECT and was not, including a change from one to
# the other, whose age starts again today), WORSE (still FAIL, with tracking hosts it did not have), CLEARED (failed, now passes),
# STANDING (fails as before, with its age in days), UNREAD (not read this week: the earlier failure is carried, never cleared). A
# NOLOOK or NOTRUN site that never failed is listed as not judged. The counts are this week's observations; the carried state is
# state.tsv's.
#
# OUTPUT <out_root>/<date>-reject-check/: report.md, state.tsv (host, state, since, detail, unread), sites.tsv (the list walked),
# walk.tsv, delta.tsv, the walk's logs and journeys.
# One `cu say` comment on the settings' ticket names the delta; the ticket tool's token is the one credential, read by `cu` from the
# Keychain. A comment that cannot be posted (no ticket, no `cu`, `cu` failed) is a warning in the report, never a changed exit.
set -u
case "$0" in */*) HERE="${0%/*}" ;; *) HERE=. ;; esac
. "$HERE/library-log.sh"
log_init audit-reject-check
ID=audit.reject-check-weekly
TAB="$(printf '\t')"

# The fence fix of tagscope PR 125, read from tagscope's code: a file and the line a checkout must carry. Add a pair here when
# a later fence fix is one a walk cannot be trusted without.
FENCE_NEEDS="bin/fence.mjs${TAB}export function isMeasurementShape
bin/journey/consent.mjs${TAB}export function judgeReject"
# What the walk runs: an edit to any of it, uncommitted, means the checkout is not main as reviewed.
WALK_CODE="bin extension test/live.mjs justfile package.json bun.lock"

die() { # <exit> <what> <fix>
  log_fail "[check:$ID] $2"; log_fix "$3"; log_end || :; exit "$1"
}

# ── parse: one site's logs → "state TAB detail" ───────────────────────────────────────────────────────────────────────────
# parse_site <reject log> <accept log> <accept journey> <page count>
parse_site() {
  [ "$4" -ge 4 ] || { printf 'NOTRUN\tfewer than 4 pages\n'; return 0; }
  if [ ! -f "$3" ]; then
    _e="$(sed -n 's/^error: \(.\{0,80\}\).*/\1/p' "$2" 2>/dev/null | head -1)"
    printf 'NOLOOK\t%s\n' "${_e:-accept walk wrote no journey}"; return 0
  fi
  [ -f "$1" ] || { printf 'NOLOOK\tno reject log\n'; return 0; }
  awk '
    /^REJECT PASS/ { verdict = "PASS" }
    /^REJECT FAIL/ { verdict = "FAIL" }
    /no banner answered with reject/ { if (verdict == "") verdict = "NOREJECT" }
    /^error: / && err == "" { err = substr($0, 8, 80) }
    /third party after reject: / { s = $0; sub(/.*third party after reject: +/, "", s); n = split(s, w, " "); h = w[2]; sub(/\/.*/, "", h)
      if (h != "") seen[h] = 1 }
    /vendor cookie after reject: / { s = $0; sub(/.*vendor cookie after reject: +/, "", s); sub(/ .*/, "", s); if (s != "") seen["cookie:" s] = 1 }
    END {
      if (verdict == "") { printf "NOLOOK\t%s\n", (err != "" ? err : "no verdict in the reject log"); exit }
      d = ""; for (k in seen) d = d (d == "" ? "" : " ") k
      printf "%s\t%s\n", verdict, (verdict == "FAIL" ? sortwords(d) : "")
    }
    function sortwords(s,   a, n, i, j, t) { n = split(s, a, " "); for (i = 2; i <= n; i++) { t = a[i]; for (j = i - 1; j >= 1 && a[j] > t; j--) a[j + 1] = a[j]; a[j + 1] = t }
      s = ""; for (i = 1; i <= n; i++) s = s (i > 1 ? " " : "") a[i]; return s }
  ' "$1"
}

# parse_walk <walk dir> <sites file>: one row per site, host TAB state TAB detail
parse_walk() {
  [ -f "$2" ] || return 1
  while IFS="$TAB" read -r _b _h _u; do
    [ -n "$_h" ] && [ "$_b" != brand ] || continue   # the header row
    case "$_b" in \#*) continue ;; esac
    _n="$(printf '%s' "$_u" | sed 's/#.*//' | wc -w | tr -d ' ')"
    _r="$(parse_site "$1/$_h.reject.log" "$1/$_h.accept.log" "$1/$_h.accept.json" "$_n")"
    printf '%s\t%s\n' "$_h" "$_r"
  done < "$2"
}

# ── judge: prior state + this walk → the new state rows (to $STATE_OUT) and the delta lines (stdout) ─────────────────────────
# prior rows: host state since detail unread · walk rows: host state detail · delta line: KIND TAB host TAB text TAB age-days
judge() { # <prior state or ""> <walk rows> <today YYYY-MM-DD> <state out>
  _prior="$1"; [ -f "$_prior" ] || _prior=/dev/null
  awk -F'\t' -v today="$3" -v out="$4" '
    function jd(s,   y, m, d, a, yy, mm) { y = substr(s, 1, 4) + 0; m = substr(s, 6, 2) + 0; d = substr(s, 9, 2) + 0
      a = int((14 - m) / 12); yy = y + 4800 - a; mm = m + 12 * a - 3
      return d + int((153 * mm + 2) / 5) + 365 * yy + int(yy / 4) - int(yy / 100) + int(yy / 400) - 32045 }
    function fin(s) { return s == "FAIL" || s == "NOREJECT" }
    function newwords(cur, old,   a, n, i, o, k, r) { n = split(old, o, " "); for (i = 1; i <= n; i++) k[o[i]] = 1
      n = split(cur, a, " "); r = ""; for (i = 1; i <= n; i++) if (!(a[i] in k)) r = r (r == "" ? "" : " ") a[i]; return r }
    FNR == NR && FILENAME == ARGV[1] { if ($1 != "") { ps[$1] = $2; psince[$1] = $3; pd[$1] = $4 } next }
    $1 != "" {
      h = $1; st = $2; det = $3; seen = st; since = today; unread = 0
      if ((h in ps) && ps[h] == st) since = psince[h]   # the age runs only while the state is the same one
      if ((st == "NOLOOK" || st == "NOTRUN") && (h in ps) && fin(ps[h])) {   # not read: keep the earlier failure, never clear it
        printf "UNREAD\t%s\t%s\t%d\n", h, st ": " det, jd(today) - jd(psince[h])
        st = ps[h]; det = pd[h]; since = psince[h]; unread = 1
      } else if (fin(st)) {
        if (!(h in ps) || !fin(ps[h])) printf "NEW\t%s\t%s\t0\n", h, (st == "NOREJECT" ? "no reject control found" : "tracking after reject: " det)
        else if (ps[h] != st)   # FAIL and NOREJECT, one to the other: a new finding, its age from today
          printf "NEW\t%s\t%s\t0\n", h, (st == "NOREJECT" ? "no reject control found, changed from failing its reject" (pd[h] == "" ? "" : " (" pd[h] ")") \
            : "tracking after reject: " det ", changed from no reject control found")
        else { nw = (st == "FAIL") ? newwords(det, pd[h]) : ""
          if (nw != "") printf "WORSE\t%s\t%s\t%d\n", h, "new after reject: " nw, jd(today) - jd(psince[h])
          else printf "STANDING\t%s\t%s\t%d\n", h, (st == "NOREJECT" ? "no reject control found" : "tracking after reject: " det), jd(today) - jd(since) }
      } else if (st == "PASS") { if ((h in ps) && fin(ps[h])) printf "CLEARED\t%s\t%s\t%d\n", h, "now passes", jd(today) - jd(psince[h]) }
      else printf "NOTJUDGED\t%s\t%s\t0\n", h, st ": " det
      printf "%s\t%s\t%s\t%s\t%d\n", h, st, since, det, unread > out
      count[seen]++   # what was seen this week; the carried failure is in the state file
      next }
    END { printf "COUNTS\t-\tpass=%d fail=%d norejectcontrol=%d nolook=%d notrun=%d\t0\n", count["PASS"], count["FAIL"], count["NOREJECT"], count["NOLOOK"], count["NOTRUN"] }
  ' "$_prior" "$2"
}

# ── the report and the comment, from the delta lines ──────────────────────────────────────────────────────────────────────────
kind_lines() { awk -F'\t' -v k="$1" '$1 == k' "$2"; }
names() { # <kind> <delta> → "a.test, b.test (+N more)", at most 8 names
  awk -F'\t' -v k="$1" '$1 == k { n++; if (n <= 8) s = s (s == "" ? "" : ", ") $2 } END { if (n > 8) s = s " (+" n - 8 " more)"; print s }' "$2"
}
count_of() { awk -F'\t' -v k="$1" '$1 == k { n++ } END { print n + 0 }' "$2"; }

write_report() { # <report> <delta> <date> <walk tool rev> <sites>
  {
    printf '# [check:%s] reject-check-weekly %s\n\n' "$ID" "$3"
    printf 'Tagscope %s, fence fix present, control passed. %s sites on the list; %s\n\n' "$4" "$5" "$(awk -F'\t' '$1 == "COUNTS" { print $3 }' "$2")"
    for _k in NEW WORSE CLEARED UNREAD; do
      _t="$(kind_lines "$_k" "$2")"
      case "$_k" in NEW) _hd="New failures" ;; WORSE) _hd="Worse (tracking hosts it did not have)" ;; CLEARED) _hd="Cleared" ;; UNREAD) _hd="Not read this week (the earlier failure is carried)" ;; esac
      printf '## %s (%s)\n\n' "$_hd" "$(count_of "$_k" "$2")"
      [ -z "$_t" ] || printf '%s\n' "$_t" | awk -F'\t' '{ printf "- %s: %s%s\n", $2, $3, ($1 == "NEW" || $4 == 0 ? "" : " (failing " $4 " d)") }'
      printf '\n'
    done
    printf '## Standing, with ages (%s)\n\n' "$(count_of STANDING "$2")"
    kind_lines STANDING "$2" | sort -t"$TAB" -k4,4nr | awk -F'\t' '{ printf "- %s, %s d: %s\n", $2, $4, $3 }'
    printf '\n## Not judged (%s)\n\n' "$(count_of NOTJUDGED "$2")"
    kind_lines NOTJUDGED "$2" | awk -F'\t' '{ printf "- %s: %s\n", $2, $3 }'
    printf '\nThe full census is state.tsv beside this file.\n'
  } > "$1"
}

comment_text() { # <delta> <date> <report dir>
  _o="$(kind_lines STANDING "$1" | sort -t"$TAB" -k4,4nr | head -1)"
  _line="[check:$ID] reject-check-weekly $2: $(count_of NEW "$1") new"
  [ "$(count_of NEW "$1")" -eq 0 ] || _line="$_line ($(names NEW "$1"))"
  _line="$_line, $(count_of WORSE "$1") worse"
  [ "$(count_of WORSE "$1")" -eq 0 ] || _line="$_line ($(names WORSE "$1"))"
  _line="$_line, $(count_of CLEARED "$1") cleared"
  [ "$(count_of CLEARED "$1")" -eq 0 ] || _line="$_line ($(names CLEARED "$1"))"
  _line="$_line, $(count_of STANDING "$1") standing"
  [ -z "$_o" ] || _line="$_line (oldest $(printf '%s' "$_o" | cut -f4) d: $(printf '%s' "$_o" | cut -f2))"
  _line="$_line. Not read: $(count_of UNREAD "$1"), not judged: $(count_of NOTJUDGED "$1"). Report: $3/report.md"
  printf '%s\n' "$_line"
}

# ── the fence: may this checkout be walked? ───────────────────────────────────────────────────────────────────────────────────
fence_refusal() { # <walk tool dir> → prints why not and returns 1, or returns 0
  _ts="$1"
  [ -d "$_ts/.git" ] || { echo "$_ts is not a git checkout of the walk tool (settings.tsv: walk_tool_dir)"; return 1; }
  [ -f "$_ts/test/live.mjs" ] || { echo "$_ts has no test/live.mjs: not a walk-tool checkout"; return 1; }
  _br="$(git -C "$_ts" symbolic-ref --short -q HEAD 2>/dev/null)"
  [ "$_br" = main ] || { echo "$_ts is on '${_br:-a detached HEAD}', not main: the unattended walk runs main only"; return 1; }
  # An untracked file in walked code runs too, and git failing (a corrupt index) is not a clean checkout.
  # shellcheck disable=SC2086 # WALK_CODE is a list of paths by design
  _st="$(git -C "$_ts" status --porcelain --untracked-files=all -- $WALK_CODE 2>&1)" \
    || { echo "git status failed in $_ts, so its code cannot be shown unedited: $(printf '%s' "$_st" | head -1 | cut -c1-160)"; return 1; }
  [ -z "$_st" ] || { echo "$_ts has uncommitted edits to the code a walk runs ($(printf '%s\n' "$_st" | head -1))"; return 1; }
  # the fix must be a declaration that starts its line, never a commented-out or quoted copy of it
  printf '%s\n' "$FENCE_NEEDS" | while IFS="$TAB" read -r _f _l; do
    awk -v l="$_l" 'index($0, l) == 1 && substr($0, length(l) + 1, 1) ~ /[ (]/ { f = 1; exit } END { exit !f }' "$_ts/$_f" 2>/dev/null \
      || { echo "$_ts lacks the fence fix of the walk tool's PR 125: $_f declares no '$_l' at the start of a line (merge it and update the checkout)"; exit 1; }
  done
}

# ── a command with a time limit, and every process under it killed on it ────────────────────────────────────────────────────
# Two nets, because neither reaches everywhere: a process group needs job control, which a shell with no tty lacks (dash under
# CI), and dash's kill takes no `--`; the ps walk of the tree needs a ps the caller may run (a sandbox can refuse it).
proc_tree() { # <pid> → the pid and every descendant ps can see, parents first
  ps -A -o pid= -o ppid= 2>/dev/null | awk -v r="$1" '{ p[$1] = $2 }
    END { k[r] = 1; print r; do { n = 0; for (c in p) if ((p[c] in k) && !(c in k)) { k[c] = 1; print c; n++ } } while (n) }'
}
kill_tree() { # <signal> <pid> [more pids…]: the pid's process group where there is one, and every pid named
  _ks="$1"; _kg="$2"; shift
  kill "-$_ks" "-$_kg" 2>/dev/null
  # shellcheck disable=SC2068 # pids, words by design
  kill "-$_ks" $@ 2>/dev/null
  return 0
}
bounded() { # <seconds> <output file> <cmd> [args…] → the command's exit, 124 on the limit
  _bs="$1"; _bo="$2"; shift 2
  rm -f "$_bo.timeout"
  # Its own process group where the shell is bash. dash in the background of a terminal answers `set -m` by stopping its
  # whole group (harbor#768), so there the limit takes the tree instead.
  [ -z "${BASH_VERSION:-}" ] || { set -m; } 2>/dev/null
  "$@" > "$_bo" 2>&1 < /dev/null &
  _bp=$!
  # shellcheck disable=SC2046,SC2086 # lists of pids by design
  { ( sleep "$_bs"; : > "$_bo.timeout"; _all="$(proc_tree "$_bp")"; kill_tree TERM "$_bp" $_all; sleep 5
      kill_tree KILL "$_bp" $_all $(proc_tree "$_bp") ) > /dev/null 2>&1 & } 2>/dev/null
  _bk=$!
  { set +m; } 2>/dev/null
  wait "$_bp" 2>/dev/null; _brc=$?
  # shellcheck disable=SC2046
  kill_tree TERM "$_bk" $(proc_tree "$_bk"); wait "$_bk" 2>/dev/null
  [ ! -f "$_bo.timeout" ] || _brc=124
  return "$_brc"
}

setting() { # <settings file> <key> <default>
  _v="$(awk -F'\t' -v k="$2" '$1 == k { print $2; exit }' "$1" 2>/dev/null)"
  printf '%s' "${_v:-$3}"
}

# a site row is safe to turn into file names and to hand to a browser: a hostname, and https pages only
sites_refusal() { # <sites file> → prints the first bad row and returns 1
  awk -F'\t' '
    NR == 1 && $1 == "brand" { next }
    /^[[:space:]]*(#|$)/ { next }
    { if ($1 !~ /[^[:space:]]/) { print "row " NR ": no brand (brand, host and urls are three tab-separated fields)"; bad = 1; exit }
      if ($2 !~ /^[A-Za-z0-9][A-Za-z0-9.-]*$/) { print "row " NR ": host \"" $2 "\" is not a hostname"; bad = 1; exit }
      u = $3; sub(/#.*/, "", u); n = split(u, w, " ")
      if (n < 1) { print "row " NR " (" $2 "): no pages"; bad = 1; exit }
      for (i = 1; i <= n; i++) {
        if (w[i] !~ /^https:\/\/[A-Za-z0-9.-]+(\/[^ ]*)?$/) { print "row " NR " (" $2 "): " w[i] " is not an https page"; bad = 1; exit }
        if (w[i] ~ /\.(json|webmanifest|txt|map|ico|woff2?|ttf|otf|eot|css|js|xml|png|jpe?g|gif|webp|svg|pdf|zip|mp4)(\?.*)?$/ || w[i] ~ /\/\.well-known\//) {
          print "row " NR " (" $2 "): " w[i] " is a file, not a page"; bad = 1; exit } } }
    END { exit bad }' "$1"
}

# ── install: seed the per-box config ──────────────────────────────────────────────────────────────────────────────────────────
do_install() {
  _cfg=""; _seed=""; _ticket=""; _wdir=""; _force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --config-dir) _cfg="${2:-}"; shift 2 ;; --seed) _seed="${2:-}"; shift 2 ;; --ticket) _ticket="${2:-}"; shift 2 ;;
      --walk-tool) _wdir="${2:-}"; shift 2 ;; --force) _force=1; shift ;;
      *) die 2 "unknown install argument: $1" "sh $0 --help" ;;
    esac
  done
  [ -n "$_cfg" ] && [ -d "$_cfg" ] || die 2 "--config-dir must name the config directory" "sh $0 --install --config-dir ~/.claude --seed FILE"
  [ -n "$_wdir" ] || die 2 "--walk-tool must name the tagscope main checkout to walk" "sh $0 --install --config-dir $_cfg --seed FILE --walk-tool <checkout>"
  [ -f "$_seed" ] || die 2 "--seed must name the site list (brand, host, urls per row)" "sh $0 --install --config-dir $_cfg --seed FILE"
  _bad="$(sites_refusal "$_seed")" || die 2 "the seed is not walkable: $_bad" "fix that row of $_seed (a page URL, never a font, icon or manifest)"
  case "$_ticket" in ''|*[!A-Za-z0-9]*) [ -z "$_ticket" ] || die 2 "--ticket is a ticket id (letters and digits)" "sh $0 --help" ;; esac
  _d="$_cfg/reject-check.d"; mkdir -p "$_d" || die 2 "cannot create $_d" "ls -ld $_cfg"
  if [ -f "$_d/sites.tsv" ] && [ "$_force" -ne 1 ]; then die 2 "$_d/sites.tsv exists" "pass --force to replace the site list"; fi
  { printf 'brand\thost\turls\n'; awk -F'\t' 'NR == 1 && $1 == "brand" { next } /^[[:space:]]*(#|$)/ { next } { print }' "$_seed"; } > "$_d/sites.tsv.new" \
    && mv -f "$_d/sites.tsv.new" "$_d/sites.tsv" || die 2 "cannot write $_d/sites.tsv" "ls -ld $_d"
  if [ ! -f "$_d/settings.tsv" ] || [ "$_force" -eq 1 ]; then
    { [ -z "$_wdir" ] || printf 'walk_tool_dir\t%s\n' "$_wdir"; [ -z "$_ticket" ] || printf 'ticket\t%s\n' "$_ticket"; } > "$_d/settings.tsv" \
      || die 2 "cannot write $_d/settings.tsv" "ls -ld $_d"
  fi
  _n="$(awk -F'\t' 'NR > 1' "$_d/sites.tsv" | wc -l | tr -d ' ')"
  _s="$(awk -F'\t' 'NR > 1 { u = $3; sub(/#.*/, "", u); if (split(u, w, " ") < 4) n++ } END { print n + 0 }' "$_d/sites.tsv")"
  log_ok "[check:$ID] seeded $_d: $_n sites ($_s with fewer than 4 pages, walked without a reject), settings $(wc -l < "$_d/settings.tsv" | tr -d ' ') key(s)"
  log_end || :
}

# ── the weekly run ────────────────────────────────────────────────────────────────────────────────────────────────────────────
do_run() {
  _cfg="$1"; HEADLESS=1; export HEADLESS
  _d="$_cfg/reject-check.d"; SITES="$_d/sites.tsv"; SET="$_d/settings.tsv"
  [ -f "$SITES" ] || die 2 "no site list at $SITES" "sh bin/audit-reject-check.sh --install --config-dir $_cfg --seed <urls.tsv>"
  _bad="$(sites_refusal "$SITES")" || die 2 "the site list is not walkable: $_bad" "fix that row of $SITES"
  TS="$(setting "$SET" walk_tool_dir "")"
  [ -n "$TS" ] || die 2 "no walk_tool_dir in $SET" "sh bin/audit-reject-check.sh --install --config-dir $_cfg --seed <site list> --walk-tool <checkout> --force"
  TICKET="$(setting "$SET" ticket "")"
  OUT_ROOT="$(setting "$SET" out_root "$HOME/Deliverables")"
  CTL_T="$(setting "$SET" control_timeout 900)"; WALK_T="$(setting "$SET" walk_timeout 300)"
  for _x in git just bun; do command -v "$_x" > /dev/null 2>&1 || die 2 "$_x is not on PATH" "$(pkg_hint "$_x")"; done
  _why="$(fence_refusal "$TS")" || die 2 "refused, no walk: $_why" "git -C $TS checkout main && git -C $TS pull --ff-only"
  CFT="$(cd "$TS" && sh bin/cft.sh 2>&1)" || die 2 "refused, no walk: no Chrome for Testing ($CFT)" "cd $TS && bunx playwright install chromium"
  REV="$(git -C "$TS" rev-parse --short HEAD)"

  TODAY="$(TZ=Europe/Vilnius date +%F)"
  OUT="$OUT_ROOT/$TODAY-reject-check"
  [ ! -e "$OUT" ] || OUT="$OUT-$(TZ=Europe/Vilnius date +%H%M)"
  mkdir -p "$OUT" || die 2 "cannot create $OUT" "ls -ld $OUT_ROOT"

  # the fence's own test first: no live walk without it
  if ! ( cd "$TS" && bounded "$CTL_T" "$OUT/control.log" just control ); then
    die 2 "refused, no walk: just control failed in $TS (log: $OUT/control.log, last line: $(tail -n 1 "$OUT/control.log" 2>/dev/null | cut -c1-120))" \
      "read $OUT/control.log, then run: cd $TS && just control"
  fi
  log_ok "[check:$ID] the control passed on tagscope $REV"

  set -f
  while IFS="$TAB" read -r _b _h _u; do
    [ -n "$_h" ] && [ "$_b" != brand ] || continue
    case "$_b" in \#*) continue ;; esac
    # shellcheck disable=SC2046 # the page list is words by design; globbing is off
    set -- $(printf '%s' "$_u" | sed 's/#.*//')
    ( cd "$TS" && bounded "$WALK_T" "$OUT/$_h.accept.log" bun test/live.mjs "$CFT" "$@" --journey="$OUT/$_h.accept.json" )
    echo "exit $?" >> "$OUT/$_h.accept.log"
    if [ "$#" -ge 4 ] && [ -f "$OUT/$_h.accept.json" ]; then
      ( cd "$TS" && bounded "$WALK_T" "$OUT/$_h.reject.log" bun test/live.mjs "$CFT" "$@" --reject --journey="$OUT/$_h.reject.json" )
      echo "exit $?" >> "$OUT/$_h.reject.log"
    fi
  done < "$SITES"
  set +f

  cp "$SITES" "$OUT/sites.tsv" 2>/dev/null || log_warn "[check:$ID] could not keep a copy of the site list in $OUT (--parse on it needs one)"
  parse_walk "$OUT" "$SITES" > "$OUT/walk.tsv"
  PRIOR=""
  for _p in $(ls -d "$OUT_ROOT"/*-reject-check* 2>/dev/null | sort -r); do
    [ "$_p" != "$OUT" ] && [ -f "$_p/state.tsv" ] && [ "$(printf '%s\n%s\n' "$(basename "$_p")" "$(basename "$OUT")" | sort | head -1)" = "$(basename "$_p")" ] && { PRIOR="$_p/state.tsv"; break; }
  done
  judge "$PRIOR" "$OUT/walk.tsv" "$TODAY" "$OUT/state.tsv" > "$OUT/delta.tsv"
  NSITES="$(awk -F'\t' 'END { print NR }' "$OUT/walk.tsv")"
  write_report "$OUT/report.md" "$OUT/delta.tsv" "$TODAY" "$REV" "$NSITES"

  _judged="$(awk -F'\t' '$2 == "PASS" || $2 == "FAIL" || $2 == "NOREJECT"' "$OUT/walk.tsv" | wc -l | tr -d ' ')"
  [ "$_judged" -gt 0 ] || die 2 "judged nothing: all $NSITES sites could not be looked at (see $OUT/report.md)" "read the walk logs in $OUT; is the network up?"

  MSG="$(comment_text "$OUT/delta.tsv" "$TODAY" "$(printf '%s' "$OUT" | sed "s|^$HOME|~|")")"
  if [ -z "$TICKET" ]; then log_warn "[check:$ID] no ticket in $SET: no comment posted"; printf '\nComment not posted: no ticket in settings.tsv.\n' >> "$OUT/report.md"
  elif ! command -v cu > /dev/null 2>&1; then log_warn "[check:$ID] cu is not on PATH: no comment posted"; printf '\nComment not posted: cu is not on PATH.\n' >> "$OUT/report.md"
  elif ! printf '%s\n' "$MSG" | cu say -q "$TICKET" - > "$OUT/comment.out" 2>&1; then
    log_warn "[check:$ID] cu say failed: no comment posted (see $OUT/comment.out)"; printf '\nComment not posted: see comment.out.\n' >> "$OUT/report.md"
  fi
  log_note "[check:$ID] $MSG"
  _new="$(( $(count_of NEW "$OUT/delta.tsv") + $(count_of WORSE "$OUT/delta.tsv") ))"
  # one FAIL line per new or worse site, so a red receipt names the site and never the summary line
  while IFS="$TAB" read -r _k _h _t _a; do
    case "$_k" in NEW|WORSE) log_fail "[check:$ID] $_h: $_t"; log_fix "the owner of that site's consent setup answers it; the report is $OUT/report.md" ;; esac
  done < "$OUT/delta.tsv"
  log_end || :
  [ "$_new" -eq 0 ]
}

case "${1:-}" in
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0"; exit 0 ;;
  --install) shift; do_install "$@"; exit $? ;;
  --parse) [ -d "${2:-}" ] || die 2 "--parse takes a walk dir: ${2:-none given} is not one" "sh $0 --help"
           _ps="${3:-$2/sites.tsv}"
           [ -f "$_ps" ] || die 2 "--parse found no site list at $_ps" "pass the list as the second argument, or a weekly run's output dir"
           parse_walk "$2" "$_ps"; exit 0 ;;
  --judge) [ $# -eq 4 ] || die 2 "--judge takes PRIOR WALK TODAY" "sh $0 --help"
           judge "$2" "$3" "$4" "${JUDGE_STATE_OUT:-/dev/null}"; exit 0 ;;
  --fence) _w="$(fence_refusal "${2:-}")" && exit 0; echo "$_w"; exit 2 ;;
  --config-dir) [ -d "${2:-}" ] || die 2 "--config-dir must name the config directory" "sh $0 --help"
                do_run "$2"; exit $? ;;
  *) die 2 "usage: audit-reject-check.sh --config-dir DIR | --install … | --help" "sh $0 --help" ;;
esac
