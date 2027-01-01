# Shared by the fresh-project suites (harbor#1935): Yard at the vendored pin, a project made with it, Harbor's rules in a
# scratch config dir, and one event run through both sets of hooks. Sourced before t_init: it reads what t_init clears.
# THE PIN is vendor/scaffolder/MANIFEST.tsv's yard_commit; `bin/standard-vendor-scaffolder.sh --write` moves it.
# Yard comes from GitHub at that commit, or from the checkout the suite sets in FP_FROM. No Yard is a FAIL, never a skip.
[ -n "${FP_FROM:-}" ] || FP_FROM=https://github.com/VytCepas/yard.git
UV_CACHE_DIR="${UV_CACHE_DIR:-$(uv cache dir 2>/dev/null)}"; export UV_CACHE_DIR   # content, not config: a cold cache is a download per run
UV_PYTHON_INSTALL_DIR="${UV_PYTHON_INSTALL_DIR:-$(uv python dir 2>/dev/null)}"; export UV_PYTHON_INSTALL_DIR
TAB="$(printf '\t')"
# The session tested here sits at a person's machine. On a runner Yard's gates would read GitHub's own variables and ask the project's
# made-up origin for the base branch. FP_CI keeps what the caller was.
FP_CI="${CI:-}"; unset CI; for _v in $(env | sed -n 's/^\(GITHUB_[A-Z_]*\)=.*/\1/p'); do unset "$_v"; done

fp_die() { t_fail "$1"; t_done; exit 1; }
fp_try() { "$@" || { sleep 2; "$@"; } || { sleep 5; "$@"; }; }   # a download gets three tries

# fp_yard: the pinned Yard in $YARD. FP_STANDIN=1 where this shell may not write a `.env.*` file (the confinement closes them
# to writes too): the project then carries `.env-example`, and fp_at gives the name on disk. CI is never confined: a FAIL there.
fp_at() { # <path by its real name> -> the path on disk
  [ "$FP_STANDIN" = 0 ] || case "$1" in */.env) printf '%s' "${1%/.env}/.env-real"; return ;; */.env.*) printf '%s' "${1%/.env.*}/.env-${1##*/.env.}"; return ;; esac
  printf '%s' "$1"
}
fp_yard() {
  command -v uv >/dev/null 2>&1 || fp_die "uv is not on PATH: neither Yard nor its gates can run"
  FP_PIN="$(sed -n 's/^# yard_commit: *\([0-9a-f]\{40\}\)$/\1/p' "$T_ROOT/vendor/scaffolder/MANIFEST.tsv")"
  [ -n "$FP_PIN" ] || fp_die "vendor/scaffolder/MANIFEST.tsv names no yard_commit"
  YARD="$T_TMP/yard"; mkdir -p "$YARD"; git init -q "$T_TMP/yard.git"
  fp_try git -C "$T_TMP/yard.git" fetch -q --depth 1 "$FP_FROM" "$FP_PIN" 2> "$T_TMP/fetch.err" \
    || fp_die "Yard at $FP_PIN cannot be fetched from $FP_FROM, so nothing was tested: $(tail -n 1 "$T_TMP/fetch.err")"
  git -C "$T_TMP/yard.git" archive "$FP_PIN" | tar -x -C "$YARD"
  FP_STANDIN=0
  if ! (: > "$T_TMP/.env.probe") 2>/dev/null; then
    FP_STANDIN=1
    mv "$YARD/templates/base/dot_env.example.tmpl" "$YARD/templates/base/dot_env-example.tmpl"
    printf '  note: this shell may not write .env* files, so .env-example stands in for .env.example, and .env-real for .env\n'
  fi
}

# fp_project <dir>: a fresh project, as a person makes one: made and put under git, nothing committed yet.
fp_project() {
  mkdir -p "$(dirname "$1")"
  fp_try env PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$YARD/src" uv run -q --no-project --with 'rich>=13.7' python -m project_init "$1" \
    --non-interactive --preset core --language python --name fresh --description fresh > "$T_TMP/scaffold.log" 2>&1 \
    || fp_die "Yard could not make a project: $(tail -n 1 "$T_TMP/scaffold.log")"
  git -C "$1" init -q -b main; git -C "$1" config user.name fresh; git -C "$1" config user.email fresh@example.invalid
}

# fp_tools <project>: just and zizmor at the versions the project's own CI pins, and shfmt, so its lint skips none of them.
# shfmt has a pin here: PyPI holds no build of the version the project names. gitleaks is the machine's own; before 8.19 it
# spells the scan that the git hook asks for `protect`, so there a two-line wrapper passes the hook's call on.
fp_tools() {
  _ci="$1/.github/workflows/ci.yml"
  _j="$(sed -n 's/^ *just-version: *"\([0-9.]*\)".*/\1/p' "$_ci" | head -n 1)"; _z="$(sed -n 's/^ *ZIZMOR_VERSION: *\([0-9.]*\).*/\1/p' "$_ci" | head -n 1)"
  [ -n "$_j" ] && [ -n "$_z" ] || fp_die "the project's ci.yml no longer pins just ('$_j') and zizmor ('$_z') where this reads them"
  for _t in "rust-just==$_j" "zizmor==$_z" shfmt-py==3.13.0.3; do
    fp_try env UV_TOOL_DIR="$T_TMP/uv-tools" UV_TOOL_BIN_DIR="$T_BIN" uv tool install -q "$_t" > "$T_TMP/tool.log" 2>&1 \
      || fp_die "$_t cannot be installed: $(tail -n 1 "$T_TMP/tool.log")"
  done
  _g="$(command -v gitleaks)" || fp_die "gitleaks is not on PATH: the project's commit hook refuses every commit without it"
  if ! gitleaks git --help >/dev/null 2>&1; then
    printf '#!/bin/sh\n[ "$1" = git ] || exec "%s" "$@"\nshift; for a in "$@"; do shift; [ "$a" = --pre-commit ] || set -- "$@" "$a"; done; exec "%s" protect "$@"\n' "$_g" "$_g" > "$T_BIN/gitleaks"
    chmod +x "$T_BIN/gitleaks"
  fi
}

# fp_harbor <cfg> <project> [all]: Harbor's own installers into a scratch config dir: the permission rows, the floor and its stop gate,
# the prod guard from Yard. `all` adds the runtime and the notes. FP_SANDBOX is the composed sandbox block, core rows only.
fp_harbor() {
  mkdir -p "$1"; printf '{"permissions":{"allow":[],"deny":[]}}\n' > "$1/settings.json"
  # No managed file and no confinement marker of the box: a guard skips what the marker says is covered.
  HARBOR_SCOPE_MANAGED_SETTINGS="$T_TMP/managed/managed-settings.json"; export HARBOR_SCOPE_MANAGED_SETTINGS
  PORT_ROOT="$HOME/port"; export PORT_ROOT; mkdir -p "$PORT_ROOT" "$T_TMP/managed"
  _ins="deploy-harden.sh admission-install.sh"; [ "${3:-}" != all ] || _ins="$_ins deploy-runtime-install.sh context-injection-install.sh"
  for _i in $_ins prod-guard-install.sh; do
    _x=''; [ "$_i" != admission-install.sh ] || _x=--with-stop-gate
    CLAUDE_CONFIG_DIR="$1" PROJECT_INIT_SRC="$YARD" sh "$T_ROOT/bin/$_i" --apply --dir "$1" $_x > "$T_TMP/$_i.log" 2>&1 \
      || fp_die "$_i failed: $(grep FAIL "$T_TMP/$_i.log" | head -n 1)"
  done
  # The stop gate's rule on untested code is off without this library, which the runtime installer ships: `all` runs that one, else this stands in for it.
  [ "${3:-}" = all ] || ! grep -q '^FILES=.* library-git-safe\.sh ' "$T_ROOT/bin/deploy-runtime-install.sh" || cp "$T_ROOT/bin/library-git-safe.sh" "$1/bin/"
  # Yard's two plugins, on record for the project as Claude Code keeps them: a rule of ours may ask which gates a repo brings.
  mkdir -p "$1/plugins"
  jq -n --arg p "$2" --arg y "$YARD/plugins" '[{scope: "project", projectPath: $p}] as $r
    | {version: 2, plugins: ({} | .["project-init-workflow@project-init"] = ($r | map(.installPath = $y + "/project-init-workflow"))
      | .["project-init-lifecycle@project-init"] = ($r | map(.installPath = $y + "/project-init-lifecycle")))}' > "$1/plugins/installed_plugins.json"
  FP_SANDBOX="$T_TMP/sandbox.json"
  HARBOR_DEPLOY_CONFINEMENT_PRIVATE='' HARBOR_DEPLOY_CONFINEMENT_OS=Darwin sh "$T_ROOT/bin/deploy-confinement.sh" --compose > "$FP_SANDBOX"
}

# fp_judge <settings.json> < absolute paths -> `open` or `closed` TAB path: may a confined command read it? SIMULATED: no sandbox
# runs here (a confined shell starts no other, and on Linux it skips a pattern with no fixed first folder). Its documented rule: a Read
# deny closes its match and all below it; an allowRead row opens the path it names, and only from a deny that covers that name.
fp_judge() {
  jq -Rr --arg home "$HOME" --slurpfile s "$1" --slurpfile b "$FP_SANDBOX" '
    def re: gsub("(?<c>[.^$+{}()|\\\\])"; "\\\(.c)") | gsub("\\*\\*/"; "\u0001") | gsub("\\*\\*"; "\u0002") | gsub("\\*"; "[^/]*")
      | gsub("\\?"; "[^/]") | gsub("\u0001"; "(.*/)?") | gsub("\u0002"; ".*");
    def abs: sub("^~/"; $home + "/") | sub("^//"; "/");
    [($s[0].permissions.deny[] | select(startswith("Read(")) | .[5:-1]), ($b[0].filesystem.denyRead // [] | .[])
      | abs | sub("/\\*\\*$"; "") | "^" + re + "(/.*)?$"] as $deny
    | [$b[0].filesystem.allowRead[] | abs | {name: ("^" + re + "$"), sample: gsub("\\*+"; "x")}] as $allow
    | . as $p | [$allow[] | . as $a | select($p | test($a.name)) | .sample] as $opens
    | (if any($deny[]; . as $d | ($p | test($d)) and (any($opens[]; test($d)) | not)) then "closed" else "open" end) + "\t" + $p'
}
fp_closed() { # <settings.json> <absolute path> -> open | closed; a link is resolved here, on the ground gates.test.sh gives
  _p="$2"; [ ! -L "$2" ] || _p="$(cd -P "$(dirname "$2")" && pwd)/$(readlink "$2")"
  printf '%s\n' "$_p" | fp_judge "$1" | cut -f1
}
# fp_close <settings.json> <project>: every file of the project that the rows close loses its read permission.
fp_close() {
  find "$2" -type f -not -path '*/.git/*' -not -path '*/.venv/*' > "$T_TMP/files"
  [ "$FP_STANDIN" = 0 ] || { sed -e 's|/\.env-real$|/.env|' -e 's|/\.env-\([a-z]*\)$|/.env.\1|' "$T_TMP/files" > "$T_TMP/files.real"; mv "$T_TMP/files.real" "$T_TMP/files"; }
  fp_judge "$1" < "$T_TMP/files" | sed -n "s/^closed$TAB//p" > "$T_TMP/closed"
  while IFS= read -r _f; do
    _f="$(fp_at "$_f")"; chmod 000 "$_f"
    ! cat "$_f" >/dev/null 2>&1 || fp_die "$_f can still be read: this suite cannot run as root"
  done < "$T_TMP/closed"
}

# fp_hooks <cfg> <project> <payload file> [<other stdin>] -> $T_TMP/said, one line per hook: owner TAB hook TAB verdict TAB text.
# Every hook that Harbor's settings and Yard's two plugins wire for this event, all at once, as Claude Code runs them.
# access-confinement is left out: it takes its home from the account, so on a confined box it would mint a real token.
fp_wired() { # <owner> <hooks json file> <event> <tool>
  jq -r --arg o "$1" --arg e "$3" --arg t "$4" '.hooks[$e][]? | (.matcher // "") as $m
    | select($t == "" or $m == "" or $m == "*" or ($t | test("^(" + $m + ")$"))) | .hooks[] | select(.type == "command") | [$o, .command] | @tsv' "$2"
}
fp_name() { for _w in "$@"; do case "$_w" in -*) ;; *) _nm="${_w##*/}" ;; esac; done; printf '%s' "$_nm"; }   # the script a wired command ends in
fp_hooks() {
  _fpc="$1"; _fpp="$2"; _fpe="$3"; _fpi="${4:-$3}"; _d="$T_TMP/ran"; rm -rf "$_d"; mkdir -p "$_d"
  _e="$(jq -r .hook_event_name "$_fpe")"; _t="$(jq -r '.tool_name // ""' "$_fpe")"
  { fp_wired harbor "$_fpc/settings.json" "$_e" "$_t"; for _pl in "$YARD"/plugins/*/hooks/hooks.json; do fp_wired "yard:$_pl" "$_pl" "$_e" "$_t"; done; } \
    | grep -v '/access-confinement\.sh' > "$_d/list"
  _n=0; set --
  while IFS="$TAB" read -r _o _c; do
    _n=$((_n + 1)); _r=''; case "$_o" in yard:*) _r="${_o#yard:}"; _r="${_r%/hooks/hooks.json}" ;; esac
    ( cd "$_fpp" && CLAUDE_CONFIG_DIR="$_fpc" CLAUDE_PROJECT_DIR="$_fpp" CLAUDE_PLUGIN_ROOT="$_r" bash -c "$_c" < "$_fpi" > "$_d/$_n.out" 2> "$_d/$_n.err"; echo $? > "$_d/$_n.rc" ) &
    # shellcheck disable=SC2046 # the words of the wired command, split on purpose
    set -- "$@" --arg "w$_n" "${_o%%:*}$TAB$(fp_name $(printf '%s' "$_c" | tr -d '"'))" --rawfile "o$_n" "$_d/$_n.out" --rawfile "e$_n" "$_d/$_n.err" --rawfile "r$_n" "$_d/$_n.rc"
  done < "$_d/list"
  wait
  jq -rn --argjson n "$_n" "$@" '$ARGS.named as $a | range(1; $n + 1) | tostring | . as $i
    | $a["o" + $i] as $o | $a["e" + $i] as $e | ($a["r" + $i] | rtrimstr("\n")) as $rc | ($o | fromjson? // null) as $j
    | (if ($j | type) == "object" then $j else {} end) as $h
    | ([$h.hookSpecificOutput.permissionDecisionReason, $h.reason, $h.hookSpecificOutput.additionalContext, $h.systemMessage] | map(select(. != null)) | unique | join(" ")) as $x
    | (if ($j | type) == "object" then $x else $o end) as $x | ($h.hookSpecificOutput.permissionDecision // $h.decision // "") as $v
    | (if $rc == "2" then ["block", $x + " " + $e] elif $rc != "0" then ["error-" + $rc, $e] elif $v != "" then [$v, $x] elif ($x | test("[^ \n]")) then ["note", $x] else ["silent", ""] end) as $r
    | $a["w" + $i] + "\t" + $r[0] + "\t" + ($r[1] | gsub("[\n\t]"; " "))' > "$T_TMP/said"
}
# fp_event <event> <tool or ""> <project> <transcript> <json: the tool's input, or the event's own fields> -> $T_TMP/event.json
fp_event() {
  FP_N=$(($(cat "$T_TMP/events" 2>/dev/null || echo 0) + 1)); echo "$FP_N" > "$T_TMP/events"   # a file: a caller may be a subshell; a gate speaks once per session
  jq -cn --arg e "$1" --arg t "$2" --arg d "$3" --arg x "$4" --argjson i "$5" --arg s "fresh-$$-$FP_N" \
    '{session_id: $s, transcript_path: $x, cwd: $d, hook_event_name: $e, permission_mode: "default"}
     + (if $t == "" then $i else {tool_name: $t, tool_use_id: "toolu_fresh", tool_input: $i} end)' > "$T_TMP/event.json"
}
# What stops the call: a refusal, a question, or a hook that broke.
fp_refused() { awk -F'\t' '$3 == "block" || $3 == "deny" || $3 == "ask" || $3 ~ /^error-/ { print $1 " " $2 " " $3 ": " substr($4, 1, 200) }' "$T_TMP/said"; }
