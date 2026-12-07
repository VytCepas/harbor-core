#!/usr/bin/env sh
# harbor#1421: the session server answers a click on a local page in under 1 s at the median (20 clicks, headless Chromium
# this suite starts itself), refuses each guard's case against the real daemon, and reports a closed daemon as a hand-off.
# The measurement and its table are benchmark.sh's; this suite is its verdict. A box with no headless browser skips, loudly, and only if the prerequisite is really absent.
. "$(dirname "$0")/../../lib/core.sh"; t_init
t_section "benchmark.sh: the median click, and the guards against a real daemon"
_rc=0; sh "$T_ROOT/tests/access/chrome/benchmark.sh" 20 > "$T_TMP/bench.out" 2>&1 || _rc=$?
if [ "$_rc" -eq 3 ]; then
  # A skip is only for a box that lacks the prerequisite it names: re-derive that, so a spurious exit 3 goes red, not green.
  _why="$(sed -n 's/^benchmark: SKIP — //p' "$T_TMP/bench.out" | head -n 1)"; _rh="$(eval echo "~$(id -un)")"; _gone=no
  case "$_why" in
    *" is not installed") _t="${_why% is not installed}"; command -v "$_t" >/dev/null 2>&1 || _gone=yes ;;
    "no headless Chromium"*) [ -z "$(find "$_rh/Library/Caches/ms-playwright" "$_rh/.cache/ms-playwright" -type f \( -name chrome-headless-shell -o -name headless_shell \) -perm -u+x 2>/dev/null)" ] && _gone=yes ;;
    "the pinned @playwright/cli is not in bun's cache"*) [ -d "$_rh/.bun/install/cache/@playwright" ] || _gone=yes ;;
  esac
  echo "  SKIP: nothing was measured — $_why"
  t_eq "the skip names a prerequisite this box really lacks ($_why)" yes "$_gone"
else
  t_eq "benchmark.sh passes (the table is below when it does not)" 0 "$_rc"
  [ "$_rc" -eq 0 ] || sed 's/^/  | /' "$T_TMP/bench.out"
  t_has "the median is under 1000 ms" "$(cat "$T_TMP/bench.out")" "< 1000 ms"
  t_has "a destructive label is refused by the real daemon's server" "$(cat "$T_TMP/bench.out")" "refused: a destructive label"
  t_has "a closed daemon is a hand-off" "$(cat "$T_TMP/bench.out")" "a closed daemon: hand-off"
fi
t_done
