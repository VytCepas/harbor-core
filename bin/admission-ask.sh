#!/usr/bin/env sh
[ "${HARBOR_ADMISSION_DISABLE:-0}" = "1" ] && exit 0
# guard-ask (harbor#1545) - PreToolUse: a call matching a `permissions.ask` rule gets a PreToolUse `ask` (the operator's dialog), and in auto
# mode a `deny` (below). Claude Code was measured running ask-matched calls with no prompt in auto mode, a Bash apply flag and an MCP click alike (2026-11-16).
# settings.json stays the one list: this guard keeps no copy and reads the same files Claude Code does (config dir, plus the session cwd's .claude).
# Matching: a bare `Bash` entry matches every shell call; `Bash(<glob>)` is matched against each command segment split on ; && || | and
# newlines (`*` is any run; a trailing ` *` or legacy `:*` also matches the bare prefix, unless an exact allow rule names it: D-97); a bare entry against the tool name, `mcp__<server>`
# covering that server's tools; `Edit(//path)` and `Edit(~/path)` against the file an Edit, Write, MultiEdit or NotebookEdit reaches (D-98, below).
# A match that is only text, in a quoted heredoc body or an echo or printf argument, is let go when nothing in the call could run text (ask_programs).
# NOT COVERED: an `Edit(...)` rule with another anchor, a parenthesised rule for another tool (`WebFetch(...)`), managed settings, and a command reworded past a literal prefix (env prefix, wrapper, subshell, `&`, quoting, extra spaces): harbor#1551.
# Where no human can answer, an ask auto-approves, so it is escalated to deny (floor_no_human), as guard-destroy does. On a member box the
# dispatcher decides (floor_member_stop).
# AUTO MODE DENIES (harbor#1545, operator 2026-11-17): measured after deploy, a hook `ask` in auto mode goes to the classifier, not the
# operator, so both probes ran unasked. A deny is the one verdict auto mode honours; the operator runs the call with `!`, which no hook sees.
# STANDALONE and fail-OPEN like guard-destroy: a fault exits 0 with no output. A file edit is the exception once its rule matched: a fault then refuses.
set -u
trap 'exit 0' EXIT
case "$0" in */*) DIR="${0%/*}" ;; *) DIR=. ;; esac
DIR="$(CDPATH= cd -- "${DIR:-/}" && pwd)" || exit 0
. "$DIR/library-admission.sh" || exit 0

floor_read_stdin || exit 0
# A path in every reading a tool may give it. The blank and zero-width characters at its ends are kept by one tool and trimmed by the next, so
# `readings` is each way to drop up to 4 at either end, all dropped first. By code point: \s and [:cntrl:] differ between jq builds.
# collapse: dots as text. Not floor_collapse_dots, which reads command text and stops at a `:` or a space.
# shellcheck disable=SC2016 # $names: jq's own
ASK_PATHS='def isctl: . < 32 or (. >= 127 and . < 160);
  def ctl: any(explode[]; isctl);
  def line: [tostring | explode[] | if isctl then 63 else . end] | implode;
  def blank: . <= 32 or (. >= 127 and . <= 160) or . == 173 or . == 1564 or . == 5760 or . == 6158 or (. >= 8192 and . <= 8207)
    or (. >= 8232 and . <= 8239) or (. >= 8287 and . <= 8303) or . == 12288 or . == 65279;
  def ends: (explode) as $e | ($e | length) as $l | [range($l) | select($e[.] | blank | not)] | if length == 0 then [$l, 0] else [.[0], ($l - 1 - .[-1])] end;
  def readings: (.) as $p | (length) as $l | (ends) as $t | if $t == [0, 0] then [$p] else
      reduce ($p[$t[0]:($l - $t[1])], (range(([$t[0], 4] | min) + 1) as $i | range(([$t[1], 4] | min) + 1) as $j | $p[$i:($l - $j)])) as $x
        ([]; if $x == "" or any(.[]; . == $x) then . else . + [$x] end) end;
  def toolong: ends | any(.[]; . > 4);
  def absolute($home; $cwd): if startswith("/") then . elif . == "~" or startswith("~/") then $home + .[1:] else $cwd + "/" + . end;
  def collapse: "/" + (reduce (split("/")[]) as $c ([]; if $c == "" or $c == "." then . elif $c == ".." then .[:-1] else . + [$c] end) | join("/"));'
# One jq for a file edit's fields, since this runs on every edit; then two lines per reading, as given and collapsed. CTL: a control character,
# or more blanks than are tried, which no rule can be checked against.
# shellcheck disable=SC2016 # $names: jq's own
ASK_FIELDS="$ASK_PATHS"' (.tool_name // empty) as $t | if ($t | IN("Edit", "Write", "MultiEdit", "NotebookEdit")) then
    (.cwd | if type == "string" and . != "" then . else $pwd end) as $cwd
    | (if $t == "NotebookEdit" then .tool_input.notebook_path // .tool_input.file_path else .tool_input.file_path end | strings | select(. != "")) as $p
    | ([$p | readings[] | absolute($home; $cwd)]) as $a
    | "file", $t, (.permission_mode // "" | line), ($cwd | line), (if ($p | toolong) or any($a[]; ctl) then "CTL" else "ok" end), ($a[] | line, (collapse | line))
  else $t end'
TOOL="$(printf '%s' "$FLOOR_IN" | "$FLOOR_JQ" -r --arg home "${HOME:-}" --arg pwd "$PWD" "$ASK_FIELDS" 2>/dev/null || true)"
[ -n "$TOOL" ] || exit 0
NL='
'
FILE=""; HIT=""; FIXED=""; METERED=""
next_field() { NF="${REST%%"$NL"*}"; REST="${REST#*"$NL"}"; }
# ask_real <absolute path> - sets REAL to the file it reaches: links followed from the deepest folder that exists, so a path through a link to a
# folder not made yet is still seen. /bin/pwd for a non-ASCII name: it prints the name on disk, and APFS opens `workflows` for a long-s spelling.
ask_real() {
  _ac="$1"; _as=""
  while _ap="${_ac%/*}"; [ -n "$_ap" ] && [ ! -d "$_ap" ]; do _as="/${_ac##*/}$_as"; _ac="$_ap"; done
  if [ -L "$_ac" ]; then REAL="$(floor_norm_path "$_ac")"
  else REAL="$(CDPATH= cd -P -- "${_ap:-/}" 2>/dev/null && pwd -P)" || REAL="$_ap"; REAL="${REAL%/}/${_ac##*/}"; fi
  case "$REAL" in *[![:print:]]*)   # bytes: the library sets LC_ALL=C
    _ap="$(CDPATH= cd -P -- "${REAL%/*}/" 2>/dev/null && /bin/pwd -P)" && REAL="${_ap%/}/${REAL##*/}" ;;
  esac
  [ ! -L "$REAL" ] || SURE=CTL   # more links than the helper follows: where it leads is unknown
  REAL="$REAL$_as"
}
wf_path() { case "$1" in */.[Gg][Ii][Tt][Hh][Uu][Bb]/[Ww][Oo][Rr][Kk][Ff][Ll][Oo][Ww][Ss]/*) return 0 ;; esac; return 1; }
# gitignore as Claude Code reads it: `*` and `?` stay inside a folder, `**/` is any depth, `/**` everything inside, and a rule naming a folder
# covers what is in it. Letter case is folded, as guard-selfedit folds it. hit(base; pattern): some spelling of the file is under base and matches.
# An `as` never follows an `or` or a `+` unbracketed here: jq 1.8 groups that the other way from 1.7.
# shellcheck disable=SC2016 # $names: jq's own
ASK_GLOB='def seg: [match("\\*+|\\?|\\[[!^]?[a-z0-9._-]+\\]|\\\\.|."; "g").string
      | if startswith("*") then "[^/]*" elif . == "?" then "[^/]" elif startswith("[") and length > 2 then sub("^\\[[!^]"; "[^/")
        else (if length == 2 then .[1:] else . end | if test("^[ -~]$") and (test("^[a-z0-9]$") | not) then "\\" + . else . end) end] | join("");
  def re: split("/") as $s | ($s | length - 1) as $n | "^" + ([range($n + 1) as $i | $s[$i]
      | if . == "**" then (if $i == $n then ".+" else "(?:.*/)?" end) else seg + (if $i == $n then "" else "/" end) end] | join("")) + "(?:/.*)?\\z";
  def hit($b; $p): (($b | ascii_downcase) + "/") as $lb | ($p | ascii_downcase | sub("^/+"; "") | sub("/+$"; "/**") | re) as $r
    | $sure != "ok" or any($paths | split("\n")[] | select(. != ""); ascii_downcase | startswith($lb) and (.[($lb | length):] | try test($r) catch false));'
ask_file_jq() { # <jq options and files> - the matcher over every spelling in PATHS
  "$FLOOR_JQ" -r --arg tool "$TOOL" --arg home "${HOME:-}" --arg sure "$SURE" --arg paths "$PATHS" "$@" 2>/dev/null
}
# H: the rule matches. L: it does not, but starts with named folders, which may be links (`//etc/**` is /private/etc), so they are tried below.
# shellcheck disable=SC2016 # $names: jq's own
ASK_RULES="$ASK_GLOB"' (.permissions? | .ask?)[]? | strings | . as $rule | if . == $tool or . == "Edit(*)" or . == "Edit(**)" then "H\t" + .
  elif (startswith("Edit(//") or startswith("Edit(~/")) and endswith(")") then (if startswith("Edit(~") then $home else "" end) as $b | (.[7:-1] | sub("^/+"; "")) as $p
    | if hit($b; $p) then "H\t" + $rule
      else ($p | split("/")) as $s | ([range($s | length) | select($s[.] | test("[*?\\[\\\\]"))][0] // ($s | length - 1)) as $n
        | ($b + ([$s[:$n][] | "/" + .] | join(""))) as $d | if $d == "" then empty else "L\t\($d)\t\($s[$n:] | join("/"))\t\($rule)" end end
  else empty end'
if [ "${TOOL%%"$NL"*}" = file ]; then
  REST="$TOOL$NL"; next_field; next_field; TOOL="$NF"; next_field; MODE="$NF"; next_field; CWD="$NF"; next_field; SURE="$NF"
  # Every reading is checked, and two that reach different files take no yes. `link/..` is the link's own folder to Claude Code and the
  # target's parent to the disk, so a path with dots is read both ways.
  PATHS=""
  while [ -n "$REST" ]; do
    next_field; RAW="$NF"; next_field
    ask_real "$NF"; PATHS="$PATHS$NF$NL$REAL$NL"; [ -n "$FILE" ] || FILE="$REAL"
    [ "$REAL" = "$FILE" ] || FIXED="a blank character at its ends may be kept or dropped"
    case "$RAW/" in */../*) ask_real "$RAW"; PATHS="$PATHS$REAL$NL"; [ "$REAL" = "$FILE" ] || FIXED="it goes through .. and a link" ;; esac
  done
  case "$SURE:$FILE" in ok:*'`'*) FIXED="its name holds a backtick" ;; ok:*) ;; *) FIXED="where it leads cannot be checked" ;; esac
  _ifs="$IFS"; IFS="$NL"; set -f
  # shellcheck disable=SC2046 # one settings file per line
  set -- $(floor_switch_settings_files "$CWD"); IFS="$_ifs"; set +f
  for _f in "$@"; do shift; [ ! -f "$_f" ] || set -- "$@" "$_f"; done
  [ $# -gt 0 ] || exit 0
  # A file jq cannot parse ends the run, so then each is read by itself: one broken project file hides no other rule. Parsed alone to tell a
  # broken file (B) from a failing matcher (M), so that the refusal names the true cause: jq 1.7 exits 5 for both.
  RULES="$(ask_file_jq "$ASK_RULES" "$@")" || RULES="$(for _f in "$@"; do
    ask_file_jq "$ASK_RULES" "$_f" && continue
    if "$FLOOR_JQ" empty "$_f" >/dev/null 2>&1; then printf 'M\t%s\n' "$_f"; else printf 'B\t%s\n' "$_f"; fi
  done)"
  [ -n "$RULES" ] || exit 0
  REST="$RULES$NL"; TAB="$(printf '\t')"
  SAY=""
  while [ -z "$HIT" ] && [ -n "$REST" ]; do
    next_field
    case "$NF" in
      H*) HIT="${NF#*"$TAB"}" ;;
      B*) SAY="${NF#*"$TAB"} cannot be read as JSON, so its ask rules are unknown and a workflow file is held until it is repaired" ;;
      M*) SAY="the ask rules of ${NF#*"$TAB"} could not be compared with this path (jq failed on them), so a workflow file is held" ;;
      L*) _r="${NF#*"$TAB"}"; _d="${_r%%"$TAB"*}"; _r="${_r#*"$TAB"}"
          _b="$(CDPATH= cd -P -- "$_d" 2>/dev/null && pwd -P)" || continue
          [ "$_b" != "$_d" ] || continue
          # shellcheck disable=SC2016 # $names: jq's own
          [ "$(ask_file_jq -n --arg b "${_b%/}" --arg p "${_r%%"$TAB"*}" "$ASK_GLOB"' hit($b; $p)')" != true ] || HIT="${_r#*"$TAB"}" ;;
    esac
  done
  if [ -n "$HIT" ]; then SAY="ask rule \`$HIT\` matched"
  elif [ -n "$SAY" ]; then
    # Some rules could not be read. Every other edit passes, the one that repairs the file included; a workflow file is held as if its rule
    # were there. Plain case patterns, since neither the rule nor the matcher can be relied on here.
    REST="$PATHS"
    while [ "$SURE" = ok ]; do
      [ -n "$REST" ] || exit 0
      next_field; ! wf_path "$NF" || break
    done
  else exit 0; fi
  # From here a fault refuses (D-98): silence would hand a held edit to auto mode.
  trap 'printf "%s\n" "guard-ask: $SAY, and the check could not finish, so the edit is refused (harbor/D-98)." >&2; exit 2' EXIT
fi
# shellcheck disable=SC2034 # FLOOR_TOOL: read by library-admission.sh
FLOOR_TOOL="$TOOL"
CMD=""
if floor_shell_tool "$TOOL"; then
  CMD="$(floor_field '.tool_input.command')"
  [ -n "$CMD" ] || exit 0
fi

if [ -z "$FILE" ]; then   # the shell and tool-name rules, down to the matching fi
RULES="$(floor_switch_settings_files "$(floor_field '.cwd')" | while IFS= read -r _f; do
  if [ -f "$_f" ]; then "$FLOOR_JQ" -r '.permissions.ask[]? | strings' "$_f" 2>/dev/null || :; fi
done)" || exit 0
# D-97: an exact allow rule (`Bash(npm install)`, no `*`) names one whole command, and an ask that reaches that command only
# through the bare-prefix reading of its trailing ` *` yields to it: the lockfile install runs, `npm install <pkg>` still asks.
EXACT="$(floor_switch_settings_files "$(floor_field '.cwd')" | while IFS= read -r _f; do
  if [ -f "$_f" ]; then "$FLOOR_JQ" -r '.permissions.allow[]? | strings | select(test("^Bash\\([^*]+\\)$")) | .[5:-1]' "$_f" 2>/dev/null || :; fi
done)" || EXACT=""
# Metered network (status.network, operator request 2026-11-19): bin/status-network.sh writes these rules while on mobile data and
# removes them off it. Older than 5 min means its tick stopped, and a stale switch is not trusted, so they are ignored (fail-open).
_mr="${HARBOR_STATUS_DIR:-${HOME:-/nonexistent}/.local/state/harbor}/net/ask-rules"
if [ -f "$_mr" ] && [ -n "$(find "$_mr" -mmin -5 2>/dev/null)" ]; then
  METERED="$("$FLOOR_GREP" '^Bash(' "$_mr" 2>/dev/null)" || METERED=""
  [ -z "$METERED" ] || RULES="$RULES${RULES:+
}$METERED"
fi
[ -n "$RULES" ] || exit 0

# ask_programs - the program names this call runs, one per line, only when every one of them is on the list below: they store or print text and
# run none of it, so an ask pattern inside a quoted heredoc body or an echoed string is text. A proof, as floor_mention_only is: a shell, an
# interpreter, a path, a wrapper, a program off the list, or a form floor_mention_view does not model exits 1, and the ask stands.
ask_programs() {
  [ "${#CMD}" -le "$FLOOR_MAX_NORM" ] || return 1
  _av="$(floor_mention_view "$CMD")" || return 1
  floor_seg_load "$_av"
  [ -n "${FLOOR_SEGS:-}" ] || return 1
  printf '%s\n' "$FLOOR_SEGS" | awk '
    /^SEG[EI]:/ { exit 1 }
    # printf -v: zsh runs a substitution in its subscript, so its first argument is no option, variable or file pattern
    /^SEGA:/ { s = substr($0, 6); q = index(s, ":"); i = substr(s, 1, q - 1) + 0; if (!(i in f)) { f[i] = 1; if (substr(s, q + 1) ~ /^[-*?{[]|[$]/) v[i] = 1 } }
    /^SEG[WC]:/ { t = substr($0, 4, 1); s = substr($0, 6); q = index(s, ":"); i = substr(s, 1, q - 1) + 0; if (i > M) M = i
      if (t == "W") W[i] = substr(s, q + 1); else C[i] = substr(s, q + 1) }
    END { for (i = 1; i <= M; i++) { if (!(i in W) && !(i in C)) continue
        if (C[i] == "" && W[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/ && W[i] !~ /^(PATH|IFS|ENV|BASH_ENV|ZDOTDIR|SHELLOPTS|LD_[A-Z_]*|DYLD_[A-Z_]*)=/) continue
        if ((C[i] == "printf" && (i in v)) || W[i] != C[i] || C[i] != "mktemp" && C[i] !~ /^(echo|printf|cat|tee|mkdir|cd|pwd|ls|wc|head|tail|grep|diff|cmp|stat|date|cp|mv|rm|touch|chmod|true|false|:)$/) exit 1
        print C[i] } }' 2>/dev/null
}
ask_match() { # [programs] - the first ask rule the command or tool name matches; with programs, only a rule that could name one of them counts
  printf '%s\n' "$RULES" | ASK_TOOL="$TOOL" ASK_CMD="$CMD" ASK_EXACT="$EXACT" ASK_METERED="$METERED" ASK_PROGRAMS="${1:-}" awk '
function gmatch(s, p,   n, parts, i, pos, k, last, rest) {
  n = split(p, parts, "*")
  if (n == 1) return s == p
  if (substr(s, 1, length(parts[1])) != parts[1]) return 0
  pos = length(parts[1]) + 1
  for (i = 2; i < n; i++) {
    if (parts[i] == "") continue
    k = index(substr(s, pos), parts[i]); if (!k) return 0
    pos += k - 1 + length(parts[i])
  }
  last = parts[n]; rest = length(s) - pos + 1
  if (last == "") return 1
  return rest >= length(last) && substr(s, length(s) - length(last) + 1) == last
}
function bashmatch(s, p,   bare) { # 1: a glob match, 2: only the bare prefix of a trailing ` *`, 0: none
  if (p ~ /:\*$/) p = substr(p, 1, length(p) - 2) " *"
  if (gmatch(s, p)) return 1
  if (p ~ / \*$/) { bare = substr(p, 1, length(p) - 2); return (s == bare) ? 2 : 0 }
  return 0
}
function runs(p,   w) { # 0 iff the rule names a program outright and this call does not run it
  w = p; sub(/[ \t].*/, "", w); sub(/:\*$/, "", w)
  if (w == "" || w ~ /\*/) return 1
  sub(/.*\//, "", w); return (w in prog)
}
BEGIN {
  np = split(ENVIRON["ASK_PROGRAMS"], pr, "\n"); for (i = 1; i <= np; i++) if (pr[i] != "") prog[pr[i]] = 1
  tool = ENVIRON["ASK_TOOL"]; cmd = ENVIRON["ASK_CMD"]; shell = (tool == "Bash" || tool == "Monitor")
  ne = split(ENVIRON["ASK_EXACT"], ex, "\n"); for (i = 1; i <= ne; i++) if (ex[i] != "") exact[ex[i]] = 1
  nm = split(ENVIRON["ASK_METERED"], me, "\n"); for (i = 1; i <= nm; i++) if (me[i] != "") metered[me[i]] = 1
  if (shell) {
    gsub(/&&|\|\||[;|\n]/, "\001", cmd)
    nseg = split(cmd, seg, "\001")
    for (i = 1; i <= nseg; i++) { sub(/^[ \t]+/, "", seg[i]); sub(/[ \t]+$/, "", seg[i]) }
  }
}
{
  r = $0
  if (shell) {
    if (r == "Bash" || r == tool) { print r; exit }
    if (r !~ /^Bash\(.*\)$/) next
    p = substr(r, 6, length(r) - 6)
    if (np && !runs(p)) next
    for (i = 1; i <= nseg; i++) {
      if (seg[i] == "") continue
      m = bashmatch(seg[i], p)
      if (m == 1 || (m == 2 && ((r in metered) || !(seg[i] in exact)))) { print r; exit }
    }
  } else if (r !~ /\(/) {
    if (tool == r || index(tool, r "__") == 1 || (r ~ /\*/ && gmatch(tool, r))) { print r; exit }
  }
}'
}
HIT="$(ask_match)" || exit 0
[ -n "$HIT" ] || exit 0
case "$CMD" in *'<<'*|*echo*|*printf*)   # the split above does not know quotes: judge a hit again by the programs the call runs (harbor#1851)
  if _ap="$(ask_programs)" && [ -n "$_ap" ] && _ah="$(ask_match "$_ap")"; then HIT="$_ah"; fi
  [ -n "$HIT" ] || exit 0 ;;
esac
fi

# shellcheck disable=SC2034 # FLOOR_OBS_SUBJECT: read by library-admission.sh
FLOOR_OBS_SUBJECT="${CMD:-${FILE:-$TOOL}}"
SHAPE=ask-rule.argv; [ -z "$FILE" ] || SHAPE=ask-rule.path
# harbor#1278: on a member box the dispatcher decides. The fail-open trap is lifted so floor_member_stop's own refusal (exit 2) stands.
if floor_member_mode; then trap - EXIT; floor_member_stop ask "$SHAPE"; exit 0; fi
# THE OPERATOR'S YES IN AUTO MODE (operator 2026-11-20): pasting a `!` command for every live click was the cost of the deny (52 confirm_click
# denials 11-17..11-20). An AskUserQuestion answer is written by Claude Code from the operator's own pick, never by the model, so a
# yes to a question that quotes this exact call lets it through ONCE: any later completed run of the same call spends it, a later answer about
# it that is no yes ends it, and it lapses after 30 min. What counts as a yes is FLOOR_JQ_YES (library-admission.sh), the one reading.
# A command must stand between backticks, exactly; any other tool needs its name and each value it is given, whole. confirm_click must quote
# its ref and the label from the server's own refusal of that ref, so the operator sees what the button is; the yes ends if the ref comes to
# name another button. Any fault reads as no yes, so the deny stands. Since D-97 (2026-12-07) this covers gate-approve.sh too: a protected
# merge or deploy is one Yes/No question in auto mode.
# A FILE (D-98, operator 2026-12-08): the question quotes the full path in backticks, so a longer or shorter path is another file, and the yes
# holds for every edit of that file for 30 min, since one CI change is often ten edits. The last answer about the file counts: a no ends a yes.
# A yes opens only the exact real path. A no closes it by any name: another letter case, a link, a path relative to the session (ask_refused).
ask_refused() { # REST: each path named in a no since the yes, Q in backticks, W any other word, X unreadable - 0 iff one may be FILE
  _af="$(printf '%s' "$FILE" | tr '[:upper:]' '[:lower:]')"
  while [ -n "$REST" ]; do
    next_field; _an="${NF#?}"
    case "$NF" in X*) return 0 ;; [QW]/*) ;; *) continue ;; esac
    SURE=ok; ask_real "$_an"; [ "$SURE" = ok ] || return 0
    _ar="$(printf '%s' "$REAL" | tr '[:upper:]' '[:lower:]')"
    [ "$_ar" != "$_af" ] || return 0
    if [ -e "$_an" ]; then   # the disk's own answer, for a case tr does not fold
      [ ! -e "$FILE" ] || [ "$(ls -diL -- "$_an" "$FILE" 2>/dev/null | awk 'NR == 1 { i = $1 } NR == 2 { print (i == $1) }')" != 1 ] || return 0
    else   # gone: it may have been a link to FILE, unless it is plainly another workflow file or another kind of file
      case "$NF" in Q*) [ "${_ar##*.}" != "${_af##*.}" ] || { [ -d "${_an%/*}" ] && wf_path "$REAL"; } || return 0 ;; esac
    fi
  done
  return 1
}
ask_approved() {
  # A subagent's calls land in its own transcript, so the reader below never sees one spent: a consent's yes is the main session's alone.
  [ "$TOOL" != mcp__harbor_chrome__confirm_consent ] || [ -z "$(floor_field '.agent_id')" ] || return 1
  _tp="$(floor_field '.transcript_path')"
  [ -n "$_tp" ] && [ -f "$_tp" ] || return 1
  if [ -n "$FILE" ]; then [ -z "$FIXED" ] || return 1; _call="$("$FLOOR_JQ" -cn --arg t "$TOOL" --arg f "$FILE" '{kind:"file",tool:$t,text:("`" + $f + "`")}')"
  elif [ -n "$CMD" ]; then _call="$("$FLOOR_JQ" -cn --arg t "$TOOL" --arg c "$CMD" '{kind:"cmd",tool:$t,text:$c}')"
  else _call="$(printf '%s' "$FLOOR_IN" | "$FLOOR_JQ" -c --arg t "$TOOL" '(.tool_input.args // []) as $a | (.tool_input // {}) as $in
      | if $t == "mcp__harbor_chrome__confirm_click" then {kind:"click",tool:$t,lane:(.tool_input.lane // "" | tostring),ref:([$a[] | select(startswith("-") | not)][0] // "" | if test("^(e[0-9]+|f[0-9]+e[0-9]+)$") then . else "" end)}
        else {kind:"tool",tool:$t,input:$in} end')"; fi
  [ -n "$_call" ] || return 1
  _ok="$("$FLOOR_JQ" -nRr --argjson call "$_call" --arg home "${HOME:-}" --arg cwd "${CWD:-}" "$FLOOR_JQ_YES$ASK_PATHS"'
    def same($u): if $call.kind == "file" then false elif $call.kind == "cmd" then ($u.name | IN("Bash", "Monitor")) and ($u.input.command // "" | words) == ($call.text | words)
      elif $call.kind == "click" then $u.name == $call.tool and any($u.input.args[]?; . == $call.ref)
      else $u.name == $call.tool and ($u.input // {}) == $call.input end;
    def lanekey($l; $ref): ($l // "" | tostring) + ":" + $ref;
    # another tool, quoted as `<tool> <its whole input as JSON>`; the letters are compared too, since a key given twice reads as its last value
    def letters: gsub("\\s"; "") | explode | sort;
    def thecall: startswith($call.tool + " ") and (.[($call.tool | length) + 1:] as $t | ($t | try fromjson catch null) == $call.input
      and ($t | letters) == ($call.input | tojson | gsub("`"; "\\u0060") | letters));
    # a click, quoted as `<ref>` or `lane <x> <ref>`
    def theclick: (if $call.lane == "" then "" else "lane " + $call.lane + " " end) + $call.ref;
    # the question names the call in any words: enough for a no to end a yes, never enough for a yes
    def mentions($q; $labels): if $call.kind == "tool" then $q | contains($call.tool)
      elif $call.kind == "click" then $call.ref != "" and ($q | test("(^|[^A-Za-z0-9])" + $call.ref + "([^A-Za-z0-9]|$)"))
      elif $call.kind == "cmd" then prose($q; $call.text) else false end;
    def quoted($q; $labels): ($q | norm) as $qq |
      if $call.kind == "file" then $q | contains($call.text)
      elif $call.kind == "cmd" then ($call.text | bare) as $c | any($q | spans[]; . == $c)
      elif $call.kind == "click" then $call.ref != "" and any($q | spans[]; . == theclick)
        and (($labels[lanekey($call.lane; $call.ref)] // "") as $l | $l != "" and ($qq | contains($l | norm)))
        and ($call.lane != "" or (($labels[lanekey(""; $call.ref)] // "" | norm) as $l | $qq | split($l) | join(" ") | test("(^|[^a-z])lanes?([^a-z]|$)"; "i") | not))
      else any($q | spans[]; thecall) end;
    def named($tag): (.) as $s | readings[] | absolute($home; $cwd) | if ctl or ($s | toolong) then (if $tag == "Q" then "X" else empty end)
      else ($tag + collapse), (if test("/\\.\\.(/|$)") then $tag + . else empty end) end;
    def refs: (split("`")[] | select(. != "") | (if (readings[0] // "") | startswith("/") or startswith("~/") then "Q" else "W" end) as $tag | named($tag)),
      (splits("[\\s`\"\u0027]+") | sub("^[(\\[{<]+"; "") | sub("[?.,;:!)\\]}>]+$"; "") | select(startswith("/") or startswith("~/")) | named("W"));
    reduce (inputs | fromjson? // empty | objects) as $r ({uses: {}, labels: {}, ok: false, nos: []};
      if $r.type == "assistant" then
        reduce ($r.message.content[]? | objects | select(.type == "tool_use")) as $u (.; .uses[$u.id] = {name: $u.name, input: $u.input})
      elif $r.type == "user" and $r.isSidechain != true then
        reduce ($r.message.content[]? | objects | select(.type == "tool_result")) as $t (.;
          .uses[$t.tool_use_id // ""] as $u
          | if $u == null then .
            elif $u.name == "AskUserQuestion" then
              reduce (($r.toolUseResult.answers? // {}) | objects | keys_unsorted[]) as $q (.;
                yes($r.toolUseResult; $q) as $yes
                | if quoted($q; .labels) then (if $yes and fresh($r.timestamp) then .ok = true | .nos = [] else .ok = false end)
                  elif ($yes | not) and mentions($q; .labels) then .ok = false
                  elif $call.kind != "file" or $yes then .
                  elif $q | ascii_downcase | contains($call.text | ascii_downcase) then .ok = false
                  else .nos += [$q] end)
            elif same($u) then .ok = false
            elif ($u.name | test("^mcp__harbor_chrome__(click|steps)$")) then
              reduce (($t | .content | if type == "array" then map(.text? // "") | join("\n") else tostring end)
                | scan("destructive click refused: \u0027(.+?)\u0027 \\(([a-z0-9]+)\\)")) as $m (.;
                  lanekey($u.input.lane; $m[1]) as $k | (if $call.kind == "click" and $k == lanekey($call.lane; $call.ref) and .labels[$k] != $m[0] then .ok = false else . end) | .labels[$k] = $m[0])
            else . end)
      else . end)
    | .ok, (if .ok and $call.kind == "file" then ([.nos[] | refs] | unique | if length > 200 then "X" else .[] end) else empty end)' "$_tp" 2>/dev/null)" || return 1
  [ "${_ok%%"$NL"*}" = true ] || return 1
  [ -n "$FILE" ] || return 0
  REST="$_ok$NL"; next_field
  ! ask_refused
}
DECISION=ask; WHY="so it waits for your yes"
if floor_no_human; then DECISION=deny; WHY="and no human can answer an ask here, so it is denied: do not reroute it, put the exact call in your report and stop"
elif [ -n "$FILE" ] && [ "$MODE" = auto ]; then
  if ask_approved; then DECISION=allow; WHY="and the operator answered yes to a question quoting this file, so edits to it run for 30 min after that answer"
  elif [ -n "$FIXED" ]; then DECISION=deny; WHY="and this path takes no yes ($FIXED), so it is denied. Name the file by its plain full path, with no link and no .."
  else
    DECISION=deny; WHY="and in auto mode an ask reaches the classifier, not the operator, so it is denied. Ask the operator with AskUserQuestion, the file's full path in backticks, exactly: Allow edits to \`$FILE\` for 30 minutes? A plain \"Yes\", or the option \"Yes, allow it\", lets every edit of that one file through for 30 min; another file needs its own path in a question"
  fi
elif [ -z "$FILE" ] && [ "$(floor_field '.permission_mode')" = auto ]; then
  # D-97: the merge/deploy approval gate takes the same quoted yes (docs/design/approval-gate.md); gate_trust still needs its rule.
  if ask_approved; then DECISION=allow; WHY="and the operator answered yes to a question quoting this exact call, so it runs once"
  else
    _quote="its name and its whole input as JSON, between backticks,"
    if [ -z "$CMD" ]; then _qj="$(printf '%s' "$FLOOR_IN" | "$FLOOR_JQ" -r --arg t "$TOOL" '(.tool_input // {}) | $t + " " + (tojson | gsub("`"; "\\u0060"))' 2>/dev/null)" || _qj=''
      [ -z "$_qj" ] || [ "${#_qj}" -gt 1500 ] || _quote="exactly \`$_qj\`"; fi
    [ -z "$CMD" ] || _quote="exactly the whole command between backticks"
    case "$CMD" in *'`'*) _quote="$_quote (this one holds a backtick, which no quote can carry: write it with \$( ) first)" ;; esac
    [ "$TOOL" != mcp__harbor_chrome__confirm_click ] || _quote="\`$(printf '%s' "$FLOOR_IN" | "$FLOOR_JQ" -r '(.tool_input.lane // "" | tostring) as $l | (if $l == "" then "" else "lane " + $l + " " end) + ([.tool_input.args[]? | tostring | select(test("^(e[0-9]+|f[0-9]+e[0-9]+)$"))][0] // "<ref>")' 2>/dev/null)\` and the label from the click's refusal"
    DECISION=deny; WHY="and in auto mode an ask reaches the classifier, not the operator, so it is denied. Ask the operator with AskUserQuestion, quoting $_quote in the question; a plain \"Yes\", or the option \"Yes, run it once\", lets the next identical call through once (30 min). Or they run it as \`! <command>\` at their prompt"
    [ "$TOOL" != mcp__harbor_chrome__confirm_consent ] || [ -z "$(floor_field '.agent_id')" ] || WHY="and a subagent's consent click takes no yes (harbor#1910), so it is denied: report the exact call to the main session, which asks and makes it"
  fi
fi
WHAT="this changes a live system"; REF="harbor#1545"
if [ -n "$FILE" ]; then WHAT="the operator approves agent edits of this file"; REF="harbor/D-98"; else SAY="ask rule \`$HIT\` matched"; fi
if [ -n "$METERED" ] && printf '%s\n' "$METERED" | "$FLOOR_GREP" -qxF "$HIT"; then
  WHAT="the network is metered (mobile data) and this downloads in bulk"; REF="status.network"
fi
OUT="$("$FLOOR_JQ" -cn --arg d "$DECISION" --arg r "$SAY: $WHAT, $WHY ($REF)." \
  '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}')" && [ -n "$OUT" ] && printf '%s\n' "$OUT" || exit 0
trap 'exit 0' EXIT   # the verdict is out
{ floor_log_decision ask "$DECISION" "$SHAPE" 2>/dev/null || :; } 2>/dev/null || :
exit 0
