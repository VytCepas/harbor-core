#!/usr/bin/env sh
# 97-agent-model-required (harbor#843): deny an Agent call, or an agent() call in a Workflow script
# (harbor#1792, the branch below), that leaves its model tier to inheritance.
#
# AN AGENT CALL IS DENIED ONLY WHEN ALL THREE HOLD. Measured over the 14 days to 2026-09-30, 73 of
# 417 Agent calls were forks. A rule of "no model means deny" would have blocked
# every one of them wrongly (§2.11):
#   1. tool_input.model is absent or empty;
#   2. subagent_type is not `fork`, which always runs on the parent's model;
#   3. no definition of subagent_type declares a `model:` other than `inherit`.
#      It looks in <config>/agents and the project's .claude/agents, matching the
#      filename or the `name:` field. For `plugin:name` it looks in any installed
#      copy under <config>/plugins. If ANY copy pins a model, the call passes,
#      because the cache holds several versions and which one is live is not
#      visible from here. `pr-review-toolkit:code-reviewer` is `model: opus`.
# Built-in types (general-purpose, Explore, Plan) have no file to read, so they
# stay in scope. Explore and Plan are `inherit` in CLI 2.1.285.
#
# FAIL-OPEN, like every run: script in this engine. No jq, an empty or malformed
# payload, or a tool_input that is not an object prints nothing and exits 0.
set -eu
command -v jq >/dev/null 2>&1 || exit 0
P="$(cat)"
[ -n "$P" ] || exit 0
US="$(printf '\037')"
TABLE='haiku + effort medium: search, inventory, CI and log triage, polling, scans, one review lens. haiku + effort high: a scoped code change a test or script checks: fixes with tests, debugging, small features, refactors, doc updates. sonnet: after haiku fails a gate or refuses once, work nothing can check mechanically, multi-file or cross-repo changes, merge conflicts. opus: coordination, design, guard work, security review, final verification, or anything sonnet failed. Full rules: ~/.claude/skills/agent-routing/SKILL.md.'

# THE WORKFLOW TOOL (2026-12-13): its script's agent() calls launch agents the Agent hook never sees, and a
# session that had been denied here earlier ran a whole workflow on one inherited-by-habit tier. Each agent()
# call whose options are an inline object with no `model` key (or which has no options at all) is denied, by
# line. Options passed as a variable, or an object with a top-level spread, cannot be read here and pass
# (fail-open, by design). Strings, templates, comments and regex literals are blanked first, so `agent(` in a
# prompt is data; a ${...} substitution is code. Only the options object's own keys count. A saved workflow named
# only by `name` has no script here and passes; a script over 512 KB (the Workflow tool's own cap on an inline
# script) is denied, never passed unread: the scan is linear in size times agent() nesting, which is capped at
# 32 (deeper is denied): about 3 s at 512 KB, inside the hook's 10 s.
# Known residuals (review, harbor#1792): a computed key `["model"]` is denied (fails closed); a regex literal right
# after `)`, as in `if (x) /a"/.test(y)`, is read as division and can hide a later call (fails open).
if [ "$(printf '%s' "$P" | jq -r '.tool_name // ""' 2>/dev/null)" = Workflow ]; then
  _src="$(printf '%s' "$P" | jq -r '.tool_input.script // ""' 2>/dev/null)" || exit 0
  if [ -z "$_src" ]; then
    _sp="$(printf '%s' "$P" | jq -r '.tool_input.scriptPath // ""' 2>/dev/null)" || exit 0
    case "$_sp" in /*|'') ;; *) _sp="$(printf '%s' "$P" | jq -r '.cwd // "."' 2>/dev/null)/$_sp" ;; esac
    [ -n "$_sp" ] && [ -f "$_sp" ] && [ -r "$_sp" ] || exit 0
    _big=0; [ -z "$(find "$_sp" -size +512k 2>/dev/null)" ] || _big=1
    [ "$_big" = 1 ] || _src="$(cat "$_sp" 2>/dev/null)" || exit 0
  fi
  # Too large to scan in a hook's budget: refused with the reason, never passed unread.
  [ "${_big:-0}" = 1 ] || [ "$(printf '%s' "$_src" | wc -c)" -le 524288 ] || _big=1
  if [ "${_big:-0}" = 1 ]; then
    printf '%s\n' "HARBOR-DECISION deny: this Workflow script is over 512 KB, too large to check that every agent() call sets \`model\`. Split it or trim it, with model (and effort where named) in each call. $TABLE"
    exit 0
  fi
  _miss="$(printf '%s\n' "$_src" | awk '
    # One pass, linear in the script for a bounded nesting (review, harbor#1792): the blanked stream goes char by char to feed(),
    # which tracks every open agent( call as a frame, so no string grows with the script.
    function feed(c,   f, id) {
      if (c == "\n") ln++
      for (f = nf; f >= 1; f--) {
        if (c == "(" || c == "[" || c == "{") D[f]++
        else if (c == ")" || c == "]" || c == "}") { D[f]--; if (D[f] == 0) { done(f); continue } }
        else if (D[f] == 1 && c == ",") { A[f]++; if (A[f] == 2) O[f] = C[f]; C[f] = ""; continue }
        if (A[f] == 0) { if (c !~ /[[:space:]]/) NB[f] = 1 }
        else if (A[f] == 1) C[f] = C[f] c
      }
      id = (c ~ /[A-Za-z0-9_$]/)
      if (id) { pend = 0; if (!pid) { w = c; wpc = pc; wl = ln } else if (length(w) < 6) w = w c }
      else {
        if (pid && w == "agent" && wpc !~ /[A-Za-z0-9_$.]/) { pend = 1; pl = wl }
        if (pend) {
          if (c == "(") { if (nf >= 32) { deep = 1; exit } nf++; D[nf] = 1; A[nf] = 0; NB[nf] = 0; C[nf] = ""; O[nf] = ""; Q[nf] = ++nq; L[nf] = pl; pend = 0 }
          else if (c !~ /[[:space:]]/) pend = 0
        }
      }
      pid = id; pc = c
    }
    function blank(t,   j) { for (j = 0; j < t; j++) feed(" ") }
    # only keys of the options object itself count: a `model` nested deeper does not route the agent
    function done(f,   a2, top, dd, q, c, bad) {
      if (A[f] == 0) { if (NB[f]) A[f] = 1 }
      else if (A[f] == 1 && C[f] ~ /[^[:space:]]/) { A[f] = 2; O[f] = C[f] }
      a2 = O[f]; sub(/^[[:space:]]+/, "", a2)
      top = ""; dd = 0
      for (q = 1; q <= length(a2); q++) {
        c = substr(a2, q, 1)
        if (c == "{" || c == "[" || c == "(") { dd++; if (dd == 1) top = top c; continue }
        if (c == "}" || c == "]" || c == ")") { if (dd == 1) top = top c; dd--; continue }
        if (dd <= 1) top = top c
      }
      bad = 0
      if (A[f] < 2) bad = 1
      else if (substr(a2, 1, 1) == "{" && top !~ /\.\.\./ && top !~ /(^|[{,[:space:]"])model"?[[:space:]]*[:,}]/) bad = 1
      if (bad) BAD[Q[f]] = L[f]
      nf--
    }
    BEGIN { ln = 1; sp = 0; st[0] = 0 }
    {
      s = $0 "\n"; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1); x = substr(s, i + 1, 1); m = st[sp]
        if (c == "\n") { feed(c); if (m == 4) sp--; continue }
        if (m == 0 || m == 6) {
          # a ${...} substitution is code: an agent() call inside a template is still a call
          if (m == 6 && c == "{") d[sp]++
          if (m == 6 && c == "}") { d[sp]--; if (d[sp] == 0) { sp--; feed(" "); continue } }
          if (c == "/" && x == "/") { sp++; st[sp] = 4; feed(" "); continue }
          if (c == "/" && x == "*") { sp++; st[sp] = 5; feed(" "); continue }
          if (c == "\047") { sp++; st[sp] = 1; sb = ""; cnt = 0; feed("\""); continue }
          if (c == "\"")   { sp++; st[sp] = 2; sb = ""; cnt = 0; feed("\""); continue }
          if (c == "`")    { sp++; st[sp] = 3; feed("\""); continue }
          # a regex literal, where an operand is expected; a quote inside one would otherwise open a string
          if (c == "/" && (lc == "" || lc ~ /[(,=:[!&|?{};+*%<>~^-]/ || wb ~ /^(return|typeof|case|do|else|in|of|new|delete|void|throw|yield|await)$/)) { sp++; st[sp] = 7; cls = 0; feed(" "); continue }
          if (c ~ /[A-Za-z0-9_$]/) wb = (lc ~ /[A-Za-z0-9_$]/ ? wb : "") c; else if (c !~ /[[:space:]]/) wb = ""
          if (c !~ /[[:space:]]/) lc = c
          feed(c); continue
        }
        if (m == 1 || m == 2) {
          # a string is blanked as it is read; only its first six characters are kept, to tell a quoted `model` key
          if (c == "\\") { if (length(sb) < 6) sb = sb c x; if (x == "\n") { blank(cnt + 1); feed("\n"); cnt = 0 } else cnt += 2; i++; continue }
          if ((m == 1 && c == "\047") || (m == 2 && c == "\"")) {
            sp--
            if (sb == "model") { for (j = i + 1; substr(s, j, 1) ~ /[ \t]/; j++) ; if (substr(s, j, 1) == ":") { feed("m"); feed("o"); feed("d"); feed("e"); feed("l"); cnt = 0 } }
            blank(cnt); feed("\""); wb = ""; lc = "\""; continue
          }
          if (length(sb) < 6) sb = sb c
          cnt++; continue
        }
        feed(" ")
        if (m == 7) {
          if (c == "\\") { feed(x == "\n" ? "\n" : " "); i++ } else if (c == "[") cls = 1; else if (c == "]") cls = 0
          else if (c == "/" && !cls) { sp--; lc = ")" }
          continue
        }
        if (m == 4) continue
        if (m == 5) { if (c == "*" && x == "/") { feed(" "); i++; sp-- } ; continue }
        if (m == 3) {
          if (c == "\\") { feed(x == "\n" ? "\n" : " "); i++; continue }
          if (c == "`") { sp--; continue }
          if (c == "$" && x == "{") { sp++; st[sp] = 6; d[sp] = 1; feed(" "); i++ }
          continue
        }
      }
    }
    END {
      if (deep) { print "deep"; exit }
      for (f = nf; f >= 1; f--) done(f)
      out = ""
      for (q = 1; q <= nq; q++) if (q in BAD) out = out (out == "" ? "" : ", ") BAD[q]
      print out
    }' 2>/dev/null)" || exit 0
  [ -n "$_miss" ] || exit 0
  if [ "$_miss" = deep ]; then
    printf '%s\n' "HARBOR-DECISION deny: this Workflow script nests agent() calls more than 32 deep, too deep to check in the hook's budget that each sets \`model\`. Flatten it, with model (and effort where named) in each call. $TABLE"
    exit 0
  fi
  printf '%s\n' "HARBOR-DECISION deny: Set \`model\` (and \`effort\` where named) in the options of every agent() call in this Workflow script; these set none, so each agent silently runs on this session's model: line(s) $_miss of the script (harbor#818). $TABLE"
  exit 0
fi

# One jq call for all three fields. They are joined on the unit separator, not a
# tab: tab is IFS whitespace, so `read` would collapse the empty field that
# condition 1 depends on.
F="$(printf '%s' "$P" | jq -r --arg us "$US" \
  '(.tool_input | if type == "object" then . else error("not an object") end) as $i
   | [($i.model // "" | tostring), ($i.subagent_type // "" | tostring), (.cwd // "" | tostring)] | join($us)' \
  2>/dev/null)" || exit 0
IFS="$US" read -r MODEL TYPE CWD <<EOF
$F
EOF
[ -z "$MODEL" ] || exit 0
[ "$TYPE" != fork ] || exit 0

CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
# The declared model of one definition, from its frontmatter only: quotes and a
# trailing comment are stripped, so `model: "opus"  # why` reads as opus.
pinned() { # <definition.md> → 0 iff it declares a model other than inherit
  _m="$(awk 'NR == 1 && !/^---/ { exit } NR > 1 && /^---/ { exit }
    NR > 1 && /^model:/ { sub(/^model:[[:space:]]*/, ""); sub(/[[:space:]]+#.*$/, ""); gsub(/["'\'']/, ""); gsub(/[[:space:]]/, ""); print; exit }' "$1" 2>/dev/null)" || return 1
  [ -n "$_m" ] && [ "$_m" != inherit ]
}
named() { # <definition.md> <name> → 0 iff the file is that agent, by filename or name: field
  _b="${1##*/}"; [ "${_b%.md}" = "$2" ] && return 0
  awk -v n="$2" 'NR == 1 && !/^---/ { exit 1 } NR > 1 && /^---/ { exit 1 }
    NR > 1 && /^name:/ { sub(/^name:[[:space:]]*/, ""); gsub(/["'\''[:space:]]/, ""); exit ($0 == n ? 0 : 1) }' "$1" 2>/dev/null
}
# A name that is not a plain identifier cannot select a definition. Without this,
# `demo-kit:*` would become a find pattern that matches every agent in the plugin.
case "$TYPE" in *[!A-Za-z0-9._:-]*) TYPE='' ;; esac
exempt=1
if [ -n "$TYPE" ]; then
  case "$TYPE" in
    *:*)
      _plug="${TYPE%%:*}"; _name="${TYPE#*:}"
      _defs="$(find "$CFG/plugins" -path "*/$_plug/*" -path '*/agents/*' -name '*.md' 2>/dev/null || true)" ;;
    *)
      _name="$TYPE"; _top=''
      [ -z "$CWD" ] || _top="$(git -C "$CWD" rev-parse --show-toplevel 2>/dev/null || true)"
      # `if`, never `[ -f ] && printf`: with no definitions anywhere, the last test
      # returned 1, the substitution failed, and `set -e` exited silently, which
      # allowed the call. That is the ordinary case on this box.
      _defs="$(for _d in "$CFG/agents" "${CLAUDE_PROJECT_DIR:-}/.claude/agents" "$CWD/.claude/agents" "$_top/.claude/agents"; do
        for _f in "$_d"/*.md; do if [ -f "$_f" ]; then printf '%s\n' "$_f"; fi; done
      done)" ;;
  esac
  while IFS= read -r _f; do
    [ -n "$_f" ] || continue
    if named "$_f" "$_name" && pinned "$_f"; then exempt=0; break; fi
  done <<EOF
$_defs
EOF
fi
[ "$exempt" -eq 1 ] || exit 0

printf '%s\n' 'HARBOR-DECISION deny: Set `model` on this Agent call, and `effort` where named. Without a model the agent silently inherits this session'"'"'s model (harbor#818, enforced by harbor#843). '"$TABLE"' Exempt: subagent_type fork, and an agent whose definition pins model:.'
