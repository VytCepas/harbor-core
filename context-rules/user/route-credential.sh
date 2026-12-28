#!/usr/bin/env sh
# route-credential: a credential typed into a command names the store and the read-only vendor door.
# owners: verb:access get
# Off switch: delete this pack and reinstall the rules (control row context.route-credential).
set -u
case "$0" in */*) _H="${0%/*}" ;; *) _H=. ;; esac
. "$_H/route-lib.sh" 2>/dev/null || exit 0
hl_init
[ "${HL_TOOL:-}" = Bash ] || exit 0
[ -n "${HL_CMD:-}" ] || exit 0
# Cheapest test first: a command with none of these characters carries none of the shapes below except a bare token.
KIND=''
PAT="$(hl_root)/contracts/credential-patterns.tsv"
if [ -f "$PAT" ]; then
  ERE="$(awk -F'\t' '!/^#/ && $1 != "id" && $2 != "" { printf "%s%s", s, $2; s = "|" }' "$PAT")"
  # A shape must start at a word edge: the registry's own rows are unanchored, and `risk-assessment-...` holds an `sk-` shape. Other readers keep the rows as they are.
  if [ -n "$ERE" ] && printf '%s' "$HL_CMD" | grep -Eq -- "(^|[^A-Za-z0-9_])($ERE)" 2>/dev/null; then KIND='a secret-shaped literal'; fi
fi
if [ -z "$KIND" ]; then
  # Each form needs its fetcher in the command; a $VAR or $(...) value never matches (no `$` in a literal).
  case "$HL_CMD" in
    *curl*|*wget*|*http*|*xh*)
      if printf '%s' "$HL_CMD" | grep -Eiq -- '(curl|wget|http|xh)[^|;&]*(-H|--header)[= ]+["'"'"']?(authorization|x-api-key)[^$]*:[[:space:]]*(bearer[[:space:]]+|basic[[:space:]]+)?[A-Za-z0-9._~+/=-]{16,}' 2>/dev/null; then KIND='an auth header with a literal value'
      elif printf '%s' "$HL_CMD" | grep -Eiq -- '(curl|wget)[^|;&]*[[:space:]](-u|--user)[= ]+[^$[:space:]]+:[^$[:space:]]{6,}' 2>/dev/null; then KIND='a password on the command line'
      elif printf '%s' "$HL_CMD" | grep -Eiq -- 'wget[^|;&]*--(http-|ftp-)?password[= ][^$[:space:]]{4,}' 2>/dev/null; then KIND='a password on the command line'
      elif printf '%s' "$HL_CMD" | grep -Eiq -- '(^|[[:space:];&|(])(http|https|xh)[[:space:]][^|;&]*([[:space:]]-a|--auth)[= ][^$[:space:]]+:[^$[:space:]]{4,}' 2>/dev/null; then KIND='a password on the command line'
      fi ;;
  esac
fi
# A login or a key inside any URL, whatever runs it (git clone, pip, a client library call).
if [ -z "$KIND" ]; then
  if printf '%s' "$HL_CMD" | grep -Eiq -- 'https?://[^/@:[:space:]$]+:[^/@[:space:]$]{4,}@' 2>/dev/null; then KIND='a password in a URL'
  elif printf '%s' "$HL_CMD" | grep -Eiq -- 'https?://[^[:space:]]*[?&](api_key|apikey|key|access_token|token|secret)=[A-Za-z0-9._~+/=-]{12,}' 2>/dev/null; then KIND='a key in a URL'
  fi
fi
[ -n "$KIND" ] || exit 0
H="$(hl_tool harbor bin/harbor)" || exit 0

hl_route route-credential "This command carries $KIND, which stays in the transcript and shell history. Read it from the store: \`$H access get <vendor> <path>\` (a read-only vendor GET; \`--list\` shows vendors). Never repeat the value. Not a credential? Say so and run yours."
