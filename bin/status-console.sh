#!/usr/bin/env sh
# status-console.sh (harbor#738) — `harbor ui`: Harbor's live state as read-only panels on a localhost page.
#
#   sh bin/status-console.sh [--port N] [--idle SECS] [--wait SECS] [--min-age SECS] [--timeout SECS] [--open]
#   --port N     listen on 127.0.0.1:N (default: a free port)
#   --idle SECS  stop after this many seconds with no request (default 1800)
#   --wait SECS  how long a page load waits for the panels before showing "running" for the rest (default 0.25; the rest streams in)
#   --min-age SECS  a page load re-runs a source only when none is stored or it is this old (default 300)
#   --timeout SECS  cap on any one source, which is killed with everything it forked (default: its own)
#   --open       open the URL in the default browser
#   sh bin/status-console.sh data [SOURCE [TABLE]] [options]   open the Data tab (harbor#1661) on a registered source or table
#   sh bin/status-console.sh data FILE [options]               open any CSV, TSV, .xlsx or SQLite file there, for this run only
#   The sources are the rows of HARBOR_STATUS_CONSOLE_DATA (default ~/.config/harbor/ui-data.tsv): id <TAB> sqlite|csv|xlsx <TAB> path
#
# Prints one URL whose launch code opens the console once, then is swapped for a session cookie. The server is tools/ui/server.ts on Bun, its page
# Svelte components compiled for the server at import (tools/ui/svelte-plugin.ts), bound to 127.0.0.1, and it runs only the commands in
# tools/ui/sources.ts. Needs bun, and `bun install` run once in tools/ui (its node_modules is not committed).
set -eu
HERE="$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)"
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2
. "$HERE/library-log.sh"
log_init status-console

case "${1:-}" in -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac
_refuse() { log_fail "$1"; log_fix "$2"; log_end || :; exit 2; }

# The server lives in the checkout; an installed copy of this script finds it at the conventional path.
SERVER="${HERE%/bin}/tools/ui/server.ts"
_pr="${PORT_ROOT:-$HOME/port}"
[ -f "$SERVER" ] || SERVER="$_pr/harbor/tools/ui/server.ts"
[ -f "$SERVER" ] || _refuse "tools/ui/server.ts is not beside ${HERE%/bin} or in $_pr/harbor" "sh $_pr/harbor/bin/status-console.sh"

BUN="${HARBOR_STATUS_CONSOLE_BUN:-}"
[ -n "$BUN" ] || BUN="$(command -v bun 2>/dev/null || true)"
[ -n "$BUN" ] || { [ ! -x "$HOME/.bun/bin/bun" ] || BUN="$HOME/.bun/bin/bun"; }
[ -n "$BUN" ] && [ -x "$BUN" ] || _refuse "bun is not installed, and the console runs on it" "$(pkg_hint bun)"

UI="${SERVER%/server.ts}"
[ -d "$UI/node_modules/svelte" ] || _refuse "tools/ui has no node_modules: the page is Svelte, installed with bun" "cd '$UI' && bun install --frozen-lockfile"
# `data [SOURCE [TABLE]]` opens the page there; the server checks SOURCE against the register and says so if it is not one.
# `data FILE` (a path that is a file) opens that file, made absolute here, for this run only.
if [ "${1:-}" = data ]; then
  shift; _ds=""; _dt=""
  if [ -f "${1:-}" ]; then
    _df="$(CDPATH='' cd -- "$(dirname -- "$1")" && pwd)/$(basename -- "$1")"; shift
    set -- --open --data-file "$_df" "$@"
  elif case "${1:-}" in */*|*.*) true ;; *) false ;; esac; then
    _refuse "$1 is not a file (a registered source's id has no / or .)" "ls -la '$1'"
  else
    case "${1:-}" in ""|-*) ;; *) _ds="$1"; shift; case "${1:-}" in ""|-*) ;; *) _dt="$1"; shift ;; esac ;; esac
    set -- --open --data-source "$_ds" --data-table "$_dt" "$@"
  fi
fi
exec "$BUN" --preload "$UI/svelte-plugin.ts" "$SERVER" "$@"
