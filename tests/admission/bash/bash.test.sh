#!/usr/bin/env sh
# admission-bash.sh (harbor#3, B3): the shared shapes; its rule table runs as four part suites.
set -u
. "$(dirname "$0")/../../lib/core.sh"
. "$(dirname "$0")/../../lib/table.sh"
t_init
. "$T_ROOT/tests/admission/bash/fixture.sh"
cd "$T_ROOT"  # rows with no CLAUDE_PROJECT_DIR run inside this repo, as tests/floor/'s parts do

t_shared "$CLAUDE_CONFIG_DIR/bin/admission-bash.sh" bash

# harbor#1639: macOS /bin/sh is bash 3.2, which writes every heredoc to a temp file, and this guard runs on every Bash call.
# Any opener on the line, a herestring too; a missing file must not read as zero heredocs.
_hdsrc="$T_ROOT/bin/admission-bash.sh"
_hdre='<<(<|-?[[:space:]]*["'"'"']?[A-Za-z_])'
t_eq "P1639-perf the guard source is there to count" yes "$([ -s "$_hdsrc" ] && echo yes)"
t_eq "P1639-perf admission-bash.sh opens no heredoc or herestring (a pipe costs no temp file)" 0 \
  "$(grep -v '^[[:space:]]*#' "$_hdsrc" | grep -cE "$_hdre" || :)"
t_done
