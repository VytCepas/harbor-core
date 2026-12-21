---
order: 96
description: Discarding a mail draft this session did not create is held on every try, because it is the operator's text, until the operator's AskUserQuestion yes to that exact command
class: route
event: PreToolUse
tool: Bash
when: payload-contains discard
once: never
run: hold-draft-discard.sh
---

<!--
Written down: the mail skill ("a draft the operator wrote, or edited in Gmail, is their text: discard it only when they say so").
Ownership is derived from this session's transcript: gmail-write prints `Discard with: gmail-write discard <id>` for each draft it
creates, so an id printed there is this session's and any other id is the operator's. An unreadable transcript, or a subagent that
never saw its parent's drafts, fails toward holding.
Silent: every id was created here, `gmail-write drafts` (the read), a quoted or heredoc mention.
Same text as a note at warn and as a deny at block. `once: never` (harbor/D-102, DE-44): the identical retry is held again, and
only the operator's plain "Yes" (or a picked "Yes…" option with no condition) to an AskUserQuestion quoting the whole command lets one run through (hl_question_yes in route-lib.sh,
the reading bin/admission-ask.sh gives an ask rule); a completed run spends it.
Falsifier: `gmail-write discard r-123` for an id this session never printed not held at block, or held after a fresh yes quoting
it, or let through twice on one yes; a discard of an id its own gmail-write printed held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-draft-discard (warn; block is a promotion, harbor/D-102).
-->
