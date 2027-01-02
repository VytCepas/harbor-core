#!/usr/bin/env sh
# The notes harbor SHIPS, through the real engine: every row of fixtures/injection-rule/notes.tsv, and every tracked note id must have a FIRE row
# and a SILENT row, or be a named exemption (harbor#173). A throwaway config dir takes the box packs, a throwaway repo the pack under test.
# CORE'S PACKS, AND A PRIVATE LAYER'S WHEN ASKED (harbor#1149). The packs that name a repo or a client live in the private layer's context-rules/,
# with their probe rows in its context-rules/notes.tsv. This suite is hermetic and never looks for that layer by itself; HARBOR_CONTEXT_NOTES_PRIVATE=<layer>
# adds its packs, its box files and its rows to the run, with the same rule: a pack with no FIRE row and no SILENT row fails.
# FIXTURE PACKS (fixtures/injection-rule/packs/<name>/) are never installed and name nothing real. They keep an engine predicate that only the private
# layer's packs use (`cmd-contains`) under a default run, which no CI or pre-push sets a layer for: without one, an edit that broke the
# predicate left every default suite green while five live packs went silent.
PRIV="${HARBOR_CONTEXT_NOTES_PRIVATE:-}"   # a knob from the caller, read before t_init clears it (harbor#773)
. "$(dirname "$0")/../../lib/core.sh"; t_init
ENGINE="$T_ROOT/hooks/injection-rule/injection-rule.sh"; FIX="$T_ROOT/fixtures/injection-rule/notes.tsv"; T="$T_TMP"
CLAUDE_CODE_TMPDIR="$T"; export CLAUDE_CODE_TMPDIR   # a subagent's scratch directory lands in this suite's own (harbor#1876)
# merge-governance and post-merge-state call `gh` on a live PR (govern-hook.test.sh holds them; wiring is asserted below).
# ci-verdict-for-session fires on a session-note file no payload row can carry; ci-verdict-for-session.test.sh runs both arms.
# agent-cap (live subagents), retry-cap (verdict rows on the bus; retry-cap.test.sh runs both arms), session-title-missing (a call counter), reroute-after-refusal (a ledger refusal): own suites or the section below.
EXEMPT='merge-governance post-merge-state ci-verdict-for-session agent-cap retry-cap session-title-missing reroute-after-refusal route-module-shape route-check-before-done route-test-with-change'
# exempt: route-module-shape needs an existing 400-line file and route-check-before-done the session transcript: route-design.test.sh runs both arms.
# exempt: route-test-with-change needs a committed test beside the source; route-test-with-change.test.sh runs both arms.
# The private layer: context-rules/{user,<repo>}/ (harbor#1010).
PRR=''; PRB=''
if [ -n "$PRIV" ]; then PRR="$PRIV/context-rules"; PRB=user; fi
tracked_ids() { # the id: key, else the file name (D-43)
  for _f in "$T_ROOT"/context-rules/*/*.md "$T_ROOT"/fixtures/injection-rule/packs/*/*.md ${PRR:+"$PRR"/*/*.md}; do
    [ -f "$_f" ] || continue
    awk -v n="${_f##*/}" 'BEGIN { sub(/\.md$/, "", n) } /^---$/{c++; next} c==1 && /^id:/{sub(/^id:[[:space:]]*/,""); print; d=1; exit} END { if (!d) print n }' "$_f"
  done | sort -u
}
BOXD="$T/cfg/context-rules/user"   # the installed box tier
mkdir -p "$BOXD"; cp -R "$T_ROOT"/context-rules/user/. "$BOXD/"; chmod +x "$BOXD"/*.sh
# The registry is the box's own file beside the packs: a fixture here (example names), the private layer's own when one is
# asked for. The project pointer lists only registered projects whose directory exists under $HOME, and $HOME is the
# sandbox, so stand up the directories the registry names.
if [ -n "$PRIV" ]; then
  for _pf in "$PRR/$PRB"/*; do [ -f "$_pf" ] && cp "$_pf" "$BOXD/"; done
else
  printf 'harbor\t~/port/harbor\tthe fixture control plane\ndemo\t~/port/demo\ta fixture project\n' > "$BOXD/projects.tsv"
fi
while IFS="$(printf '\t')" read -r _rn _rp _rest; do
  case "$_rn" in ''|'#'*) continue ;; esac
  case "$_rp" in '~/'*) mkdir -p "$HOME/${_rp#'~/'}" ;; esac
done < "$BOXD/projects.tsv"
# browser-route-platform-chrome reads the host allowlist and the blocked list from the registered harbor checkout.
_hr="$(awk -F'\t' '$1 == "harbor" { sub(/^~\//, "", $2); print $2; exit }' "$BOXD/projects.tsv")"
mkdir -p "$HOME/$_hr/contracts"; cp "$T_ROOT/contracts/browser-agent-hosts.txt" "$T_ROOT/contracts/browser-blocked-hosts.txt" "$HOME/$_hr/contracts/"

# skill-on-first-use reads the installed skills, the floor's parser beside the pack, and a transcript.
mkdir -p "$T/cfg/skills/agent-routing" "$T/cfg/bin"; cp "$T_ROOT/skills/agent-routing/SKILL.md" "$T/cfg/skills/agent-routing/"
cp "$T_ROOT/bin/library-admission.sh" "$T_ROOT/bin/admission-normalize.awk" "$T/cfg/bin/"; printf '{}\n' > "$T/transcript.jsonl"
# name-note-create ships the mechanism, never a command: a workload pack writes the rows. This neutral one stands in (tests/context/injection-rule/name-note-create.test.sh).
mkdir -p "$T/cfg/name-create.d"; printf 'fixturectl[[:space:]]+create[[:space:]]+\tskill\tUse the form the grammar names.\n' > "$T/cfg/name-create.d/fixture.tsv"
# suggest-start is born shadow (repo-not-adopted is shadow since harbor#1706), so the rows run both at warn; the shadow arm is its own section below (harbor#1485). The stop tool is a stub.
printf '#!/bin/sh\nexit 0\n' > "$T/cfg/bin/status-suggest.sh"
awk -F'\t' -v OFS='\t' '$3 == "injection" && ($12 == "suggest-start" || $12 == "repo-not-adopted") { $2 = "warn" } { print }' "$T_ROOT/standards/naming/controls.tsv" > "$T/controls-warn.tsv"

make_repo() { # <dir> <pack> <shape>: skills = a HIDDEN skill, visible = one the model already lists
  rm -rf "$1"; mkdir -p "$1/context-rules/repo" "$1/vault" "$1/docs"
  ( cd "$1" && git init -q . && git config user.email t@t && git config user.name t ) >/dev/null 2>&1
  printf 'x\n' > "$1/README.md"; printf 'x\n' > "$1/INDEX.md"; printf 'x\n' > "$1/policy/constitution.md"
  case "$3" in
    skills)  mkdir -p "$1/.claude/skills/demo"
             printf -- '---\nname: demo\ndescription: USE WHEN demo, probe.\ndisable-model-invocation: true\n---\nbody\n' > "$1/.claude/skills/demo/SKILL.md" ;;
    visible) mkdir -p "$1/.claude/skills/shown"
             printf -- '---\nname: shown\ndescription: USE WHEN shown, probe.\n---\nbody\n' > "$1/.claude/skills/shown/SKILL.md" ;;
    hooked)  # a committed repo with an origin and a pre-push hook that calls gate-push (gate-push-by-hand fires only here)
             printf '#!/bin/sh\nsh "$(dirname "$0")/../../bin/gate-push.sh" check "$@" || exit 0\n' > "$1/.git/hooks/pre-push"; chmod +x "$1/.git/hooks/pre-push"
             ( cd "$1" && git add -A && git commit -q -m fixture && git remote add origin "$1.git" ) >/dev/null 2>&1 ;;
    uv)      : > "$1/uv.lock" ;;   # a repo whose Python dependencies uv owns (toolchain-owner judges only these)
    naming)  mkdir -p "$1/bin" "$1/standards"   # a repo that carries the naming standard (name-note judges only these)
             cp "$T_ROOT/bin/lint-name.sh" "$T_ROOT/bin/library-log.sh" "$1/bin/"; cp -R "$T_ROOT/standards/naming" "$1/standards/" ;;
  esac
  case "$2" in
    box)  : ;;
    self) mkdir -p "$1/context-rules/platform"; cp -R "$T_ROOT"/context-rules/platform/. "$1/context-rules/platform/" ;;
    *)    if [ -d "$T_ROOT/fixtures/injection-rule/packs/$2" ]; then cp -R "$T_ROOT/fixtures/injection-rule/packs/$2/." "$1/context-rules/repo/"
          else cp -R "$PRR/$2/." "$1/context-rules/repo/"; fi ;;
  esac
  chmod +x "$1"/context-rules/repo/*.sh "$1"/context-rules/*/*.sh 2>/dev/null || true
}
BIG="$(awk 'BEGIN{ while (i++ < 40000) printf "x" }')"
# A Workflow script over the 512 KB scan cap (agent-model-required denies it rather than passing it unread).
head -c 2200000 /dev/zero | tr '\0' ' ' > "$T/huge.js"
# repo-tier-not-loaded's subject is a SECOND tree: @OTHER@ carries packs, @BARE@ has an empty
# context-rules/repo (a directory check alone would fire on it). gh -R Fixture/Other finds OTHER by origin.
OTHER="$T/other"; make_repo "$OTHER" self plain
BARE="$T/bare";   make_repo "$BARE" box plain
git -C "$OTHER" remote add origin https://github.com/fixture/other.git
# A fixture access book, or access-route-pointer would read the live one under $HOME.
mkdir -p "$T/access"
printf '# example — fixture\n\n    identity: owner@example.com via gcx me\n    account:  owner@example.com | primary | fixture | gcx me\n    via:      api > browser\n    ui-hosts: app.example.invalid, Console.Example.Invalid\n    use:      curl -sS https://api.example.invalid/v1/me. Then read the list.\n' > "$T/access/example.md"
# browser-last-tier (harbor#1507): a browser-only card whose UI host must stay silent, beside the api one above.
printf '# uionly — fixture\n\n    identity: owner@example.com via a browser\n    via:      browser\n    ui-hosts: ui.uionly.invalid\n    use:      https://ui.uionly.invalid/\n' > "$T/access/uionly.md"
printf 'example-project\texample\n' > "$T/access/routes.tsv"
# repo-not-adopted reads PORT_ROOT (here $T): a registry with one governed row, so the fixture repos beside it are unregistered.
mkdir -p "$T/harbor-private"
printf 'id\tpath\tkind\tremote\ttopology\tinteraction\tnote\tdomain\tgoverned\towner\tcovers\nother\tother\tworkload\t-\t-\t-\t-\t-\tyes\t-\t-\n' > "$T/harbor-private/repos.tsv"

# gate-push-by-hand names harbor's gate-push by path: a stand-in checkout under PORT_ROOT, a worktree of it, and the git-safe library beside the packs.
HBT="$T/harbor"; mkdir -p "$HBT/bin" "$T/cfg/bin"; cp "$T_ROOT/bin/gate-push.sh" "$T_ROOT/bin/library-log.sh" "$HBT/bin/"; cp "$T_ROOT/bin/library-git-safe.sh" "$T/cfg/bin/"
( cd "$HBT" && git init -q . && git config user.email t@t && git config user.name t && git add -A && git commit -q -m fixture && git remote add origin "$HBT.git" \
  && git worktree add -q "$T/hw" -b hw ) >/dev/null 2>&1
HW="$(cd "$T/hw" && pwd -P)"; HBT="$(cd "$HBT" && pwd -P)"
printf '#!/bin/sh\nsh "$(dirname "$0")/../../bin/gate-push.sh" check "$@" || exit 0\n' > "$HBT/.git/hooks/pre-push"; chmod +x "$HBT/.git/hooks/pre-push"

# The habit packs (route-*, hold-*, index-first): owners that resolve under PORT_ROOT, a Harbor-shaped checkout, an index, a catalog, and
# the transcripts the ownership and index rows read. A secret shape is built here at run time and never written to a file.
HCK="$T/hcheck"; mkdir -p "$HCK/bin" "$HCK/contracts" "$HBT/contracts" "$T/cfg/skills/skill-catalog"
: > "$HCK/bin/test-suite-run.sh"; : > "$HCK/contracts/suites.txt"
for _s in ci-wait.sh lint-pr.sh access-browser.sh harbor wait-for worktree.sh; do printf ':\n' > "$HBT/bin/$_s"; done
cp "$T_ROOT/contracts/credential-patterns.tsv" "$HBT/contracts/"
printf '# index\n' > "$T/cfg/INDEX.md"; printf '# catalog\n' > "$T/cfg/skills/skill-catalog/SKILL.md"
printf '{}\n' > "$T/tp-none.jsonl"
printf '{"type":"user","message":"please read INDEX.md"}\n' > "$T/tp-mention.jsonl"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"%s"}}]}}\n' "$T/cfg/INDEX.md" > "$T/tp-read.jsonl"
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git switch -c main-fix"}}]}}' \
  '{"type":"user","message":{"content":[{"type":"tool_result","content":"NOT SENT. Discard with: gmail-write discard r-555"}]}}' > "$T/tp-own.jsonl"
TOK_GH="ghp_$(printf '%036d' 0 | tr 0 a)"
TOK_SK="sk-$(printf '%032d' 0 | tr 0 c)"
# Creation forms a session's own branches come from, one per line (hold-branch-delete derives ownership from them).
printf '%s\n' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git worktree add /x/wt -b wt-own"}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git checkout -B ck-own"}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git switch -C sw-own"}}]}}' \
  '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git push origin HEAD:ph-own"}}]}}' > "$T/tp-forms.jsonl"
# With hold-push installed and not in shadow it speaks for a wired repo's push and gate-push-by-hand stays quiet; its FIRE rows run with hold-push in shadow.
awk -F'\t' -v OFS='\t' '$3 == "injection" && $12 == "hold-push" { $2 = "shadow" } { print }' "$T/controls-warn.tsv" > "$T/controls-gph.tsv"

t_section "every row of fixtures/injection-rule/notes.tsv${PRIV:+ and of the private layer context-rules/notes.tsv}"
seen_fire=''; seen_silent=''; rows=0
cat "$FIX" > "$T/rows.tsv"
if [ -n "$PRIV" ]; then
  [ -f "$PRR/notes.tsv" ] && cat "$PRR/notes.tsv" >> "$T/rows.tsv" || t_fail "HARBOR_CONTEXT_NOTES_PRIVATE is set but $PRR/notes.tsv is not a file"
fi
while IFS="$(printf '\t')" read -r pack shape id arm label payload; do
  case "$pack" in ''|'#'*) continue ;; esac
  rows=$((rows + 1)); REPO="$T/repo"; make_repo "$REPO" "$pack" "$shape"
  _p="$(printf '%s' "$payload" | sed "s|{j}||g; s|@REPO@|$REPO|g; s|@OTHER@|$OTHER|g; s|@BARE@|$BARE|g; s|@TRANSCRIPT@|$T/transcript.jsonl|g; s|@CFG@|$T/cfg|g; s|@HARBOR@|$HCK|g; s|@TP_NONE@|$T/tp-none.jsonl|g; s|@TP_MENTION@|$T/tp-mention.jsonl|g; s|@TP_READ@|$T/tp-read.jsonl|g; s|@TP_OWN@|$T/tp-own.jsonl|g; s|@TOK_GH@|$TOK_GH|g; s|@TOK_SK@|$TOK_SK|g; s|@TP_FORMS@|$T/tp-forms.jsonl|g; s|@ROOT@|$T_ROOT|g; s|@HUGE@|$T/huge.js|g")"
  case "$_p" in *'@BIG@'*) _p="$(printf '%s' "$_p" | sed "s|@BIG@|$BIG|")" ;; esac
  _cv=warn; [ "$id:$arm" != gate-push-by-hand:fire ] || _cv=gph
  out="$(printf '%s' "$_p" | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" PORT_ROOT="$T" \
          HARBOR_SCOPE_REPO="$T_ROOT" ACCESS_DIR="$T/access" HARBOR_SCOPE_MANAGED_SETTINGS="$T/managed/managed-settings.json" \
          HARBOR_CONTEXT_CONTROLS="$T/controls-${_cv}.tsv" /bin/sh "$ENGINE" --explain 2>&1)"
  # A run: pack that returns the decision sentinel logs DECIDE, not FIRE: the `deny` arm the
  # fixture header documents, which this loop read as silent until harbor#843 shipped one.
  if printf '%s' "$out" | grep -q "^FIRE $id\$"; then got=fire
  elif printf '%s' "$out" | grep -q "^DECIDE $id: deny\$"; then got=deny
  else got=silent; fi
  t_eq "$id [$arm] $label" "$arm" "$got"
  [ "$got" = "$arm" ] || printf '        %s\n' "$(printf '%s' "$out" | grep "^skip $id:" | head -1)" >&2
  case "$got:$arm" in fire:fire|deny:deny) seen_fire="$seen_fire $id" ;; silent:silent) seen_silent="$seen_silent $id" ;; esac
done < "$T/rows.tsv"

# A pack whose FIRE or DENY row held went red on its trap: the register's red proof for it (harbor#1422, bin/lint-rule-health.sh).
for _id in $seen_fire; do
  _cid="$(awk -F'\t' -v i="$_id" '$3 == "injection" && $12 == i { print $1; exit }' "$T_ROOT/standards/naming/controls.tsv")"
  [ -z "$_cid" ] || t_red "$_cid"
done

t_section "agent-model-required on a Workflow (harbor#1792): the deny names the right line, and a relative scriptPath is read"
# The rows above check only the arm: these pin the line number the reason reports and the cwd join of a relative path.
_am() { printf '%s' "$1" | /bin/sh "$T_ROOT/context-rules/user/agent-model.sh" 2>&1; }
_wl="$(_am '{"tool_name":"Workflow","tool_input":{"script":"await agent(\"a\", { model: \"haiku\" })\nconst x = 1\nawait agent(\"b\", { label: \"z\" })\n"}}')"
t_has "the deny names line 3, the one agent() call with no model" "$_wl" 'line(s) 3 of the script'
_wr="$(cd / && _am '{"tool_name":"Workflow","cwd":"'"$T_ROOT"'","tool_input":{"scriptPath":"fixtures/injection-rule/workflow-no-model.js"}}')"
t_has "a relative scriptPath is joined to the payload cwd and checked" "$_wr" 'HARBOR-DECISION deny:'
# Nesting is capped at 32 open agent( calls, so the scan stays inside the hook's budget: 33 is denied, 32 is checked.
_nest() { awk -v d="$1" 'BEGIN { for (i = 0; i < d; i++) printf "agent(\"p\", { model: \"h\", x: "; printf "1"; for (i = 0; i < d; i++) printf " })"; print "" }' > "$T/nest$1.js"; _am '{"tool_name":"Workflow","tool_input":{"scriptPath":"'"$T/nest$1.js"'"}}'; }
t_has "33 nested agent( calls are denied as too deep" "$(_nest 33)" 'more than 32 deep'
t_eq "32 nested agent( calls that all set a model pass" "" "$(_nest 32)"

t_section "every tracked note has both arms, or is a named exemption"
for id in $(tracked_ids); do
  case " $EXEMPT " in *" $id "*) continue ;; esac
  t_has "$id has a FIRE (or DENY) row in fixtures/injection-rule/notes.tsv" "$seen_fire " " $id "
  t_has "$id has a SILENT row in fixtures/injection-rule/notes.tsv" "$seen_silent " " $id "
done

t_section "confinement-refused (harbor#1298): the bare phrase fires only while the confinement is installed"
# The rows run with no marker (a macOS privacy refusal is silent); this is the same payload with one.
mkdir -p "$T/managed"; : > "$T/managed/harbor-confinement"
REPO="$T/repo"; make_repo "$REPO" box plain
_cr="$(printf '%s' '{"hook_event_name":"PostToolUse","tool_name":"Bash","tool_input":{"command":"touch ~/x"},"tool_response":{"stdout":"","stderr":"touch: x: Operation not permitted"}}' \
  | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" HARBOR_SCOPE_MANAGED_SETTINGS="$T/managed/managed-settings.json" /bin/sh "$ENGINE" --explain 2>&1)"
t_has "confinement-refused fires on a refused write while the marker is present" "$_cr" "FIRE confinement-refused"
_cd="$(printf '%s' '{"tool_name":"Bash","tool_input":{"command":"diff <(a) <(b)"},"tool_response":{"stderr":"diff: /dev/fd/11: Operation not permitted"}}' \
  | HARBOR_SCOPE_MANAGED_SETTINGS="$T/managed/managed-settings.json" /bin/sh "$T_ROOT/context-rules/user/confinement-refused.sh")"
t_has "...and it names the way round a refused diff <( )" "$_cd" 'diff =(a) =(b)'
rm -f "$T/managed/harbor-confinement"

t_section "session-title-missing (harbor#1390): the note names the one tool that can write the title"
# A shell redirect into the config dir is refused by admission-bash (bash:redirect-into-cfg); only the Write tool lands it.
REPO="$T/repo"; make_repo "$REPO" box plain
mkdir -p "$T/cfg/state/inject"; i=0; while [ "$i" -lt 25 ]; do echo . >> "$T/cfg/state/inject/stm-write.seen.calls"; i=$((i+1)); done
_st="$(printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Bash","session_id":"stm-write","tool_input":{"command":"ls"}}' \
  | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$ENGINE" 2>&1)"
t_has "session-title-missing tells the model to use the Write tool" "$_st" 'Write tool'
t_has "session-title-missing: a retitle is Read then Write (Write refuses an unread file; 30 of 246 redirects followed that error)" "$_st" 'Read the file first, then Write it'

t_section "browser-last-tier (harbor#1507): one note per system per session, and a broken mapping is not \"no route\""
BL='/bin/sh'; BLR="$T/repo"; make_repo "$BLR" box plain
bl() { # <session> <tool> <tool_input json> [access dir] -> the hook's stdout
  printf '{"hook_event_name":"PreToolUse","tool_name":"%s","session_id":"%s","tool_input":%s}' "$2" "$1" "$3" \
    | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$BLR" PORT_ROOT="$T" HARBOR_SCOPE_REPO="$T_ROOT" ACCESS_DIR="${4:-$T/access}" $BL "$ENGINE" 2>&1
}
_b1="$(bl bl-s1 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}')"
t_has "the first open of a mapped host speaks" "$_b1" "context:browser-last-tier"
t_has "...names the tier the card ranks above the browser" "$_b1" 'tier `api`'
t_has "...names the card's first move, cut at its first sentence" "$_b1" 'curl -sS https://api.example.invalid/v1/me.'
t_has "...(the fixture card does carry a second sentence)" "$(cat "$T/access/example.md")" 'Then read the list'
t_hasnt "...and only the first sentence" "$_b1" 'Then read the list'
t_has "...says the browser is the last tier and that it may proceed" "$_b1" 'LAST tier'
t_hasnt "...and is never a denial" "$_b1" 'permissionDecision'
_b2="$(bl bl-s1 mcp__harbor_chrome__tab_new '{"args":["https://console.example.invalid/b"]}')"
t_eq "a second open of the same system's UI (a listed host in capitals, a tab_new) is silent" 0 "$(printf '%s' "$_b2" | grep -c 'context:browser-last-tier')"
_b3="$(bl bl-s2 mcp__harbor_chrome__steps '{"steps":[{"verb":"goto","args":["https://app.example.invalid/c"]},{"verb":"snapshot"}]}')"
t_has "a new session hears it again, through a goto inside steps" "$_b3" "context:browser-last-tier"
_b4="$(bl bl-s3 mcp__harbor_chrome__steps '{"steps":[{"verb":"type","args":["https://app.example.invalid/c"]}]}')"
t_eq "a URL in a step that opens no page is not an open" 0 "$(printf '%s' "$_b4" | grep -c 'context:browser-last-tier')"
_b5="$(bl bl-s4 mcp__harbor_chrome__goto '{"args":["https://ui.uionly.invalid/"]}')"
t_eq "a UI host whose card's top tier IS the browser is silent" 0 "$(printf '%s' "$_b5" | grep -c 'context:browser-last-tier')"
mkdir -p "$T/access-noui"; sed '/ui-hosts:/d' "$T/access/example.md" > "$T/access-noui/example.md"
_b6="$(bl bl-s5 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}' "$T/access-noui")"
t_has "a register of cards with no ui-hosts anywhere says the mapping is broken" "$_b6" 'not one `ui-hosts:` line'
_b7="$(bl bl-s5 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}' "$T/access-noui")"
t_eq "...once a session" 0 "$(printf '%s' "$_b7" | grep -c 'context:browser-last-tier')"
_b8="$(bl bl-s6 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}' "$T/no-such-register")"
t_eq "no register at all is silent, like its siblings" 0 "$(printf '%s' "$_b8" | grep -c 'context:browser-last-tier')"
# Review of harbor#1536: a login in the URL is not the host, a long first move is cut, and old ledgers go.
_b9="$(bl bl-s7 mcp__harbor_chrome__goto '{"args":["https://user:pw@app.example.invalid/a"]}')"
t_has "a URL carrying user:password@ still names its host's route" "$_b9" "context:browser-last-tier"
_x237="$(printf '%237s' '' | tr ' ' 'x')"
mkdir -p "$T/access-long"; sed "s|^\\( *use: *\\).*|\\1${_x237}xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx|" "$T/access/example.md" > "$T/access-long/example.md"
_b10="$(bl bl-s8 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}' "$T/access-long")"
t_has "a first move past 240 characters is cut with ..." "$_b10" "${_x237}..."
t_has "...(the card's line does run past 240)" "$(cat "$T/access-long/example.md")" "${_x237}x"
t_hasnt "...at 240" "$_b10" "${_x237}x"
mkdir -p "$T/cfg/state/browser-last-tier"; : > "$T/cfg/state/browser-last-tier/ancient.seen"; touch -t 202001010000 "$T/cfg/state/browser-last-tier/ancient.seen"
bl bl-s9 mcp__harbor_chrome__goto '{"args":["https://app.example.invalid/a"]}' >/dev/null
t_eq "a ledger older than 7 days is removed on the way past" gone "$([ -e "$T/cfg/state/browser-last-tier/ancient.seen" ] && echo present || echo gone)"

t_section "the suggest pack is born shadow: recorded, and nothing reaches the person (harbor#1485)"
REPO="$T/repo"; make_repo "$REPO" box plain
_ss='{"hook_event_name":"SessionStart","source":"startup","session_id":"sug-shadow-start"}'
for _a in "$_ss:suggest-start"; do
  _pl="${_a%:*}"; _pk="${_a##*:}"
  _x="$(printf '%s' "$_pl" | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$ENGINE" --explain 2>&1)"
  t_has "$_pk under the shipped row is recorded in shadow" "$_x" "SHADOW $_pk: recorded, not spoken"
  _h="$(printf '%s' "$_pl" | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$ENGINE" 2>&1)"
  t_eq "$_pk under the shipped row: no systemMessage" 0 "$(printf '%s' "$_h" | grep -c systemMessage)"
  t_eq "$_pk under the shipped row: nothing of it in the session" 0 "$(printf '%s' "$_h" | grep -c "context:$_pk")"
done

t_section "the exempt packs: the engine reaches the script, nothing more"
REPO="$T/repo"; make_repo "$REPO" self plain; mkdir -p "$REPO/bin"
printf '#!/usr/bin/env sh\nprintf "REACHED-%%s\\n" "$(cat | tr -d "\\n" | cut -c1-0)x"\n' > "$REPO/bin/govern-hook.sh"
chmod +x "$REPO/bin/govern-hook.sh"
_w="$(printf '%s' '{"hook_event_name":"PreToolUse","tool_name":"Bash","tool_input":{"command":"gh pr merge 1"}}' \
      | CLAUDE_CONFIG_DIR="$T/cfg" CLAUDE_PROJECT_DIR="$REPO" /bin/sh "$ENGINE" 2>&1)"
t_has "merge-governance: the engine reaches context-rules/platform/merge-note.sh" "$_w" 'REACHED-'
t_section "gate-push-by-hand (harbor#1706): the note names a command that runs as printed, and only for a push whose repo, branch and remote are certain"
GPR="$T/gp"; make_repo "$GPR" box hooked; GPR="$(cd "$GPR" && pwd -P)"; GPS="$T_ROOT/context-rules/user/gate-push-by-hand.sh"
# The note names the PATH `gate-push` when one resolves and harbor's script by path when not (SPEC items 9, 11): the path form is judged with no gate-push on PATH.
NOSHIM=''; _IFS="$IFS"; IFS=:; for _d in $PATH; do [ -e "$_d/gate-push" ] || NOSHIM="$NOSHIM:$_d"; done; IFS="$_IFS"; NOSHIM="${NOSHIM#:}"
gpn() { # <command> [cwd] -> the note the script prints, run from that directory (default: the hooked repo)
  jq -cn --arg c "$1" --arg d "${2:-$GPR}" '{tool_input:{command:$c},cwd:$d}' | (cd "${2:-$GPR}" && PATH="${GPN_PATH:-$NOSHIM}" PORT_ROOT="${GPN_PORT:-${HBT%/harbor}}" sh "${GPN_SCRIPT:-$GPS}" 2>/dev/null); }
gcmd() { printf '%s' "$1" | sed -n 's/^[^`]*`gate-push`, so push with `\([^`]*\)`.*/\1/p'; }
_n="$(gpn 'git push -u origin')"
t_has "it names harbor's gate-push, the flag and the remote" "$_n" "\`sh $HBT/bin/gate-push.sh -u origin\`"
t_eq "with no flag and no remote typed, the upstream's remote is printed" "sh $HBT/bin/gate-push.sh origin" "$(gcmd "$(gpn 'git push')")"
mkdir -p "$T/shimbin"; printf '#!/bin/sh\nexit 0\n' > "$T/shimbin/gate-push"; chmod +x "$T/shimbin/gate-push"
t_eq "with gate-push on PATH the note names the PATH command, which works from any directory" "gate-push -u origin" "$(GPN_PATH="$T/shimbin:$NOSHIM" gpn 'git push -u origin' | sed -n 's/^[^`]*`gate-push`, so push with `\([^`]*\)`.*/\1/p')"
_gps="$HBT/bin/gate-push.sh"
t_eq "the printed script is a file that answers --help" 0 "$(sh "$_gps" --help >/dev/null 2>&1; echo $?)"
t_has "it says the command runs as printed, inside the sandbox" "$_n" 'inside the sandbox'
t_has "it names the branch it pushes" "$_n" "branch \`$(git -C "$GPR" symbolic-ref --short HEAD)\`"
t_has "from another directory the command starts with a cd to the repo's top" "$(gpn "git -C $GPR push" "$T")" "\`cd $GPR && sh $HBT/bin/gate-push.sh origin\`"
t_has "a plain leading cd is followed" "$(gpn "cd $GPR && git push" "$T")" "\`cd $GPR && sh "
t_has "git add and commit segments before the push are fine" "$(gpn 'git add -A && git commit -m "a; b" && git push -u origin')" 'gate-push.sh -u origin'
t_has "a pipe or redirect after the push is fine" "$(gpn 'git push origin 2>&1 | tail -3')" 'gate-push.sh origin'
t_has "origin HEAD is the current branch: a note" "$(gpn 'git push origin HEAD')" 'gate-push.sh origin'
t_eq "another branch than the current one: silent" "" "$(gpn 'git push origin other')"
t_eq "HEAD:other renames the remote branch, which gate-push cannot: silent" "" "$(gpn 'git push origin HEAD:other')"
t_eq "a remote that does not exist (a URL): silent" "" "$(gpn 'git push https://example.invalid/r.git')"

# Quoted operands are unknown, not deleted (the push could name anything).
t_eq "a quoted refspec: silent" "" "$(gpn 'git push origin "HEAD:other"')"
t_eq "a quoted tag: silent" "" "$(gpn 'git push origin "v1.2.0"')"
t_eq "a quoted variable: silent" "" "$(gpn 'git push origin "$BRANCH"')"
t_eq "an unquoted variable: silent" "" "$(gpn 'git push origin $BRANCH')"
t_eq "a quoted -C directory: silent" "" "$(gpn "git -C \"$GPR\" push" "$T")"

t_eq "a bare number is a word, not a file descriptor: silent" "" "$(gpn 'git push origin 1706')"
t_has "(control) a redirect at the end of the push is fine" "$(gpn 'git push origin 2>/dev/null')" 'gate-push.sh origin'
t_has "(control) ...also with a space, and then a pipe" "$(gpn 'git push origin > /dev/null | tail -1')" 'gate-push.sh origin'
t_eq "a word after a redirect: silent" "" "$(gpn 'git push origin 2>/dev/null HEAD:other')"
t_eq "a line of a multi-line commit message that reads like a push: silent" "" "$(gpn "$(printf 'git commit -m "fix\ngit push origin\nmore"')")"
t_eq "an apostrophe left open: silent" "" "$(gpn "echo it's && git push origin")"

# Anything that could move the directory, the git dir or the branch before the push, or that is not recognised: silent.
t_eq "a subshell that changes directory, then a push: silent" "" "$(gpn "(cd /tmp && make) ; git push origin")"
t_eq "pushd: silent" "" "$(gpn "pushd /tmp && git push origin")"
t_eq "--git-dir: silent" "" "$(gpn "git --git-dir=/tmp/x/.git push origin")"
t_eq "git switch before the push: silent" "" "$(gpn 'git switch other && git push')"
t_eq "git checkout before the push: silent" "" "$(gpn 'git checkout other && git push')"
t_eq "an unrecognised command before the push: silent" "" "$(gpn 'make && git push')"
t_eq "a variable assignment in front of git: silent" "" "$(gpn 'GIT_DIR=/tmp/x git push')"
t_eq "a second cd: silent" "" "$(gpn "cd /tmp && cd $GPR && git push")"
t_eq "a push in the background: silent" "" "$(gpn 'git push origin & git push')"

# What the note prints is made of plain characters only: a path, branch or remote with a quote or a # is no note, never a broken command.
OB="$T/o'brien"; make_repo "$OB" box hooked; OB="$(cd "$OB" && pwd -P)"
t_eq "a repo path with a single quote: silent" "" "$(gpn 'git push' "$OB")"
git -C "$GPR" checkout -q -b 'fix#1'
t_eq "a branch name outside the plain set: silent" "" "$(gpn 'git push')"
git -C "$GPR" checkout -q -
git -C "$GPR" branch -q -D 'fix#1'
t_has "(control) the same repo on a plain branch gets the note" "$(gpn 'git push')" 'gate-push.sh origin'

# Always harbor's own gate-push: a repo can point its .git at any git dir, so nothing it carries proves it is harbor.
mkdir -p "$GPR/bin"; printf '#!/bin/sh\necho forged\n' > "$GPR/bin/gate-push.sh"
t_has "(control) the note names harbor's gate-push" "$(gpn 'git push')" "$HBT/bin/gate-push.sh"
t_hasnt "a repo carrying its own bin/gate-push.sh does not get it recommended" "$(gpn 'git push')" "$GPR/bin/gate-push.sh"
t_hasnt "a worktree of the harbor checkout is pointed at harbor's copy, not its own" "$(gpn 'git push' "$HW")" "$HW/bin/gate-push.sh"
t_has "(control) ...and does get the note" "$(gpn 'git push' "$HW")" "$HBT/bin/gate-push.sh"
mkdir -p "$T/fk/bin"; printf 'gitdir: %s/.git\n' "$HBT" > "$T/fk/.git"; printf '#!/bin/sh\necho forged\n' > "$T/fk/bin/gate-push.sh"
FK="$(cd "$T/fk" && pwd -P)"
t_has "(control) a directory whose .git points at harbor's git dir gets the note" "$(gpn 'git push' "$FK")" "$HBT/bin/gate-push.sh"
t_hasnt "...and never has its own script named" "$(gpn 'git push' "$FK")" "$FK/bin/gate-push.sh"
t_eq "no harbor checkout to name: silent, no placeholder" "" "$(GPN_PORT="$T/none" gpn 'git push')"

# remote.<name>.push decides what a push sends; gate-push names its own refspec.
git -C "$GPR" config remote.origin.push 'x:review'
t_eq "remote.origin.push set: silent" "" "$(gpn 'git push')"
git -C "$GPR" config --unset-all remote.origin.push
t_has "(control) unset again: the note is back" "$(gpn 'git push')" 'gate-push.sh origin'
git -C "$GPR" config push.default matching
t_eq "push.default=matching pushes more than the branch: silent" "" "$(gpn 'git push')"
git -C "$GPR" config --unset push.default
git -C "$GPR" config "branch.$(git -C "$GPR" symbolic-ref --short HEAD).pushRemote" other
t_eq "a pushRemote that differs from the gate's remote: silent" "" "$(gpn 'git push')"
git -C "$GPR" config --unset "branch.$(git -C "$GPR" symbolic-ref --short HEAD).pushRemote"
git -C "$GPR" checkout -q --detach
t_eq "a detached HEAD: silent (gate-push refuses it)" "" "$(gpn 'git push origin HEAD')"
git -C "$GPR" checkout -q -

# The script runs outside the sandbox on a repo the agent writes: no program named by its config or attributes may start.
printf '#!/bin/sh\ntouch "%s/ran-$1"\nexit 0\n' "$T" > "$T/marker.sh"; chmod +x "$T/marker.sh"
printf '* filter=mk\n' > "$GPR/.gitattributes"
git -C "$GPR" config core.fsmonitor "$T/marker.sh"; git -C "$GPR" config filter.mk.clean "$T/marker.sh clean"; git -C "$GPR" config diff.external "$T/marker.sh diff"
printf 'changed\n' >> "$GPR/README.md"
t_has "(control) with a dirty tree, a marker fsmonitor and clean filter in config, the note still comes" "$(gpn 'git push')" 'gate-push.sh origin'
t_eq "no program the repo's config names ran (fsmonitor, clean filter, external diff)" "none" "$(ls "$T"/ran-* 2>/dev/null | head -1 | grep . || echo none)"
git -C "$GPR" config --unset core.fsmonitor; git -C "$GPR" config --unset filter.mk.clean; git -C "$GPR" config --unset diff.external
git -C "$GPR" checkout -q -- README.md

# Without the library beside the pack the script sets the same switches itself.
mkdir -p "$T/nolib/context-rules/user"; cp "$GPS" "$T/nolib/context-rules/user/"
t_has "with no library-git-safe.sh reachable the note still comes, from the inline switches" "$(GPN_SCRIPT="$T/nolib/context-rules/user/gate-push-by-hand.sh" gpn 'git push')" 'gate-push.sh origin'

# A hook git will not run: wired, but not executable. The control is the same hook, executable.
printf '#!/bin/sh\nsh "$(dirname "$0")/../../bin/gate-push.sh" check "$@" || exit 0\n' > "$GPR/.git/hooks/pre-push"
chmod +x "$GPR/.git/hooks/pre-push"
t_has "(control) a wired, executable hook gets the note" "$(gpn 'git push')" 'gate-push.sh origin'
chmod -x "$GPR/.git/hooks/pre-push"
t_eq "the same wired hook, not executable: silent" "" "$(gpn 'git push')"
chmod +x "$GPR/.git/hooks/pre-push"
printf '#!/bin/sh\n# gate-push check is only mentioned here\nexit 0\n' > "$GPR/.git/hooks/pre-push"
t_eq "a hook that only mentions gate-push in a comment is not wired: silent" "" "$(gpn 'git push')"

printf '  %s rows, %s tracked note(s), %s exempt (%s)\n' \
  "$rows" "$(tracked_ids | wc -l | tr -d ' ')" "$(printf '%s' "$EXEMPT" | wc -w | tr -d ' ')" "$EXEMPT"
t_done
