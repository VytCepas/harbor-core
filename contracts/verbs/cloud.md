# cloud data verbs — bq and gcloud: deleting a production table or database asks the operator

One register for the two cloud data CLIs whose deletes the operator keeps for themself (harbor/D-102, 2026-12-20), the
same row shape as `git.md`. The operator's words: apart from deleting important prod tables, docs or memory, the
development flow runs without them. So a BigQuery table delete and a Cloud SQL instance or database delete ask, and
nothing else here gains a rule: reads and other writes stay with the classifier and `bin/admission-cloud.sh`.

**What the ask does.** Interactively it is Claude Code's own dialog. In auto mode `bin/admission-ask.sh` denies it on
every try, the identical retry included, and the call runs once after the operator answers "Yes" to an AskUserQuestion
that quotes the whole command (harbor#1545); a completed run spends the yes. Where nobody can answer, it is a deny.
`bin/admission-cloud.sh` still files the same call under its own tier (`cloud-soft` asks, `cloud-catastrophic` denies
always), so a dataset delete or a destructive DDL stays refused whatever the answer.

**Nothing restates these rows.** `bin/admission-deny.sh` builds the `permissions.ask` rules from the rows marked `ask`
(through `bin/gate-verbs.sh rules`), and `bin/admission-remove.sh` takes them back out.
`tests/admission/verbs/registers.test.sh` fails when a row and its derived rule disagree.

**Not covered.** A rule matches a segment's literal prefix, so an env prefix, a wrapper or a global flag before the
verb (`gcloud --project p sql instances delete x`, `bq --location EU rm t`) passes this ask (harbor#1551);
`bin/admission-cloud.sh` reads the argv and still asks or denies those. A `DELETE FROM` inside `bq query` is that
guard's `cloud-soft` tier, not a row here.

## Columns

The columns of `gh.md`: spelling, class (`read`, `write`, `gated`), perm (`builtin`, `allow`, `ask`, `deny`,
`classifier`), actor (`app`, `operator`), instead.

## Reads: no rule, the classifier judges them

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `bq ls *` | read | classifier | app | |
| `bq show *` | read | classifier | app | |
| `bq query *` | read | classifier | app | a destructive statement inside it is admission-cloud's tier |
| `gcloud sql instances list *` | read | classifier | app | |
| `gcloud sql instances describe *` | read | classifier | app | |
| `gcloud sql databases list *` | read | classifier | app | |

## Deletes the operator keeps (harbor/D-102)

| spelling | class | perm | actor | instead |
|---|---|---|---|---|
| `bq rm *` | gated | ask | operator | a table, view or model delete: the operator's yes, quoting the command; a dataset delete is denied by admission-cloud |
| `gcloud sql instances delete *` | gated | ask | operator | a Cloud SQL instance and every database on it: the operator's yes, quoting the command |
| `gcloud sql databases delete *` | gated | ask | operator | a Cloud SQL database: the operator's yes, quoting the command |
