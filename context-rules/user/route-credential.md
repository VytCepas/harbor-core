---
order: 63
description: A credential typed into a command (a secret-shaped literal, a literal auth header, basic auth or a key in a URL) names the credential store and the read-only vendor door
class: route
event: PreToolUse
tool: Bash
when: always
once: session
run: route-credential.sh
---

<!--
Moment: a call whose command line carries a credential. Shapes: every ERE in contracts/credential-patterns.tsv (read at run time,
never copied), plus a literal auth header, `-u user:literal` and a key or token parameter in a URL, each on a fetch.
Silent: a $VAR or $(...) value, no shape, no harbor. The raw command is scanned, quoted text and heredocs included, because a
secret in a quoted argument is still in the transcript. The note never repeats the value.
A NOTE, NOT A HOLD: the literal is in the transcript once written, so a deny only stops the run; promote to block only for that.
Gate: `when: always` on purpose. A payload-contains list of prefixes would be a copy of the registry that rots when a row is added.
Falsifier: `curl -u bob:literal <url>` with no note, or `curl -u "bob:$PW" ...` with one.
Off switch: delete this file and its script and reinstall the rules; control row context.route-credential.
-->
