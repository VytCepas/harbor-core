# package verbs — adding a dependency asks first

One register for the package managers (124ey1kjcu0 S6), the same row shape as `git.md`. An agent that adds a
package runs code nobody reviewed (install scripts, a typosquat, a release hours old), and before this register only
two packages were refused, by name (`bin/admission-bash.sh`, the API-route rules). Each verb below that names a new
package asks. The lockfile installs stay open, because they install only what a reviewed lockfile pins, and yard's
scaffolds already hold new releases for 7 days: since harbor/D-97 (2026-12-07) they are `allow` rows below, so they run
without the classifier too.

**What the ask does.** Interactively it is Claude Code's own dialog. In auto mode `bin/admission-ask.sh` denies it,
and the call runs once after the operator answers "Yes" to an AskUserQuestion that quotes exactly that command between backticks
(harbor#1545). Measured over the 30 days to 2026-11-29: 245 of 745,491 Bash calls named a package, about 8 a day.

**Nothing restates these rows.** `bin/admission-deny.sh` builds the `permissions.ask` rules from the rows marked
`ask` (through `bin/gate-verbs.sh rules`), and `bin/admission-remove.sh` takes them back out.
`tests/admission/verbs/registers.test.sh` fails when a row and its derived rule disagree.

**Not covered.** A rule matches a segment's literal prefix, so an env prefix or a wrapper (`env X=1 npm install y`,
`sudo pip install y`) passes, as for every ask rule (harbor#1551). `pip3 install` and `python3 -m pip install` cannot be
spelled, as a register's command name takes no digit (`bin/gate-verbs.sh`). `npx`, `bunx` and `uvx` could only be a
catch-all `npx *` ask, which would ask on every run, so they are left out. **A bare `npm install` or `npm i` does not ask**
(harbor/D-97): its exact allow row is an exact rule, and `bin/admission-ask.sh` lets an exact allow outrank an ask that reaches the
same command only through the bare-prefix reading of a trailing ` *`. Outside auto mode Claude Code's own matcher decides
as well, and there an ask outranks an allow, so its dialog may still show for the bare form (not measured). A flag with no
package (`npm install --no-audit`) and `pip install -r` still ask: the glob cannot tell a package name from a flag, so the
instead column names the lockfile form. **Over-matched:** `bin/admission-ask.sh` splits on
newlines, so a heredoc body line that starts with one of these verbs asks too; write such a file with the Write tool.

## Columns

The columns of `gh.md`: spelling, class (`read`, `write`, `gated`), perm (`builtin`, `allow`, `ask`, `deny`,
`classifier`), actor (`app`, `operator`), instead.

## Lockfile installs: allowed (harbor/D-97)

Each installs only what the lockfile pins. The bare ones are exact rules (no `*`): with a package name they are the
gated rows below, or not covered (`bun install <pkg>`, `pnpm install <pkg>`).

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `npm ci *` | write | allow | app | |
| `npm install` | write | allow | app | |
| `npm i` | write | allow | app | |
| `bun install` | write | allow | app | |
| `bun install --frozen-lockfile` | write | allow | app | |
| `pnpm install` | write | allow | app | |
| `pnpm install --frozen-lockfile` | write | allow | app | |
| `yarn install` | write | allow | app | |
| `yarn install --immutable` | write | allow | app | |
| `uv sync *` | write | allow | app | |

## JavaScript

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `npm install *` | gated | ask | app | `npm ci` installs the lockfile without asking |
| `npm i *` | gated | ask | app | as above |
| `npm add *` | gated | ask | app | as above |
| `pnpm add *` | gated | ask | app | `pnpm install --frozen-lockfile` |
| `yarn add *` | gated | ask | app | `yarn install --immutable` |
| `bun add *` | gated | ask | app | `bun install --frozen-lockfile` |

## Python

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `pip install *` | gated | ask | app | `uv sync`, or `uv pip sync <requirements>` for a pinned file |
| `uv pip install *` | gated | ask | app | as above |
| `uv add *` | gated | ask | app | `uv sync` installs the lockfile without asking |
| `poetry add *` | gated | ask | app | `poetry install --sync` |
| `pipx install *` | gated | ask | app | |

## Other

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `cargo add *` | gated | ask | app | `cargo build --locked` |
| `cargo install *` | gated | ask | app | |
| `go get *` | gated | ask | app | `go mod download` installs what go.sum pins |
| `go install *` | gated | ask | app | |
| `gem install *` | gated | ask | app | `bundle install` with a committed Gemfile.lock |
| `brew install *` | gated | ask | app | a box-wide install: the operator's |
