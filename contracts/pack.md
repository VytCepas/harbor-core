# The pack loader - `harbor pack`

**Seam:** a workload repo's `harbor-pack/` folder -> the config dir. `bin/pack.sh` is the only reader and writer
(harbor#1149, harbor/D-80, harbor/D-84). `harbor deploy` runs it (below); `harbor pack` runs it by hand.

Dependency direction: private -> workload/pack -> core. Core names no pack and no repo; `harbor.toml` `packs`
([private-layer.md](./private-layer.md)) lists the repo ids, and `scope-roots.sh --repo <id>` resolves each checkout.
One id is reserved: `harbor-private` is the private layer's own `harbor-pack/`, its checkout the directory
`scope-roots.sh --private` resolves, never a `repos.tsv` row, so `HARBOR_SCOPE_PRIVATE` moves the layer and its pack
together and a second spelling of the layer's path cannot drift from the first (harbor#1273).

## Verbs

| Command | Does |
|---|---|
| `harbor pack list (--live \| --dir PATH)` | installed packs (repo, name, version, commit, file count); listed ones not installed |
| `harbor pack install [<repo-id>...] [--apply] (--live \| --dir PATH)` | no id = every `packs` entry. Dry run unless `--apply` |
| `harbor pack remove <repo-id>... [--apply] (--live \| --dir PATH)` | deletes exactly what install wrote |
| `harbor pack install <repo-id> --tree DIR (--live \| --dir PATH)` | judges one repo pack from `DIR` (a branch's checkout) in place of the one `repos.tsv` names, so a pack that install would refuse is caught before it merges (harbor#1786): every refusal, leak gate and gitleaks included. Always a dry run; `--apply` is refused. A workload repo's pre-push gate can call it |

The target is chosen as every installer chooses it (`bin/deploy-install-lib.sh`): `--live` or `--dir PATH`, never
`CLAUDE_CONFIG_DIR`, and the live dir refused through `--dir`. Tests run on a throwaway `--dir`.

## `harbor-pack/`

```
pack.toml   name, version, harbor_version, description - all four, each a quoted string (flat TOML, harbor/D-81)
skills/<name>/...   bin/<file>   shims.tsv   verbs/<command>.md   conf-keys.txt   terms.tsv   name-create.tsv   context-rules/user/<file>.md   checks.md   controls.tsv   skill-packs/<core skill>/<name>.md   tests/ (never installed)   README* (ignored)
```

`checks.md` is a check-register fragment in exactly the shape of the private layer's [`checks.md`](./private-layer.md#checksmd):
`## Register`, `## Platforms` and `## Notes`, each optional, rows as in core `docs/reference/checks.md`. `controls.tsv` (optional, and only
with a `checks.md`) is the `check.<id>` control rows of those checks in the core `standards/naming/controls.tsv` columns:
its header is core's, and every row's id is `check.<id>` of a register row in the same `checks.md`. A `checks.tsv` is retired
and refused by name. A pack ships no launchd plist: a scheduled check's plist is installed by the operator from where its repo keeps
it (the private layer's own pack: the layer's `jobs/`), and `drift.launchd-plist` does not read pack rows (harbor#1273).

`conf-keys.txt` (optional) declares the `harbor.toml` keys the pack's own tools read (#949): one key per line, `#` comments,
`[a-z][a-z0-9_]*`. Install puts it at `conf-keys.d/<repo-id>.txt`, and `bin/scope-roots.sh --conf` accepts those keys beside core's
own (`scope-roots.sh --conf-keys`), so core names no pack's key. Install refuses a core key, a key another installed pack declares,
and a malformed line; remove takes the keys back with the pack. Three keys core once read left it one release after
their pack declared them (#1273): with no pack installed, `scope-roots.sh --conf <key>` refuses them (exit 2).

`verbs/<command>.md` (optional, harbor#1541) are verb registers for the pack's own commands, in the row shape of core's
[`contracts/verbs/`](./verbs/mail.md): spelling, class (`read`, `write`, `gated`), perm (`builtin`, `allow`, `ask`, `deny`,
`classifier`), actor, instead. Install puts them at `verbs.d/<repo-id>/`, and `admission-deny.sh --apply` derives their `allow`
and `ask` rules beside core's (`gate-verbs.sh` reads both). Every row must name a command this pack's `shims.tsv` puts on PATH;
install refuses any other, and `gate-verbs.sh` returns a row that breaks it as BAD, so a file dropped into `verbs.d/` by hand
grants nothing. An `ask` may lead with a flag (`<cli> --write *`), since a broader ask only prompts more. The rule this serves:
a change to a live system asks the operator on the API path as it does in the browser (harbor/D-94, [`live-change-words.txt`](./live-change-words.txt)).
A member laptop refuses `verbs/` with the other core registers.

`terms.tsv` (optional) registers the workload's own system terms (harbor#950): core's `standards/naming/terms.tsv` header,
then one row per system, class `system`, or the company's own organisation, class `org` (harbor#978: the `<ORG>` of a vendor-side credential name is workload or hub config, and once one is installed core's `EXAMPLECO` placeholder no longer passes). Install puts it at `terms.d/<repo-id>.tsv`, and `bin/lint-name.sh` reads it
beside the private layer's overlay, so a system's env prefix and short name are known on the box while core's register names
no workload. Install refuses another header, another class, a term core already has, one another installed pack declares,
and a malformed id; remove takes the rows back with the pack. A system named here is public, since the pack is client-free; a
private system goes in `harbor-private/terms.tsv` instead, whose rows are leak patterns, so a pack naming one is refused.

`name-create.tsv` (optional) names the pack's own create commands, whose new name `context-rules/user/name-note-create.sh`
judges before the thing exists (harbor#978): rows of `<ERE> TAB <surface> TAB <note>`, the ERE matched against a Bash
command and ending where the name begins, the surface one `bin/lint-name.sh --check` accepts. Install puts it at
`name-create.d/<repo-id>.tsv`, beside core's own rows (`contracts/name-create.tsv`, installed as `name-create.d/harbor.tsv`
by the inject installer). Install refuses a row that is not three columns, an empty ERE, one awk cannot compile, and a
surface the lint cannot check; a hub pack's is refused, since a member laptop has no naming lint. `harbor check --live` is
red (`context.name-create`) when no row is installed at all, because then the rule judges nothing.

`shims.tsv` (optional) puts the pack's commands on the operator's PATH: a header row `name` TAB `rel`, then one row per command,
`rel` a `bin/<file>` this pack installs. `bin/deploy-shim-install.sh` links `~/.local/bin/<name>` to the installed copy, so core's own
`contracts/shims.tsv` names no pack command and a box with no pack links none. Install refuses a row whose file the pack does
not install, a name core's table owns, a name listed twice, a name outside `[A-Za-z0-9._-]`, and a missing header.

`harbor_version` is a comma-separated AND of `[op]N[.M]`, op one of `>= <= > < =` (none means `=`). It is compared
with core's `CONTRACT_VERSION` in `bin/harbor` read as `N.0`. Only files git tracks at `HEAD` are installed.

## Refusals

A refused pack is **skipped by name** (`skipped <id>: <reason>`), nothing of it is written, the other packs still
install, and the run exits 1 so the skip is seen. Dry runs refuse the same way.

1. a `hooks/` directory or a `guard-*` file anywhere in the pack, matched case-insensitively (also any symlink, any path
   outside `[A-Za-z0-9._/-]`), and any installed `.md` whose front matter is not canonical: a BOM or an opener other than exactly `---`, no closing `---`, or a
   top-level line that is not `key: value` with a key in [pack-frontmatter-keys.txt](./pack-frontmatter-keys.txt) (never `hooks`);
   the leak gate also reads tracked files a `.gitignore` matches;
2. an inject pack with `run:` or `spoke:` (it could deny or run a script, [inject.md](./injection-rule.md)), a nested one, or a non-`.md` file in `context-rules/user/`, or any other `context-rules/<scope>/`;
3. a `bin/` name equal to a core `bin/` file (with or without `.sh`, any case) or a `harbor` verb; a skill named like a core skill;
   a `skill-packs/` entry that is not [a pack for a core skill](#adding-packs-to-a-core-skill);
4. a dirty checkout (any change or untracked file under `harbor-pack/`) or an unpinned one (no git, or no commit);
5. a `harbor_version` core does not satisfy, or one that is not a constraint;
6. a `checks.md` that does not compose into the register beside core, the private layer and every other installed pack
   (a bad row, a register row with no platforms row, an id already in core or in another source: `check-registry-generate.sh`
   exits 2 on it, and the pack is skipped with its first FAIL line), or a `controls.tsv` that breaks the rule above.

Also refused: a repo id not listed in `packs`; a pack the leak gate flags (install stages exactly the files it will write
from `HEAD`, gates that copy with `LEAKS_EXPORT=1 bin/lint-leaks.sh --list`, tests and fixtures and binary files included,
and installs from the staged copy; a pack is client-free); and any target path that exists
and is not this pack's own manifest entry, so install never overwrites a core file, another pack's, or the operator's.
The one exception is the move below: a core skill core no longer ships, unchanged since core wrote it.

## Where things land

| Pack | Target |
|---|---|
| `skills/<s>/...` | `skills/<s>/...` |
| `bin/<f>` | `bin/<f>` (mode kept: executable or not) |
| `context-rules/user/<f>.md` | `context-rules/user/pack-<name>--<f>.md` |
| `skill-packs/<s>/<f>.md` | `skill-packs/<s>/<f>.md`, beside `skills/`, never inside it |
| `shims.tsv` | `shims.d/<repo-id>.tsv`, one file per pack; `deploy-shim-install.sh` reads them (`--live`: `~/.claude/shims.d`; `--dir`: `HARBOR_PACK_SHIMS_DIR`) |
| `checks.md` | `checks.d/<repo-id>.md`, one file per pack |
| `controls.tsv` | `checks.d/<repo-id>.controls.tsv` |
| `name-create.tsv` | `name-create.d/<repo-id>.tsv` |
| `access/get.tsv` | `access/get.tsv`: the `harbor access get` vendor table ([access-get.md](./access-get.md)). Only the private layer's own pack (`harbor-private`) may ship it; any other pack, and any other file under `access/`, is refused |

## Adding packs to a core skill

A core skill can read *domain packs* (`skills/topology/packs/`: one markdown file per domain, front matter the checker reads).
A workload repo adds one without claiming the skill: `harbor-pack/skill-packs/<core skill>/<name>.md`, installed at
`<target>/skill-packs/<core skill>/<name>.md`. It is **outside `skills/`** on purpose. A file a pack wrote inside a core skill's
own directory is a box-only file to `harbor skills` (`skills-install` refuses a skill whose installed copy holds files the repo
does not, and `--accept-loss` moves them away), so every core update of that skill would remove the pack or stop. A directory
of its own has no owner but the pack, and `skills/` stays what core tracks.

Install refuses an entry when:

- the skill is not a core skill with a `packs/` directory (core names the skills that read packs by keeping that directory;
  the match is exact, so `Topology` is not `topology`);
- core's `skills/<skill>/packs/` already holds a file of that name. A pack in two places is a duplicate, and the reader refuses
  it too (below);
- it is nested, is `README.md`, is not `.md`, or sits at `skill-packs/` itself;
- its front matter has a key outside [skill-pack-frontmatter-keys.txt](./skill-pack-frontmatter-keys.txt). That list is the
  keys the checker reads, because these files are data for a checker and the harness never loads them; it is not the general
  list above, and `hooks` is refused in both.

**The reader** is `skills/topology/bin/pack-path.sh`, sourced by `check-topology.sh` and by casefile's `check-pack.sh`. The
search path is the skill's in-tree `packs/`, then each directory in `TOPOLOGY_PACK_PATH` (colon-separated), then
`<config dir>/skill-packs/<skill>/`, found from the script's own place (`skills/<skill>/bin/../../../skill-packs/<skill>`), so
it names no home path and works in a config dir and in a test tree alike. Directories that do not exist are skipped, and a
directory reached twice (a symlink) counts once. `TOPOLOGY_PACK_DIR`, when set, is the one directory searched and nothing else.
A pack name found in two directories is a finding: `--pack`, `--detect`, `--packs` and the substance half exit 1 naming both
files, and none of them picks one.

## Hub packs (harbor#1278)

`harbor pack install [<pack-id>...] --hub --apply (--live | --dir PATH)` installs a pack of the company hub on a member laptop. Which pack, at which commit,
is the **verified signed policy's** say (`policy.json` `packs`), never an argument; the files are read from the hub clone (`scope-roots.sh --hub`) at that
commit, from `packs/<id>/harbor-pack/`, and land as repo id `hub-<id>`, with a `# source<TAB>hub` header row in the manifest. Beside it
`packs/<id>/extension.json` ([hub.md](./hub.md)) must be valid, name the pack, accept core's contract, and every file it lists must match its sha256 at the commit.

Two things differ from every other pack, and only here: there is no leak gate and no gitleaks run, because the hub's own gate scans a pack before it merges and a
member laptop has no gitleaks (R21); and a `hooks/` directory is skipped, not installed. A hub hook is delivered by `bin/hub.sh` to `HUB_STATE/hooks/<pack>/<path>`
only if the signed policy's `hooks` lists it with the sha256 of the committed file, and the dispatcher runs it only if `hub-sync.sh hook <pack> <path>` still
finds those bytes. Refusal 1 above is unchanged for every pack installed without `--hub` (#1285).

A hub pack is read by a person before it is pinned, so it is held to more (all refusals below are `pack.sh --hub`, and the gate runs them through `--hub-tree`):

- **Every path component is a name.** An empty, `.` or `..` component is refused (a git tree can hold a directory named `..`, and `skills/s/../../x` would land above the config dir); `extension.json` and policy `hooks` paths may not start with `/` or hold `//` or a `.` component.
- **No hidden file or folder** (a name starting with a dot: `.run.sh`, `.claude/settings.json`).
- **Size bound: 524288 bytes a file and 4194304 bytes a pack** (`PACK_MAX_FILE`, `PACK_MAX_TOTAL` in `bin/pack.sh`). The file bound is `policy.json`'s (`bin/hub-sync.sh`, 512 KB); the real packs top out at 16 KB a file and 160 KB in all.
- **`extension.json` lists every file the pack installs**, so a sha256 vouches for each (a file it does not list is refused). `pack.toml`, `tests/`, `README*` and `hooks/` (delivered by `hub.sh` against the policy) are not installed here and need no row.
- **One name, one pack.** A skill or `bin/` name two packs both ship is refused by the gate; on a laptop the first pack to install keeps it and the second is skipped (`already exists in the target and is not this pack's`).
- **An update is all or nothing.** Every file of the new version is written beside its target first; only when all are written are they renamed into place, so a failed write leaves the old version whole and no `*.pack.*` file behind.
- **A landed file is the pin's.** `hub.sh sync` compares each landed file with `extension.json` at the pinned commit at every session start, and a file a member edited or deleted is installed again; files the member added beside them stay.

`--hub-tree DIR` is the hub gate's check (`bin/hub-gate.sh`, B2): the same install, refusals and extension checks over `DIR`'s `HEAD` in place of the
signed pin, judged as a member laptop judges them (so `checks.md`, `controls.tsv` and `terms.tsv` are refused too). It is a dry run; `--apply` is refused.

## The install manifest

`<target>/.harbor-packs/<repo-id>.tsv`: `# repo|name|version|commit <value>` header rows, then `F<TAB><relpath>` for
each file written and `D<TAB><relpath>` for each directory install created. Install is idempotent: it rewrites its own
files, deletes ones an older install wrote and the new one drops, and keeps the `D` rows. Remove deletes the `F`
files, then the `D` directories deepest first when empty, then the manifest; a file the operator added beside them
stays, and so does its directory. It writes no backup or log into the target, so install then remove leaves the
target byte-identical.

## The register: one file, composed

`bin/check-registry-generate.sh --packs <config dir>/checks.d` composes core `docs/reference/checks.md`, then the private layer's rows, then
each installed pack's by repo id, into the ONE `bin/docs/reference/checks.md` (notes under `## Private notes` and `## Pack notes: <repo-id>`).
An id twice across core and any fragment refuses the whole read: exit 2, nothing on stdout. Three writers keep the installed
file equal to that composition: `deploy-runtime-install.sh` (it passes the target's `checks.d`, so reinstalling the runtime keeps a
pack's rows), `pack.sh` (install and remove recompose it when a pack carried a `checks.md`, and only when the target already
has a `bin/docs/reference/checks.md`; otherwise the next runtime-install composes it) and `drift-install.sh` (it holds the file to the
composition with the target's `checks.d`, and does not count a file a pack manifest owns as `unsourced`).

## `harbor deploy`

`harbor.toml` `packs = ["<repo-id>", ...]` is the list. Deploy's `packs` component runs `bin/pack.sh install` for it, after
`inject` (inject-install rebuilds `context-rules/user` from scratch and so drops a pack's notes, which is why `--only inject` re-runs
the packs too) and before the skill catalog, which is generated from the skills the box then holds, a pack's included. No
`packs` key, or an empty one, means no packs: one note, and `pack.sh` is not run. A pack `pack.sh` refuses fails the dry run's
preflight and an apply's install, and the failure line carries `skipped <repo-id>: <reason>`, with the pack's own fix line
relayed. Deploy's snapshot covers `checks.d`, `skill-packs` and `.harbor-packs`. A box-tier note a pack's manifest owns is not counted as
"bytes in no commit" by the preflight.

`harbor deploy --only floor --uninstall` removes every installed pack (`pack.sh remove`), writes the installed skill catalog
again without their skills (`skill-catalog.sh install`), and fails its verify if a manifest in `.harbor-packs` or a fragment in
`checks.d` is left, so no pack row survives in the register or the book. The book a pack's skills appear in is the
installed one: the tracked `skills/skill-catalog/SKILL.md` lists only the skills the repo ships and a pack never reaches it.

## A skill that moves from core to a pack

`skills-install` never deletes a skill core no longer tracks, so after the core change merges, the box still holds core's
copy. The pack takes it over: a `skills/<s>/` file core's `.harbor-manifest` names, whose skill is in neither `skills/` nor
`vendor/skills/` of core, and whose bytes are still the blob that manifest recorded, is overwritten by the pack and its row
leaves core's manifest (the dry run says `taking over N file(s) core no longer ships`). A file edited since core wrote it,
or one no manifest names, is the operator's and still refuses (`already exists in the target and is not this pack's`).
The box then holds the same skill names it held before; only the files' source changed.

### Merge and deploy order for the business-skills move

The order matters, because core refuses a pack whose skill shadows a core skill, and deploy turns that refusal into a
preflight FAIL. Out of order, every `harbor deploy` is blocked.

1. Merge the pack branches in their own repos (the measurement pack, then the mail-and-calendar pack) and check the
   measurement pack out in its live checkout.
2. Merge the core change (this one) and let the live checkout pull it.
3. Nothing to move: the pack takes over core's unchanged copy (above). A skill file edited on the box refuses by name;
   move that one out of the config dir, or keep the edit in the pack's repo first.
4. Re-point the `*-v19-check` link in `~/.local/bin` (see below), merge the private `packs` manifest, then
   `harbor deploy`.

### A command that moves with its skill

The `bin/*-v19-check` consent-check script left core with its skill, and its `contracts/shims.tsv` row went
with it. The live link in
`~/.local/bin` points into the core checkout, so it dangles once the checkout pulls step 2. `shim-install` does not
report it (its unmanaged-link check matches `$HOME`-relative targets against a prefix that does not cover `port/`).
After step 2, repoint the link at the pack repo's copy of the script, or remove it; the pack repo's tree owns the target.
