#!/usr/bin/env sh
# member-managed.sh (harbor#1278) — the managed settings of a member laptop, composed as JSON. Writes nothing, needs no root.
#   sh member-managed.sh --hub <owner/name> --login <github login> [--user <name>] [--root <dir>] [--mcp-allow <file>] [--deny-host <host>] [--allow-host <host>]...
#   sh member-managed.sh --where                 the managed root, then the managed settings file, for this OS
#   sh member-managed.sh --higher-source         each policy source that would silently beat the file; exit 1 when there is one
#   sh member-managed.sh --mcp-servers <file> [--root <dir>]   managed-mcp.json for the connectors of a verified policy (member.connectors); exit 2 on a row that does not compose
#   --allow-claudeai-mcps sets allowAllClaudeAiMcps in the settings: the install passes it when the policy declares connectors, so claude.ai connectors keep loading beside managed-mcp.json
#   --github-reads allows the GitHub connector's read tools (contracts/member-github-mcp.tsv, `read-*` rows): the install passes it when the policy declares that connector
# --mcp-allow names a JSON array of allowedMcpServers entries; with none, no MCP server a person adds may load.
# The `sandbox` block is deploy-confinement.sh's composition, strict; this adds only what a member needs on top of it.
# --deny-host names the hub's support relay; upterm's public relay is always denied too, so the agent's shell can't reach a session (contracts/hub.md).
# --allow-host adds a host from signed policy `hosts` to the sandbox's allowlist, beside contracts/confinement-hosts.txt and contracts/member-hosts.txt, and, off WSL,
# a managed WebFetch(domain:<host>) allow row, so a fetch the admin signed for doesn't ask each time: allowManagedPermissionRulesOnly keeps no person's "always" (S11).
# A managed file is the lowest admin source and Claude Code warns about nothing it skips, so --higher-source runs before any write (F10).
# Server-managed policy can't be seen from the laptop before sign-in: docs/how-to/member-install.md has IT read `Setting sources` in /status for it.
# HARBOR_MEMBER_OS (Darwin, Linux, WSL) and HARBOR_MEMBER_PREFS_DIR are test seams, refused under root with HARBOR_SCOPE_MANAGED_SETTINGS.
set -eu
HERE="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
LOG_FD=2; export LOG_FD   # stdout is the JSON
. "$HERE/library-log.sh"
log_init member-managed

# onFailure needs 2.1.295 (bin/deploy-install-lib.sh, il_onfailure); wslInheritsWindowsSettings needs 2.1.282, so this one covers both, and bare `*` in WebFetch(domain:) at 2.1.186.
MEMBER_MIN_VERSION=2.1.295
# W2: off by decision on #1278. The docs grey out the WSL entry with Local, so this stays false, and a Local session fails closed:
# the managed hook can't run there and onFailure block refuses every tool call. True only if the Windows test shows WSL survives.
MEMBER_DISABLE_LOCAL=false
# W6: allowlist by decision on #1278 (2026-11-07, reversing open): the core and member host lists plus signed policy `hosts`, fixed at install.
# open adds a managed WebFetch(domain:*), which lets sandboxed commands reach any host: reversed because deniedDomains matches names only (member-install.md).
MEMBER_NETWORK=allowlist
# harbor#1581 (operator, 2026-11-19): on WSL the distro is the sandbox. The network is open, the whole home is writable, and a command
# outside the sandbox (sudo, a system write) runs after the person's Yes. Windows stays out of reach: C: read-only and no interop
# (member-install.sh, /etc/wsl.conf), and the floor sits in C:\Program Files, which root in the distro can't write.
MEMBER_WSL_OPEN=true
# harbor#1727 (operator, 2026-12-07): on macOS too a command may leave the sandbox after the person's Yes: git with the stored token, npm's cache and a dev
# server can't work inside it. Nothing else opens: the network stays a list, and the home stays unwritable, so there is nothing to plant that runs outside unasked.
MEMBER_DARWIN_RETRY=true
# harbor#1278 (X2, operator 2026-12-09): on macOS the package tools' own folders are writable too, named one by one, so an install that only fills its cache
# stays inside the sandbox. Never `~` itself, LaunchAgents, Preferences, an rc file or a credential file: those run or are read outside the sandbox unasked.
# Never ~/.local/bin either: it is on many a PATH, so a program a confined command writes there can later run outside it (as on WSL).
MEMBER_DARWIN_HOME_WRITE='~/.npm ~/.bun/install/cache ~/.cargo/registry ~/.cargo/git ~/go/pkg/mod ~/Library/Caches/pip'
# What stays unwritable in a WSL home: anything Claude Code or a login shell runs outside the sandbox with no prompt (PATH, rc files,
# git config and hooks, which Claude Code's own git reads, and its install), so a sandboxed command can't plant its way out and on to sudo.
MEMBER_WSL_HOME_DENY='~/.local/bin ~/bin ~/.local/share/claude ~/.claude.json ~/.profile ~/.bashrc ~/.bash_profile ~/.bash_login ~/.bash_logout ~/.zshrc ~/.zprofile ~/.zshenv ~/.gitconfig ~/.config/git ~/.config/systemd ~/.ssh ~/**/.git/hooks ~/**/.git/config ~/**/.claude/skills ~/**/.claude/agents ~/**/.claude/commands'
# N2 (harbor#1278): every hook starts from `env -i` and these names alone, each passed only when set. macOS /bin/sh is bash 3.2, which defines an exported
# function from the environment before any line of ours runs. Data only: the floor reads the role from member.conf and the proxy and CA from the managed file.
# No bus names: the hub token on Linux and WSL is bin/secret's file store under HOME, which needs no Secret Service (W7).
MEMBER_HOOK_ENV='HOME USER LOGNAME LANG LC_ALL LC_CTYPE TMPDIR CLAUDE_PROJECT_DIR CLAUDE_CONFIG_DIR'

# member_refuse_override <uid> -> 1 and a FAIL when root is handed a path or OS override: sudo -E would let it aim a root write.
member_refuse_override() {
  [ "$1" -eq 0 ] || return 0
  for _v in HARBOR_SCOPE_MANAGED_SETTINGS HARBOR_MEMBER_OS HARBOR_MEMBER_PREFS_DIR HARBOR_MEMBER_ROOT; do
    eval "_s=\${$_v:-}"
    [ -z "$_s" ] && continue
    log_fail "$_v is set under root: refusing a caller-chosen target"
    log_fix "sudo env -u $_v sh $0"; return 1
  done
}
# member_os -> Darwin, Linux or WSL. WSL needs the Windows policy chain, so it is told apart from Linux here and nowhere else.
member_os() {
  if [ -n "${HARBOR_MEMBER_OS:-}" ]; then printf '%s' "$HARBOR_MEMBER_OS"; return 0; fi
  case "$(uname -s)" in
    Darwin) printf Darwin ;;
    *) if [ -n "${WSL_DISTRO_NAME:-}" ] || grep -qi microsoft /proc/version 2>/dev/null; then printf WSL; else printf Linux; fi ;;
  esac
}
# member_settings <os> -> the managed settings file. The override moves it for tests, and the root with it.
member_settings() {
  if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then printf '%s' "${HARBOR_SCOPE_MANAGED_SETTINGS}"; return 0; fi
  case "$1" in
    Darwin) printf '%s' '/Library/Application Support/ClaudeCode/managed-settings.json' ;;
    # W4: /mnt/c is the Windows chain, writable only by a Windows admin. If scripts can't run from it, this and member_root move.
    WSL) printf '%s' '/mnt/c/Program Files/ClaudeCode/managed-settings.json' ;;
    *) printf '%s' '/etc/claude-code/managed-settings.json' ;;
  esac
}
# member_root <os> -> the managed root: always the sibling `harbor` of the settings file.
member_root() { _mr="$(member_settings "$1")"; printf '%s/harbor' "${_mr%/*}"; }

# member_protected <managed root> <port root> -> one path per line: every file that carries a hook or an env value, and the hub state.
# `~/` is the home, `**/` any project, `/` absolute. A folder ends in `/`. One list feeds both the Edit rows and denyWrite, so they can't part (F1).
member_protected() {
  printf '%s\n' \
    '~/.claude/settings.json' '~/.claude/settings.local.json' '~/.claude.json' '~/.claude/hooks/' '~/.claude/plugins/' '~/.claude/bin/' '~/.claude/session-env/' \
    '**/.claude/settings.json' '**/.claude/settings.local.json' '**/.claude/hooks/' '**/.agents/hooks/' '**/.mcp.json' '**/.git/hooks/' '**/.git/config' '**/.envrc' \
    '~/.profile' '~/.bashrc' '~/.bash_profile' '~/.bash_login' '~/.zshrc' '~/.zshenv' '~/.zprofile' '~/.zlogin' '~/.pam_environment' '~/.config/environment.d/' \
    '~/.gitconfig' '~/.config/git/' \
    '~/.local/state/harbor/hub/' '~/.local/share/secret/' \
    "$2/harbor-private/" \
    "$1/" "${1%/*}/managed-settings.json" "${1%/*}/managed-settings.d/" "${1%/*}/harbor-confinement" "${1%/*}/CLAUDE.md" "${1%/*}/managed-mcp.json"
  case "$1" in /mnt/*) printf '%s\n' /etc/claude-code/CLAUDE.md /etc/claude-code/managed-mcp.json ;; esac   # WSL: the in-distro copies (bin/member-install.sh)
}
# Every row as its `Edit(...)` rule. Never Write(...): the harness accepts those and never consults them (M10, bin/admission-deny.sh).
member_edit_rows() {
  sed -e 's|^/|//|' -e 's|^\*\*/|//**/|' -e 's|/$|/**|' -e 's|^|Edit(|' -e 's|$|)|'
}
# Every row as a sandbox path: a project row stays inside the write zone, the only place a confined command can reach it.
member_sandbox_rows() { # <port root>
  sed -e "s|^\*\*/|$1/**/|" -e 's|/$||'
}
# member_kill_switches <env.tsv> -> `name<TAB>pinned value` per kill-switch row: derived, so a new one is pinned without an edit here.
# A switch is pinned to 0; a mode such as HARBOR_ADMISSION_SG3 (off, warn, block) has no 0, so it is pinned to its default.
member_kill_switches() { awk -F'\t' '$3 == "kill-switch" && $1 ~ /^HARBOR_/ { print $1 "\t" ($4 ~ /^[a-z]+$/ ? $4 : "0") }' "$1"; }

# member_denied_hosts <extra host> -> the relays closed to a sandboxed command, as a JSON array: the public one always, and the hub's own.
member_denied_hosts() {
  _dh="$(awk -F'\t' '$1 == "public-relay" { print $2; exit }' "$HERE/../contracts/support-upterm.tsv")"
  [ -n "$_dh" ] || { log_fail "contracts/support-upterm.tsv has no public-relay row to deny"; log_nofix "contracts/support-upterm.tsv"; return 1; }
  printf '%s\n%s\n' "$_dh" "$1" | jq -R . | jq -s -c 'map(select(length > 0)) | unique'
}
# member_hosts_bad -> each stdin line that isn't one host in allowedDomains shape: at most one leading `*.`, two labels or more, never a bare `*`.
member_hosts_bad() { awk 'length($0) > 253 || $0 !~ /^(\*\.)?[a-z0-9-]+(\.[a-z0-9-]+)+$/'; }
# member_allowed_hosts <policy hosts, one per line> -> contracts/member-hosts.txt's rows and the policy's, as a JSON array; 1 on a row of the wrong shape.
member_allowed_hosts() {
  _ah="$HERE/../contracts/member-hosts.txt"
  [ -f "$_ah" ] || { log_fail "$_ah is missing, and the member allowlist starts there"; log_nofix "contracts/member-hosts.txt"; return 1; }
  _ar="$({ sed -e 's/#.*//' -e 's/[[:space:]]*$//' "$_ah"; printf '%s\n' "$1"; } | sed '/^[[:space:]]*$/d')"
  _bad="$(printf '%s\n' "$_ar" | sed '/^$/d' | member_hosts_bad)"
  [ -z "$_bad" ] || { log_fail "an allowed host that does not compose: $(printf '%s' "$_bad" | tr '\n' ' ')"; log_nofix "contracts/member-hosts.txt or policy hosts (contracts/hub.md)"; return 1; }
  printf '%s\n' "$_ar" | jq -R . | jq -s -c 'map(select(length > 0)) | unique'
}
# The events a hub pack's rules may use (harbor#1278). Which hub rules exist is the signed hub's, unknown here, so the engine stands on every event a "which
# tool when" note needs: the session's start, a prompt, a helper's start and each tool call (a rule's own `tool:` and `when:` still decide whether it speaks).
MEMBER_HUB_RULE_EVENTS='SessionStart UserPromptSubmit SubagentStart PreToolUse'

# member_rule_events <contracts dir> -> JSON {"<event>": "<matcher or ->"}: the events the engine is wired on, derived from the listed packs.
# A tool event takes the union of the packs' `tool:` values, or `*` when any pack on it names none. Empty list, empty object: nothing is wired.
member_rule_events() {
  _re_root="$(CDPATH='' cd -- "$1/.." && pwd)"
  awk -F'\t' '$1 !~ /^#/ && $1 != "id" && $1 != "" { print $1 }' "$1/member-context-rules.tsv" | while IFS= read -r _id; do
    _pk="$_re_root/contracts/member-rules/$_id.md"   # the member variant: what a member reads is plain, and the shared rule is the dev box's
    [ -f "$_pk" ] || _pk="$(find "$_re_root/context-rules" -maxdepth 2 -name "$_id.md" 2>/dev/null | head -1)"
    [ -n "$_pk" ] || { echo "MISSING $_id"; continue; }
    awk -v id="$_id" 'NR==1 { next } /^---/ { exit } /^event:/ { sub(/^event:[ \t]*/, ""); e = $0 } /^tool:/ { sub(/^tool:[ \t]*/, ""); t = $0 } /^(run|spoke):/ { r = 1 }
      END { printf "%s\t%s\t%s\t%s\n", id, e, (t == "" ? "-" : t), (r ? "script" : "") }' "$_pk"
  done | awk -F'\t' '
    $1 == "MISSING" || $0 ~ /^MISSING/ { print "ERR\t" $0; next }
    $4 == "script" { print "ERR\t" $1 " has run: or spoke:"; next }
    $2 == "" { print "ERR\t" $1 " names no event"; next }
    { if ($3 == "-") any[$2] = 1
      else { n = split($3, tl, "|"); for (i = 1; i <= n; i++) if (!((($2) SUBSEP tl[i]) in seen)) { seen[$2, tl[i]] = 1; m[$2] = (m[$2] == "" ? tl[i] : m[$2] "|" tl[i]) } }
      ev[$2] = 1 }
    END { for (e in ev) print "EV\t" e "\t" ((e in any) || m[e] == "" ? "-" : m[e]) }'
}
# member_compose <os> <root> <hub> <login> <user> <mcp json> [<relay host>] [<policy hosts, one per line>] -> the managed settings on stdout
member_compose() {
  _mc_relays="$(member_denied_hosts "${7:-}")" || return 1
  _mc_hosts="$(member_allowed_hosts "${8:-}")" || return 1
  case "$2" in *\'*) log_fail "the managed root $2 holds a quote, and it goes into a hook command"; log_nofix "contracts/hub.md, the managed root"; return 1 ;; esac
  _mc_args='--compose --member'
  # shellcheck disable=SC2086 # _mc_args is two fixed flags; the user name is its own quoted word
  if [ -n "$5" ]; then _mc_block="$(sh "$HERE/deploy-confinement.sh" $_mc_args --user "$5")" || return 1
  else _mc_block="$(sh "$HERE/deploy-confinement.sh" $_mc_args)" || return 1; fi
  case "$MEMBER_NETWORK" in open) _mc_open=true ;; allowlist) _mc_open=false ;; *) log_fail "MEMBER_NETWORK is $MEMBER_NETWORK, not open or allowlist"; log_nofix "bin/member-managed.sh"; return 1 ;; esac
  _mc_wsl=false; [ "$1" != WSL ] || [ "$MEMBER_WSL_OPEN" != true ] || { _mc_wsl=true; _mc_open=true; }
  _mc_retry="$_mc_wsl"; [ "$1" != Darwin ] || _mc_retry="$MEMBER_DARWIN_RETRY"
  set -f   # the rows are patterns, never globbed here
  # shellcheck disable=SC2086 # a space-separated word list by design
  _mc_hdeny="$(printf '%s\n' $MEMBER_WSL_HOME_DENY | jq -R . | jq -s -c .)"
  _mc_dwrite='[]'
  # shellcheck disable=SC2086 # a space-separated word list by design
  [ "$1" != Darwin ] || _mc_dwrite="$(printf '%s\n' $MEMBER_DARWIN_HOME_WRITE | jq -R . | jq -s -c .)"
  set +f
  # S11: one WebFetch row per signed policy host, never the core or member rows (those serve package tools), and never `domain:*`.
  _mc_fetch="$(printf '%s\n' "${8:-}" | sed '/^[[:space:]]*$/d' | jq -R '"WebFetch(domain:" + . + ")"' | jq -s -c .)"
  # S3: the GitHub connector's read tools, from the pinned release's own list. Its writers keep asking.
  _mc_reads='[]'
  if [ "${GITHUB_READS:-false}" = true ]; then
    _mc_reads="$(awk -F'\t' '$1 ~ /^read-/ && $2 ~ /^[a-z][a-z0-9_]*$/ { print "mcp__github__" $2 }' "$HERE/../contracts/member-github-mcp.tsv" | jq -R . | jq -s -c .)"
    [ "$_mc_reads" != '[]' ] || { log_fail "contracts/member-github-mcp.tsv lists no read tool to allow"; log_nofix "contracts/member-github-mcp.tsv"; return 1; }
  fi
  # X1: the issue writers are denied whatever the policy's flags or the token reach, so no agent writes on the board (the hub's Issues).
  _mc_iw="$(awk -F'\t' '$1 ~ /^deny-/ && $2 ~ /^[a-z][a-z0-9_]*$/ { print "mcp__github__" $2 }' "$HERE/../contracts/member-github-mcp.tsv" | jq -R . | jq -s -c .)"
  [ "$_mc_iw" != '[]' ] || { log_fail "contracts/member-github-mcp.tsv lists no issue writer to deny"; log_nofix "contracts/member-github-mcp.tsv"; return 1; }
  _mc_port="$(printf '%s' "$_mc_block" | jq -r '.filesystem.allowWrite[0]')"   # the first write row is @PORT_ROOT@ (contracts/confinement-paths.txt)
  case "$_mc_port" in /*) ;; *) log_fail "the composed sandbox names no workspace: $_mc_port"; log_nofix "contracts/confinement-paths.txt"; return 1 ;; esac
  _mc_rows="$(member_protected "$2" "$_mc_port")"
  _mc_edit="$(printf '%s\n' "$_mc_rows" | member_edit_rows | jq -R . | jq -s -c .)"
  _mc_deny="$(printf '%s\n' "$_mc_rows" | member_sandbox_rows "$_mc_port" | jq -R . | jq -s -c .)"
  # S1: a person's skills, agents and commands are written by the file tools, which refuse a hooks: key; a command never writes them.
  # Sandbox rows only: as Edit rows they would stop the file tools too.
  _mc_tools="$(for _t in skills agents commands; do printf '%s\n' "**/.claude/$_t/" "~/.claude/$_t/"; done | member_sandbox_rows "$_mc_port" | jq -R . | jq -s -c .)"
  _mc_kill="$(member_kill_switches "$HERE/../contracts/env.tsv" | jq -R . | jq -s -c .)"
  # No allowed row may admit a relay: deniedDomains wins by name, but an allowed wildcard over a relay is a list that says two things.
  _mc_clash="$(jq -n -r --argjson a "$_mc_hosts" --argjson d "$_mc_relays" '[$a[] as $r | $d[] as $h | select($r == $h or (($r | startswith("*.")) and ($h | endswith($r[1:])))) | $r] | unique | .[]')"
  [ -z "$_mc_clash" ] || { log_fail "an allowed host admits a support relay: $(printf '%s' "$_mc_clash" | tr '\n' ' ')"; log_nofix "contracts/member-hosts.txt or policy hosts; the relay stays denied (contracts/hub.md)"; return 1; }
  [ "$_mc_kill" != '[]' ] || { log_fail "contracts/env.tsv names no kill switch to pin"; log_nofix "contracts/env.tsv"; return 1; }
  _mc_ev="$(member_rule_events "$HERE/../contracts")"
  case "$_mc_ev" in *ERR*) log_fail "contracts/member-context-rules.tsv: $(printf '%s\n' "$_mc_ev" | awk -F'\t' '$1 == "ERR" { print $2 }' | tr '\n' ' ')"; log_nofix "contracts/member-context-rules.tsv"; return 1 ;; esac
  _mc_rules="$(printf '%s\n' "$_mc_ev" | awk -F'\t' '$1 == "EV" { print $2 "\t" $3 }' | jq -R 'split("\t") | {key: .[0], value: .[1]}' | jq -s -c 'from_entries')"
  _mc_rules="$(printf '%s' "$_mc_rules" | jq -c --arg ev "$MEMBER_HUB_RULE_EVENTS" 'reduce ($ev | split(" ")[]) as $e (.; .[$e] = "-")')"
  jq -n --argjson block "$_mc_block" --argjson edit "$_mc_edit" --argjson deny "$_mc_deny" --argjson kill "$_mc_kill" --argjson mcp "$6" --argjson relays "$_mc_relays" \
     --argjson hosts "$_mc_hosts" --argjson rules "$_mc_rules" \
     --arg q "'" --arg root "$2" --arg hub "$3" --arg login "$4" --arg min "$MEMBER_MIN_VERSION" --argjson local "$MEMBER_DISABLE_LOCAL" --argjson claudeai "${CLAUDEAI_MCPS:-false}" \
     --argjson open "$_mc_open" --arg port "$_mc_port" --arg keep "$MEMBER_HOOK_ENV" --argjson wsl "$_mc_wsl" --argjson retry "$_mc_retry" --argjson hdeny "$_mc_hdeny" \
     --argjson dwrite "$_mc_dwrite" --argjson fetch "$_mc_fetch" --argjson reads "$_mc_reads" \
     --argjson iw "$_mc_iw" --argjson tooldirs "$_mc_tools" '
    # Absolute: a settings env reaches every hook, and a bare `sh` resolved from its PATH could exit 0 for a hook that never ran (#1278).
    # From an empty environment: an inherited exported function would run before the floor does (N2).
    ("/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin "
      + ($keep | split(" ") | map("${" + . + ":+\"" + . + "=$" + . + "\"}") | join(" "))
      + " /bin/sh " + $q + $root + "/bin/") as $sh |
    {type: "command", command: ($sh + "member-post.sh" + $q)} as $post |
    {type: "command", command: ($sh + "member-session.sh" + $q)} as $session |
    {type: "command", command: ($sh + "member-upgrade.sh" + $q)} as $upgrade |
    # member.tools-sync: own tools go to the private repo at Stop. Bounded inside, always exit 0, writes nothing on stdout.
    {type: "command", command: ($sh + "member-tools.sh" + $q + " push"), timeout: 20} as $tools |
    {type: "command", command: ($sh + "member-tests.sh" + $q)} as $tests |
    {type: "command", command: ($sh + "member-tests.sh" + $q + " snap")} as $testsnap |
    {type: "command", command: ($sh + "hub-approval.sh" + $q + " note UserPromptSubmit")} as $note |
    # A company update is said while Claude is in use, at most once in 2 hours (member-session.sh remind); the fetch inside is bounded at 8 seconds.
    {type: "command", command: ($sh + "member-session.sh" + $q + " remind"), timeout: 15} as $remind |
    # The context rules: the engine in member mode, handed the root as an argument so no environment value can aim it at a repo.
    {type: "command", command: ($sh + "injection-rule.sh" + $q + " --member-root " + $q + $root + $q)} as $engine |
    # After the existing entries of each event, so the dispatcher stays hooks.PreToolUse[0]. A tool event takes the derived matcher.
    ($rules | to_entries | map({key: .key, value: [(if (.key | IN("PreToolUse", "PostToolUse", "PostToolUseFailure")) then {matcher: (if .value == "-" then "*" else .value end), hooks: [$engine]} else {hooks: [$engine]} end)]}) | from_entries) as $ctx |
    {wslInheritsWindowsSettings: true,
     allowManagedHooksOnly: true,
     # The Claude Code docs name allowManagedHooksOnly as "run only the hooks your organization deploys" and list statusLine as settable from any file: a statusLine in a project file would
     # run its command beside the floor. A managed value wins over every file, so it is pinned to a command that prints nothing.
     statusLine: {type: "command", command: "/usr/bin/true"},
     allowManagedPermissionRulesOnly: true,
     allowManagedMcpServersOnly: true,
     allowedMcpServers: $mcp,
     requiredMinimumVersion: $min,
     disableSideloadFlags: true,
     sshHostAllowlist: [],
     # W10: a WSL session opens in the home folder and no setting moves it (docs/how-to/member-install.md), so the workspace is a working directory from anywhere.
     permissions: ({disableBypassPermissionsMode: "disable", deny: ($edit + ["Read(//proc/**)", "Edit(**/.claude/settings*.json)", "Edit(**/.mcp.json)"] + $iw), additionalDirectories: [$port]}
                   + ((if $open then ["WebFetch(domain:*)"] else $fetch end) + $reads | if length > 0 then {allow: .} else {} end)),
     env: ({HARBOR_MEMBER_ROLE: "member", HARBOR_HUB_REPO: $hub, HARBOR_MEMBER_LOGIN: $login, HARBOR_MEMBER_ROOT: $root}
           + ($kill | map(split("\t") | {key: .[0], value: .[1]}) | from_entries)),
     hooks: (({
       PreToolUse: [{matcher: "*", hooks: [{type: "command", command: ($sh + "member-dispatch.sh" + $q), onFailure: "block"}]}],
       PostToolUse: [{matcher: "*", hooks: [$post]}],
       PostToolUseFailure: [{matcher: "*", hooks: [$post]}],
       Stop: [{hooks: [$post, $upgrade, $tests, $tools]}],
       UserPromptSubmit: [{hooks: [$note, $testsnap, $remind]}],
       SessionStart: [{hooks: [$session]}],
       # The default is a shared 1.5 seconds, and member-session.sh bounds its send at 8: a slow send would be cancelled and wait for the next one.
       SessionEnd: [{hooks: [$session + {timeout: 15}]}]}
       | with_entries(.value += ($ctx[.key] // []))) as $merged | $ctx + $merged),
     sandbox: ($block
       # A project settings file or .mcp.json written by the agent in any folder is how a statusLine, an apiKeyHelper or an MCP server would start unsandboxed with its own command.
       | .filesystem.denyWrite = ((.filesystem.denyWrite + $deny + $tooldirs + ["**/.claude/settings*.json", "**/.mcp.json"]) | unique)
       # harbor#1278 (X4): the Edit and Write tools of a member write a CI workflow, so a sandboxed command may as well; the core row is for the operator box.
       | .filesystem.denyWrite |= map(select(endswith("/.github/workflows") | not))
       | .network.allowedDomains = (.network.allowedDomains + ($hosts - .network.allowedDomains))
       | .network.deniedDomains = (((.network.deniedDomains // []) + $relays) | unique)
       | .credentials.files = (.credentials.files + [{path: "~/.local/share/secret", mode: "deny"}])
       # The weaker nested sandbox swaps --unshare-pid and a fresh --proc for --bind /proc, which would show the environment of a connector server to a command.
       | .enableWeakerNestedSandbox = false
       # harbor#1581: on WSL the home is the work area, minus what would run outside the sandbox unasked.
       | if $wsl then .filesystem.allowWrite = ((.filesystem.allowWrite + ["~"]) | unique)
                      | .filesystem.denyWrite = ((.filesystem.denyWrite + $hdeny) | unique)
         else . end
       | .filesystem.allowWrite += ($dwrite - .filesystem.allowWrite)
       # On a Yes a command may leave the sandbox: WSL (harbor#1581) and macOS (harbor#1727), never Linux.
       | if $retry then .allowUnsandboxedCommands = true else . end)}
    + (if $local then {disableDesktopLocalSessions: true} else {} end)
    # Beside managed-mcp.json (exclusive MCP control) the claude.ai connectors would stop loading, so a laptop with connectors keeps them (operator, 2026-11-12).
    + (if $claudeai then {allowAllClaudeAiMcps: true} else {} end)'
}

# CONNECTORS (harbor#1278, lane I, control member.connectors). A colleague's API key reaches only an MCP server that Claude Code itself starts, through
# bin/member-mcp-launch.sh, which reads the key from the store. The list is the verified policy's `connectors`: name, ref (the store name), env (the
# variable the server reads), service (words for the person), command (the server, an absolute path first). Nothing here reads a file the agent can write.
# A KEYLESS row (harbor#1278, S4) is name, service and command alone: a server that needs no key, under the same launcher, jail and /opt/company-mcp/<name>/
# grammar. It is signed by the admin like any row; nothing a person adds, and no npx- or bunx-fetched server, can be one.
# member_connectors_bad <json> -> one line per problem, none when the list composes. The launcher and the person's put re-check the same rules.
member_connectors_bad() {
  printf '%s' "$1" | jq -r '
    def word: type == "string" and length >= 1 and length <= 500 and (test("[[:cntrl:]]") | not) and (contains("${") | not);
    def okname: type == "string" and test("^[A-Za-z0-9_-]{1,48}$");
    def okref: type == "string" and test("^[a-z0-9][a-z0-9._-]{0,63}$") and (test("^hub-") | not);
    def okenv: type == "string" and test("^[A-Z][A-Z0-9_]{0,63}$") and (test("^(PATH|HOME|SHELL|IFS|USER|LOGNAME|PWD|TMPDIR|LANG|ENV|BASH_ENV|CDPATH|LD_|DYLD_|PYTHON|NODE_|PERL|RUBY|GIT_|HARBOR_|CLAUDE|SSL_|CURL_)|PROXY") | not);
    def cword: type == "string" and length >= 1 and length <= 500 and (test("[[:cntrl:]]") | not) and (contains("${") | not);
    def nodots: ((split("/") | map(select(. == ".." or . == ".")) | length) == 0);
    def inf($n): type == "string" and startswith("/opt/company-mcp/" + $n + "/") and nodots;
    def banned: type == "string" and (IN("-e","-m","-c","-r","-p","--require","--import","--preload","--eval","--print") or test("^--(eval|require|import|preload|print)="));
    def plain: type == "string" and (contains("/") | not) and (startswith(".") | not) and (startswith("-") | not);
    def flagok: type == "string" and test("^--[A-Za-z0-9][A-Za-z0-9_-]*(=([^/.][^/]*)?)?$");
    def argok($n): inf($n) or plain or flagok;
    def bn: split("/") | last;
    def noway: IN("sh","bash","dash","zsh","ksh","ash","fish","csh","tcsh","bunx","deno");
    def interp: IN("bun","node","nodejs","python","python3") or test("^python3\\.[0-9]+$");
    def subcmd: IN("x","run","install","add","pm","create");
    def sysbin: (split("/") | .[:-1] | join("/")) | IN("/usr/bin","/usr/local/bin","/bin");
    def okcmd($c; $n): ($c | type == "array" and length >= 1 and length <= 16 and all(.[]; cword and (banned | not))
      and (.[0] | startswith("/") and nodots and ((bn | noway) | not))
      and (if (.[0] | bn | interp) then
             (.[0] | (sysbin or inf($n))) and (if (.[0] | bn) == "bun" then (.[1] == "--no-install") and (.[2] | inf($n)) and all(.[3:][]; argok($n) and ((subcmd) | not))
              else (.[1] | inf($n)) and all(.[2:][]; argok($n)) end)
           else (.[0] | inf($n)) and all(.[1:][]; argok($n)) end));
    if type != "array" then "connectors: not an array"
    elif length > 20 then "connectors: more than 20"
    else
      (to_entries[] | .key as $i | .value | if type != "object" then "connectors[\($i)]: not an object"
        elif (keys | sort) != ["command","env","name","ref","service"] and (keys | sort) != ["command","name","service"] then "connectors[\($i)]: the keys are exactly name, ref, env, service, command, or name, service, command for a server with no key"
        else (if (.name | okname) then empty else "connectors[\($i)].name: [A-Za-z0-9_-], 1 to 48" end),
             (if has("ref") | not then empty elif (.ref | okref) then empty else "connectors[\($i)].ref: lower case [a-z0-9._-], never hub-*" end),
             (if has("env") | not then empty elif (.env | okenv) then empty else "connectors[\($i)].env: NAME in capitals, not a variable that steers a program" end),
             (if (.service | word) and (.service | length) <= 120 then empty else "connectors[\($i)].service: one line of words, up to 120 characters" end),
             (if okcmd(.command; .name) then empty else "connectors[\($i)].command: command[0] is a file in /opt/company-mcp/<name>/, or bun (then --no-install), node or python3 followed by an entry file there; every later word is an absolute path in that folder, a plain token (no slash, not starting with . or -), or a --name or --name=value flag with no slash or leading dot in the value; no shell, bunx or deno, no interpreter flag (-e -m -c -r -p --require --import --preload --eval --print), no bun x/run/install/add/pm/create, no .. and no ${" end) end),
      (if (map(.name?) | length) != (map(.name?) | unique | length) then "connectors: a name is listed twice" else empty end),
      (if (map(.ref? // empty) | length) != (map(.ref? // empty) | unique | length) then "connectors: a ref is listed twice" else empty end)
    end' 2>/dev/null || printf 'connectors: not JSON\n'
}
# member_mcp_json <managed root> <connectors json> -> managed-mcp.json. Each server starts from env -i with a pinned PATH and no ${VAR}, so the file stays
# outside the allowlist check and no inherited name steers the launcher, which checks ref and server against <root>/connectors.json. A keyless row's ref is `-`.
member_mcp_json() {
  jq -n --argjson c "$2" --arg root "$1" '{mcpServers: ($c | map({key: .name, value: {type: "stdio", command: "/usr/bin/env",
    args: (["-i", "PATH=/usr/bin:/bin:/usr/sbin:/sbin", "/bin/sh", ($root + "/bin/member-mcp-launch.sh"), (.ref // "-"), "--"] + .command)}}) | from_entries)}'
}

# member_higher_source <os> -> one line per source that beats, or merges over, the file this install writes. Reads only (F10).
member_higher_source() {
  _hs_file="$(member_settings "$1")"; _hs_dir="${_hs_file%/*}"
  case "$1" in
    Darwin)
      _hs_prefs="${HARBOR_MEMBER_PREFS_DIR:-/Library/Managed Preferences}"
      [ -z "$(find "$_hs_prefs" -name 'com.anthropic.claudecode.plist' 2>/dev/null | head -1)" ] \
        || printf 'an MDM profile (com.anthropic.claudecode) under %s\n' "$_hs_prefs" ;;
    WSL)
      _hs_reg="$(command -v reg.exe 2>/dev/null || printf '/mnt/c/Windows/System32/reg.exe')"
      if [ ! -x "$_hs_reg" ]; then log_note "reg.exe can't be reached, so the PowerShell's own first line is what checks HKLM"
      elif "$_hs_reg" query 'HKLM\SOFTWARE\Policies\ClaudeCode' /v Settings >/dev/null 2>&1; then
        printf 'an HKLM policy (HKLM\\SOFTWARE\\Policies\\ClaudeCode, value Settings)\n'
      fi ;;
  esac
  # Drop-ins merge after the file, so one of them can undo a key of ours with no warning.
  [ -z "$(find "$_hs_dir/managed-settings.d" -name '*.json' 2>/dev/null | head -1)" ] \
    || printf 'drop-in files in %s/managed-settings.d\n' "$_hs_dir"
  # Someone else's file: merging would keep keys nobody reviewed here. A re-run finds our own role and goes on.
  if [ -f "$_hs_file" ] && ! jq -e '.env.HARBOR_MEMBER_ROLE == "member"' "$_hs_file" >/dev/null 2>&1; then
    printf 'a managed settings file this install did not write: %s\n' "$_hs_file"
  fi
  return 0
}

[ "${MEMBER_MANAGED_LIB:-0}" = 1 ] && return 0
member_refuse_override "$(id -u)" || exit 1
MODE=compose; CLAUDEAI_MCPS=false; GITHUB_READS=false; CONN_FILE=''; HUB=''; LOGIN=''; USERNAME=''; ROOT_ARG=''; MCP_FILE=''; DENY_HOST=''; ALLOW_HOSTS=''
while [ $# -gt 0 ]; do
  case "$1" in
    --where) MODE=where ;;
    --higher-source) MODE=higher ;;
    --allow-claudeai-mcps) CLAUDEAI_MCPS=true ;;
    --github-reads) GITHUB_READS=true ;;
    --hub|--login|--user|--root|--mcp-allow|--deny-host|--allow-host|--mcp-servers)
      [ $# -ge 2 ] || { log_fail "$1 needs a value"; log_nofix "sh $0 --help"; exit 2; }
      case "$1" in --hub) HUB="$2" ;; --login) LOGIN="$2" ;; --user) USERNAME="$2" ;; --root) ROOT_ARG="$2" ;; --mcp-allow) MCP_FILE="$2" ;; --deny-host) DENY_HOST="$2" ;; --mcp-servers) MODE=mcp; CONN_FILE="$2" ;;
        --allow-host) [ -n "$2" ] && [ -z "$(printf '%s\n' "$2" | member_hosts_bad)" ] || { log_fail "--allow-host wants one host, at most one leading *., never a bare *: got '$2'"; log_nofix "contracts/hub.md, hosts"; exit 2; }
                      ALLOW_HOSTS="$ALLOW_HOSTS$2
" ;; esac
      shift ;;
    -h|--help) awk 'NR<2{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
    *) log_fail "unknown argument $1"; log_nofix "sh $0 --help"; exit 2 ;;
  esac
  shift
done
OS="$(member_os)"
case "$OS" in Darwin|Linux|WSL) ;; *) log_fail "HARBOR_MEMBER_OS is $OS, not Darwin, Linux or WSL"; log_nofix "contracts/env.tsv"; exit 2 ;; esac
if [ "$MODE" = where ]; then member_root "$OS"; printf '\n'; member_settings "$OS"; printf '\n'; exit 0; fi
command -v jq >/dev/null 2>&1 || { log_fail "jq is missing, and without it the guards fail open"; log_fix "$(pkg_hint jq)"; exit 1; }
if [ "$MODE" = higher ]; then
  _found="$(member_higher_source "$OS")"
  [ -n "$_found" ] || exit 0
  printf '%s\n' "$_found"; exit 1
fi
if [ "$MODE" = mcp ]; then
  _cj="$(jq -c . "$CONN_FILE" 2>/dev/null)" || { log_fail "member.connectors: --mcp-servers: $CONN_FILE is not JSON"; log_nofix "contracts/hub.md, connectors"; exit 2; }
  _cb="$(member_connectors_bad "$_cj")"
  [ -z "$_cb" ] || { log_fail "member.connectors: the list does not compose: $(printf '%s' "$_cb" | tr '\n' ';')"; log_nofix "contracts/hub.md, connectors"; exit 2; }
  member_mcp_json "${ROOT_ARG:-$(member_root "$OS")}" "$_cj"; exit 0
fi
slug_valid "$HUB" || { log_fail "--hub wants owner/name, got '$HUB'"; log_nofix "sh $0 --help"; exit 2; }
case "$LOGIN" in ''|-*|*[!A-Za-z0-9-]*) log_fail "--login wants a GitHub login, got '$LOGIN'"; log_nofix "sh $0 --help"; exit 2 ;; esac
case "$DENY_HOST" in *[!abcdefghijklmnopqrstuvwxyz0123456789.-]*) log_fail "--deny-host wants a host name, got '$DENY_HOST'"; log_nofix "sh $0 --help"; exit 2 ;; esac
MCP='[]'
if [ -n "$MCP_FILE" ]; then
  MCP="$(jq -c . "$MCP_FILE" 2>/dev/null)" || { log_fail "--mcp-allow: $MCP_FILE is not JSON"; log_nofix "sh $0 --help"; exit 2; }
  printf '%s' "$MCP" | jq -e 'type == "array" and all(.[]; type == "object" and (keys | length == 1) and (keys[0] | IN("serverName", "serverCommand", "serverUrl")))' >/dev/null \
    || { log_fail "--mcp-allow: each entry has exactly one of serverName, serverCommand, serverUrl"; log_nofix "code.claude.com/docs/en/settings-reference, allowedMcpServers"; exit 2; }
fi
# A test's OS reaches the composition too; under root the variable was refused above, and uname answers.
if [ -n "${HARBOR_MEMBER_OS:-}" ]; then
  HARBOR_DEPLOY_CONFINEMENT_OS=Linux; [ "$OS" != Darwin ] || HARBOR_DEPLOY_CONFINEMENT_OS=Darwin
  export HARBOR_DEPLOY_CONFINEMENT_OS
fi
member_compose "$OS" "${ROOT_ARG:-$(member_root "$OS")}" "$HUB" "$LOGIN" "$USERNAME" "$MCP" "$DENY_HOST" "$ALLOW_HOSTS"
