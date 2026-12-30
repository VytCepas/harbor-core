---
order: 68
description: The first write to a source file, in a repo that has tests and with no test changed yet, says the test is part of the change and what a strong one asserts
class: route
event: PreToolUse
tool: Write|Edit|MultiEdit|Bash
when: payload-contains file_path|.py|.js|.mjs|.cjs|.ts|.mts|.cts|.go|.rb|.sh|.bash
when: writes-file
once: session
run: route-test-with-change.sh
---

<!--
Moment: the write that changes behaviour, while a test can still come with it. The quality bench (harbor#1811) lost its test score with
Harbor installed only where a session wrote NO test: 6 of 6 fix and refactor sessions on Haiku, 0 of 6 without Harbor; where tests were
written the two arms scored alike. 4 of the 6 said why: only the source file, or only the refactor, was asked for. The note answers that.
Family: .py .js/.ts .go .rb .sh source. Silent: a test changed in the tree, or written or committed this session, tests and fixtures, ignored,
vendored, generated or config-shaped files, a comment-only edit, a repo with no tests of its own, git failing, no jq.
once: session: one note, not one a file. A changed test, once seen, spends the same key, so later edits do not start the script.
A Bash call is read by bash-writes.awk (harbor#1934): the first source file it writes is the one named. A call that also writes a test is silent, and a
comment-only edit is one whose added text is all comments.
Born warn. Falsifier: tests/context/injection-rule/route-test-with-change.test.sh (a fix with no test fires; a changed test is silent).
Off switch: the controls.tsv row's mode to shadow; retire: delete this file and its script, the row, then reinstall the rules.
Control row context.route-test-with-change.
-->
