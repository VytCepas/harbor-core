#!/usr/bin/env sh
# contracts/taught-commands.tsv (harbor#1936): an agent that does as it is told must not end up at a guard. Every command a shown text
# teaches has a row and every row its text; then each runs past the floor (and its Go twin) and the permission rules of a fresh install.
set -u
. "$(dirname "$0")/../../lib/core.sh"
. "$(dirname "$0")/../../lib/table.sh"
t_init
. "$T_ROOT/tests/admission/bash/fixture.sh"
cd "$T_ROOT" || exit 2
CLAUDE_CONFIG_DIR="$(CDPATH='' cd -P -- "$CLAUDE_CONFIG_DIR" && pwd -P)"; export CLAUDE_CONFIG_DIR
W="$T_TMP/taught"; mkdir -p "$W"; TAB="$(printf '\t')"
grep -v '^#' contracts/taught-commands.tsv | sed 1d > "$W/rows"; cut -f1 "$W/rows" | sort > "$W/registered"

t_section "every command in a text that a session is shown has a row, and every row a text"
# A rule with a `run:` script shows what the script prints; its own page is for maintainers.
shown() { printf '%s\n' docs/agent/INDEX.md policy/constitution.md commands/*.md context-rules/user/*.sh; grep -L '^run:' context-rules/user/*.md; }
shown > "$W/shown"; set --; while IFS= read -r f; do set -- "$@" "$f"; done < "$W/shown"
awk -f tests/context/taught/taught.awk "$@" | sort -u > "$W/spans"; cut -f2 "$W/spans" | sort -u > "$W/taught"
t_eq "the texts teach something (an empty list would pass)" yes "$([ "$(grep -c . "$W/taught")" -gt 40 ] && echo yes || echo no)"
t_eq "no command without a row" "" "$(comm -23 "$W/taught" "$W/registered" | while IFS= read -r c; do grep -F -- "$TAB$c" "$W/spans" | head -1; done)"
cat "$@" context-rules/user/*.tsv bin/library-admission.sh bin/admission-bash.sh | sed 's/\\`/`/g' > "$W/texts"
# A row that stands between backticks somewhere is held to those words exactly; the others are looked for in the texts, and one word alone would be found anywhere.
t_eq "no row whose text is gone" "" "$(comm -13 "$W/taught" "$W/registered" | while IFS= read -r c; do case "$c" in (*' '*) ! grep -qF -- "$c" "$W/texts" || continue ;; esac; printf '%s\n' "$c"; done)"
t_eq "no command twice" "" "$(uniq -d "$W/registered")"
t_eq "every row is whole: a known use, a guard where one refuses, an example where one can be run" "" "$(awk -F'\t' '
  !(NF == 4 && (($2 == "named" && $3 == "-" && $4 == "-") || (($2 == "free" || $2 == "alone") && $3 == "-" && $4 != "-") \
    || (($2 == "operator" || $2 == "never") && $3 ~ /^(bash|ask|cloud)$/ && $4 != "-")))' "$W/rows")"

jq -R -c 'split("\t") | {taught: .[0], use: .[1], guard: .[2], cmd: .[3]} | select(.use != "named")
  | . as $r | (if .use == "free" then ("alone", "chained", "subst") else "alone" end) as $f
  | {id: "\($r.use), \($f): \($r.cmd)", ctx: {cwd: "{tmp}/bare"}, want: (if $r.guard == "bash" then "block" else "allow" end),
     cmd: (if $f == "chained" then "cd {tmp}/bare && " + $r.cmd + " 2>&1 | tail -20; echo \"exit $?\""
           elif $f == "subst" then "OUT=$(" + $r.cmd + "); printf \"%s\\n\" \"$OUT\"" else $r.cmd end)}' "$W/rows" > "$W/taught.jsonl"
t_table "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" "$W/taught.jsonl" "the floor lets a taught command pass in the forms its row names"

t_section "a row that says alone has its reason: the floor refuses it in a chain, or the text says so"
awk -F'\t' '$2 == "alone"' "$W/rows" > "$W/alone"
while IFS="$TAB" read -r _t _u _g _c; do
  _c="cd $W && $(printf '%s' "$_c" | sed "s#{cfg}#$CLAUDE_CONFIG_DIR#g")"
  if jq -cn --arg c "$_c" --arg d "$W" '{tool_name:"Bash",tool_input:{command:$c},cwd:$d}' | sh "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" >/dev/null 2>&1; then
    t_eq "the text says it of: $_t" yes "$(cat "$@" | sed 's/\\`/`/g' | awk -v t="$_t" 'index($0, t) { print; if (!/^\|/ && (getline) > 0) print }' | grep -qE 'alone|as the whole command|no `sh` prefix|a Bash call of its own' && echo yes || echo no)"
  else t_pass; fi
done < "$W/alone"

t_section "the permission rules of the install agree with the register"
jq -r '.permissions | (.ask[]? | "ask\t" + .), (.deny[]? | "deny\t" + .)' "$CLAUDE_CONFIG_DIR/settings.json" \
  | awk -F'\t' '$2 ~ /^Bash\(.*\)$/ { print $1 "\t" substr($2, 6, length($2) - 6) }' > "$W/rules"
t_eq "the install has rules to hold against" yes "$([ "$(grep -c '^ask' "$W/rules")" -gt 20 ] && [ "$(grep -c '^deny' "$W/rules")" -gt 20 ] && echo yes || echo no)"
held() { # <command> → the first permission rule that matches it, as Claude Code reads one: `*` is any run, and a last ` *` also matches the bare prefix
  while IFS="$TAB" read -r _k _p; do
    # shellcheck disable=SC2254 # the rule is a pattern
    case "$1" in $_p) echo "$_k $_p"; return 0 ;; esac
    case "$_p" in *' *') [ "$1" != "${_p% \*}" ] || { echo "$_k $_p"; return 0; } ;; esac
  done < "$W/rules"; }
while IFS="$TAB" read -r _t _u _g _c; do
  [ "$_u" != named ] || continue
  _c="$(printf '%s' "$_c" | sed "s#{cfg}#$CLAUDE_CONFIG_DIR#g")"; _h="$(held "$_c")"
  case "$_g" in
    -) t_eq "no permission rule stops: $_c" "" "$_h" ;;
    ask) t_has "a permission rule asks before: $_c" "$_h" "ask " ;;
    cloud) t_has "the cloud guard keeps for the operator: $_c" "$(jq -cn --arg c "$_c" '{tool_name:"Bash",tool_input:{command:$c}}' \
      | CLAUDE_CONFIG_DIR="$CLAUDE_CONFIG_DIR" sh "$T_ROOT/bin/admission-cloud.sh" 2>&1)" '"permissionDecision":' ;;
  esac
done < "$W/rows"
t_done
