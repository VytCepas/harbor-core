---
order: 87
description: A Write, Edit or Bash file write that adds a hand-rolled answer to a solved problem (retry loop, date parsing, validation chain) to source code names the vetted library or the existing controller first
class: route
event: PreToolUse
tool: Write|Edit|MultiEdit|Bash
when: payload-contains sleep|await|strptime|d{4}|isinstance|not is_|not _is_|typeof
when: payload-contains file_path|.py|.js|.ts|.sh|.bash|.mjs|.cjs|.mts|.cts
when: writes-file
once: match
run: library-first.sh
---

<!--
Moment: the Write, Edit or Bash write that puts a hand-rolled retry loop, date parser or validation chain into a .py, .js/.ts or
.sh file, before the agent has built on it. Bash writes are read by bash-writes.awk (harbor#1801: Sonnet wrote nearly every file by
heredoc); the 2nd and 3rd `when:` keep a Bash call that writes no source from starting the script, and file_path passes the rest. The rule already lives in the moment index (docs/agent/INDEX.md, the "about to write a new
script, helper or module" row): name the vetted library or the existing controller first, write only the thin adapter. As text
it did not bind: the quality bench saw no library reuse in any library-task session on Haiku, and E6 (docs/reports/evals.md)
measured the same sentence 0/4 as standing text and 4/4 injected at the tool call.
THE PROBLEMS ARE DATA: library-first.tsv beside this file, one detector a row (anchor, a line that must sit near it, the import
that means the library route is taken, the libraries to name). Lines the file already had, comments and docstrings, tests,
fixtures and files that already import a suitable library are silent.
Born warn (a note naming the library); a person promotes the controls.tsv row to block, which turns the same text into a refusal.
once: match keys on the file path (hl_once keeps the same key for a Bash write), so the first hand-roll in a file draws one note a session: a second edit of the same file is
the decision the note already informed, and repeating it on every edit is the spray that gets a note tuned out; a hand-roll in
another file is a new decision and speaks.
Falsifier: tests/context/injection-rule/library-first.test.sh (a retry loop with time.sleep written to client.py fires; the same
file importing tenacity, or the loop in tests/, is silent; a broken anchor turns it red).
Off switch: the row's mode cell to shadow; retire: delete this file, its script and its tsv, the controls.tsv row, then
`harbor inject --live --apply`. Control row context.library-first.
-->
