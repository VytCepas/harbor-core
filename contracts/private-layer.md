# The private layer - `harbor-private/`, data only

**Seam:** core reads it; nothing in it is code, except `harbor-pack/`, a pack the pack loader installs and gates like any
other (harbor#1273). Shape from `DESIGN.md` (harbor#966 amended, harbor#1149).
The directory is `${HARBOR_SCOPE_PRIVATE:-$PORT_ROOT/harbor-private}`, with `PORT_ROOT` as in
[port-root.md](./port-root.md). `harbor scope install` creates it and never overwrites a file in it.

| File | Format | Read by |
|---|---|---|
| `repos.tsv` | `id` TAB `path` TAB `kind` TAB `remote`, optionally TAB `topology` TAB `interaction` and TAB `note`, and (all four together) TAB `domain` TAB `governed` TAB `owner` TAB `covers`; `#` lines and the header skipped | `bin/scope-roots.sh --repos`, `--rows`, `--repo <id>`, `--remote <id>`, `--topology <id>`, `--platform-ids`, `--registry-check`; through `--platform-ids`, `lint-domain.sh --repos` and `lint-constitution.sh` know the platform's own repos; through `--repo` and `--remote`, `deploy-bootstrap.sh` finds a pack's checkout and where to clone it from |
| `systems.tsv` | the systems `harbor <system> <verb>` dispatches, in the columns of core's `contracts/systems.tsv`: `system` TAB `verb` TAB `run` TAB `json` TAB `summary`. It may add a system or a verb and never replaces a core row; a workload's own system (which core cannot name) is a row here, not an edit to `bin/harbor` | `bin/scope-system.sh`, read after core's table; `bin/harbor` hands it a word that is no verb. Absent is core's systems alone |
| `harbor.toml` | flat TOML subset (below) | `bin/scope-roots.sh --conf <key>`; `bin/deploy.sh` and `bin/deploy-bootstrap.sh` read `components` and `packs` through it |
| `terms.tsv` | client, system, org and vendor terms, in the core `terms.tsv` columns | `bin/lint-name.sh`, the naming overlay (harbor/D-85) |
| `leaks.tsv` | the leak gate's patterns, never terms: `id` TAB `kind` TAB `pattern` TAB `note`, kind one of literal, word, domain, email-domain, regex | `bin/lint-leaks.sh` (harbor/D-79, harbor/D-85; harbor#1149) |
| `leaks-baseline.txt` | one number: the private leak count, which only goes down | `bin/lint-leaks.sh --check`, when the file exists |
| `access/` | account, role and route cards; names only, never a secret; format in [access-card.md](./access-card.md) | `bin/scope-roots.sh --access`, the one resolver; through it `skills/access-ledger/bin/check-routes.sh`, `skills/topology/bin/check-topology.sh`, `context-rules/user/access-route.sh` and lint `doc.urls-cited` |
| `access/register.md` | the identity register: one `## <id>` entry per account, role, app, mailbox or token, each with a `secret:` reference, never a value; created with a header only; format in [access-register.md](./access-register.md) | `bin/access.sh` (`harbor access`), the one reader; through it `bin/secret`, which refuses a ref no entry names |
| `context-rules/` | the rule packs that name a client or one of its repos, in the shape of core's `context-rules/`: `user/` (the `.md` packs every session carries, and `projects.tsv`, the registry: `name` TAB `~/path` TAB `what it covers`), one folder per repo (`<name>/*.md`, seeded into that repo by `--projects`) and `notes.tsv` (their probe rows, in the columns of `fixtures/injection-rule/notes.tsv`); see [`context-rules/`](#context-rules) | `bin/scope-roots.sh --inject` and `--projects`, the resolver; through it `bin/context-injection-install.sh`, `bin/memory-route.sh`, `bin/access-environment.sh`, `bin/scope.sh`, `tests/context/injection-rule/notes.test.sh` (`HARBOR_CONTEXT_NOTES_PRIVATE`) and lint `IJ1`..`IJ5`. Absent is core's box tier alone, no registry and nothing to seed |
| `checks.md` | private check rows (client monitors): a fragment in the register's own shape, see [`checks.md`](#checksmd) | `bin/check-registry-generate.sh`; through it `deploy-runtime-install.sh`, `drift-install.sh`, `lint-findings.sh`, `lint-conventions.sh` (`drift.launchd-plist`, `audit.finding-lanes`) |
| `controls.tsv` | the `check.<id>` control rows of those checks, in the core `standards/naming/controls.tsv` columns | nothing yet: `bin/lint-name.sh` overlays `terms.tsv` only |
| `manual-jobs.tsv` | the layer's manual jobs, the ones `harbor run <id>` answers (harbor#1630, operator decision 2026-12-06): `id` TAB `cadence` (`<N>h` or `<N>d`) TAB `script and arguments` TAB `why`; `#` and blank lines free. The script is a bare file name installed in the config dir's `bin/` (a pack ships it) and its arguments are plain words (`[A-Za-z0-9._=:,@+-]`, single spaces): a path, a quote, a glob or a metacharacter makes the row refused. A row whose id is a core manual job is refused (core's row stands), and so is a repeated id. A private row runs ONLY the installed script, never one beside `check-manual-run.sh` and never one from this checkout. Read from the copy deploy installs, `<config dir>/bin/manual-jobs-private.tsv` (so a row added here is live only after the next deploy; a deploy whose layer has no file removes the copy and names the jobs that go). `harbor` runs from a checkout, which takes that copy when it exists and reads this live file only while none is installed; `HARBOR_STATUS_DUE_REGISTRY`, when set, names the only due registry. A row that does not parse is dropped and said, on every `harbor run` and in `harbor due` (exit 3); it refuses the deploy. No file is no private jobs, said nowhere. A `manual: harbor run <id>` schedule cell in this layer's `checks.md` is accepted by `drift.launchd-plist` only for an id in this file or in core's | `bin/check-manual-run.sh` (`harbor run`, `harbor run --list`, and `--private-rows`, the one judge of a row), `bin/status-due.sh` (`harbor due`), the DUE token of `bin/status-fleet-glyph.sh`, `bin/deploy-runtime-install.sh` (the installed copy) and `bin/drift-install.sh` (holds that copy to this file), lint `drift.launchd-plist` |
| `jobs/` | private scheduled jobs: the launchd plists of the checks in `checks.md` and in `harbor-pack/checks.md` (a pack ships no plist, harbor#1273), named `com.harbor.<id>.plist` | `drift.launchd-plist` (the plist a row owes) and `drift-renew-check.sh` (built here, installed nowhere). Core has no plist installer either: the operator copies a plist into the LaunchAgents folder, from `jobs/` here and from `launchd/` there |
| `browser-hosts.txt` | hosts `harbor chrome` admits beyond core's allowlist (an operator's own vendor stack, a company's internal UIs and its partners', a client's tools, an operator's own tenants and coursework), in the allowlist's own shape: a line admits the host and its subdomains, under a comment saying why | `bin/access-browser-agent.sh` (the `goto`/`tab-new` host check) and `context-rules/user/browser-route.sh`, each after the core list. Absent is the core list alone |
| `browser-client-hosts.txt` | clients' live sites, in the same shape: `harbor chrome` opens them in a blank lane only, with the trackers blocked (harbor#1768); a line here outranks `browser-hosts.txt` | `bin/access-browser-agent.sh` and `bin/access-chrome-mcp.ts`. Absent or empty, no client's site is known: none opens through it, and `confirm_allow_host` refuses |
| `browser-blocked-hosts.txt` | sites beyond core's list whose own rules bar AI agents (an operator's ad platforms, a shop admin), in the same shape: no browser tool opens one, and a line here outranks every list above (harbor#1957) | `bin/access-browser-agent.sh`, `bin/access-chrome-mcp.ts`, `bin/access-browser.sh`, `bin/access-browser-hosts-add.sh`, `bin/access-desktop.sh`, `context-rules/user/browser-route.sh` and `skills/access-ledger/bin/check-routes.sh`, each beside core's list. Absent beside a `browser-hosts.txt`, `harbor chrome` opens nothing: an empty file says there is none |
| `browser-own-hosts.txt` | the sites that are our own, in the same shape: the only ones whose requests `harbor chrome network` lists (harbor#1768) | `bin/access-chrome-mcp.ts`. Absent or empty: `network` is refused everywhere but on a dev server in a blank lane |
| `confinement-hosts.txt` | hosts a confined shell command may reach beyond core's `contracts/confinement-hosts.txt` (the APIs a workload's tools call), in core's shape: one host per line, `*.` for subdomains, under a comment saying why. Keep it short (#555 decision 11): each new row is an operator `sudo` install | `bin/deploy-confinement.sh`, after the core list, deduplicated. Absent is the core list alone, byte for byte; a row that does not compose, or a file that exists and cannot be read, refuses the install |
| `confinement-paths.txt` | write, deny-write and read rows beyond core's `contracts/confinement-paths.txt` (a workload tool's cache or config dir, its CA bundle), as `<kind> <path>` with `@PORT_ROOT@` and `@DELIVERABLES@` resolved; paths are resolved paths, since Seatbelt ignores a symlinked spelling | `bin/deploy-confinement.sh`, after core's rows, same refusals. Absent is core's rows alone |
| `main-folders.txt` | home-relative folders (`~/Sites`) an agent must not change through the file tools, beyond core's `contracts/main-folders.txt`, one per line under a comment saying why; no glob | `bin/scope-managed-folders.sh`, after core's rows (each becomes an Edit deny row in the managed file); through it `bin/drift-wall.sh`. A row that is not home-relative refuses the read. Absent is core's rows alone |
| `launchd-wall-exempt.tsv` | `launchd label` TAB `path or path prefix` TAB `reason`: a `com.harbor.*` job allowed to run code from inside the confinement's write list (a workload's job until it is moved to an installed copy); `#` lines skipped | `bin/drift-launchd-wall.sh`, after core's file. A row with no reason makes the check unchecked. Absent is core's file alone |
| `confinement-mcp.tsv` | `server` TAB `wrap` or `exempt` TAB `reason`: how a workload's local MCP server holds the main-files invariant (`wrap` = it must start under `srt`; `exempt` = it cannot, and the reason says what bounds it instead); `#` lines skipped | `bin/drift-wall.sh`, after core's `contracts/confinement-mcp.tsv`. A server with no row is `does not hold`. Absent is core's file alone |
| `citations.md` | the rows of `docs/reference/citations.md` for hosts core does not name, same row shape | lint `doc.urls-cited` (T7), beside `docs/reference/citations.md`. Absent is the core ledger alone. A hand-kept ledger: `bin/doc-cite-verify.sh` fetches the tree's URLs, not these |
| `notes/` | free-form markdown, one file per subject, never parsed | the skill or core page that names the file (`docs/explanation/boundary.md` names `notes/boundary.md`, the stubs of harbor/D-45, harbor/D-55 and harbor/D-69 name `notes/repo-names.md`, harbor#1273), by the path its own `SKILL.md` prints through `sh bin/scope-roots.sh --private`: `dev-tracking` (this layer's own pack) reads `notes/dev-tracking.md`. Facts a skill must not carry (a project, a host, an org, a workspace id) live here, and the skill says what to do without them. Absent is no facts, not an error |
| `port-paths-exempt.tsv` | the rows of `contracts/port-paths-exempt.tsv` for every repo but harbor's own (a client's directory, a sibling's file), in the same columns | `bin/lint-port-paths.sh`, after the core table. Absent, unreadable or no layer is the core table alone, and those lines count again. `PORT_PATHS_EXEMPT`, when set, names the only table read |
| `required-checks.tsv` | the rows of `contracts/required-checks.tsv` whose repo cannot be named in a public tree (the operator's private repos, another org's): `repo` TAB `check name`, exactly as `gh pr checks` prints it; `#` and blank lines free. It adds a required check for any repo and removes none core lists. **Not a protected path:** core's file is class `ci-gate` and needs the operator's approval to change, an edit here needs none and is read at once by a checkout run, so a row belongs here only when core cannot carry it; `harbor deploy` lists any row the new installed list drops | `bin/gate-required-generate.sh`, which prints core's rows then this file's; through it `deploy-runtime-install.sh` (the installed `bin/required-checks.tsv`, which an installed `gate-merge-stack.sh` reads and which has no `scope-roots.sh` to find a layer with), `drift-install.sh`, `gate-merge-check.sh` and `gate-pr-wait.sh` (their default list, run from a checkout) and `gate-merge-stack.sh` (harbor's rows, run from a checkout). Absent, empty or no layer is core's rows alone, byte for byte. A file that does not compose (a row that is not `owner/name` TAB check) or exists and cannot be read (a directory, a dangling link, no read permission) refuses the install and `gate-pr-wait.sh`, and leaves `gate-merge-check.sh` on core's rows with a warning, so a typo never reads as "this repo requires nothing". `HARBOR_GATE_REQUIRED_CHECKS`, when set, names the only list read |
| `repo-rules.tsv` | `slug` TAB `key` TAB `value`: the GitHub rules (`method`, `review`, `delete-branch`) of a repo that carries no `.agents/ship.config` (ship.config opts a repo into the approval gate, so it is not added only to declare rules), and `<registry name or slug>` TAB `exempt` TAB `reason` for a repo out of scope; `#` and blank lines free. A repo with a ship.config declares there, which is read first | `bin/gate-repo-drift.sh` (harbor#1418), when `--declared` is not given. Absent is no declaration: a repo with no ship.config is then listed undeclared |
| `cli-contracts.tsv` | the contract a sibling repo's CLI on `~/.local/bin` is read through: a header `tool` TAB `repo` TAB `file` TAB `note`, then one row per tool, `-` for none; `repo` is a `repos.tsv` id whose checkout `bin/scope-roots.sh --repo` finds, and a row whose repo is `-` prints its note. A row that cannot be read refuses the whole read (exit 1, or 3 under `--check`). Absent is core's own tools alone; any other tool reads **none yet** | `bin/skill-catalog.sh install` only: the tracked book never reads this layer (harbor#1273) |
| `skill-book-router.tsv` | rows for the "Start here" table of the installed skill catalog: a header `skill` TAB `situation`, then one row per skill; `#` lines skipped. A row for a skill that core's `contracts/skill-book-router.tsv` already routes replaces that row's text in place; any other is appended after core's rows; a row whose skill is not installed is not printed. A row that cannot be read (wrong header or column count, a skill twice, a name that is not one) refuses the whole read: exit 1, or 3 under `--check`, where 1 means a stale book. Absent is core's rows alone | `bin/skill-catalog.sh install` only: the tracked book never reads this layer |
| `CLAUDE.personal.md` | personal operating rules | the installed `CLAUDE.md` import, once built |
| `harbor-pack/` | a pack in the format of [pack.md](./pack.md), the layer's own: entries that are not harbor logic and belong to no workload repo (harbor#1273). The one directory here that holds code, so it gets the pack loader's gates (no hooks or guards, client-free, committed) | `bin/pack.sh` under the reserved id `harbor-private`, when `packs` lists it. Absent is no pack |
| `evals/` | dated eval plans and records over client data, moved out of core with a README that decodes the estate labels core uses (`evals/topology/`); the operator's skill-fire case files (`evals/skill-fire/`, for `bin/skill-fire.sh --cases`) and `workload-labels.md` (`harbor-evals.md` until 2026-12-01, renames.tsv rename-1449), which decodes the workload labels of core's `docs/reports/evals.md` (harbor#1273) | nothing: a record, never installed or read by a tool |

## `repos.tsv`

- `id` is a repo name (`[A-Za-z0-9][A-Za-z0-9._-]*`), unique.
- Four fields, or six, seven or eleven. `path` is relative to `PORT_ROOT`: no leading `/`, `~` or `$`, no `..`, `.` or empty
  segment; one trailing `/` is dropped. A row that breaks this, repeats an id, or repeats a path (case
  ignored) refuses the **whole read** (exit 2, the file and line on stderr), because skipping it would
  answer "unknown" for a repo that is only mistyped. A checkout that exists must also resolve, symlinks
  followed, inside `PORT_ROOT`, and not to the same directory as another row.
- A UTF-8 BOM and CRLF line endings (here and in `harbor.toml`) are stripped with a note on stderr.
- `kind` is an `id` in `standards/naming/repo-kinds.tsv`. Only `--registry-check` judges it, so a
  vocabulary edit never breaks a lookup.
- `topology` and `interaction` (harbor#966) say who may change what in which repo: `topology` is the repo's Team
  Topologies type, one of `platform`, `stream-aligned`, `enabling`, `complicated-subsystem`; `interaction` is its mode
  with the platform, one of `x-as-a-service`, `collaboration`, `facilitating`; `-` is unset in either. A four-field row
  reads as `-` `-`. Only `--registry-check` judges the two vocabularies; `--topology <id>` prints them, TAB-separated.
  An optional seventh column, `note`, is free text no reader prints; `proposed` marks a topology or interaction value that
  is a guess awaiting the operator's yes, and a row without it is decided.
- `domain`, `governed`, `owner` and `covers` (harbor#966) make the row everything a list of repos needs, so the lists are generated and never kept
  beside it (`bin/scope-repos-generate.sh`). They come all four together, after `note`, and are never empty: write `-` for none. `domain` is a
  domain term of `standards/naming/terms.tsv` (platform repos carry none, harbor/D-70) or `-`; `governed` is `yes` (a repo the fleet manages and a
  session outside it is told about), `no` or `-`; `owner` is a name or `-`; `covers` is a one-line, 300-character-at-most answer to "what question
  sends a reader here", which becomes the project registry's third column and the workspace README's. `--rows` prints all eleven columns, `-` where
  a shorter row has none. Only `--registry-check` judges the vocabularies.
- `--platform-ids` prints the platform's own repos, one id per line: the rows whose `kind` is `control-plane`,
  `scaffolder` or `fleet-controller` (kind, not topology: a workload can be a platform to its users and is still not
  harbor's), and with no registry the first segment of the roots table's `HARBOR_SCOPE_REPO`, `HARBOR_SCOPE_SCAFFOLDER` and
  `HARBOR_SCOPE_FLEET_CONTROLLER` rows.
- `remote` is a URL with no credentials, or `-`. `deploy-bootstrap.sh` clones a missing checkout from it: an `https://` URL, or a github.com
  `owner/repo` (`https://`, `git@github.com:` or `ssh://git@github.com/`; `gh` when logged in, else git over https). `-` means
  `<owner of harbor's origin>/<id>`. Anything else (a `user:token@`, `http://`, `ext::`, a query) refuses the run before any write.
- `--repo <id>` prints the resolved checkout. When a registry exists and lacks the row it is "not registered": exit 1, nothing on stdout.
- `--remote <id>` prints the row's `remote`. No registry, no such row, and a remote of `-` or empty are each exit 1 with nothing on stdout (the caller then applies its own rule); an unreadable registry is exit 2.
- `--get <VAR>` for a `roots.tsv` row on the workspace base (`HARBOR_SCOPE_FLEET_CONTROLLER`, `HARBOR_SCOPE_FLEET_FILE`, `HARBOR_SCOPE_SCAFFOLDER`) follows the registry: the row's first path segment is a repo id, and the registry's path for it replaces that segment. An id the registry lacks, or no registry, keeps the table's path; an exported override wins over both. A script that needs a sibling's checkout asks for its role this way and names no repo (harbor#966).
- **No registry file:** `--repos` answers from `contracts/roots.tsv`, and `--repo <id>` prints `PORT_ROOT/<id>` whether or not that directory exists, the old literal, so a box with no layer behaves as before. `harbor scope install --seed-from-projects` writes the registry.

## `harbor.toml`

One `key = "value"` or `key = ["a", "b"]` per line, `#` comments, no tables. Unknown keys, duplicates and
any other shape (a backslash or an empty string inside a value included) are refused (exit 2), so a typo is never read as "unset".

| Key | Meaning | Default |
|---|---|---|
| `packs` | workload repos whose `harbor-pack/` is installed box-wide | unset (exit 1) |
| `components` | `core` plus any of: `yard`, `fleet`, `prod-guard`, `collector` (installed by root: `sudo sh bin/audit-collector-install.sh`, never by deploy) | unset = the legacy full set (transitional; the template seeds `["core"]`) |
| `channel` | `main` or `stable` | `main` |
| `deliverables_dir` | where deliverables land | unset |
| `worklog_repo` | the private repo the work log pushes to | unset |
| `mail_account` | the mailbox a `cu` message link opens in (`?authuser=`) | unset: the link carries no authuser and opens the browser's default account. `CU_MAIL_ACCOUNT` and a caller's argument win. `cu` installs by copy, so it reads this one line itself instead of calling `scope-roots.sh` |
| `github_owners` | GitHub owners besides the operator's own account whose issue URLs `ticket-note.sh` counts as the operator's tickets | unset: the operator's account alone. `TICKET_NOTE_GH_OWNERS` replaces the whole list |
| `live_walk_repo` | the `repos.tsv` id of the repo client live sites are walked through, which `harbor chrome` names when it refuses a client host | unset: the refusal says no live-walk repo is set, never a guessed path |
| `browser_live_url` | the storefront `harbor browser --self-test-live` loads, one with a consent banner | unset: that arm is SKIPPED (exit 2), never a pass. `HARBOR_ACCESS_BROWSER_LIVE_URL` wins |
| `confinement_strict` | `"true"` closes the confinement's unsandboxed retry (#555 P4): `deploy-confinement.sh` writes `allowUnsandboxedCommands: false`. The operator's edit, after the P1 week passes #555 decision 10 | unset = `false`: the retry stays open |
| `confinement_credentials` | `"true"` writes the `secret` rows of the confinement paths as `sandbox.credentials` deny (#555 P5) | unset = `false` |
| `confinement_skip` | `"true"` lets a confined Bash call skip the admission rules `controls.tsv` marks `covered` (#555 P3). The operator's edit, after decision 10 (b) passes | unset = `false`: every rule runs on every call |

Keys only a pack's own tools read are that pack's schema: it declares them in `conf-keys.txt` ([pack.md](./pack.md)) and documents them. `scope-roots.sh` still accepts the measurement pack's three for one release, so a box that has not installed the pack does not stop on its private `harbor.toml`.

**A new key reaches a box after the code that reads it.** `scope-roots.sh` refuses a key it does not know, so a harbor checkout that
predates a key cannot read the file: `deploy.sh` stops before it writes anything, `check-exposure.sh` says it could not read it, and `access-browser.sh` and `ticket-note.sh` read the key as unset.
Before merging a private-layer branch that adds a key, run `HARBOR_SCOPE_PRIVATE=<private checkout> sh <harbor checkout>/bin/scope-roots.sh --conf packs`:
exit 2 and `unknown key` mean that harbor checkout is too old to take it.

## `checks.md`

A markdown fragment, not a TSV: a check row is five free-text cells full of backticks and commands, and the register
it joins is a markdown table that people and `grep` read. A fragment in the register's own row shape composes by
inserting lines, loses nothing and needs no converter in either direction (harbor#1149).

- Sections, each optional, each once: `## Register` (rows exactly as in core `docs/reference/checks.md`: five cells, the id in
  backticks), `## Platforms` (`| id | platforms | why | disable |`, the id bare) and `## Notes` (prose). Blank lines
  and one-line `<!-- ... -->` comments are free; anything else outside a section is refused.
- Core `docs/reference/checks.md` carries `<!-- private:register -->` at the end of its Register table and `<!-- private:platforms -->`
  at the end of its Platforms table. The register rows go in at the first, the platforms rows at the second, the notes
  at the end of the file under `## Private notes`.
- `sh bin/check-registry-generate.sh` prints the composed register. With no layer, or no `checks.md`, it prints core
  unchanged, byte for byte. A fragment that does not parse (a bad row, an id twice or already in core, a register row
  without its platforms row or the reverse, rows with no insertion point) refuses the whole read: exit 2, nothing on stdout.
- **One registry per box.** `deploy-runtime-install.sh` installs the composition as `bin/docs/reference/checks.md`, and `drift-install.sh` holds
  that file to the composition at the ref. An installed pack's `checks.md` is the same fragment and joins the same
  composition after the private rows (`--packs`, [pack.md](./pack.md#the-register-one-file-composed)). Nothing reads two registries: a reader opens the composed file, or goes through
  the generator.

## The hub is not read from here (harbor#1278)

A member laptop's hub location, role and login come from the root-owned `member.conf`, which sets `HARBOR_MEMBER_ROLE`, `HARBOR_HUB_REPO` and `HARBOR_MEMBER_LOGIN` ([hub.md](./hub.md)),
never from `harbor.toml`, which sits in the write zone a session can change. There is no `[hub]` table and no `hub_repo` key, so the flat parser needs no change
(review M5): a `hub_repo` line is an unknown key (exit 2). `scope-roots.sh --hub` prints the hub clone (`HUB_STATE/repo`) and exits 1, empty, on any box
that is not a member, names no hub, or has no clone yet; no other output of `scope-roots.sh` changes. The private layer's `hub/` folder stays what `lint-share` says it is.

## The floor does not read any of it

`guard-*`, `library-admission.sh` and `floor-*` never open `repos.tsv` or `harbor.toml`: they are POSIX, pinned
per file (B6) and must answer with no I/O they do not control. Anything the floor needs from here is
copied in as a literal and checked equal by a rule, as `ROOT1` does for `PORT_ROOT`.

## `access/`

The access register: one card per system plus the generated `ACCOUNTS.md` and `DISPATCH.md`. `sh bin/scope-roots.sh --access`
prints its directory (`$ACCESS_DIR` when set, else `<private>/access`) and, when there is none (no layer, no `access/`,
or an `ACCESS_DIR` that is not a directory), prints nothing, says why on stderr and exits 1. No reader treats that as a
pass: the route gate exits 2, the topology check says it skipped, the access-failure note stays silent, the lint rule
reports "skipped: no private layer". The floor does not read it.

Besides the cards, `access/` holds data files, and the list is not closed: `routes.tsv`, `vocabulary.tsv` (below),
`renames.tsv` (secret refs renamed to harbor/D-36, harbor#978) and the files a pack's tool reads there. A `.tsv` there is meant to have
a row in the layer's `naming-schemas.tsv`; `standard-register.sh check` names one that has none. `access/routes.tsv` is the command-to-card table `context-rules/user/access-route.sh`
reads (format in [access-card.md](./access-card.md)). Absent, the access-failure note stays silent.

`access/vocabulary.tsv` is the register's own words (harbor#1273): `kind` TAB `pattern` TAB `card`, a `system` row for each name
`check-routes.sh --coverage` looks for and the card that covers it, a `role` row (card `-`) for each role-directory label an
`identity:` or `account:` must not stop at, beside core's generic ones. A row that cannot be read refuses the run (exit 2).
Absent, `--coverage` says NOT CHECKED (exit 2) and the gate holds core's labels alone.

## `context-rules/`

Core's `context-rules/` holds `user/` (the box tier) and `harbor/` (harbor's own repo rules) and nothing else: the packs
every box needs and none that names a client or another repo. The rest is here, in the same shape. `sh bin/scope-roots.sh
--inject` prints `<private>/context-rules` (the old `<private>/inject.d` is retired, harbor#1010), and
`--projects` the registry, `<rules>/user/projects.tsv` with no layer, neither
directory or no registry each prints nothing, says
why on stderr and exits 1, and no reader treats that as a pass: the installer is core alone, `memory.route` stands
down naming where it looked, and lint IJ2 says it did not check.

- **It is data.** `bin/context-injection-install.sh` copies only `*.md` and `projects.tsv` from `user/` (or `box/`) into
  `<config>/context-rules/user`, where every session's hook reads them. A script, a link, any other file, or a name core's `context-rules/user/` already
  ships is refused (a dry run exits 1, `--apply` writes nothing): a private file never replaces a shipped pack. The
  repo folders are held to the same rule when `--projects` seeds them, since the engine runs a pack's `run:` script in
  the repository they land in: only flat `*.md` files cross, and a script, a link, a subfolder or any other file
  refuses the run.
- **The matcher includes them.** The tool matcher the installer wires is derived from every pack the engine may meet,
  the private repo packs among them, so a private pack on a tool no core pack names is still invoked.
- **`--projects` seeds from here.** The installer's `--projects` step copies `<private>/context-rules/<name>/` into the
  project the registry row `<name>` names, as that repo's own `context-rules/<name>/` (harbor#1010; what was there is copied to the run's
  backup first). An old `.claude/inject.d` is left in place but is no longer read; a folder with no row is skipped
  and says so.
- **`notes.tsv`** carries the probe rows of these packs. `HARBOR_CONTEXT_NOTES_PRIVATE=<layer> sh tests/context/injection-rule/notes.test.sh`
  runs them beside core's `fixtures/injection-rule/notes.tsv`.
- **Merge order.** The layer holding these packs lands before the core change that removes them from core, or
  a deploy between the two installs a box with neither.
- **The move (harbor#1010).** Moving this folder to `context-rules/` is one private commit: `inject.d/box/` becomes
  `context-rules/user/` with `projects.tsv`, each `inject.d/<name>/` becomes `context-rules/<name>/`, each `NN-x.md` becomes
  `<id>.md` with `order: NN` where order matters, and `notes.tsv` moves with them. Core reads only the new layout
  (the `dir:inject.d` row in `standards/naming/renames.tsv` is the record).

## The tree names no sibling repo

`bin/lint-siblings.sh` counts every occurrence in the tree of another repo's path (`~/port/<x>`, `$HOME/port/<x>`
in any quoting, `$PORT_ROOT/<x>`, `$PORT/<x>`, `/Users/<u>/port/<x>`; `x` not harbor), outside tests, fixtures and
`evals`. `contracts/lint-siblings-baseline.txt` holds the count and its derivation, and only goes down;
lint `lint.sibling-literals` is red above it. Reach a sibling with `sh bin/scope-roots.sh --repo <id>`.

## The tree names no client, company or account

`bin/lint-leaks.sh` counts occurrences (not files) of what names an entity: the generic patterns in
`contracts/leak-patterns.tsv` (core count, baseline `contracts/lint-leaks-baseline.txt`, lint `lint.leaks`), and,
where this layer exists, its `leaks.tsv` rows plus the client and system rows of its `terms.tsv` matched as whole
words, where `_` ends a word as a space does (private count, baseline `leaks-baseline.txt`). Both ratchets count the whole tracked tree, dev-only notes
included; `layers.tsv` never narrows them. `LEAKS_EXPORT=1` is the write gate: it scans a
staging checkout whole, as text, with no exclusions and no `layers.tsv`. `--check` ratchets both, `--zero` is red on any match and
will gate `harbor deploy push`, `--list` gives `file:line:pattern-id`. No mode prints a private pattern's text. An
absent layer is not an error; a malformed file is a finding.
A client whose name is also an English word gets no `terms.tsv` row, which would match it bare: its `leaks.tsv` rows
name it instead, a `domain` row and a case-sensitive `regex` row for its capitalised, upper-case and `-`/`_`/`/`-joined forms.
