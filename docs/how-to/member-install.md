---
kind: how-to
owner: @VytCepas
status: unreviewed
---

# Set up a member laptop (harbor#1278)

For IT. One setup per laptop, for one named person who is **not** an administrator. Afterwards the agent on that laptop works inside limits it can't change. Format: `contracts/hub.md`.

**This holds only if the member is not an administrator.** An administrator can edit the managed source itself. The install refuses root with no password: a member in `root` or in a group that is root by another name (`docker`, `lxd`, `incus`, `incus-admin`, `libvirt`, `libvirtd`, `microk8s`, `disk`: `MEMBER_ROOT_GROUPS` in `bin/member-install.sh`), a sudoers grant marked `NOPASSWD`, and sudo set to `!authenticate`. The one passwordless line it allows is its own prerequisites rule, from an earlier run. An admin whose `sudo` asks for a password (`sudo`, `admin`, `wheel`, or a password grant) is noted and let through: on **macOS** (harbor#1278, decided 2026-12-02), because a member who installs on their own Mac needs `sudo`, and on **Linux** too (harbor#1278, decided 2026-12-09). **WSL** goes further (harbor#1581, [WSL is the sandbox](#wsl-is-the-sandbox)): there the member administers the distro with passwordless sudo. Everywhere, an admin member can remove the floor; that is accepted.

**On macOS and Linux, sandboxed commands reach a list of hosts and nothing else; on WSL the network is open (harbor#1581).** Data can still leave to a listed host, and there the text guards are all that's left. See [The network](#the-network) before a laptop holds anything that matters.

## What you need before you start

**From the hub admin:**

- the hub repo as `owner/name`
- the `allowed_signers` file holding the signing key
- the pin: a 40-character commit of `harbor-core`. The same value as `core.commit` in the hub policy

**A pin must exist in `harbor-core`.** The member installs from the public export, not from harbor. A commit reaches it only through an export, so a new pin or a hotfix needs an export first.

**On GitHub, once per hub (the admin):**

1. The hub repo is private and owned by an **organisation**. A personal account can't issue the narrow token.
2. Each member is a full org member, at repo role **Read**. Not an outside collaborator, who can't use a fine-grained token. Not Write, which would make them an admin of the hub.
3. Admins hold Write or above, and are listed in signed `approval.approvers`.
4. The organisation allows fine-grained tokens. If it requires approval, a token stays `pending` until an owner approves it.

**On GitHub, per member (the member, with you beside them):**

Create a fine-grained token: resource owner the organisation, repository the hub only, permissions **Issues: read and write** and **Contents: read**. A member who has a personal tools repo (`docs/how-to/hub-admin.md`, section 10) lists that repo too and takes **Contents: read and write**; the hub-only token cannot reach it. GitHub ties a token to the person who made it, so nobody can make it for them. Note its expiry date: when it lapses, very-high calls stay denied and the board goes quiet.

**On the Claude side (an Owner, in the admin console):**

- Check that **Managed settings** is empty, or carries this policy. A server-managed policy outranks everything below and can't be seen from the laptop before sign-in.
- Turn **Cloud sessions** off, or accept that they sit outside this floor: a device file doesn't reach them.

## macOS and Linux

Copy `bin/member-bootstrap.sh` and the signers file to the laptop, then:

```sh
sudo sh member-bootstrap.sh --pin <commit> --user <member> --hub <owner/name> --login <github login> --signers <file>
```

It asks nothing. It clones `harbor-core` at the pin into `/opt/harbor-core`, installs the prerequisites, writes the managed root and settings, and installs the user tier as the member, less the shims and agents `contracts/operator-only.tsv` lists (the operator's `gcloud` commands, the `browser-runner` agent): a laptop that an earlier install gave them loses them at its next update, unless the file or link is the person's own. On every laptop it also gives git a name and an address where the person has none: the GitHub login, and GitHub's noreply address for that account, in the person's own git config.

**A stock Mac has no `git`, only a `/usr/bin/git` placeholder that opens Apple's install dialog.** Then the bootstrap stops with exit 1 and says it "could not clone" (measured in a macOS 26 VM, 2026-12-02). Install Apple's command line tools first: `xcode-select --install`, or without a dialog, `softwareupdate -i "Command Line Tools for Xcode <version>"` (about 17 minutes in that VM).

## Windows, with WSL2

1. Install Claude Desktop, version 1.37937.0 or later.
2. From a `harbor-core` checkout at the pin, so the bootstrap it carries is the pinned one, print the laptop's script:

   ```sh
   sh bin/member-windows.sh --setup --pin <commit> --user <member> --hub <owner/name> --login <github login> --signers <file> > harbor-setup.ps1
   ```

3. Copy `harbor-setup.ps1` to the laptop. Signed in to Windows **as the member**, in PowerShell **as administrator** from that same account: `powershell -NoProfile -ExecutionPolicy Bypass -File harbor-setup.ps1`.

**Whose account runs it matters.** WSL installs a distro per Windows account ("a per-user installation", Microsoft's WSL setup guide). Elevated with another admin's credentials, the script installs Ubuntu for that admin, and the member's Claude Desktop never sees it. If the member isn't a Windows administrator, add them to Administrators for the setup and remove them afterwards: a member who stays one can remove the floor. Check with `wsl -l -v` as the member afterwards: `Ubuntu` must be listed.

**Exit 4 is the normal end** of a first run: the floor is on and the token isn't stored yet (below).

It asks nothing. It installs WSL and Ubuntu when they are absent, creates the member's Linux user and makes it the distro's default user, then runs the bootstrap inside as root. That stops with exit 3 because root in the distro can't write `C:\Program Files`, which is the point, so the script runs the Windows half itself: the floor under `C:\Program Files\ClaudeCode`, then the settings, then `HKLM\SOFTWARE\Policies\Claude\disableWslSessions` set to 0. It runs the bootstrap again, which reads the Windows folder back byte for byte and carries on, then adds the two desktop shortcuts.

**A first WSL install can need a restart.** The script then exits 3010 and says so: restart Windows and run the same script again. Nothing is lost. It notes the boot it asked on (`C:\ProgramData\harbor-setup-restart.txt`): if Windows has restarted and Ubuntu is still not registered (`--no-launch` can leave it installed, not registered), the script stops with exit 1 and says so, never a second 3010.

The member's default user matters: a distro with none runs sessions as root, where none of this holds. If `/etc/wsl.conf` already names another default user, the script stops.

If a device refuses WSL sessions: Help > Troubleshooting > Show Logs in File Explorer, then search `main.log` for `[wslPolicyGate] denying WSL session`.

## WSL is the sandbox

Decided 2026-11-19 (harbor#1581): on WSL the distro is the boundary, not a sandbox inside it, so a colleague can install and run what they need.

- **Inside WSL:** the whole home is writable and the network is open. A command outside Claude's sandbox (`sudo`, a system write) runs after the person's Yes. The member has passwordless sudo (`/etc/sudoers.d/harbor-member-admin`).
- **Still unwritable from a sandboxed command:** what Claude Code or a login shell runs outside the sandbox with no prompt: `~/.local/bin`, `~/bin`, shell rc files, git config and hooks, and Claude's own install (`MEMBER_WSL_HOME_DENY` in `bin/member-managed.sh`). Otherwise a planted file would get out, and on to sudo, unasked.
- **The floor still holds:** its settings and hooks sit in `C:\Program Files\ClaudeCode`, which root in the distro can't write, and with `wslInheritsWindowsSettings` Claude Code reads `/etc/claude-code` only when no Windows document is present. Root can change only the in-distro copies there (`CLAUDE.md`, `managed-mcp.json`).

### Windows from WSL

`bin/member-windows-access.sh` sets this in `/etc/wsl.conf`. By default C: is read-only and Windows programs are off. Read-only is a remount at boot, so C: stays mounted: without `/mnt/c` the floor's settings would not be read. The person overrides on request: the agent asks, then runs `sudo sh ".../member-windows-access.sh" files on` or `programs on`. A choice is kept, so a re-install doesn't undo it. A change applies after WSL restarts. If `[boot] command` is already set, C: stays writable and the tool says so. Not yet run on a real laptop: the first install is the pilot, and `/status` after the restart must still say `Enterprise managed settings`.

## macOS: leaving the sandbox on a Yes

Decided 2026-12-07 (harbor#1727): on a Mac, too, a command may run outside Claude's sandbox after the person's Yes (`MEMBER_DARWIN_RETRY` in `bin/member-managed.sh`). Git with the stored token, npm's cache and a local dev server can't work inside it.

- **What stays:** the sandbox is on for every other command, the network inside it is the host list, and it can't open a local port or write the home folder, except the package tools' own folders below.
- **The package tools' folders** (harbor#1278, decided 2026-12-09): a sandboxed command may write `~/.npm`, `~/.bun/install/cache`, `~/.cargo/registry`, `~/.cargo/git`, `~/go/pkg/mod` and `~/Library/Caches/pip` (`MEMBER_DARWIN_HOME_WRITE` in `bin/member-managed.sh`), so an install that only fills its cache stays inside. Never `~` itself, `~/.local/bin` (on many a `PATH`, so a program written there could later run outside the sandbox), `~/Library/LaunchAgents`, `~/Library/Preferences`, a shell rc file or a credential file. **Residual:** a cache a later unsandboxed install reads can be poisoned from inside.
- **What a Yes means:** that command runs as the person, with their files and their network. On a Mac where the person is an administrator, `sudo` still asks for their password, which the agent doesn't have.
- **Linux** keeps the strict sandbox: no command leaves it.

## The network

A member's sandboxed commands reach a list of hosts and nothing else: `MEMBER_NETWORK=allowlist` in `bin/member-managed.sh`, the default by the operator's decision on #1278 (2026-11-07). The list is three parts, composed at install into `sandbox.network.allowedDomains`:

1. `contracts/confinement-hosts.txt`, core's: GitHub, PyPI, the Anthropic API.
2. `contracts/member-hosts.txt`: what normal work needs beyond that, each host under a comment naming its purpose. npm and Yarn, Node.js, Ubuntu's mirrors, GitHub's release and archive downloads, and the other common package registries: Rust's crate registry, the Go module proxy and checksum database, RubyGems, Maven Central, the Gradle plugin portal, Packagist and NuGet. Hosts anyone can publish arbitrary content to, such as `raw.githubusercontent.com`, are left out.
3. Signed policy `hosts`: the hosts this company adds (contracts/hub.md).

`allowManagedDomainsOnly` stays on, so no lower settings file adds a host. The WebFetch tool isn't sandboxed: it follows its permission rules. Each signed policy `hosts` row is also a managed `WebFetch(domain:<host>)` allow row (harbor#1278), so a site the admin signed for is fetched without asking each time: `allowManagedPermissionRulesOnly` keeps no person's "always allow". Any other site is asked about or refused rather than fetched silently, and the managed hook still runs first. Core's and the member list's rows get no WebFetch row: they serve package tools, not reading.

**Why not an open network.** `open`, the other value, composes a managed `WebFetch(domain:*)` that lets sandboxed commands reach any host. It was the default until 2026-11-07 and was reversed because it made the sandbox no wall: `deniedDomains` matches host names only, so with everything else open an agent reaches any host by its IP address, or opens a tunnel, and anything it can read can leave. Setting `open` again is a one-line core commit, and that is the trade it buys back.

### If a site is blocked

A command that needs a host not on the list fails to connect, and the agent says so. The person tells their admin which site it was and what they were doing, through the board or however the company asks for help. They can't add it themselves, and neither can the agent.

The admin adds the host to `hosts` in `policy.json`, then `harbor hub sign`:

```json
"hosts": ["pypi.example-company.com", "*.internal.example-company.com"]
```

Each entry is one host name in lower case, with at most one leading `*.`. A bare `*`, a `*.` over a top-level name such as `*.com`, and any row that would admit a support relay are refused when the policy is checked.

**A new host reaches a laptop when the settings are composed again**, never from a session, which can't change them:

- the install does it after the first policy verifies, so a first install applies the hosts and relay that policy names in the same run
- the updater does it after every update it applies, if IT has scheduled it (`templates/member/`)
- otherwise IT runs the install again on the laptop

Until then the host stays blocked there, even though the signed policy lists it, and the install says so. On WSL the settings sit under `C:\Program Files`, which root in the distro may not be able to write (W4): there the install asks for the PowerShell again, and the updater keeps the old file and says so.

Hosts are read only from a copy root verified itself, and never from a policy whose serial is below the last one applied (`pin.serial` in the managed root).

## Prerequisites

Harbor installs what it needs. The list is `contracts/member-prereqs.txt`, and the install and the session both read it.

`bin/member-prereqs.sh` is root-owned and takes no arguments. It installs that list and nothing else: an argument, a changed list or anything but a plain package name is refused. `/etc/sudoers.d/harbor-member-prereqs` lets the member run exactly that command with no password. At SessionStart, `member-session.sh` calls it when a command on the list is missing. A failure never holds the session: it says so in the session note, and an install still running after 90 seconds is left to finish.

macOS has no package manager to call, so there is no rule there and a session doesn't look: the install checks its tools, and they stay IT's.

## Where work starts

Work belongs in `~/port`. The docs say a WSL session starts in the home folder, and name no setting to change it: `startDirectory` exists for SSH connections only. So:

- the install creates `~/port`, and managed `permissions.additionalDirectories` makes it a working directory from anywhere
- an interactive shell that starts in the home folder moves to `~/port`, through `/etc/profile.d/harbor-member.sh`. A shell opened anywhere else stays where it is
- the **Harbor setup** and **Harbor support** shortcuts on the desktop use `wsl.exe --cd`
- a session that opens in the home folder is told in its context to work in `~/port`

Show the member once: in the session's folder picker, choose `~/port`. Whether Desktop remembers that folder is W10.

## The token

Every command here runs as root. **On WSL** the member has no `sudo`: open a root shell with `wsl -d Ubuntu -u root` from the member's own PowerShell and run them there without `sudo`. On Linux, put `sudo` in front.

**First, check the store** (W7). On Linux and WSL the token goes in a file store that needs no keyring, no session bus and no display, so this works whether or not the member has a session open:

```sh
sh /opt/harbor-core/bin/member-install.sh --user <member> --store-check
```

It writes a throwaway value as the member, reads it back from the same `env -i` and pinned `PATH` a hook starts from, and removes it. Exit 0 says `the token store works`. Anything else names what failed, and the one fix is the prerequisites helper, which installs `openssl` and the rest of `contracts/member-prereqs.txt`:

```sh
/bin/sh '<managed root>/bin/member-prereqs.sh'
```

Then run the check again. Don't enter the token until it passes: a token that can't be stored is never written anywhere else.

With the member beside you, read the token without echo or history, paste it from their browser, and press Enter:

```sh
read -rs T && printf '%s' "$T" | sh /opt/harbor-core/bin/member-install.sh --user <member> --token-stdin; echo "exit $?"; unset T
```

The value goes to `bin/secret` on stdin, and then the first policy fetch runs.

**Where it lives on Linux and WSL.** `bin/secret` in the managed root keeps it as `~/.local/share/secret/hub-token.enc`, encrypted, beside `hub-token.key`, the passphrase. The folder is 0700 and both files 0600, the member's. It is not a keyring, by measurement: under WSL's `login -f` start there is no password for PAM to unlock one with, so gnome-keyring has no "login" collection and every write fails, and one unlocked by hand locks again when the distro stops after idling, which no hook can answer. A keyring a hook can read unattended holds its key the same way this file store does. So this is no stronger at rest than the laptop's disk encryption, and nothing else stops another process running as the member. What keeps the agent out is the floor: `admission.hub-token-read` in its Bash, the `Read` and `Grep` rows, and `sandbox.credentials` over the folder (`contracts/hub.md`). On macOS it stays in the login Keychain. Nothing here needs an execute bit: the floor runs `secret` with `sh`.

**The install isn't finished until a first policy verifies.** A laptop joined to a hub with no verified policy refuses every Claude Code step, because a hub rule could raise any call. So:

- With no token, the install lands the floor and stops with exit 4, naming the command above.
- With a token but no policy, it stops with exit 5 and says why: the laptop can't reach github.com (a proxy or firewall: a corporate proxy goes in managed `env`, see `contracts/hub.md`, Network env), or the token can't read the hub (Contents read, not expired, approved by the organisation). Fix that, then run `sudo -u <member> -H sh '<managed root>/bin/hub-sync.sh' fetch` and `... check`: both exit 0 when it's done.
- A policy that doesn't verify against `--signers` is exit 1.

**No secret store means no token.** Exit 4 says so, and nothing is written in its place. The floor is on, but every step is refused until the store works (`--store-check`) and the first policy verifies.

## Check it

The file being on disk proves nothing: a higher source would hide it with no warning. Have the member open a session and run `/status`:

- `Setting sources` says `Enterprise managed settings (file)`
- there is no `Skipped sources` line

If it says `(remote)`, `(plist)` or `(HKLM)`, another policy won and this floor is not in force. `claude doctor` lists any entry that was dropped.

## The logs notice (release 2)

The laptop sends Harbor's logs counts only after you hold the member's **signed receipt of the logs notice** (harbor#1278, `legal/dpia.md` R11). Then run the install again with `--notice-received`; it writes `<managed root>/notice-received`. Until then the laptop counts nothing and seals nothing, and the board shows only what it showed in release 1. If they object or withdraw, run it with `--notice-withdrawn`: the counts stop at the next send. A re-run with neither flag keeps what is there.

The install also makes the account's random logs id, once: `<managed dir>/harbor-ids/<account>.id`. It is not the login, it survives `--uninstall` and a reinstall, and it never appears on the board. The member reads it with `harbor hub id` and gives it to ask for their data or its deletion; deleting it is adding it to the hub's `logs/excluded-ids.txt`, which the loader drops and deletes from the logs store.

## If it refuses

| It says | Do |
|---|---|
| a higher policy source | Remove it, or carry this policy in it. Writing the file would leave the floor silently absent |
| a file this install did not write | A managed file already exists. Merge by hand or remove it: this install doesn't share one |
| is in the group `docker` (or another root-by-another-name group) | Take the member out of it. It is root with no password, and root can undo all of this |
| has a sudoers grant with no password | Remove it, or make it ask for a password. `sudo -l -U <member>` lists it |
| sudo is set not to ask for a password | Remove the `!authenticate` Defaults entry |
| not the pinned commit | The pin must be the commit you run from: use the bootstrap |
| below the … already applied | The member's policy is an older signed file than the laptop last applied. Have them fetch (`hub-sync.sh fetch`), then run it again |

## Recovery

The dispatcher blocks a call if it fails, so a broken script stops all work until you act, and invalid JSON in a managed file stops Claude Code starting. Only an administrator can fix either, by design.

1. **Roll back**: run the same command with the previous pin. Moving back is allowed on this path, and each loss is printed as a WARN.
2. **Remove it**: `sudo sh /opt/harbor-core/bin/member-install.sh --user <member> --uninstall`. On WSL it writes a script to run as administrator.

Either works with Claude Code down, because neither needs a session.

## Updates (harbor#1589)

When you raise the hub pin, each laptop learns it at the next session start: the person sees one line, "a company update is ready", and nothing changes until they act.

- **Windows (WSL):** the setup leaves a **Harbor update** shortcut on the shared desktop. It asks Windows for an administrator once, reads the pin from the hub policy the laptop has already verified, and runs the setup's own bootstrap and install at that pin, Windows half included. It refuses when no verified policy is on the laptop, and does nothing only when the last install inside the distro *ended* at the hub's pin and serial (`/etc/claude-code/harbor-applied`, written as the install's last step). A run that stopped between the Windows half and the distro half is applied again on the next click, and a policy signed again with the next serial is applied too, so the admin can make every WSL laptop apply it again (hub-admin.md, section 4). Every update carries the shortcut's inner script, so a fixed check reaches a laptop without its setup run again. A laptop set up before this change gets the shortcut only from one more setup run.
- **macOS and Linux:** the line says to ask you; run `sudo sh /opt/harbor-core/bin/member-update.sh` there.

Nothing runs on a schedule: the operator chose a click over a background job. The shortcut has never run on real Windows; `tests/member/windows/sim-windows.sh` proves it parses and lints in PowerShell 7 and 5.1 rules, and `tests/member/windows/script.test.sh` proves the root script inside.

## Leaving

Only IT can remove this: a member can't, because the rules are root's. The decision that a person may uninstall at any time now means **through IT**. `--uninstall` revokes the token, removes the hub state and the managed floor, and leaves a plain install with no floor. Then remove the member from the hub repo and delete the token on GitHub.

A failed fetch never does any of this. Policy goes only by a signed `revoked` entry or by you.

## A colleague's API key (connectors, control `member.connectors`)

An API key is entered by the person, never by their agent, and is used only by a company **connector**: an MCP server the admin declared in the signed policy (docs/how-to/hub-admin.md, section 11). The agent calls the connector's tools; the key is in that server's process only.

1. The admin adds the connector and tells you its ref (`acme-crm`). Open Claude Code once more after the next update, so its tools appear.
2. In a terminal of your own, **outside Claude Code**, run `sh "<managed folder>/bin/member-connectors.sh" key acme-crm`. The managed folder is `/etc/claude-code/harbor` on Linux, `/Library/Application Support/ClaudeCode/harbor` on macOS, `/mnt/c/Program Files/ClaudeCode/harbor` on WSL (`sh bin/member-managed.sh --where` prints it). It asks for the key without showing it, and puts it in the company store. It refuses inside a Claude Code session, and for a ref the policy does not list.
3. `member-connectors.sh list` shows each connector and whether its key is stored (names only). Run `key` again with a new key to replace it.
4. Never paste a key into Claude Code, a file, a `.env` or a note. If the agent is about to write one, a company note tells it to stop.

### Residual risk (read this)


**Checked against Claude Code's sources (2.1.319 and 2.1.322, by the audit of this lane):** the Linux sandbox starts a command with bubblewrap `--unshare-pid` and `--proc /proc`, so a command sees only its own processes, and the Read tool refuses `/proc`. That was read from the sources and mounted as root in a container; a member uid on a real laptop was not exercised, and the macOS sandbox has no equivalent that was inspected. The managed settings also deny `Read(//proc/**)` (and the dispatcher's read-deny table carries it) and pin `sandbox.enableWeakerNestedSandbox` to `false`, because that flag swaps the fresh `/proc` for `--bind /proc` and would show a connector server's environment to a command.

**The jail (since the fifth audit).** The launcher no longer relies on judging paths alone: it runs the server in a bubblewrap view that holds only root-owned trees (`/usr`, `/etc`, the connector's folder, a private `/proc` and an empty `/tmp`), so nothing the agent can plant exists for the server to load, and a server's own `/proc/<pid>/environ` is not visible to anything else. If bubblewrap cannot start, the server does not start, and neither does it when anything in or under `/usr`, `/etc` or the connector's folder is writable by the member (a `/usr/local` handed to the user), which the launcher scans for at every start. **Proved in the sim container, with `sim-linux.sh --jail-proof` (opt-in: it runs the container with seccomp unconfined, which no member laptop does; without it these rows are SEAM):** the launcher's own jail arguments, run with the real `bwrap` as root, the process then dropped to the member, hide six planted files and a planted plugin, a `sys.path` module and a venv standard library (controls without the jail load all of them), and the key still reaches the server. **Not proved there:** bwrap as the member (an unprivileged user cannot start bubblewrap in a container: the row is marked SEAM) and the macOS Seatbelt jail.

The agent runs as the same user as the connector's server. What keeps it from the key is, in order: the key is in no file the agent can read (the store is denied to its sandboxed shell, and the Read tool's rows cover it); the server is started by Claude Code from a root-written file, outside the agent's reach, and the launcher refuses any other server or ref; the sandbox hides other processes where it can (`/proc` on Linux when the sandbox gives the command its own process view, and `ps` and process-argument reads on macOS, which the Seatbelt profile denied when this was measured). **If a sandbox leaves the server's process visible to the same user, the agent could read `/proc/<pid>/environ` of the connector's server and take its key.** The tests cannot start the real sandbox (the Docker simulation has none), so this is not proven closed: it rests on the sandbox, not on this launcher. The same agent can also ask the connector's tools to do anything the key allows, which is the point of a connector: give a key only the rights the work needs, and rotate it at the service if you doubt it. A key typed at a prompt the agent faked on your terminal is a social-engineering risk no file stops: the real prompt is only ever run by you, by the path above.

## GitHub (the `github` connector, harbor#1725)

When the admin declares the GitHub connector (docs/how-to/hub-admin.md, "The GitHub connector"), each person does one thing: make a GitHub token and store it. Nobody runs `gh auth login`, and the token never goes into Claude Code.

1. **Make a fine-grained token** on github.com: your picture → Settings → Developer settings → Personal access tokens → Fine-grained tokens → Generate new token.
   - **Resource owner:** the company organisation, not your own account.
   - **Repository access:** only the company repositories you work on ("Only select repositories"), or all of the organisation's.
   - **Permissions:** Contents **Read and write**, Pull requests **Read and write**, Issues **Read-only**, Actions **Read-only**. Nothing else (GitHub adds Metadata read by itself).
   - **Expiration:** 90 days or less. If the organisation approves tokens, wait for the approval.
2. **Store it**, in a terminal of your own, outside Claude Code: `sh "<managed folder>/bin/member-connectors.sh" key github`, and paste the token when asked (it is not shown). The managed folder is `/etc/claude-code/harbor` on Linux, `/Library/Application Support/ClaudeCode/harbor` on macOS, and `/mnt/c/Program Files/ClaudeCode/harbor` on WSL.
3. **Restart Claude Code.** The agent now has GitHub tools: it lists and reads repositories, branches, commits and files, issues, and Actions runs and their logs, and opens pull requests. It cannot merge one, delete a file, open, edit or comment on an issue, or start, re-run or cancel a workflow run through them.
4. **git on the command line** uses the same token, through a helper root set in the system gitconfig, for `https://github.com` only. Use HTTPS addresses (`https://github.com/<org>/<repo>.git`, not `git@github.com:`), and the system git (`/usr/bin/git`; Homebrew's git reads another system config).
   - In a terminal of your own, `git clone`, `pull` and `push` just work, on every laptop.
   - **On WSL and macOS**, the agent's own `git push` or `pull` works only as a command outside the sandbox, which Claude Code asks you to approve first. Inside the sandbox git stops with "the GitHub token could not be read from the company store. Inside Claude Code's sandbox it never can be": that is the design, not a fault.
   - **On Linux** the agent's commands never leave the sandbox, so the agent uses its GitHub tools, and you run `git push` and `pull` yourself.
5. **If git says another credential helper would be handed the token**, your own git config names one (`store`, `cache` or a manager). Find it with `git config --show-origin --get-regexp credential` and remove it, or scope it to its own host: it would keep a copy of the token where the agent can read it.
6. **When GitHub refuses the token** (it expired, or was revoked), git says so: make a new one and run step 2 again.

### What you approve (read this)

The helper gives the token only to git's own HTTPS transport talking to `github.com`. It refuses `git credential fill`, a helper run by hand, a trace with redaction off, TLS checking turned off, and a second helper that would keep a copy. Those are speed bumps, not a wall: **a command that runs outside the sandbox runs as you**, and one written to dig the token out of the store can. The wall is your Yes. Approve `git clone`, `pull`, `push` and `fetch` you recognise; refuse a command outside the sandbox that names `credential`, `secret`, `GIT_TRACE`, `printenv` or `env`, or that you do not understand. Whatever the token may do, the agent may do through its GitHub tools: give it only the repositories and the two permissions above, and ask the admin to protect the main branch.

## What this floor doesn't reach

| Surface | State |
|---|---|
| Local sessions on Windows | Left on, and they fail closed. A Local session reads the same policy, the managed hook can't run there, and `onFailure: block` refuses every tool call. Tell staff to pick WSL in the environment selector |
| WSL sessions | The governed surface. See the first row below |
| SSH sessions | Off: `sshHostAllowlist` is empty. Over SSH the remote host's settings would apply, not these |
| Cloud sessions | Device files don't reach them. Turn them off in the admin console |
| Cowork | Not covered. Check your Claude Desktop configuration |
| Windows endpoint tools | They can't see processes inside WSL |
| Tests with code (`member.tests`) | A project whose `.git` is a file or a symlink (a linked worktree), a split-index repo or a sha256 repo is not checked: the check fails open and says nothing. Only a registered project with a plain `.git` folder is |

## Not verified

No Windows laptop and no root were available when this was built. Tests stub root's tools and run with moved paths, so they prove the commands and the bytes, never a laptop.

| What | Why it matters | Settled by |
|---|---|---|
| Whether a Local session really refuses every tool | The route depends on it: the docs grey out the WSL entry if Local is turned off, so Local stays on (#1278) | W9. One line: `MEMBER_DISABLE_LOCAL` in `bin/member-managed.sh` |
| The PowerShell itself | It has never run. Its payload is proved, its commands are not | The first Windows run |
| `bin/secret` executable on `/mnt/c` | `hub-sync.sh` and `hub-board.sh` read the token only through a `secret` that tests executable (`-x`), while the install stores it with `sh`. The PowerShell writes no mode, so drvfs decides: its default shows every file executable, a `metadata` or `fmask` mount may not. Then the install's store succeeds and every hook reads "no token", which on GitHub is exit 5 and requests that can't reach the admin | The first Windows run: `ls -l` on that file |
| Hooks running from `/mnt/c`, and the ledger there | The writer refuses a folder it can write, and `/mnt/c` may report every folder writable, so records may not land | W4 |
| Elevated PowerShell reading `\\wsl.localhost` | If it can't, copy the script to a local admin folder first | The first Windows run |
| Agent reaching distro root through `wsl.exe` | Scripts on `/mnt/c` don't depend on it; the user tier does | W5 |
| The sandbox on stock WSL | `failIfUnavailable` refuses sessions if bubblewrap can't start | W6 |
| The allowlist through the sandbox proxy on WSL: package managers honour the proxy, and the hosts in `contracts/member-hosts.txt` are enough for normal work | Composed and tested as JSON, never run in a session. A missing host blocks work until policy adds it and the install runs again | W6, and the pilot's first week |
| `wsl --install --no-launch` and the restart it can need, as `--setup` drives them | They have never run. Only the text and the distro-side script are tested. Microsoft's WSL source returns 0 from `--install` when a restart is needed and installs no distro until then; whether the laptop's wsl.exe does, and whether `--no-launch` registers the distro, is unproved | The first Windows run: `wsl --install --distribution Ubuntu --no-launch; $LASTEXITCODE` on a laptop without WSL, then `wsl -l -v` after the restart |
| The prerequisites helper from a hook, and `sudo` running a file on `/mnt/c` | On WSL a Windows ACL decides who can write that file, not its owner | W5 |
| Desktop keeping a chosen folder, and login shells in a Desktop terminal | If it forgets, the session opens in the home folder and only the context note steers the agent | W10 |
| The file store on a real WSL laptop, and writing a logged-out member's macOS Keychain | Proved in an Ubuntu 24.04 container with systemd as PID 1 and a `login -f` session, never on Windows. `--store-check` is the two-minute answer on the first laptop | W7 |
| `sshHostAllowlist: []` turning SSH off | Read from a summary of the docs, not tested | A Desktop run |
| The whole chain on a clean laptop | Plan step 4's done-when | A real laptop |
| The agent's commands outside the sandbox on a Mac (harbor#1727) | Composed and tested as JSON, never run in a member's session on a Mac | The first Mac: the agent runs `git pull`, Claude Code asks, and it works on a Yes |
| `git push` through the GitHub helper, and the GitHub MCP server under the launcher, on a member laptop (harbor#1725) | Tested with a stand-in transport and a stub store. Probed on a Mac: real `git ls-remote` against github.com asked the helper through `git-remote-https` and sent its answer; the server, in the launcher's Seatbelt profile, reached GitHub's API. Not run: the real launcher (it needs root's `/opt/company-mcp`), bwrap on WSL. On the pilot laptop (2026-12-08) clone and push worked and the server's calls failed; the jail now binds `/mnt/wsl/resolv.conf`, the file WSL links `/etc/resolv.conf` to (harbor#1736), not yet run on a laptop | The pilot laptop: the agent lists the repo through its tools, and a `git pull` outside the sandbox |
