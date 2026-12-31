#!/usr/bin/env sh
# git-credential.test.sh (harbor#1725, control member.connectors) — git reaches github.com with the GitHub connector's stored token, through the root-owned
# helper bin/member-git-credential.sh, and the token reaches git's HTTPS transport and nothing else. The canary is made at run time; the store is the keychain
# stub, so nothing reaches a real Keychain; the gitconfig is the one member-install.sh writes (its own function), read through GIT_CONFIG_SYSTEM.
#   1 the policy's GitHub connector row composes and launches   2 the helper serves git's transport   3 it refuses every other caller, host and condition
#   4 store and erase keep nothing                                5 the system gitconfig the install writes
# git's transport is stood in for by a shell named git-remote-https: the helper reads its caller from the process table, as it does under real git.
# A real `git push` to github.com is not run here (no network in a suite): docs/how-to/member-install.md, "Not verified", says so.
. "$(dirname "$0")/../../lib/core.sh"; t_init
. "$(dirname "$0")/../../cli/keychain-stub.sh"
unset CLAUDECODE CLAUDE_CODE_ENTRYPOINT HARBOR_MEMBER_ROLE GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT GIT_TRACE_REDACT GIT_SSL_NO_VERIFY \
  GIT_SSL_CAINFO GIT_SSL_CAPATH SSL_CERT_FILE SSL_CERT_DIR CURL_CA_BUNDLE   # a runner's own would make every case a refusal
H="$T_TMP/home"; PORT="$H/port"; PV="$PORT/harbor-private"; mkdir -p "$H" "$PORT"   # the helper takes HOME from member.conf, so the register sits where that home puts it
export HOME="$H" HARBOR_SCOPE_PRIVATE="$PV" PORT_ROOT="$PORT"
sh "$T_ROOT/bin/scope.sh" install --private-only >/dev/null 2>&1
# A managed root as it lands: the helper and the person's command are real copies (the root is found from where they sit); the store tools are links.
MR="$T_TMP/m/Program Files/harbor"; mkdir -p "$MR/bin"
for f in member-git-credential.sh member-connectors.sh; do cp "$T_ROOT/bin/$f" "$MR/bin/$f"; done
for f in secret access.sh library-log.sh scope-roots.sh scope-repo-sources.sh library-fs.sh library-hub.sh; do [ -f "$T_ROOT/bin/$f" ] && ln -s "$T_ROOT/bin/$f" "$MR/bin/$f"; done
ln -s "$T_ROOT/contracts/credential-patterns.tsv" "$MR/bin/credential-patterns.tsv"   # member-files.txt puts it beside the tool, and access.sh add refuses without it
ln -s "$T_ROOT/contracts/roots.tsv" "$MR/bin/roots.tsv"
printf 'hub=o/n\nlogin=member-gh\nhome=%s\n' "$H" > "$MR/member.conf"
# The row docs/how-to/hub-admin.md gives the admin, word for word.
GROW='{"name":"github","ref":"github","env":"GITHUB_PERSONAL_ACCESS_TOKEN","service":"GitHub, a fine-grained token for the company repositories","command":["/opt/company-mcp/github/github-mcp-server","stdio","--toolsets=context,repos,pull_requests","--exclude-tools=merge_pull_request,delete_file,create_repository,fork_repository"]}'
OTHER='{"name":"acme","ref":"acme-crm","env":"ACME_API_KEY","service":"Acme CRM","command":["/opt/company-mcp/acme/server"]}'
printf '[%s]' "$GROW" > "$MR/connectors.json"
HELPER="$MR/bin/member-git-credential.sh"
CANARY="canary$(openssl rand -hex 14)"; VAL="$T_TMP/value"
# The system gitconfig, written by the install's own function: the library half of member-install.sh, sourced.
SYSCFG="$T_TMP/etc/gitconfig"; mkdir -p "${SYSCFG%/*}"
gcfg() { MEMBER_INSTALL_LIB=1 sh -c '. "$0"; member_git_config "$1" "$2" "$3"' "$T_ROOT/bin/member-install.sh" "$SYSCFG" "$MR" "$1"; }
gcfg on
GLOBAL="$T_TMP/global-gitconfig"; : > "$GLOBAL"
export GIT_CONFIG_SYSTEM="$SYSCFG" GIT_CONFIG_GLOBAL="$GLOBAL" GIT_TERMINAL_PROMPT=0 HARBOR_MEMBER_GIT_KEEP_ENV=KC_STUB
# git's transport: a shell under git's own name (a link: macOS kills a copied system binary), which runs the helper as git does, the request on stdin.
SHELLBIN="$(command -v dash 2>/dev/null || command -v bash)"; mkdir -p "$T_TMP/gitcore"; ln -s "$SHELLBIN" "$T_TMP/gitcore/git-remote-https"
REQ="$T_TMP/req"; printf 'protocol=https\nhost=github.com\n\n' > "$REQ"
transport() { # [request file]: the helper's answer to git's transport, stdout then a line, then stderr
  "$T_TMP/gitcore/git-remote-https" -c "/bin/sh '$HELPER' get < '${1:-$REQ}'; :" 2> "$T_TMP/err"   # '; :' keeps it the parent, as git's fork is
}
# Whether this box lets a command read its own ancestors (a macOS sandbox does not): the caller check needs it, and refuses without it.
PSOK=0; ps -o comm= -p $$ >/dev/null 2>&1 && PSOK=1
password() { printf '%s\n' "$1" | sed -n 's/^password=//p'; }

t_section "1 - the policy's GitHub connector row composes into managed-mcp.json and passes the signed policy's format"
printf '[%s]' "$GROW" > "$T_TMP/conn.json"
sh "$T_ROOT/bin/member-managed.sh" --mcp-servers "$T_TMP/conn.json" --root /etc/claude-code/harbor > "$T_TMP/mcp.json" 2>/dev/null; t_eq "the row composes" 0 "$?"
t_eq "Claude Code starts the pinned server through the launcher, with ref github" \
  "/etc/claude-code/harbor/bin/member-mcp-launch.sh github -- /opt/company-mcp/github/github-mcp-server stdio --toolsets=context,repos,pull_requests --exclude-tools=merge_pull_request,delete_file,create_repository,fork_repository" \
  "$(jq -r '.mcpServers.github.args[3:] | join(" ")' "$T_TMP/mcp.json")"
jq --argjson c "[$GROW]" '.connectors = $c' "$T_ROOT/tests/hub/fixtures/policy.json" > "$T_TMP/p.json"
t_exit "hub-format.sh passes a policy carrying it" 0 sh "$T_ROOT/bin/hub-format.sh" policy "$T_TMP/p.json"
jq --argjson c "[$(printf '%s' "$GROW" | jq -c '.command += ["--log-file=/tmp/x"]')]" '.connectors = $c' "$T_ROOT/tests/hub/fixtures/policy.json" > "$T_TMP/p2.json"
t_exit "...and refuses the same row with a flag that names a path (a log file the agent could read)" 1 sh "$T_ROOT/bin/hub-format.sh" policy "$T_TMP/p2.json"

t_section "2 - git's transport gets the stored token, and nothing on the way keeps it"
printf '%s\n' "$CANARY" > "$VAL"
HARBOR_MEMBER_CONNECTOR_VALUE_FILE="$VAL" sh "$MR/bin/member-connectors.sh" key github >/dev/null 2>&1; t_eq "the person stores the GitHub token with the connector's own command" 0 "$?"
rm -f "$VAL"
if [ "$PSOK" = 1 ]; then
  OUT="$(transport)"
  t_eq "git-remote-https asks: the answer carries the token as the password" "$CANARY" "$(password "$OUT")"
  t_eq "...and the person's login as the user name" member-gh "$(printf '%s\n' "$OUT" | sed -n 's/^username=//p')"
  t_eq "...and nothing on stderr carries it" 0 "$(grep -c -- "$CANARY" "$T_TMP/err" || :)"
else
  t_eq "ps cannot see this command's own processes (a macOS sandbox): the helper refuses there, which is what it must do" 'quit=1' "$(transport)"
  printf '  note: the transport cases need ps; they run outside a sandbox (CI)\n'
fi
# The launcher, with the documented row: the server is a stand-in at /opt/company-mcp/github's place (a seam moves the base), the jail a stand-in that records.
cp "$T_ROOT/bin/member-mcp-launch.sh" "$MR/bin/"
CO="$T_TMP/co"; mkdir -p "$CO/github" "$T_TMP/cleantree"; printf x > "$T_TMP/cleantree/f"; chmod 444 "$T_TMP/cleantree/f"; chmod 555 "$T_TMP/cleantree"
printf '#!/bin/sh\n{ [ "$GITHUB_PERSONAL_ACCESS_TOKEN" = "%s" ] && echo key-ok || echo key-wrong; echo "$*"; } > "%s"\n' "$CANARY" "$T_TMP/server.out" > "$CO/github/github-mcp-server"
chmod 555 "$CO/github/github-mcp-server" "$CO/github" "$CO"
printf '#!/bin/sh\nwhile [ "$#" -gt 0 ] && [ "$1" != "--" ]; do shift; done\nshift\nexec "$@"\n' > "$T_TMP/bwrap.stub"; chmod 555 "$T_TMP/bwrap.stub"
COP="$(CDPATH='' cd -P "$CO" && pwd -P)"; TRUST="$(CDPATH='' cd -P "$T_TMP" && pwd -P)"
printf '[%s]' "$(printf '%s' "$GROW" | jq -c --arg d "$COP/github" '.command[0] = ($d + "/github-mcp-server")')" > "$MR/connectors.json"
HARBOR_MEMBER_LAUNCH_ROOT="$COP" HARBOR_MEMBER_LAUNCH_BWRAP="$T_TMP/bwrap.stub" HARBOR_MEMBER_LAUNCH_TREES="$T_TMP/cleantree" HARBOR_MEMBER_LAUNCH_KEEP_ENV=KC_STUB \
  HARBOR_MEMBER_LAUNCH_TRUST_UNDER="$TRUST" sh "$MR/bin/member-mcp-launch.sh" github -- "$COP/github/github-mcp-server" stdio --toolsets=context,repos,pull_requests \
  --exclude-tools=merge_pull_request,delete_file,create_repository,fork_repository > /dev/null 2>&1 < /dev/null
t_eq "the launcher starts the documented server with the stored token in GITHUB_PERSONAL_ACCESS_TOKEN" key-ok "$(head -n 1 "$T_TMP/server.out" 2>/dev/null)"
t_eq "...and exactly the documented arguments" "stdio --toolsets=context,repos,pull_requests --exclude-tools=merge_pull_request,delete_file,create_repository,fork_repository" "$(sed -n 2p "$T_TMP/server.out" 2>/dev/null)"
rm -f "$T_TMP/server.out"; printf '[%s]' "$GROW" > "$MR/connectors.json"
t_eq "the canary is in no register, store item, blob, home file or the root" 0 "$(grep -rl -- "$CANARY" "$PV" "$KC_STUB/items" "$H" "$MR" "$SYSCFG" "$GLOBAL" 2>/dev/null | wc -l | tr -d ' ')"
t_eq "the store tool's argv never carried it" 0 "$(grep -c -- "$CANARY" "$KC_STUB/argv.log" || :)"

t_section "3 - every other caller, host and condition gets no token"
OUT="$(git credential fill < "$REQ" 2>"$T_TMP/err")"; RC=$?
t_eq "git credential fill (the plain way to print it) gets no token" '' "$(password "$OUT")"
t_eq "...and git stops: the helper said quit" 128 "$RC"
t_has "...saying why" "$(cat "$T_TMP/err")" "only git's own HTTPS transport"
OUT="$(/bin/sh "$HELPER" get < "$REQ" 2>"$T_TMP/err")"
t_eq "the helper run from a shell gets no token" 'quit=1' "$OUT"
if [ "$PSOK" = 1 ]; then
  printf 'protocol=https\nhost=gitlab.example.com\n\n' > "$T_TMP/req.other"
  t_eq "another host gets no answer at all, so git goes on as if the helper were not there" '' "$(transport "$T_TMP/req.other")"
  printf 'protocol=http\nhost=github.com\n\n' > "$T_TMP/req.http"
  t_eq "plain http to github.com gets no answer" '' "$(transport "$T_TMP/req.http")"
  printf 'protocol=https\nhost=github.com.example.net\n\n' > "$T_TMP/req.lookalike"
  t_eq "a look-alike host gets no answer" '' "$(transport "$T_TMP/req.lookalike")"
  # the sandbox: the store's folder cannot be read (Claude Code's sandbox denies ~/.local/share/secret)
  chmod 000 "$H/.local/share/secret"; OUT="$(transport)"; chmod 700 "$H/.local/share/secret"
  t_eq "a store the command cannot read (the sandbox): no token, git told to quit" 'quit=1' "$OUT"
  t_has "...saying the sandbox never can, and what to do" "$(cat "$T_TMP/err")" 'Inside Claude Code'"'"'s sandbox it never can be'
  t_eq "CONTROL: with the store readable again the same request is served" "$CANARY" "$(password "$(transport)")"
  printf '[%s]' "$OTHER" > "$MR/connectors.json"
  t_eq "a policy with no GitHub connector: no token, though one is stored" 'quit=1' "$(transport)"
  t_has "...saying the policy declares none" "$(cat "$T_TMP/err")" 'declares no GitHub connector'
  printf '[%s,%s]' "$OTHER" "$GROW" > "$MR/connectors.json"
  t_eq "CONTROL: with it listed again the request is served" "$CANARY" "$(password "$(transport)")"
  t_eq "a trace that would print the Authorization header (GIT_TRACE_REDACT=0) gets no token" 'quit=1' "$(GIT_TRACE_REDACT=0 transport)"
  t_eq "GIT_SSL_NO_VERIFY gets no token" 'quit=1' "$(GIT_SSL_NO_VERIFY=1 transport)"
  git config --file "$GLOBAL" 'http.https://github.com.sslVerify' false
  t_eq "http.sslVerify false for github.com gets no token" 'quit=1' "$(transport)"
  git config --file "$GLOBAL" --unset 'http.https://github.com.sslVerify'
  t_eq "a CA bundle of the caller's choosing (GIT_SSL_CAINFO) gets no token" 'quit=1' "$(GIT_SSL_CAINFO="$T_TMP/ca.pem" transport)"
  t_eq "...nor SSL_CERT_FILE, which OpenSSL reads" 'quit=1' "$(SSL_CERT_FILE="$T_TMP/ca.pem" transport)"
  git config --file "$GLOBAL" 'http.https://github.com.sslCAInfo' "$T_TMP/ca.pem"
  t_eq "...nor http.sslCAInfo for github.com" 'quit=1' "$(transport)"
  git config --file "$GLOBAL" --unset 'http.https://github.com.sslCAInfo'
  git config --file "$GLOBAL" credential.helper store
  t_eq "a store helper after the company's (it would write the token to ~/.git-credentials) gets no token" 'quit=1' "$(transport)"
  t_has "...naming where it is set" "$(cat "$T_TMP/err")" "$GLOBAL"
  git config --file "$GLOBAL" --unset credential.helper
  git config --file "$GLOBAL" 'credential.https://gitlab.example.com.helper' store
  t_eq "CONTROL: a helper scoped to another host is not git's for github.com: served" "$CANARY" "$(password "$(transport)")"
  git config --file "$GLOBAL" --unset 'credential.https://gitlab.example.com.helper'
  t_eq "a helper added on git's command line (git -c, GIT_CONFIG_PARAMETERS) gets no token" 'quit=1' "$(GIT_CONFIG_PARAMETERS="'credential.helper'='cache'" transport)"
  t_eq "CONTROL: with none of these the request is served" "$CANARY" "$(password "$(transport)")"
fi
t_red member.connectors

t_section "4 - store and erase keep nothing"
printf 'protocol=https\nhost=github.com\nusername=x\npassword=%s\n\n' "$CANARY" > "$T_TMP/req.store"
t_eq "store prints nothing" '' "$(/bin/sh "$HELPER" store < "$T_TMP/req.store" 2>&1)"
t_eq "erase prints no token" 0 "$(/bin/sh "$HELPER" erase < "$T_TMP/req.store" 2>&1 | grep -c -- "$CANARY" || :)"
t_has "...and tells the person how to store a new one" "$(/bin/sh "$HELPER" erase < "$T_TMP/req.store" 2>&1)" 'member-connectors.sh'"'"' key github'
rm -f "$T_TMP/req.store"
t_eq "neither wrote it anywhere" 0 "$(grep -rl -- "$CANARY" "$H" "$MR" "$T_TMP/etc" "$GLOBAL" 2>/dev/null | wc -l | tr -d ' ')"

t_section "5 - the system gitconfig the install writes"
t_eq "git reads the helper list for https://github.com as: cleared, then the company helper alone" \
  "|!/bin/sh '$MR/bin/member-git-credential.sh'|" "$(git config --get-all credential.https://github.com.helper | tr '\n' '|')"
gcfg on
t_eq "a second run lists it once" 2 "$(git config --file "$SYSCFG" --get-all credential.https://github.com.helper | wc -l | tr -d ' ')"
git config --file "$SYSCFG" --add core.autocrlf input
gcfg off
t_eq "off takes both values away" '' "$(git config --file "$SYSCFG" --get-all credential.https://github.com.helper || :)"
t_eq "...and leaves the file's other settings" input "$(git config --file "$SYSCFG" core.autocrlf)"
t_done
