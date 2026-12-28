---
order: 52
description: Names each repo under the workspace root with no registry row or a governed=no row, with one harbor repo adopt template
class: route
event: SessionStart
when: always
once: session
run: repo-not-adopted.sh
---

<!--
harbor#1278: every new project starts with yard and is integrated into fleet. A repo made by a bare `git init`,
a clone, or a terminal outside any session is in no registry, carries no kit and is judged by no gate, and no
guard sees it being made. This reads the disk instead: bin/scope-repo-sources.sh --not-adopted lists each git
checkout at depth 1 of PORT_ROOT with no registry row (unregistered) or a governed=no row (ungoverned), and the
note names them with one `harbor repo adopt` template (a command per repo cost ~1.7 KB every session). The definition
stays in that one script.

ADVISORY: a finding, never an order. Adopting writes into the repo and the registry, so the note tells the agent
to name the command to the operator, not to run it. Silent when the list is empty, when the script is absent or
fails, or when there is no registry (exit 3). Silent too in a run nobody attends and in a session outside the workspace root
(hl_operator_here, route-lib.sh): the baseline bench drew it in every unattended session (harbor#1801, DE-46).

Falsifier: tests/context/injection-rule/repo-not-adopted.test.sh (fires on a fixture git dir with no row and on a
governed=no row, silent on a governed repo, a non-git dir and the private layer, and red when the .git test breaks).
SHADOW since harbor#1706: 0 of 296 sessions ran the adopt command after the note, so it is recorded and not sent to the model.
The operator reads the same list in `harbor status --observed`. On: set the mode cell of context.repo-not-adopted in
standards/naming/controls.tsv to warn (the context ratchet then prices the note again).
Retire: delete this file and repo-not-adopted.sh, then `harbor inject --live --apply`.
-->
