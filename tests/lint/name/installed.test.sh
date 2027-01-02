#!/usr/bin/env sh
# installed.test.sh (harbor#1969): the installed naming check finds the registry the installer puts beside it
# (bin/standards/naming). Until 2026-12-29 it looked one folder up and judged nothing, so no new branch name was checked
# and `harbor access add` refused every key. The copy under test is made by the real installer, never by hand.
. "$(dirname "$0")/../../lib/core.sh"; t_init
HARBOR_SCOPE_PRIVATE="$T_TMP/no-private"; export HARBOR_SCOPE_PRIVATE; unset PORT_ROOT
D="$T_TMP/cfg"; mkdir -p "$D"; printf '{}\n' > "$D/settings.json"
env -u CLAUDE_CONFIG_DIR sh "$T_ROOT/bin/deploy-runtime-install.sh" --apply --dir "$D" > /dev/null 2>&1
t_eq "CONTROL: the installer keeps the registry under bin/, and nothing one folder up" "yes no" \
  "$([ -f "$D/bin/standards/naming/registers.tsv" ] && echo yes || echo no) $([ -e "$D/standards" ] && echo yes || echo no)"
OUT="$T_TMP/out"
chk() { _rc=0; ( cd "$T_TMP" && env -u CLAUDE_CONFIG_DIR sh "$D/bin/lint-name.sh" "$@" ) > "$OUT" 2>&1 || _rc=$?; echo "exit $_rc"; }

t_section "an installed copy judges a name"
t_eq "a good branch name passes" "exit 0" "$(chk --check branch fix/1957-official-routes)"
t_hasnt "...and was judged" "$(cat "$OUT")" "nothing was judged"
t_eq "a bad branch name is refused, not left unjudged (exit 3)" "exit 1" "$(chk --check branch Fix_Official)"
t_has "...by the branch rule" "$(cat "$OUT")" "[name.branch"
t_eq "a good key name passes: what harbor access add asks" "exit 0" "$(chk --check secret harbor-github-tools-push)"
t_eq "a bad key name is refused" "exit 1" "$(chk --check secret Key_One)"

t_section "a root named on the command line"
W="$T_TMP/workload"; mkdir -p "$W/docs"
t_eq "with no registry of its own: the installed one judges" "exit 1" "$(chk --root "$W" --check branch Fix_Official)"
H="$T_TMP/own"; mkdir -p "$H/standards/naming"; : > "$H/standards/naming/registers.tsv"
t_eq "with its own: that one is read, broken as it is" "exit 3" "$(chk --root "$H" --check branch fix/1957-official-routes)"
t_has "...by its path" "$(cat "$OUT")" "standards/naming/registers.tsv"
t_done
