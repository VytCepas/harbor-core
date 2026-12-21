---
order: 96
description: Discarding a mail draft this session did not create is held once per exact command, because it is the operator's text; the identical retry passes
class: route
event: PreToolUse
tool: Bash
when: payload-contains discard
once: match
run: hold-draft-discard.sh
---

<!--
Written down: the mail skill ("a draft the operator wrote, or edited in Gmail, is their text: discard it only when they say so").
Ownership is derived from this session's transcript: gmail-write prints `Discard with: gmail-write discard <id>` for each draft it
creates, so an id printed there is this session's and any other id is the operator's. An unreadable transcript, or a subagent that
never saw its parent's drafts, fails toward holding.
Silent: every id was created here, `gmail-write drafts` (the read), a quoted or heredoc mention.
Same text as a note at warn and as a deny at block; `once: match` lets the identical retry through.
Falsifier: `gmail-write discard r-123` for an id this session never printed not held at block, or a discard of an id its own
gmail-write printed held.
Off switch: delete this file and its script and reinstall the rules; control row context.hold-draft-discard (born warn).
-->
