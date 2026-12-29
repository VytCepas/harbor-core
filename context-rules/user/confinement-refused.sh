#!/usr/bin/env sh
# 70-confinement-refused (harbor#1298) — a Bash call the confinement refused, and the decided treatment.
#
# Two refusal shapes, measured in #1297: a denied host arrives as a `<sandbox_violations>` block appended to
# the result; a denied write or read arrives as the tool's own "Operation not permitted", with no block. The
# block is the sandbox's alone, so it fires on its own; the bare phrase also comes from macOS privacy refusals,
# so it fires only while the confinement is installed (the marker deploy-confinement.sh leaves). A call that ran
# outside the sandbox (dangerouslyDisableSandbox) was not refused by it. Fail-open: print nothing, exit 0.
set -u
command -v jq >/dev/null 2>&1 || exit 0
P="$(cat)"
[ -n "$P" ] || exit 0
[ "$(printf '%s' "$P" | jq -r '.tool_input.dangerouslyDisableSandbox // false' 2>/dev/null || echo true)" = false ] || exit 0
R="$(printf '%s' "$P" | jq -r '(.tool_response // empty) | tostring' 2>/dev/null)" || exit 0
case "$R" in
  *'<sandbox_violations>'*) : ;;
  *'Operation not permitted'*)
    if [ -n "${HARBOR_SCOPE_MANAGED_SETTINGS:-}" ]; then MK="$(dirname "${HARBOR_SCOPE_MANAGED_SETTINGS}")/harbor-confinement"
    else case "$(uname -s)" in
      Darwin) MK='/Library/Application Support/ClaudeCode/harbor-confinement' ;;
      *) MK=/etc/claude-code/harbor-confinement ;;
    esac; fi
    [ -f "$MK" ] || exit 0 ;;
  *) exit 0 ;;
esac
cat <<'NOTE'
The OS sandbox refused part of that call (not a guard, not transient). By kind:
- Host off the list: name it to the operator (private confinement-hosts.txt, then re-install).
- Write outside $PORT_ROOT, ~/Deliverables, $TMPDIR: mktemp "${TMPDIR:-/tmp}/x.XXXXXX"; ~/.claude takes the Write tool.
- diff <(a) <(b) on macOS: its diff copies a pipe to a closed temp folder; use two files, or in zsh diff =(a) =(b).
- Refused event bus write: the install predates it; tell the operator, do not retry.
- Credential file: denied by design; call gh, git or gcx, which get the token.
- A retry outside the sandbox counts toward the #555 stop rule: say why you need it.
NOTE
