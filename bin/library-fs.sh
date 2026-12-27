#!/usr/bin/env sh
# library-fs.sh (harbor#618) — a file's mtime, size, mode and owner on BSD and GNU stat, one spelling.
# Sourced, never run: it sets no shell option, and every function is safe under the caller's set -eu.
#
#   . "$HERE/library-fs.sh"
#   fs_mtime <file>   epoch seconds        fs_size <file>   bytes
#   fs_mode <file>    permission bits, octal (644)           fs_uid <file>    numeric owner
#   fs_sha256 < <file>   stdin's sha256 as bare hex, sha256sum else shasum (harbor#1392: one copy outside
#                        the floor library and the installers' deploy-install-lib.sh)
#   fs_session_key <path>   the harness's session-store key, <config>/projects/<key>/ (harbor#966)
#   fs_session_keys         the same for each path on stdin, one key per line
#
# fs_mode keeps the low three octal digits: GNU `%a` prints 4755 for a setuid file where BSD `%Lp` prints 755.
#
# Digits on stdout and exit 0, or NOTHING on stdout and exit 0 (missing, unreadable, no known stat), so
# `x="$(fs_mtime f)"` never aborts a set -e caller; the caller picks its own default for "empty".
#
# GNU first, in two separate captures. BSD rejects `stat -c` outright and prints nothing; GNU reads
# `stat -f` as --file-system and prints filesystem text, so BSD-first would let that text reach the
# caller's arithmetic. Each answer is kept only if it is all digits (lint posix.stat-fallback).
_fs_q() { # <gnu-format> <bsd-format> <file> <bad-char-class: 9 or 7>
  _fs_v="$(stat -c "$1" "$3" 2>/dev/null || true)"
  case "$_fs_v" in ''|*[!0-9]*) _fs_v="$(stat -f "$2" "$3" 2>/dev/null || true)" ;; esac
  case "$_fs_v" in ''|*[!0-9]*) return 0 ;; esac
  case "$4:$_fs_v" in 7:*[89]*) return 0 ;; esac
  case "$4:$_fs_v" in 7:????*) _fs_v="${_fs_v#"${_fs_v%???}"}" ;; esac
  printf '%s' "$_fs_v"
}
fs_mtime() { _fs_q %Y %m "$1" 9; }
fs_size()  { _fs_q %s %z "$1" 9; }
fs_mode()  { _fs_q %a %Lp "$1" 7; }
fs_uid()   { _fs_q %u %u "$1" 9; }
fs_sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{print $1}'; }

# The harness's own key (claude 2.1.317's bundle: k(e) = e.replace(/[^a-zA-Z0-9]/g, "-")), the one derivation every reader of
# <config>/projects/ uses (harbor#966): a `/`-only copy put every .worktrees/ tree under a key no session reads. Over 200
# characters the harness hashes the key; a caller that can meet such a path judges the length itself.
fs_session_keys() { LC_ALL=C sed 's/[^A-Za-z0-9]/-/g'; }
fs_session_key() { printf '%s\n' "$1" | fs_session_keys; }

# fleet_list <cache> <fleet-bin> <fleet-file> <out> — a CURRENT project list (harbor#1425): <cache> when under 1 h old, else
# Fleet's answer within 60 s (hub_bounded: source library-hub.sh). 1 with LIST_WHY; 2 with no cache and no Fleet configured.
fleet_list_ok() { jq -e -s 'length == 1 and (.[0] | type == "array" and all(.[]; type == "object"))' "$1" >/dev/null 2>&1; }
# shellcheck disable=SC2034 # LIST_WHY: read by the scripts that source this
fleet_list() {
  LIST_WHY=''
  _flm="$(fs_mtime "$1")"; _fla=''; [ -z "$_flm" ] || _fla=$(($(date +%s) - _flm))
  if [ -n "$_fla" ] && [ "$_fla" -ge 0 ] && [ "$_fla" -lt 3600 ] && fleet_list_ok "$1"; then
    cp "$1" "$4" && return 0
    rm -f "$4"; LIST_WHY="no current project list: $1 could not be copied to $4"; return 1
  fi
  _flr=127
  if [ -x "$2" ]; then _flr=0
    hub_bounded 60 "$2" snapshot --fleet "$3" --json >"$4" 2>/dev/null || _flr=$?
    [ "$_flr" != 0 ] || ! fleet_list_ok "$4" || return 0
  fi
  rm -f "$4"
  if [ -z "$_fla" ]; then _flw="is absent"
  elif [ "$_fla" -lt 0 ]; then _flw="is dated in the future"
  elif [ "$_fla" -ge 172800 ]; then _flw="is $((_fla / 86400)) days old"
  elif [ "$_fla" -ge 3600 ]; then _flw="is $((_fla / 3600)) h old"
  else _flw="is $((_fla / 60)) min old and not a project list"; fi
  _fln="did not answer"; [ "$_flr" != 124 ] || _fln="did not answer: timeout after 60 s"
  LIST_WHY="no current project list: $1 $_flw (limit 1 h) and Fleet (${2:-not installed}) $_fln"
  [ -n "$_fla" ] || [ -x "$2" ] || [ -f "$3" ] || [ -n "${HARBOR_SCOPE_FLEET_CONTROLLER_BIN:-}" ] || return 2
  return 1
}
