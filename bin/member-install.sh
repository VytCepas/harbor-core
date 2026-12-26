#!/usr/bin/env sh
# member-install.sh (harbor#1278) — IT's one setup for a named member who isn't an admin. Run as root; asks nothing. docs/how-to/member-install.md.
#   sudo sh member-install.sh --user <member> --hub <owner/name> --login <github login> --signers <file> --pin <commit>
#                             [--mcp-allow <file>] [--token-stdin] [--windows-out <file>] [--notice-received | --notice-withdrawn]
#     --notice-received   the member's signed receipt of the logs notice is held: the laptop may send logs telemetry (harbor#1278)
#     --notice-withdrawn  they objected or withdrew: it stops. With neither, a re-run keeps what is there
#   sudo sh member-install.sh --user <member> --store-check    before the token: the store writes and reads back as the member, as a hook does
#   sudo sh member-install.sh --user <member> --token-stdin    the token step alone, with IT beside the member; the value comes on stdin
#   sudo sh member-install.sh --user <member> --uninstall      leaving: only IT can run it, because the floor is root's
# Exit: 0 done, 1 refused, 2 usage, 3 on WSL, waiting for the PowerShell (run it, then run this again), 4 installed but no token stored,
# 5 installed and the token stored, but no verified first policy: the laptop refuses every call until one verifies.
#
# Order is the point. Nothing is written until a higher policy source is ruled out; the tree is built whole in a stage, then landed files first
# and managed-settings.json last, so settings never name a script that isn't there. User steps run as the member, because a root write into a
# folder the member owns can be aimed anywhere by a link. On WSL root can't write C:\Program Files, so the same stage goes out as PowerShell.
# HARBOR_SCOPE_MANAGED_SETTINGS moves the target for tests, and only then may this run without root; under root it is refused.
set -eu
HERE="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(CDPATH='' cd -- "$HERE/.." && pwd)"
# Under root a user-writable dir on PATH would run its tools as root. A test needs its stubs, and has no privilege to protect.
[ "$(id -u)" -ne 0 ] || { PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH; }
. "$HERE/library-log.sh"
. "$HERE/library-hub.sh"
log_init member-install
# shellcheck disable=SC2034 # MEMBER_MANAGED_LIB: read by member-managed.sh
MEMBER_MANAGED_LIB=1; . "$HERE/member-managed.sh"
# shellcheck disable=SC2034 # MEMBER_MANAGED_LIB: read by member-managed.sh
MEMBER_MANAGED_LIB=0
log_init member-install

TOKEN_REF=hub-token
OBS_HOST=member
SINK_REL="MEMORY/OBSERVABILITY/$OBS_HOST/guard-decisions.jsonl"
PS1_DEFAULT=/opt/harbor-member.ps1

die() { log_fail "$1"; if [ -n "${2:-}" ]; then log_fix "$2"; else log_nofix 'docs/how-to/member-install.md'; fi; log_end || :; exit "${3:-1}"; }
_as_member() { sudo -u "$MEMBER" -H "$@"; }
# Every user step is run this way. The argument array goes straight to sudo: no value reaches a shell string.
member_group() { id -gn "$MEMBER"; }
root_group() { if [ "$OS" = Darwin ]; then printf wheel; else printf root; fi; }

# A member who is an admin can edit the managed source, so "the agent can't change it" would be false on that laptop (plan, Known limits).
# MEMBER_ROOT_GROUPS are root by another name: docker, lxd, incus, libvirt and microk8s start a privileged container or VM that mounts the
# managed root, and disk writes the raw block device it sits on. None asks for a password, so they stay refused on Linux.
MEMBER_ROOT_GROUPS='root docker lxd incus incus-admin libvirt libvirtd microk8s disk'
# harbor#1278 (L4, operator 2026-12-09): on Linux an admin whose sudo asks for a password may stay, as on macOS (2026-12-02) and WSL (#1581).
# What still refuses is root with no password: a NOPASSWD grant other than this install's own rule, or sudo told not to authenticate.
MEMBER_ADMIN_GROUPS='sudo admin wheel'
member_refuse_admin() {
  # harbor#1581: on WSL the member is the distro's admin by decision. The floor sits in C:\Program Files, which root here can't write.
  [ "$OS" != WSL ] || { log_note "WSL: $MEMBER may be an admin here (harbor#1581); the floor is on the Windows side"; return 0; }
  # harbor#1278 (operator, 2026-12-02): on macOS the member may stay an admin, as on Windows. A self-install needs sudo, which a
  # Standard account lacks (VM test, 2026-12-02). Accepted by the operator: an admin can remove this floor.
  [ "$OS" != Darwin ] || { log_note "macOS: $MEMBER may be an admin here (harbor#1278, decided 2026-12-02); an admin can remove this floor"; return 0; }
  _adm=''
  for _g in $(id -Gn "$MEMBER"); do
    case " $MEMBER_ADMIN_GROUPS " in *" $_g "*) _adm="$_g"; continue ;; esac
    case " $MEMBER_ROOT_GROUPS " in *" $_g "*) die "$MEMBER is in the group $_g: it is root with no password, so this laptop can't be a member box" "remove $MEMBER from $_g, then run this again" ;; esac
  done
  # A sudoers grant needs no group, so sudo itself is asked. A grant that asks for a password is an admin, as above; one that doesn't is root by another
  # name. The one passwordless line that may stand is this install's own helper rule, from an earlier run.
  command -v sudo >/dev/null 2>&1 || return 0
  _own="(root) NOPASSWD: /bin/sh $MROOT/bin/member-prereqs.sh"
  # F1: a listing that failed or that sudo did not word as one is unknown, never "no grants". C locale: the words below are sudo's English.
  _sr=0; LC_ALL=C sudo -n -l -U "$MEMBER" > "$_SUDOL.all" 2>&1 || _sr=$?
  grep -q 'may run the following commands' "$_SUDOL.all" || grep -q 'is not allowed to run sudo' "$_SUDOL.all" \
    || die "sudo could not list $MEMBER's grants (exit $_sr: $(head -n 1 "$_SUDOL.all")), so whether this laptop gives root with no password is unknown" "sudo -n -l -U $MEMBER"
  grep -q '!authenticate' "$_SUDOL.all" && die "$MEMBER's sudo is set not to ask for a password (!authenticate): that is root with no password, so this laptop can't be a member box" "remove the Defaults entry, then run this again: sudo -l -U $MEMBER"
  sed -n '/may run the following commands/,$p' "$_SUDOL.all" | sed 1d | sed -e 's/^[[:space:]]*//' -e 's/\\//g' -e '/^$/d' > "$_SUDOL"
  while IFS= read -r _l; do
    [ "$_l" != "$_own" ] || continue
    case "$_l" in *NOPASSWD*) die "$MEMBER has a sudoers grant with no password ($_l): that is root by another name, so this laptop can't be a member box" "remove the grant, then run this again: sudo -l -U $MEMBER" ;; esac
    _adm="${_adm:-a sudoers grant}"
  done < "$_SUDOL"
  [ -z "$_adm" ] || log_note "Linux: $MEMBER may be an admin here ($_adm; harbor#1278, decided 2026-12-09): sudo asks for a password, and an admin can remove this floor"
}
# member_pkg_list <manager> -> the packages, from the one list the install and the session helper share.
member_pkg_list() {
  awk -v c="$([ "$1" = apt-get ] && echo 2 || echo 3)" '/^[[:space:]]*#/ || !NF { next } $c != "-" { print $c }' "$ROOT/contracts/member-prereqs.txt"
}
member_prereqs() {
  log_head 'prerequisites'
  if [ "$OS" = Darwin ]; then
    # No package manager is assumed here. /usr/bin is what the pinned PATH reads, and macOS ships these with the command line tools.
    for _t in git jq curl ssh-keygen; do
      [ -x "/usr/bin/$_t" ] || command -v "$_t" >/dev/null 2>&1 || die "$_t is missing, and on macOS it must be at /usr/bin" 'xcode-select --install'
    done
    log_ok 'git, jq, curl and ssh-keygen are present'; return 0
  fi
  if command -v apt-get >/dev/null 2>&1; then
    DEBIAN_FRONTEND=noninteractive; export DEBIAN_FRONTEND
    apt-get update -q || die 'apt-get update failed' 'apt-get update'
    # shellcheck disable=SC2046 # one package per word, from the fixed list above
    apt-get install -y -q --no-install-recommends $(member_pkg_list apt-get) || die 'apt-get install failed' "apt-get install -y $(member_pkg_list apt-get | tr '\n' ' ')"
  elif command -v dnf >/dev/null 2>&1; then
    # shellcheck disable=SC2046 # as above
    dnf install -y -q $(member_pkg_list dnf) || die 'dnf install failed' "dnf install -y $(member_pkg_list dnf | tr '\n' ' ')"
  else
    die 'no apt-get or dnf here, so the prerequisites can not be installed' 'install git jq curl openssh bubblewrap socat by hand, then run this again'
  fi
  for _t in git jq curl ssh-keygen bwrap socat; do
    command -v "$_t" >/dev/null 2>&1 || die "$_t is still missing after the install" "$(pkg_hint "$_t")"
  done
  log_ok 'git, jq, curl, ssh-keygen, bwrap and socat are present'
  member_apparmor /etc/apparmor.d
}
# Ubuntu 24.04+ stops bubblewrap without a profile, and failIfUnavailable would then refuse every session (bin/deploy-confinement.sh).
member_apparmor() { # <profile dir>
  sh "$HERE/deploy-confinement.sh" --preflight --user "$MEMBER" >/dev/null 2>&1 && return 0
  [ -d "$1" ] || die 'bubblewrap can not start for this member, and this box has no AppArmor to fix that' "sh '$HERE/deploy-confinement.sh' --preflight --user $MEMBER"
  printf '%s\n' 'abi <abi/4.0>,' 'include <tunables/global>' 'profile bwrap /usr/bin/bwrap flags=(unconfined) {' '  userns,' '}' > "$1/bwrap"
  apparmor_parser -r "$1/bwrap" || die 'apparmor_parser refused the bwrap profile' "apparmor_parser -r $1/bwrap"
  sh "$HERE/deploy-confinement.sh" --preflight --user "$MEMBER" || die 'bubblewrap still can not start for this member' "sh '$HERE/deploy-confinement.sh' --preflight --user $MEMBER"
  log_ok "wrote the bwrap AppArmor profile in $1"
}
# The pin is checked against this very checkout: a floor copied from anything else would carry a pin that lies (R10).
member_pin_check() {
  _head="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || die "$ROOT is not a git checkout" 'sh bin/member-bootstrap.sh'
  [ "$_head" = "$PIN" ] || die "this checkout is at $_head, not the pin $PIN" "git -C '$ROOT' checkout --detach $PIN"
  [ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ] || die "$ROOT has uncommitted changes, and they would become the floor" "git -C '$ROOT' status"
  log_ok "the checkout is at the pin $PIN, clean"
}
# hub-signers must verify a policy: OpenSSH allowed_signers, principal `hub`, namespace `harbor-hub` (contracts/hub.md).
member_signers_check() {
  [ -f "$SIGNERS" ] || die "--signers: no file at $SIGNERS" 'give the allowed_signers file the hub admin supplied'
  grep -Eq '^hub[[:space:]]+namespaces="harbor-hub"[[:space:]]+(ssh-|ecdsa-|sk-)' "$SIGNERS" \
    || die "$SIGNERS holds no row for principal hub, namespace harbor-hub" 'contracts/hub.md, the signing key'
}

# member_upterm: the remote support binary, by digest, into the stage, so floor.pin covers it. Linux and WSL only: that is what a member runs it on.
member_upterm() {
  _up="$ROOT/contracts/support-upterm.tsv"
  if [ "$OS" = Darwin ]; then log_note 'remote support runs on Linux and WSL, so upterm is not installed here'; return 0; fi
  case "$(uname -m)" in x86_64|amd64) _ua=amd64 ;; aarch64|arm64) _ua=arm64 ;; *) die "no pinned upterm for $(uname -m)" "$_up" ;; esac
  _uv="$(awk -F'\t' '$1 == "version" { print $2; exit }' "$_up")"
  _uw="$(awk -F'\t' -v k="sha256-linux-$_ua" '$1 == k { print $2; exit }' "$_up")"
  [ -n "$_uv" ] && [ -n "$_uw" ] || die "$_up has no version or digest for linux-$_ua" 'contracts/support-upterm.tsv'
  _ut="$WORK/upterm.tar.gz"
  curl -q --silent --show-error --fail --location --proto '=https' --max-time 180 --output "$_ut" \
    "https://github.com/owenthereal/upterm/releases/download/v$_uv/upterm_linux_$_ua.tar.gz" || die "upterm $_uv could not be downloaded" 'check this box can reach github.com, then run this again'
  _ug="$(hub_sha256 < "$_ut")"
  [ "$_ug" = "$_uw" ] || die "refused: the upterm download is not the pinned one (sha256 $_ug, pinned $_uw)" 'contracts/support-upterm.tsv'
  mkdir -p "$WORK/upterm"
  tar -xzf "$_ut" -C "$WORK/upterm" upterm || die 'the upterm archive holds no upterm' "$_up"
  cp "$WORK/upterm/upterm" "$STAGE/harbor/bin/upterm"
  log_ok "upterm $_uv for linux-$_ua matches its pin"
}
# member_policy_copy <signers> -> 0 with $WORK/policy.json, a copy root verified itself, 1 with none to read. Hosts and the relay widen or move
# the network, and the member chose which file hub-sync.sh names, so root reads only its own verified copy, as member-update.sh does (N6).
# The bytes are read as the member, so a path they name can't make root read what they can't. A serial below pin.serial, the last one
# applied, is an old signed file: refused, as the updater refuses it.
member_policy_copy() {
  POLICY_SERIAL=''
  [ -f "$MROOT/bin/hub-sync.sh" ] && [ -s "$1" ] || return 1
  _pp="$(_as_member env HARBOR_MEMBER_ROLE=member HARBOR_HUB_REPO="$HUB" HARBOR_MEMBER_LOGIN="$LOGIN" HARBOR_MEMBER_ROOT="$MROOT" sh "$MROOT/bin/hub-sync.sh" path </dev/null 2>/dev/null)" || return 1
  [ -n "$_pp" ] || return 1
  rm -f "$WORK/policy.json" "$WORK/policy.json.sig"
  _as_member cat -- "$_pp" > "$WORK/policy.json" 2>/dev/null && _as_member cat -- "$_pp.sig" > "$WORK/policy.json.sig" 2>/dev/null || return 1
  if ! ssh-keygen -Y verify -f "$1" -I hub -n harbor-hub -s "$WORK/policy.json.sig" < "$WORK/policy.json" >/dev/null 2>&1; then
    log_warn "the policy does not verify against $1, so none of its hosts or its relay are applied"; return 1
  fi
  _ps="$(jq -r '.serial // ""' "$WORK/policy.json" 2>/dev/null)" || _ps=''
  case "$_ps" in ''|*[!0-9]*) log_warn 'the verified policy has no whole-number serial, so none of its hosts or its relay are applied'; return 1 ;; esac
  if [ -f "$MROOT/pin.serial" ]; then
    _last="$(cat "$MROOT/pin.serial")"
    case "$_last" in ''|*[!0-9]*) die "$MROOT/pin.serial is not a number" "cat '$MROOT/pin.serial'" ;; esac
    [ "$_ps" -ge "$_last" ] || die "refused: $MEMBER's policy is serial $_ps, below the $_last already applied: an old signed file" \
      "sudo -u $MEMBER -H sh '$MROOT/bin/hub-sync.sh' fetch, then run this again"
  fi
  POLICY_SERIAL="$_ps"
}
# member_policy_relay -> the relay host the verified copy names, or nothing. Managed settings are fixed until they are composed again,
# so a relay that moved reaches sandbox.network.deniedDomains only then; member-support.sh refuses until it has.
member_policy_relay() {
  _pr="$(jq -r '.support.relay // empty' "$WORK/policy.json" 2>/dev/null)" || return 0
  _pr="${_pr#*://}"; printf '%s' "${_pr%%:*}"
}
# member_policy_hosts -> the hosts the verified copy adds to the sandbox, one per line. member-managed.sh checks each one's shape.
member_policy_hosts() { jq -r '(.hosts // [])[] | strings' "$WORK/policy.json" 2>/dev/null || :; }
# member_settings_compose <out> <mcp file or ''> <hub> <login>: the managed settings, with what a verified policy adds when there is one.
member_settings_compose() {
  set -- "$1" --hub "$3" --login "$4" --user "$MEMBER" ${2:+--mcp-allow} ${2:+"$2"}
  _mc_out="$1"; shift
  if [ -n "$POLICY_SERIAL" ]; then
    _relay="$(member_policy_relay)"
    [ -z "$_relay" ] || set -- "$@" --deny-host "$_relay"
    [ "$(jq -c ".connectors // []" "$WORK/policy.json" 2>/dev/null)" = "[]" ] || set -- "$@" --allow-claudeai-mcps   # exclusive MCP control would otherwise drop claude.ai connectors
    ! jq -e '(.connectors // []) | any(.[]; .name == "github" and .ref == "github")' "$WORK/policy.json" >/dev/null 2>&1 || set -- "$@" --github-reads   # its read tools stop asking (S3)
    _hosts="$(member_policy_hosts)"
    set -f   # a `*.` row must stay a word, not a glob
    for _h in $_hosts; do set -- "$@" --allow-host "$_h"; done
    set +f
  fi
  sh "$HERE/member-managed.sh" "$@" > "$_mc_out" || die 'composing the managed settings failed (above)' "sh '$HERE/member-managed.sh' $*"
  jq -e 'type == "object"' "$_mc_out" >/dev/null 2>&1 || die 'the composed settings are not a JSON object, and Claude Code would refuse to start' "sh '$HERE/member-managed.sh' $*"
}
# CONNECTORS (control member.connectors): the verified policy's `connectors` land as <root>/connectors.json (what bin/member-mcp-launch.sh believes) and the sibling
# managed-mcp.json (what Claude Code starts). Both are root's, composed by member-managed.sh from the verified copy alone, never from a file the agent can write.
# With none declared neither file exists, so MCP stays as it was (an empty allowlist: nothing a person adds loads). member_connectors_stage <dir>: files in <dir>/harbor and <dir>.
member_connectors_stage() {
  rm -f "$1/harbor/connectors.json" "$1/managed-mcp.json"
  [ -n "$POLICY_SERIAL" ] || return 0
  _cn="$(jq -c '.connectors // []' "$WORK/policy.json" 2>/dev/null)" || _cn='[]'
  [ "$_cn" != '[]' ] || return 0
  printf '%s\n' "$_cn" > "$1/harbor/connectors.json"
  sh "$HERE/member-managed.sh" --mcp-servers "$1/harbor/connectors.json" --root "$MROOT" > "$1/managed-mcp.json" \
    || die 'composing the policy connectors failed (above)' "sh '$HERE/member-managed.sh' --mcp-servers '$1/harbor/connectors.json'"
  log_ok "the policy declares $(jq 'length' "$1/harbor/connectors.json") connector(s): their keys are entered by the person (member-connectors.sh key <ref>)"
}
# WSL (harbor#1278): the Harbor update shortcut's inner script and bootstrap ride in every stage, so each update lands the current ones and a fixed
# "up to date" check reaches a laptop without its setup run again. harbor-update.ps1 is not staged: it is the script running the Windows half.
member_update_stage() {
  [ "$OS" = WSL ] || return 0
  mkdir -p "$STAGE/update"
  sh "$HERE/member-windows.sh" --update-inner --user "$MEMBER" --hub "$HUB" --login "$LOGIN" > "$STAGE/update/member-wsl-update.sh" \
    || die 'member-windows.sh --update-inner refused (above)' "sh '$HERE/member-windows.sh' --update-inner --user $MEMBER --hub $HUB --login $LOGIN"
  cp "$HERE/member-bootstrap.sh" "$STAGE/update/member-bootstrap.sh"
}
# WSL (harbor#1278): `<pin> <serial>`, written as the run's LAST step, says the distro half ended. The Windows half writes core.commit first, so a run
# that stopped between the halves (connectors.json new, /etc/claude-code/managed-mcp.json old) read as up to date and was never applied again.
member_applied() {
  [ "$OS" = WSL ] || return 0
  [ -n "$POLICY_SERIAL" ] || { log_warn "no verified policy in this run, so nothing records it as applied: the update shortcut will run it again"; return 0; }
  _af="$(member_etc)/claude-code/harbor-applied"
  printf '%s %s\n' "$PIN" "$POLICY_SERIAL" > "$WORK/applied"
  put_file "$WORK/applied" "$_af"; chown "root:$(root_group)" "$_af"
  log_ok "this laptop applied pin ${PIN%"${PIN#????????????}"} serial $POLICY_SERIAL: $_af"
}
# member_connectors_land <dir> <managed-mcp.json folder> [nofloor]: root copies, a temp file and a rename; a file the policy no longer needs goes. nofloor: leave connectors.json (WSL: it is the Windows tree, PowerShell lands it).
member_connectors_land() {
  _grp="$(root_group)"
  if [ -f "$1/managed-mcp.json" ]; then
    [ -n "${3:-}" ] || { put_file "$1/harbor/connectors.json" "$MROOT/connectors.json"; chown "root:$_grp" "$MROOT/connectors.json"; }
    put_file "$1/managed-mcp.json" "$2/managed-mcp.json"; chown "root:$_grp" "$2/managed-mcp.json"
    [ "$(jq -S . "$2/managed-mcp.json" 2>/dev/null)" = "$(jq -S . "$1/managed-mcp.json")" ] || die "read-back: $2/managed-mcp.json is not what this run wrote" "jq . '$2/managed-mcp.json'"
  else
    [ -n "${3:-}" ] || rm -f "$MROOT/connectors.json"; rm -f "$2/managed-mcp.json"
  fi
}
# WSL: Claude Code reads managed-mcp.json from /etc/claude-code inside the distro, as it does the law, so it lands there too.
member_connectors_distro() {
  [ "$OS" = WSL ] || return 0
  member_connectors_land "$STAGE" "$(member_etc)/claude-code" nofloor
  [ ! -f "$STAGE/managed-mcp.json" ] || log_ok "the connectors sit in the distro too: $(member_etc)/claude-code/managed-mcp.json"
}
# The first install fetches its policy after the floor landed (sink_seal), so the connectors it names land in a second pass, and the floor is pinned again.
member_connectors_refresh() {
  [ -n "$POLICY_SERIAL" ] || return 0
  _rs="$WORK/connectors-stage"; rm -rf "$_rs"; mkdir -p "$_rs/harbor"
  member_connectors_stage "$_rs"
  if [ -f "$_rs/managed-mcp.json" ]; then
    cmp -s "$_rs/harbor/connectors.json" "$MROOT/connectors.json" 2>/dev/null && [ "$(jq -S . "${MFILE%/*}/managed-mcp.json" 2>/dev/null)" = "$(jq -S . "$_rs/managed-mcp.json")" ] && return 0
  else
    [ -f "$MROOT/connectors.json" ] || [ -f "${MFILE%/*}/managed-mcp.json" ] || return 0
  fi
  # Root in the distro can't write C:\Program Files: the next run stages them. The setup's launcher reads these words (harbor#1733).
  if [ "$OS" = WSL ]; then log_warn "the policy's connectors are not on this laptop yet: run this install again to apply them"; return 0; fi
  member_connectors_land "$_rs" "${MFILE%/*}"
  _pin="$(_as_member env HARBOR_MEMBER_ROOT="$MROOT" HARBOR_SCOPE_MANAGED_SETTINGS="$MFILE" sh "$MROOT/bin/member-integrity.sh" hash)" \
    || die 'member-integrity.sh hash failed (above)' "sh '$MROOT/bin/member-integrity.sh' hash"
  printf '%s\n' "$_pin" > "$WORK/floor.pin"; put_file "$WORK/floor.pin" "$MROOT/floor.pin"; chown "root:$(root_group)" "$MROOT/floor.pin"
  log_ok "the managed MCP file now carries the policy's connectors (serial $POLICY_SERIAL)"
}
# THE GITHUB CONNECTOR (harbor#1725, control member.connectors). A verified policy declaring github (ref github): root installs the pinned server by digest
# (contracts/member-github-mcp.tsv) and names bin/member-git-credential.sh as git's helper for https://github.com in the system gitconfig, which the member
# cannot write. A verified policy without it takes both away. /opt/company-mcp and /etc/gitconfig move beside the settings under a test.
member_mcp_base() { if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then printf '%s/company-mcp' "${MFILE%/*}"; else printf /opt/company-mcp; fi; }
member_gitconfig() { if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then printf '%s/gitconfig' "$(member_etc)"; else printf /etc/gitconfig; fi; }
# member_git_config <gitconfig> <managed root> on|off: the helper list for https://github.com, cleared first (an empty value), then the company helper alone,
# so a helper an earlier file names (macOS: osxkeychain, from Xcode's gitconfig) is not handed the token. off removes both values.
member_git_config() {
  _gk='credential.https://github.com.helper'
  git config --file "$1" --unset-all "$_gk" 2>/dev/null || :   # exit 5: nothing to unset
  [ "$3" = on ] || return 0
  git config --file "$1" --add "$_gk" '' && git config --file "$1" --add "$_gk" "!/bin/sh '$2/bin/member-git-credential.sh'"
}
# member_github_mcp <folder>: the pinned release for this OS and machine, refused unless its digest is the pinned one. Kept when the folder already holds it.
member_github_mcp() {
  _gp="$ROOT/contracts/member-github-mcp.tsv"
  case "$OS" in Darwin) _go=darwin; _gos=Darwin ;; *) _go=linux; _gos=Linux ;; esac
  case "$(uname -m)" in x86_64|amd64) _ga=amd64; _gas=x86_64 ;; aarch64|arm64) _ga=arm64; _gas=arm64 ;; *) die "no pinned GitHub MCP server for $(uname -m)" "$_gp" ;; esac
  _gv="$(awk -F'\t' '$1 == "version" { print $2; exit }' "$_gp")"
  _gw="$(awk -F'\t' -v k="sha256-$_go-$_ga" '$1 == k { print $2; exit }' "$_gp")"
  [ -n "$_gv" ] && [ -n "$_gw" ] || die "$_gp has no version or digest for $_go-$_ga" "$_gp"
  if [ -x "$1/github-mcp-server" ] && [ "$(cat "$1/archive.sha256" 2>/dev/null)" = "$_gw" ]; then log_ok "the GitHub MCP server $_gv is in place: $1"; return 0; fi
  _gt="$WORK/github-mcp.tar.gz"
  curl -q --silent --show-error --fail --location --proto '=https' --max-time 180 --output "$_gt" \
    "https://github.com/github/github-mcp-server/releases/download/v$_gv/github-mcp-server_${_gos}_${_gas}.tar.gz" \
    || die "the GitHub MCP server $_gv could not be downloaded" 'check this box can reach github.com, then run this again'
  _gg="$(hub_sha256 < "$_gt")"
  [ "$_gg" = "$_gw" ] || die "refused: the GitHub MCP server download is not the pinned one (sha256 $_gg, pinned $_gw)" "$_gp"
  rm -rf "$WORK/github-mcp"; mkdir -p "$WORK/github-mcp"
  tar -xzf "$_gt" -C "$WORK/github-mcp" github-mcp-server || die 'the GitHub MCP server archive holds no github-mcp-server' "$_gp"
  mkdir -p "$1"; chmod 0755 "${1%/*}" "$1"
  put_file "$WORK/github-mcp/github-mcp-server" "$1/github-mcp-server" 0755
  printf '%s\n' "$_gw" > "$WORK/github-mcp.sha256"; put_file "$WORK/github-mcp.sha256" "$1/archive.sha256"
  chown -R "root:$(root_group)" "${1%/*}"
  log_ok "the GitHub MCP server $_gv for $_go-$_ga matches its pin, in $1"
}
# member_github: after the policy is known. Does nothing without a verified one, so a run that has none keeps what an earlier run set.
member_github() {
  [ -n "$POLICY_SERIAL" ] || return 0
  _gd="$(member_mcp_base)/github"; _gf="$(member_gitconfig)"
  if jq -e '(.connectors // []) | any(.[]; .name == "github" and .ref == "github")' "$WORK/policy.json" >/dev/null 2>&1; then
    member_github_mcp "$_gd"
    mkdir -p "${_gf%/*}"
    member_git_config "$_gf" "$MROOT" on || die "the git credential helper could not be set in $_gf" "git config --file '$_gf' --get-all credential.https://github.com.helper"
    chown "root:$(root_group)" "$_gf"; chmod 0644 "$_gf"
    log_ok "git reaches github.com with the person's stored token, outside the sandbox only: $_gf names $MROOT/bin/member-git-credential.sh"
    log_note "each person stores their GitHub token once, in a terminal of their own: sh '$MROOT/bin/member-connectors.sh' key github"
  else
    [ ! -f "$_gf" ] || member_git_config "$_gf" "$MROOT" off
    [ ! -d "$_gd" ] || { rm -rf "$_gd"; log_ok "the policy declares no GitHub connector now: $_gd and the git helper are gone"; }
  fi
}
# member_git_identity (harbor#1727): git's user.name and user.email in the member's own config, as the member, so the first commit needs no Yes. Only what git
# finds nowhere is filled: the login, and GitHub's noreply address. GitHub links <id>+<login>@ to the account, and <login>@ alone only for accounts from before
# 2017-07-18, so the public id is asked for; with no answer the plain form is written, and the next run completes it.
member_git_identity() {
  _in="$(_as_member sh -c 'cd / && git config --get user.name' 2>/dev/null || :)"; _ie="$(_as_member sh -c 'cd / && git config --get user.email' 2>/dev/null || :)"
  _ip="$LOGIN@users.noreply.github.com"
  if [ -z "$_ie" ] || [ "$_ie" = "$_ip" ]; then
    _ii="$(curl -q --silent --fail --proto '=https' --max-time 20 "https://api.github.com/users/$LOGIN" 2>/dev/null | jq -r '.id // empty' 2>/dev/null || :)"
    case "$_ii" in ''|*[!0-9]*) _iw="$_ip"; log_note "GitHub gave no id for $LOGIN, so commits may not link to the account until a later install run" ;; *) _iw="$_ii+$_ip" ;; esac
    [ "$_iw" = "$_ie" ] || _as_member git config --global user.email "$_iw" || { log_warn "git's user.email could not be set for $MEMBER"; log_fix "sudo -u $MEMBER -H git config --global user.email '$_iw'"; return 0; }
  fi
  [ -n "$_in" ] || _as_member git config --global user.name "$LOGIN" || { log_warn "git's user.name could not be set for $MEMBER"; log_fix "sudo -u $MEMBER -H git config --global user.name '$LOGIN'"; return 0; }
  log_ok "git has a name and an address for $MEMBER's commits"
}
# stage_tree -> $STAGE holds everything that lands, relative to the folder of the managed settings file.
stage_tree() {
  log_head 'stage · the whole tree, before anything is written'
  mkdir -p "$STAGE/harbor/bin" "$STAGE/harbor/MEMORY/OBSERVABILITY/$OBS_HOST"
  sed -e 's/#.*//' -e 's/[[:space:]]*$//' -e '/^[[:space:]]*$/d' "$ROOT/contracts/member-files.txt" > "$WORK/rows"
  while read -r _src _dest; do
    [ -f "$ROOT/$_src" ] || die "contracts/member-files.txt names $_src, which this checkout lacks: a half floor stops every call" "git -C '$ROOT' log -1"
    cp "$ROOT/$_src" "$STAGE/harbor/bin/${_dest:-${_src##*/}}"
  done < "$WORK/rows"
  : > "$STAGE/harbor/bin/harbor-member-mode"
  cp "$SIGNERS" "$STAGE/harbor/hub-signers"
  printf '%s\n' "$OBS_HOST" > "$STAGE/harbor/.helm-obs-host"
  : > "$STAGE/harbor/$SINK_REL"
  # Who this laptop is, for what runs outside a session (member-update.sh, by a schedule). Before the hash, so it is pinned with the rest.
  _home="$(_as_member sh -c 'printf "%s" "$HOME"')" || die "the home of $MEMBER can not be read" "sudo -u $MEMBER -H sh -c 'echo \$HOME'"
  case "$_home" in /*) ;; *) die "the home of $MEMBER is '$_home', not an absolute path" 'contracts/hub.md, member.conf' ;; esac
  case "$_home" in *[!A-Za-z0-9._/@+\ -]*) die "the home of $MEMBER holds a character member.conf and the shell line can't carry: $_home" 'contracts/hub.md, member.conf' ;; esac
  printf 'hub=%s\nlogin=%s\nhome=%s\n' "$HUB" "$LOGIN" "$_home" > "$STAGE/harbor/member.conf"
  member_logs_identity
  # The commit this floor is, for member-update.sh; and the serial whose hosts and relay it carries. Neither is in the hash.
  printf '%s\n' "$PIN" > "$STAGE/harbor/core.commit"
  member_policy_copy "$SIGNERS" || :
  [ -z "$POLICY_SERIAL" ] || printf '%s\n' "$POLICY_SERIAL" > "$STAGE/harbor/pin.serial"
  member_settings_compose "$STAGE/managed-settings.json" "$MCP_FILE" "$HUB" "$LOGIN"
  member_connectors_stage "$STAGE"
  member_update_stage
  # The company law: Claude Code loads a CLAUDE.md beside the managed settings in every session, and no setting excludes it.
  cp "$ROOT/contracts/member-law.md" "$STAGE/CLAUDE.md"
  sh "$HERE/deploy-confinement.sh" --marker --member --user "$MEMBER" > "$STAGE/harbor-confinement" || die 'writing the confinement marker failed (above)' "sh '$HERE/deploy-confinement.sh' --marker --member"
  member_upterm
  # What lands in bin beside the list, derived from the stage: member-update.sh carries these, and integrity checks they stay (N3).
  ( cd "$STAGE/harbor/bin" && ls ) | awk 'NR == FNR { n[$2 != "" ? $2 : substr($1, match($1, /[^\/]*$/))] = 1; next } !($0 in n)' "$WORK/rows" - > "$STAGE/harbor/floor.extra"
  # As the member, not root: overrides are refused under root, and the hash must come from the same code the session runs.
  chmod -R a+rX "$WORK"
  _pin="$(_as_member env HARBOR_MEMBER_ROOT="$STAGE/harbor" HARBOR_SCOPE_MANAGED_SETTINGS="$STAGE/managed-settings.json" sh "$STAGE/harbor/bin/member-integrity.sh" hash)" \
    || die 'member-integrity.sh hash failed (above)' "sh '$STAGE/harbor/bin/member-integrity.sh' hash"
  case "$_pin" in *[!0123456789abcdef]*|'') die "member-integrity.sh printed '$_pin', not a hash" 'contracts/hub.md, what runs where' ;; esac
  [ "${#_pin}" -eq 16 ] || die "member-integrity.sh printed '$_pin', not 16 hex" 'contracts/hub.md, what runs where'
  printf '%s\n' "$_pin" > "$STAGE/harbor/floor.pin"
  log_ok "staged $(wc -l < "$WORK/rows" | tr -d ' ') floor files, the pin is $_pin"
}
# member_logs_identity (harbor#1278, "Log scope", level 2): the account's random id and the notice marker, into the stage.
# The id: 16 random bytes, never derived from the login, never rotated. It lives in <managed dir>/harbor-ids/<account>.id, beside the
# managed root and not in it, so --uninstall (which removes the root) leaves it and a reinstall keeps it; root-owned, so no agent or
# member changes it. A valid id already there is kept.
# The marker: <managed root>/notice-received, written only when IT passes --notice-received after the signed receipt, removed only by
# --notice-withdrawn; a re-run with neither keeps what is there. Until it exists the sender sends no logs telemetry (legal/dpia.md R11).
# It is inside the root, so the floor hash covers it: only a re-run of this install changes it.
member_logs_identity() {
  _idf="${MROOT%/*}/harbor-ids/$MEMBER.id"
  _id="$(cat "$_idf" 2>/dev/null)" || _id=''
  case "$_id" in *[!0123456789abcdef]*) _id='' ;; esac
  [ "${#_id}" -eq 32 ] || _id="$(od -An -tx1 -N16 /dev/urandom | tr -d ' \n')"
  case "$_id" in *[!0123456789abcdef]*) die 'the random id could not be made from /dev/urandom' 'ls -l /dev/urandom' ;; esac
  [ "${#_id}" -eq 32 ] || die 'the random id could not be made from /dev/urandom' 'ls -l /dev/urandom'
  mkdir -p "$STAGE/harbor-ids"
  printf '%s\n' "$_id" > "$STAGE/harbor-ids/$MEMBER.id"
  case "$NOTICE" in
    received) date -u +%Y-%m-%d > "$STAGE/harbor/notice-received" ;;
    withdrawn) ;;
    *) [ ! -f "$MROOT/notice-received" ] || cp "$MROOT/notice-received" "$STAGE/harbor/notice-received" ;;
  esac
}
# put_file <from> <to>: a temp file beside the target, then a rename, so no reader ever meets half a file.
put_file() {
  mkdir -p "${2%/*}"
  cp "$1" "$2.new.$$"
  chmod "${3:-0644}" "$2.new.$$"
  mv "$2.new.$$" "$2"
}
# land_unix: root owns all of it. Only the ledger is the member's to append to.
land_unix() {
  log_head "land · $MROOT"
  _grp="$(root_group)"
  sink_clear   # an append-only file refuses chmod and chown, so a re-run lifts the flag and seals it again below
  for _f in "$STAGE/harbor/bin/"*; do put_file "$_f" "$MROOT/bin/${_f##*/}" 0755; done
  for _f in "$MROOT/bin/"*; do [ -e "$STAGE/harbor/bin/${_f##*/}" ] || rm -f "$_f"; done   # a file the pin dropped goes too
  for _n in hub-signers floor.pin floor.extra .helm-obs-host member.conf core.commit pin.serial notice-received; do [ ! -f "$STAGE/harbor/$_n" ] || put_file "$STAGE/harbor/$_n" "$MROOT/$_n"; done
  [ -f "$STAGE/harbor/notice-received" ] || rm -f "$MROOT/notice-received"   # withdrawn: the sender stops at its next send
  put_file "$STAGE/harbor-confinement" "${MROOT%/*}/harbor-confinement"
  put_file "$STAGE/harbor-ids/$MEMBER.id" "${MROOT%/*}/harbor-ids/$MEMBER.id"
  chown -R "root:$_grp" "${MROOT%/*}/harbor-ids"
  member_sink
  chown -R "root:$_grp" "$MROOT" "${MROOT%/*}/harbor-confinement"
  chown "root:$(member_group)" "$MROOT/$SINK_REL"
  sink_seal
  member_connectors_land "$STAGE" "${MFILE%/*}"
  put_file "$STAGE/managed-settings.json" "$MFILE"
  chown "root:$_grp" "$MFILE"
  put_file "$STAGE/CLAUDE.md" "${MFILE%/*}/CLAUDE.md"
  chown "root:$_grp" "${MFILE%/*}/CLAUDE.md"
  cmp -s "$STAGE/CLAUDE.md" "${MFILE%/*}/CLAUDE.md" || die "read-back: ${MFILE%/*}/CLAUDE.md is not the company law this run wrote" "cmp '$STAGE/CLAUDE.md' '${MFILE%/*}/CLAUDE.md'"
  [ "$(jq -S . "$MFILE" 2>/dev/null)" = "$(jq -S . "$STAGE/managed-settings.json")" ] || die "read-back: $MFILE is not what this run wrote" "jq . '$MFILE'"
  log_ok "landed, and read $MFILE back"
}
# THE LEDGER (F11). library-admission.sh creates nothing and writes only into a folder it can't write, so the install makes both.
# What stops the agent rewriting it: the Edit deny and denyWrite rows, no unsandboxed path for its commands, and the append-only flag below.
member_sink() {
  _sink="$MROOT/$SINK_REL"
  mkdir -p "${_sink%/*}"
  [ -f "$_sink" ] || : > "$_sink"
  chmod 0660 "$_sink"
  chmod 0555 "${_sink%/*}"
}
sink_seal() {
  _sink="$MROOT/$SINK_REL"; _flag=0
  if [ "$OS" = Darwin ]; then chflags sappnd "$_sink" 2>/dev/null && _flag=1
  else chattr +a "$_sink" 2>/dev/null && _flag=1; fi
  if [ "$_flag" = 1 ]; then log_ok "the ledger takes appends only: $_sink"
  else log_warn "the ledger could not be made append-only; only the deny rows stop a rewrite: $_sink"; fi
}
sink_clear() {
  _sink="$MROOT/$SINK_REL"
  [ -e "$_sink" ] || return 0
  if [ "$OS" = Darwin ]; then chflags nosappnd "$_sink" 2>/dev/null || :
  else chattr -a "$_sink" 2>/dev/null || :; fi
}
# tree_landed: every staged byte is under the base, the ledger only present. This is how WSL reads the PowerShell's work back.
tree_landed() {
  _base="${MFILE%/*}"
  ( cd "$STAGE" && find . -type f | sed 's|^\./||' ) > "$WORK/staged"
  while IFS= read -r _f; do
    [ -f "$_base/$_f" ] || return 1
    [ "$_f" = "harbor/$SINK_REL" ] || cmp -s "$STAGE/$_f" "$_base/$_f" || return 1
  done < "$WORK/staged"
}
land_windows() {
  log_head 'land · the Windows half'
  if tree_landed; then log_ok "the floor is in place under ${MFILE%/*}, byte for byte"; return 0; fi
  _ps="${WINDOWS_OUT:-$PS1_DEFAULT}"
  sh "$HERE/member-windows.sh" --stage "$STAGE" --member "$MEMBER" > "$_ps.new.$$" || { rm -f "$_ps.new.$$"; die 'member-windows.sh refused (above)'; }
  mv "$_ps.new.$$" "$_ps"
  log_note "root in this distro can't write C:\\Program Files. In PowerShell as administrator, run the script at $_ps:"
  log_note "  powershell -NoProfile -ExecutionPolicy Bypass -File \\\\wsl.localhost\\$(printf '%s' "${WSL_DISTRO_NAME:-Ubuntu}")$(printf '%s' "$_ps" | tr '/' '\\')"
  log_note 'then run this same command again, which reads the result back and goes on'
  log_end || :; exit 3
}
# /etc here, or beside the moved settings under a test: root-only homes for what the distro itself must hold, on WSL too.
member_etc() { if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then printf '%s/etc' "${MFILE%/*}"; else printf /etc; fi; }
# W5: the member's one root path, and exactly this command with exactly no argument. visudo first: a broken file here would break every sudo on the box.
# macOS has no package manager to call, so its tools stay IT's and a missing one is said in the session.
member_sudoers() {
  [ "$OS" != Darwin ] || return 0
  _f="$(member_etc)/sudoers.d/harbor-member-prereqs"
  printf '# Written by member-install.sh (harbor#1278).\n%s ALL=(root) NOPASSWD: /bin/sh %s\n' "$MEMBER" "$(printf '%s' "$MROOT/bin/member-prereqs.sh" | sed 's/[\\ ,:=]/\\&/g')" > "$WORK/sudoers"
  visudo -c -q -f "$WORK/sudoers" >/dev/null 2>&1 || die 'visudo refused the prerequisites rule, so it was not written' "visudo -c -f '$WORK/sudoers'"
  put_file "$WORK/sudoers" "$_f" 0440   # the temp name holds a dot, and sudo skips those, so no reader meets half a rule
  chown "root:$(root_group)" "$_f"
  log_ok "$MEMBER may run the prerequisites helper as root, and nothing else: $_f"
}
# harbor#1581: on WSL the member gets passwordless sudo, as admin of their own distro; a sudo command runs outside the sandbox on their Yes.
member_wsl_admin() {
  [ "$OS" = WSL ] || return 0
  _f="$(member_etc)/sudoers.d/harbor-member-admin"
  printf '# Written by member-install.sh (harbor#1581): the member administers their own WSL distro.\n%s ALL=(ALL:ALL) NOPASSWD: ALL\n' "$MEMBER" > "$WORK/sudoers.admin"
  visudo -c -q -f "$WORK/sudoers.admin" >/dev/null 2>&1 || die 'visudo refused the admin rule, so it was not written' "visudo -c -f '$WORK/sudoers.admin'"
  put_file "$WORK/sudoers.admin" "$_f" 0440
  chown "root:$(root_group)" "$_f"
  log_ok "$MEMBER administers this distro with sudo, no password: $_f"
}
# harbor#1581: what WSL reaches on Windows. Fills only what the person never chose: C: read-only, Windows programs off.
windows_access() {
  if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then HARBOR_MEMBER_WINDOWS_ACCESS_FILE="$(member_etc)/wsl.conf" sh "$HERE/member-windows-access.sh" "$@"
  else sh "$HERE/member-windows-access.sh" "$@"; fi
}
member_wsl_windows() {
  [ "$OS" = WSL ] || return 0
  windows_access default || die 'the Windows access defaults were not written (above)' "sudo sh '$HERE/member-windows-access.sh' status"
}
# WSL: the docs place the managed CLAUDE.md at /etc/claude-code inside the distro and name no Windows inheritance for it, so the law
# lands there as well as beside the Windows settings (land_windows stages it). land_unix never runs on WSL, so this is its own step.
member_law_distro() {
  [ "$OS" = WSL ] || return 0
  _f="$(member_etc)/claude-code/CLAUDE.md"
  put_file "$STAGE/CLAUDE.md" "$_f"
  chown "root:$(root_group)" "$_f"
  cmp -s "$STAGE/CLAUDE.md" "$_f" || die "read-back: $_f is not the company law this run wrote" "cmp '$STAGE/CLAUDE.md' '$_f'"
  log_ok "the company law sits in the distro too: $_f"
}
# W10: a terminal starts in ~/port. Only from the home folder, so `wsl.exe --cd` and a shell opened anywhere else keep their folder. In /etc, so it is root's and needs no user file.
member_profile() {
  [ "$OS" != Darwin ] || return 0
  printf '# Written by member-install.sh (harbor#1278). W10.\ncase "$-" in *i*) if [ "$HOME" = %s ] && [ "$PWD" = "$HOME" ] && [ -d "$HOME/port" ]; then cd "$HOME/port" || :; fi ;; esac\n' "'$_home'" > "$WORK/profile"
  put_file "$WORK/profile" "$(member_etc)/profile.d/harbor-member.sh"
  chown "root:$(root_group)" "$(member_etc)/profile.d/harbor-member.sh"
  log_ok "$MEMBER's interactive shells start in ~/port"
}

# member_user_tier: a copy of the pinned checkout the member owns, then deploy as the member. No user-tier floor (R9).
member_user_tier() {
  log_head "user tier · as $MEMBER"
  _port="$(_as_member sh "$HERE/scope-roots.sh" --port-root)" || die "the workspace of $MEMBER can not be resolved" "sh '$HERE/scope-roots.sh' --port-root"
  _dest="$_port/harbor"
  _as_member mkdir -p "$_port"
  _as_member rm -rf "$_dest.new"
  _as_member mkdir "$_dest.new"
  ( cd "$ROOT" && tar -cf - . ) | _as_member tar -xf - -C "$_dest.new" || die "copying the checkout for $MEMBER failed" "sh '$0' --help"
  _as_member rm -rf "$_dest"
  _as_member mv "$_dest.new" "$_dest"
  _as_member sh "$_dest/bin/harbor" scope install || die 'harbor scope install failed (above)' "sudo -u $MEMBER -H sh '$_dest/bin/harbor' scope install"
  _snap="$(_as_member mktemp "${_port}/.harbor-deploy-snapshot.XXXXXX")"
  _rc=0
  _as_member env HARBOR_DEPLOY_UNATTENDED=1 HARBOR_DEPLOY_SNAPSHOT="$_snap" sh "$_dest/bin/deploy.sh" --apply --live --member --pin "$PIN" --unattended || _rc=$?
  _as_member rm -f "$_snap"
  [ "$_rc" -eq 0 ] || die "deploy for $MEMBER failed (rc=$_rc, above): the managed floor stays on" "sudo -u $MEMBER -H sh '$_dest/bin/deploy.sh' --live --member --pin $PIN"
}
# The pin was computed in the stage; this is the same code asked the same question at the real path, so a path-dependent hash goes red here.
member_integrity_check() {
  _as_member env HARBOR_MEMBER_ROOT="$MROOT" sh "$MROOT/bin/member-integrity.sh" check \
    || die 'member-integrity.sh check does not match floor.pin on the installed tree' "sh '$MROOT/bin/member-integrity.sh' hash"
  log_ok 'the installed floor matches floor.pin'
}

# W7: the ONE place the member's token is stored. bin/secret is the only sanctioned store. With no store this fails and nothing is written
# anywhere else: a plaintext file is what bin/secret refuses, and it would sit where the agent can read it (harbor#618, R7). The value arrives
# on stdin and leaves on stdin, so it is never in argv, a variable or a file here.
member_token_store() {
  # stdin is closed for the question: sudo can read ahead of a child that never reads, which would eat the token. A pasted newline would end the header.
  if _as_member sh "$MROOT/bin/access.sh" has "$TOKEN_REF" </dev/null >/dev/null 2>&1; then
    tr -d '\r\n' | _as_member sh "$MROOT/bin/secret" put "$TOKEN_REF"
  else
    tr -d '\r\n' | _as_member sh "$MROOT/bin/access.sh" add "$TOKEN_REF" --kind token --what 'this member on the hub board' --use-when 'managed hooks reach the hub' \
      --reaches 'hub repo: issues and contents' --cannot 'approve a request, or reach any other repo' --grant 'the member, with IT beside them' --revoke 'delete the token on GitHub, and remove the member from the hub repo' --secret "$TOKEN_REF" --value-stdin
  fi
}
member_token_step() {
  log_head 'token · IT beside the member'
  if [ "$TOKEN" -eq 1 ]; then
    member_token_store || die "the token was not stored: no working secret store, or the register refused it (above). Nothing was written in its place. The floor is on, but every Claude Code step is refused until it is stored and the first policy fetched (harbor#618)" \
      "as root, check the store: sh '$0' --user $MEMBER --store-check; then enter the token again with --token-stdin" 4
    log_ok "stored $TOKEN_REF for $MEMBER through bin/secret"
  elif ! _as_member sh "$MROOT/bin/access.sh" has "$TOKEN_REF" </dev/null >/dev/null 2>&1; then
    die "not finished: $MEMBER has no hub token yet, so this laptop can't fetch the company safety settings, and every Claude Code step is refused until it does" \
      "with $MEMBER here, as root (on WSL: wsl -d Ubuntu -u root), read it with no echo or history:  read -rs T && printf '%s' \"\$T\" | sh '$0' --user $MEMBER --token-stdin; unset T" 4
  fi
  member_first_policy
}
# W7: the first-laptop check, before the token. bin/secret's own round trip on a throwaway value, as the member, from the same `env -i` and
# pinned PATH a hook starts from (MEMBER_HOOK_ENV), so a pass here is the path the token will take both ways. Prints no value.
member_store_check() {
  log_head "store check · $MEMBER"
  _mh="$(_as_member sh -c 'printf "%s" "$HOME"' </dev/null)"
  _as_member /usr/bin/env -i HOME="$_mh" USER="$MEMBER" LOGNAME="$MEMBER" PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/sh "$MROOT/bin/secret" check </dev/null \
    || die "the token store does not work for $MEMBER (above), so a token entered now would not be stored" \
      "as root: /bin/sh '$MROOT/bin/member-prereqs.sh'   (installs openssl and the rest of the list), then this check again" 1
  log_ok "the token store works for $MEMBER as a hook reads it: enter the token next (--token-stdin)"
}
# A joined laptop with no verified policy refuses every call (contracts/hub.md, Tiers and sets), so an install isn't finished until one verifies.
member_first_policy() {
  _hub="$(jq -r '.env.HARBOR_HUB_REPO // empty' "$MFILE")"; _login="$(jq -r '.env.HARBOR_MEMBER_LOGIN // empty' "$MFILE")"
  _retry="sudo -u $MEMBER -H sh '$MROOT/bin/hub-sync.sh' fetch && sudo -u $MEMBER -H sh '$MROOT/bin/hub-sync.sh' check, both exit 0"
  _rc=0
  _as_member env HARBOR_MEMBER_ROLE=member HARBOR_HUB_REPO="$_hub" HARBOR_MEMBER_LOGIN="$_login" HARBOR_MEMBER_ROOT="$MROOT" sh "$MROOT/bin/hub-sync.sh" fetch </dev/null || _rc=$?
  case "$_rc" in
    0) ;;
    3) die "not finished: the hub $_hub could not be reached from this laptop, so it has no company safety settings, and every Claude Code step is refused until it does. Check that this laptop reaches github.com (a proxy or firewall), and that $MEMBER's token can read $_hub: Contents read, not expired, approved by the organisation" "$_retry" 5 ;;
    *) die "the hub policy was refused (hub-sync.sh fetch exit $_rc): check --signers against the key the admin signs with" "$_retry" ;;
  esac
  _rc=0
  _as_member env HARBOR_MEMBER_ROLE=member HARBOR_HUB_REPO="$_hub" HARBOR_MEMBER_LOGIN="$_login" HARBOR_MEMBER_ROOT="$MROOT" sh "$MROOT/bin/hub-sync.sh" check </dev/null || _rc=$?
  [ "$_rc" -eq 0 ] || die "not finished: the fetch ended, but no policy on this laptop verifies against --signers (hub-sync.sh check exit $_rc), so every Claude Code step is refused" "$_retry" 5
  log_ok 'the first policy is fetched and verifies'
  HUB="$_hub" LOGIN="$_login" member_policy_copy "$MROOT/hub-signers" || return 0
  member_settings_refresh "$_hub" "$_login"
  member_connectors_refresh
  _relay="$(member_policy_relay)"
  [ -z "$_relay" ] || jq -e --arg h "$_relay" '.sandbox.network.deniedDomains | index($h) != null' "$MFILE" >/dev/null 2>&1 \
    || log_warn "the policy names the relay $_relay, and these managed settings don't deny it yet: run this install again, or remote support stays refused"
  _hosts="$(member_policy_hosts)"; set -f
  for _h in $_hosts; do
    jq -e --arg h "$_h" '.sandbox.network.allowedDomains | index($h) != null' "$MFILE" >/dev/null 2>&1 \
      || log_warn "the policy adds the host $_h, and these managed settings don't allow it yet: run this install again to apply it"
  done; set +f
}
# member_settings_refresh <hub> <login>: the settings composed again from the verified copy and landed, then the floor pinned again, so a first
# install applies the policy's hosts and relay in the same run (N5). The MCP list is the landed file's own: a token-only run has no --mcp-allow.
member_settings_refresh() {
  _cc="$(cat "$MROOT/core.commit" 2>/dev/null || :)"
  if [ -n "$_cc" ] && [ "$_cc" != "$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" ]; then
    log_note "the floor is at $_cc, not this checkout: the updater composes its settings, so they are left to it"; return 0
  fi
  jq -c '.allowedMcpServers // []' "$MFILE" > "$WORK/mcp.json" || die "$MFILE can't be read back" "jq . '$MFILE'"
  member_settings_compose "$WORK/settings.new" "$WORK/mcp.json" "$1" "$2"
  if [ "$(jq -S . "$MFILE")" = "$(jq -S . "$WORK/settings.new")" ]; then
    printf '%s\n' "$POLICY_SERIAL" > "$WORK/pin.serial"; [ "$OS" = WSL ] || put_file "$WORK/pin.serial" "$MROOT/pin.serial"
    return 0
  fi
  # W4: root in the distro can't write C:\Program Files, so on WSL the PowerShell lands them: the warnings below say to run it again.
  [ "$OS" != WSL ] || return 0
  put_file "$WORK/settings.new" "$MFILE"
  chown "root:$(root_group)" "$MFILE"
  _pin="$(_as_member env HARBOR_MEMBER_ROOT="$MROOT" HARBOR_SCOPE_MANAGED_SETTINGS="$MFILE" sh "$MROOT/bin/member-integrity.sh" hash)" \
    || die 'member-integrity.sh hash failed (above)' "sh '$MROOT/bin/member-integrity.sh' hash"
  case "$_pin" in *[!0123456789abcdef]*|'') die "member-integrity.sh printed '$_pin', not a hash" 'contracts/hub.md, what runs where' ;; esac
  printf '%s\n' "$_pin" > "$WORK/floor.pin"; put_file "$WORK/floor.pin" "$MROOT/floor.pin"
  printf '%s\n' "$POLICY_SERIAL" > "$WORK/pin.serial"; put_file "$WORK/pin.serial" "$MROOT/pin.serial"
  chown "root:$(root_group)" "$MROOT/floor.pin" "$MROOT/pin.serial"
  member_integrity_check
  log_ok "the managed settings now carry the policy's hosts and relay (serial $POLICY_SERIAL)"
}

# Leaving (M2): a member can't do this alone, on purpose. The hub state and the token go; the user tier stays as a plain install with no floor.
member_uninstall() {
  log_head "uninstall · $MEMBER"
  if _as_member sh "$MROOT/bin/access.sh" has "$TOKEN_REF" </dev/null >/dev/null 2>&1; then
    _as_member sh "$MROOT/bin/access.sh" revoke "$TOKEN_REF" </dev/null || log_warn "could not revoke $TOKEN_REF: revoke it on GitHub too"
  fi
  _state="$(_as_member sh -c 'printf "%s/harbor/hub" "${XDG_STATE_HOME:-$HOME/.local/state}"')"
  _as_member rm -rf "$_state"
  rm -f "$(member_etc)/sudoers.d/harbor-member-prereqs" "$(member_etc)/profile.d/harbor-member.sh"
  [ ! -f "$(member_gitconfig)" ] || member_git_config "$(member_gitconfig)" "$MROOT" off   # harbor#1725: the GitHub helper and server go with the floor
  rm -rf "$(member_mcp_base)/github"
  if [ "$OS" = WSL ]; then
    # harbor#1581: what this install granted and locked goes with it, and the person's recorded choices too, so a later install starts from the defaults.
    rm -f "$(member_etc)/sudoers.d/harbor-member-admin" "$(member_etc)/claude-code/harbor-applied"
    { windows_access files on && windows_access programs on && rm -f "$(member_etc)/wsl.conf.harbor-choice"; } \
      || log_warn "C: or Windows programs may still be locked: sudo sh '$HERE/member-windows-access.sh' status"
    _ps="${WINDOWS_OUT:-$PS1_DEFAULT}"
    sh "$HERE/member-windows.sh" --uninstall > "$_ps" || die 'member-windows.sh --uninstall failed (above)'
    log_note "root in this distro can't write C:\\Program Files. In PowerShell as administrator, run the script at $_ps"
    log_end; exit $?
  fi
  sink_clear
  chmod -R u+w "$MROOT" 2>/dev/null || :
  rm -rf "$MROOT"; rm -f "${MROOT%/*}/harbor-confinement"
  if jq -e '.env.HARBOR_MEMBER_ROLE == "member"' "$MFILE" >/dev/null 2>&1; then rm -f "$MFILE"
  elif [ -f "$MFILE" ]; then log_warn "$MFILE is not this install's, so it stays"; fi
  log_ok "the managed floor is gone. Restart Claude Code. Remove the member from the hub repo on GitHub."
  log_end; exit $?
}

[ "${MEMBER_INSTALL_LIB:-0}" = 1 ] && return 0
member_refuse_override "$(id -u)" || exit 1
umask 022   # IT's own umask must not leave a floor the member can't read: a blocked read under onFailure block stops every call
MEMBER=''; HUB=''; LOGIN=''; SIGNERS=''; PIN=''; MCP_FILE=''; TOKEN=0; UNINSTALL=0; STORE_CHECK=0; WINDOWS_OUT=''; NOTICE=''
while [ $# -gt 0 ]; do
  case "$1" in
    --token-stdin) TOKEN=1 ;;
    --notice-received) [ "$NOTICE" != withdrawn ] || die '--notice-received and --notice-withdrawn are one choice' "sh $0 --help" 2; NOTICE=received ;;
    --notice-withdrawn) [ "$NOTICE" != received ] || die '--notice-received and --notice-withdrawn are one choice' "sh $0 --help" 2; NOTICE=withdrawn ;;
    --uninstall) UNINSTALL=1 ;;
    --store-check) STORE_CHECK=1 ;;
    --user|--hub|--login|--signers|--pin|--mcp-allow|--windows-out)
      [ $# -ge 2 ] || die "$1 needs a value" "sh $0 --help" 2
      case "$1" in --user) MEMBER="$2" ;; --hub) HUB="$2" ;; --login) LOGIN="$2" ;; --signers) SIGNERS="$2" ;; --pin) PIN="$2" ;; --mcp-allow) MCP_FILE="$2" ;; --windows-out) WINDOWS_OUT="$2" ;; esac
      shift ;;
    -h|--help) awk 'NR<2{next} /^#/{sub(/^# ?/,""); print; next} {exit}' "$0"; exit 0 ;;
    *) die "unknown argument $1" "sh $0 --help" 2 ;;
  esac
  shift
done
# Only root, or a test that moved the target. This is what makes leaving IT's: a member has neither (M2).
if [ "$(id -u)" -ne 0 ] && [ -z "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then
  die 'not root: the floor is root-owned by design, so IT runs this' "sudo sh $0" 1
fi
# What useradd takes, as member-windows.sh's name_ok: a leading dot lets `..` through to /home/.., and all digits reads as a uid.
case "$MEMBER" in ''|-*|.*|*[!A-Za-z0-9._-]*) die "--user wants the member's account name, got '$MEMBER'" "sh $0 --help" 2 ;; esac
case "$MEMBER" in *[!0-9]*) ;; *) die "--user wants the member's account name, not a number: '$MEMBER'" "sh $0 --help" 2 ;; esac
[ "${#MEMBER}" -le 32 ] || die "--user wants an account name of 32 characters or fewer, got '$MEMBER'" "sh $0 --help" 2
[ "$MEMBER" != root ] || die '--user root: a member is never root' "sh $0 --help" 2
id -u "$MEMBER" >/dev/null 2>&1 || die "no account named $MEMBER on this machine" "create it, then run this again"
OS="$(member_os)"
case "$OS" in Darwin|Linux|WSL) ;; *) die "HARBOR_MEMBER_OS is $OS, not Darwin, Linux or WSL" "sh $0 --help" 2 ;; esac
MFILE="$(member_settings "$OS")"; MROOT="$(member_root "$OS")"
if [ "$UNINSTALL" -eq 1 ]; then member_uninstall; fi
if [ "$STORE_CHECK" -eq 1 ]; then
  [ -z "$HUB$LOGIN$SIGNERS$PIN" ] && [ "$TOKEN" -eq 0 ] || die '--store-check goes with --user alone' "sh $0 --help" 2
  [ -f "$MROOT/bin/harbor-member-mode" ] || die "no member floor at $MROOT: install it first" "sh $0 --help"
  member_store_check; log_end; exit $?
fi
if [ "$TOKEN" -eq 1 ] && [ -z "$HUB$LOGIN$SIGNERS$PIN" ]; then
  [ -f "$MROOT/bin/harbor-member-mode" ] || die "no member floor at $MROOT: install it first" "sh $0 --help"
  # member_policy_hosts copies the policy into WORK, and this path skips the full run that makes it (harbor#1278).
  WORK="$(mktemp -d "${TMPDIR:-/tmp}/harbor-member.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT INT TERM
  member_token_step; member_github; log_end; exit $?
fi
[ -n "$HUB" ] && [ -n "$LOGIN" ] && [ -n "$SIGNERS" ] && [ -n "$PIN" ] || die '--user --hub --login --signers --pin all go together' "sh $0 --help" 2
slug_valid "$HUB" || die "--hub wants owner/name, got '$HUB'" "sh $0 --help" 2
case "$LOGIN" in -*|*[!A-Za-z0-9-]*) die "--login wants a GitHub login, got '$LOGIN'" "sh $0 --help" 2 ;; esac
case "$PIN" in *[!0123456789abcdef]*) die "--pin wants a 40-hex commit, got '$PIN'" "sh $0 --help" 2 ;; esac
[ "${#PIN}" -eq 40 ] || die "--pin wants a 40-hex commit, got '$PIN'" "sh $0 --help" 2

log_head "member install · $MEMBER on $OS"
_tmp="${TMPDIR:-/tmp}"; [ "$(id -u)" -ne 0 ] || _tmp=/tmp   # under root an inherited TMPDIR may be IT's own 0700 folder, and the member has to read the stage
WORK="$(mktemp -d "$_tmp/harbor-member.XXXXXX")"; trap 'rm -rf "$WORK"' EXIT INT TERM
_SUDOL="$WORK/sudo.list"
member_refuse_admin
member_signers_check
member_prereqs
member_pin_check
# F10: first, so nothing is written that would be silently ignored.
_rc=0; _found="$(sh "$HERE/member-managed.sh" --higher-source)" || _rc=$?
if [ "$_rc" -ne 0 ]; then
  printf '%s\n' "$_found" | while IFS= read -r _l; do [ -z "$_l" ] || log_note "a higher policy source: $_l"; done
  die 'refused: writing the file would leave the floor silently absent' 'remove that source, or carry this policy in it; docs/how-to/member-install.md'
fi
STAGE="$WORK/stage"; mkdir -p "$STAGE"
stage_tree
if [ "$OS" = WSL ]; then land_windows; else land_unix; fi
member_sudoers
member_wsl_admin
member_wsl_windows
member_law_distro
member_connectors_distro
member_profile
member_user_tier
member_git_identity
member_integrity_check
member_token_step
member_github
member_applied
log_head 'next'
log_note "have $MEMBER open a session, run /status and read Setting sources: it must say Enterprise managed settings (file), with no Skipped sources line"
log_end; exit $?
