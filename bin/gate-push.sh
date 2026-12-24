#!/usr/bin/env sh
# gate-push.sh (harbor#1411) — run a repo's pre-push checks BEFORE git connects, then push in seconds.
#
#   sh bin/gate-push.sh [-u] [<remote>]   verify HEAD, record the pass, push the current branch to <remote>
#                                         (`gate-push` on PATH through contracts/shims.tsv, for any repo)
#   sh bin/gate-push.sh check <remote> <url>   the pre-push hook's first call; exit 0 = a recorded pass covers
#                                         this exact push and the hook may skip its checks, 1 = run them
#   sh bin/gate-push.sh fingerprint       print the check-set manifest the pass is bound to
#   sh bin/gate-push.sh reuse <check>     the hook, before each check: print the check's input digest; exit 0 = a pass of
#                                         <check> on exactly that input is recorded (the reason on stderr), 1 = run it
#   sh bin/gate-push.sh passed <check> <digest>   the hook, after a pass: record it if the input is still <digest>
#
# WHY. git takes the GitHub App token when `git push` connects, runs pre-push, then sends the pack with that token.
# The token can have as little as ~11 minutes left (hooks/access-confinement), so a long pre-push (a 29-minute
# `just fast-ci`, harbor's linter under load) ends in "RPC failed; HTTP 401" and a full re-run. Here the checks run
# under `git push --dry-run`, which runs the same hook with the same stdin and sends nothing after it, and the real
# push then finds the pass and skips.
#
# THE SKIP IS NARROW. The hook skips only when a record exists for the pushed sha, its tag authenticates over the
# remote, the exact stdin line, the fingerprint and its time, the fingerprint equals the current check set, and it
# is under HARBOR_GATE_PUSH_TTL seconds old (default 3600). Every other case runs the full checks, and says why.
#
# THE FINGERPRINT is the hook git resolves (core.hooksPath honoured, symlinks followed) plus what the hook declares
# in `# gate-push: file|env|cmd …` lines: files beside the hook, env vars that change the check set, and commands
# whose output is part of it (`just --show fast-ci`). In-tree inputs are pinned by the sha: verify refuses a tree
# with uncommitted tracked changes.
#
# THE REVIEW COMES FIRST (D-99, check gate.push-review). A push no gate-review record covers is refused before any check
# runs, and a pushed head gets the `agent-review` commit status. Off: touch ~/.local/state/harbor/push-review.off.
#
# WHY A HAND-WRITTEN RECORD DOES NOT SKIP. The tag is sha256(key, message) under a key at
# ${XDG_CACHE_HOME:-~/.cache}/harbor/secrets/gate-push/key, and the key path must resolve through a `secrets`
# directory. The session sandbox neither creates nor reads a `secrets` path (deploy-harden's **/secrets deny), so a
# sandboxed session cannot mint a tag; only a run outside the sandbox, which the permission gate sees, holds the key.
# The cost: the fast path runs outside the sandbox. A sandboxed push cannot read the key and runs the full checks.
# Beyond the boundary: a process outside the sandbox, or one that controls PATH (the hook's own `sh` comes from
# it), can bypass any hook, exactly as `--no-verify` can.
#
# ONE RUN PER INPUT (harbor#1278): `reuse` skips a check whose keyed pass, under the TTL, is for this working tree
# (untracked and gitignored files included), HEAD and base (the linter reads commits and the merge-base), the fingerprint and the host.
# Any change runs it; a sandboxed session can neither mint nor read the tag. Tools and the box stay outside the key.
set -u

TTL="${HARBOR_GATE_PUSH_TTL:-3600}"
case "$TTL" in ''|*[!0-9]*) TTL=3600 ;; esac
ZERO=0000000000000000000000000000000000000000

say() { printf 'pre-push: %s\n' "$*"; }
# HERE is the real bin/: the ~/.local/bin/gate-push shim is a symlink, and library-log.sh sits beside the target.
_self="$0"
while [ -L "$_self" ]; do
  _sl="$(readlink "$_self")"
  case "$_sl" in /*) _self="$_sl" ;; *) _self="$(dirname "$_self")/$_sl" ;; esac
done
HERE="$(dirname "$_self")"
. "$HERE/library-log.sh"
log_init gate-push
# die <what failed> <fix> [exit] — every refusal of the run names its fix (contracts/logging.md)
die() { log_fail "$1"; log_fix "$2"; log_end || :; exit "${3:-1}"; }

# Absolute paths first: a PATH-planted hasher would see the key on its stdin.
_sha() {
  for _h in /usr/bin/sha256sum /bin/sha256sum /usr/bin/shasum; do
    [ -x "$_h" ] || continue
    case "$_h" in *shasum) "$_h" -a 256 ;; *) "$_h" ;; esac | awk '{ print $1 }'; return
  done
  if command -v sha256sum >/dev/null 2>&1; then sha256sum; else shasum -a 256; fi | awk '{ print $1 }'
}
_filesha() { if [ -f "$1" ]; then _sha < "$1"; else printf 'absent'; fi; }

# The pre-push hook git runs here, as an absolute path with symlinks followed; empty when there is none.
hook_path() {
  _hp="$(git rev-parse --git-path hooks/pre-push 2>/dev/null)" || return 0
  case "$_hp" in /*) ;; *) _hp="$(pwd -P)/$_hp" ;; esac
  while [ -L "$_hp" ]; do
    _hl="$(readlink "$_hp")"
    case "$_hl" in /*) _hp="$_hl" ;; *) _hp="$(dirname "$_hp")/$_hl" ;; esac
  done
  [ -f "$_hp" ] && printf '%s' "$_hp"
}

# The check-set manifest: a change to any line is a new fingerprint.
manifest() {
  _mh="$(hook_path)"
  printf 'harbor gate-push fingerprint v1\n'
  [ -n "$_mh" ] || { printf 'hook absent\n'; return 0; }
  _md="$(dirname "$_mh")"
  printf 'hook %s %s\n' "$(_filesha "$_mh")" "$_mh"
  sed -n 's/^# gate-push: //p' "$_mh" | while IFS=' ' read -r _kind _rest; do
    case "$_kind" in
      file) for _f in $_rest; do
              case "$_f" in /*) _fp="$_f" ;; *) _fp="$_md/$_f" ;; esac
              printf 'file %s %s\n' "$(_filesha "$_fp")" "$_f"
            done ;;
      env)  for _v in $_rest; do
              case "$_v" in ''|[0-9]*|*[!A-Za-z0-9_]*) printf 'env-invalid %s\n' "$_v"; continue ;; esac
              if eval "[ -n \"\${$_v+x}\" ]"; then
                printf 'env %s %s\n' "$_v" "$(eval "printf '%s' \"\$$_v\"" | _sha)"
              else printf 'env %s unset\n' "$_v"; fi
            done ;;
      cmd)  _co="$(sh -c "$_rest" 2>&1; printf 'exit=%s' "$?")"
            printf 'cmd %s %s\n' "$(printf '%s' "$_co" | _sha)" "$_rest" ;;
      *)    printf 'unknown %s\n' "$_kind" ;;
    esac
  done
}
fingerprint() { manifest | _sha; }

# The key's path; refused unless it resolves through a `secrets` directory, which the session sandbox cannot create.
key_path() {
  _kd="${XDG_CACHE_HOME:-$HOME/.cache}/harbor/secrets/gate-push"
  if [ -d "$_kd" ]; then _kd="$(CDPATH= cd -P -- "$_kd" 2>/dev/null && pwd -P)" || return 1; fi
  case "$_kd/" in */secrets/*) printf '%s/key' "$_kd" ;; *) return 1 ;; esac
}
# read_key → the key on stdout via the shell's own redirect, never a PATH tool; 1 when it cannot be read.
read_key() {
  _kp="$(key_path)" || return 1
  { IFS= read -r _k < "$_kp"; } 2>/dev/null || return 1
  [ ${#_k} -ge 32 ] || return 1
  printf '%s' "$_k"
}
make_key() {
  _kp="$(key_path)" || return 1
  [ -f "$_kp" ] && return 0
  ( umask 077 && mkdir -p "$(dirname "$_kp")" && chmod 700 "$(dirname "$_kp")" \
    && od -An -tx1 -N32 /dev/urandom | tr -d ' \n' > "$_kp.tmp.$$" && printf '\n' >> "$_kp.tmp.$$" \
    && mv "$_kp.tmp.$$" "$_kp" ) 2>/dev/null
}

store() { _gc="$(git rev-parse --git-common-dir 2>/dev/null)" || return 1
  case "$_gc" in /*) ;; *) _gc="$(pwd -P)/$_gc" ;; esac; printf '%s/gate-push' "$_gc"; }

# tag <key> <at> <remote> <push line> <fingerprint>
tag() { { printf '%s\n' "$1"; printf 'harbor gate-push v1\nat %s\nremote %s\npush %s\nfingerprint %s\n' "$2" "$3" "$4" "$5"; } | _sha; }

# ── check: the hook's question ────────────────────────────────────────────────────────────────────────────────
check() {
  _remote="${1:-}"
  if [ -n "${HARBOR_GATE_PUSH_CAPTURE:-}" ]; then
    { printf '%s\n' "$_remote"; cat; } > "$HARBOR_GATE_PUSH_CAPTURE" || exit 1
    say "gate-push verify run: the full checks run now; a pass is recorded for the push that follows."
    exit 1
  fi
  _lines="$(grep -v '^[[:space:]]*$' || :)"
  _n="$(printf '%s\n' "$_lines" | grep -c . || :)"
  if [ "$_n" -ne 1 ]; then say "$_n refs in this push; a recorded pass covers exactly one — running the full checks."; exit 1; fi
  set -f; set -- $_lines; set +f
  [ $# -eq 4 ] || exit 1
  _line="$1 $2 $3 $4"; _lsha="$2"
  case "$_lsha" in *[!0123456789abcdef]*|"$ZERO") exit 1 ;; esac
  _s8="$(printf '%s' "$_lsha" | cut -c1-12)"
  _rec="$(store)/$_lsha"
  if ! { IFS="$(printf '\t')" read -r _v _at _tag _fp _rr _rl < "$_rec"; } 2>/dev/null; then
    say "no recorded pass for $_s8 (sh bin/gate-push.sh records one) — running the full checks."; exit 1
  fi
  [ "$_v" = v1 ] || { say "the record for $_s8 is not v1 — running the full checks."; exit 1; }
  _fpn="$(fingerprint)"
  [ "$_fp" = "$_fpn" ] || { say "the check set changed since the pass recorded for $_s8 — running the full checks."; exit 1; }
  [ "$_rr $_rl" = "$_remote $_line" ] || { say "the pass for $_s8 was for another push (remote or remote sha moved) — running the full checks."; exit 1; }
  case "$_at" in ''|*[!0-9]*) exit 1 ;; esac
  _age=$(( $(date +%s) - _at ))
  if [ "$_age" -lt 0 ] || [ "$_age" -gt "$TTL" ]; then say "the pass for $_s8 is ${_age}s old, over ${TTL}s — running the full checks."; exit 1; fi
  _key="$(read_key)" || { say "the pass key is unreadable here (a sandboxed push cannot read secrets/) — running the full checks."; exit 1; }
  [ "$_tag" = "$(tag "$_key" "$_at" "$_remote" "$_line" "$_fpn")" ] \
    || { say "the record for $_s8 does not authenticate: no verify run wrote it — running the full checks."; exit 1; }
  say "0 check(s) run — gate-push verified $_s8 against this check set ${_age}s ago (fingerprint $(printf '%s' "$_fpn" | cut -c1-12))."
  exit 0
}

# ── one check's input, and its recorded pass ──────────────────────────────────────────────────────────────────
# The working tree as a tree id: tracked and untracked, unignored files, through a scratch copy of the index.
wtree() {
  _ix="$(git rev-parse --git-path index 2>/dev/null)" || return 1
  _ti="$(mktemp "${TMPDIR:-/tmp}/gate-push-ix.XXXXXX")" && [ -n "$_ti" ] || return 1
  cp "$_ix" "$_ti" 2>/dev/null || : > "$_ti"
  _wt="$(GIT_INDEX_FILE="$_ti" git add -A -- :/ >/dev/null 2>&1 && GIT_INDEX_FILE="$_ti" git write-tree 2>/dev/null)"; _wr=$?
  rm -f "$_ti"
  [ "$_wr" = 0 ] && [ -n "$_wt" ] && printf '%s' "$_wt"
}
# The gitignored files, which the tree leaves out and a check can still read (the linter finds every .shellcheckrc).
wignored() {
  _il="$(mktemp "${TMPDIR:-/tmp}/gate-push-ig.XXXXXX")" && [ -n "$_il" ] || return 1
  git -c core.quotePath=false ls-files -o -i --exclude-standard -- :/ 2>/dev/null | LC_ALL=C sort > "$_il" || { rm -f "$_il"; return 1; }
  : > "$_il.oid"; _ir=0
  [ ! -s "$_il" ] || git hash-object --stdin-paths < "$_il" > "$_il.oid" 2>/dev/null || _ir=1
  # one oid per path or no digest: a file git could not read must not fall out of the input
  [ "$(grep -c . "$_il.oid")" = "$(grep -c . "$_il")" ] || _ir=1
  _io="$(cat "$_il" "$_il.oid" | _sha)"; rm -f "$_il" "$_il.oid"
  [ "$_ir" = 0 ] && [ -n "$_io" ] && printf '%s' "$_io"
}
# input <check> sets INPUT_D, the digest of everything the check's verdict is bound to, and INPUT_SAYS. The fingerprint holds the
# pushed range (HARBOR_TEST_CHANGED): a suite can read it (sweep-changed.test.sh). Main is the linter's own: origin's, else local.
input() {
  _t="$(wtree)" || return 1
  _ig="$(wignored)" || return 1
  _h="$(git rev-parse -q --verify HEAD 2>/dev/null || echo none)"
  _b="$(git rev-parse -q --verify "${HARBOR_CI_BASE:-origin/main}^{commit}" 2>/dev/null || echo none)"
  _m="$(git rev-parse -q --verify 'origin/main^{commit}' 2>/dev/null || git rev-parse -q --verify 'main^{commit}' 2>/dev/null || echo none)"
  _f="$(fingerprint)"
  INPUT_SAYS="tree $(printf %.12s "$_t"), head $(printf %.12s "$_h"), base $(printf %.12s "$_b")"
  INPUT_D="$(printf 'harbor gate-push check v1\ncheck %s\ntree %s\nignored %s\nhead %s\nbase %s\nmain %s\nfingerprint %s\nhost %s\n' \
    "$1" "$_t" "$_ig" "$_h" "$_b" "$_m" "$_f" "$(uname -srm)" | _sha)"
  [ -n "$INPUT_D" ]
}
ctag() { { printf '%s\n' "$1"; printf 'harbor gate-push check v1\nat %s\ninput %s\n' "$2" "$3"; } | _sha; }  # <key> <at> <digest>

reuse() {
  [ -n "${1:-}" ] || die "reuse wants a check name" "sh bin/gate-push.sh reuse <check>" 2
  input "$1" || { echo "the input could not be hashed here: running it" >&2; exit 1; }
  _d="$INPUT_D"
  printf '%s\n' "$_d"
  _st="$(store)" || exit 1
  { IFS="$(printf '\t')" read -r _v _at _tg _c < "$_st/checks/$_d"; } 2>/dev/null || { echo "no pass on this input ($INPUT_SAYS)" >&2; exit 1; }
  [ "$_v" = v1 ] && [ "$_c" = "$1" ] || exit 1
  case "$_at" in ''|*[!0-9]*) exit 1 ;; esac
  _age=$(( $(date +%s) - _at ))
  [ "$_age" -ge 0 ] && [ "$_age" -le "$TTL" ] || { echo "its pass is ${_age}s old, over ${TTL}s: running it" >&2; exit 1; }
  _key="$(read_key)" || { echo "the pass key is unreadable here: running it" >&2; exit 1; }
  [ "$_tg" = "$(ctag "$_key" "$_at" "$_d")" ] || { echo "the record does not authenticate: running it" >&2; exit 1; }
  echo "passed on this exact input ${_age}s ago ($INPUT_SAYS)" >&2
}
passed() {
  [ -n "${1:-}" ] && [ -n "${2:-}" ] || die "passed wants a check name and the digest reuse printed" "sh bin/gate-push.sh passed <check> <digest>" 2
  input "$1" && [ "$INPUT_D" = "$2" ] || { echo "not recorded: the input moved while $1 ran" >&2; exit 1; }
  _d="$INPUT_D"
  _key="$(read_key)" || { echo "not recorded: no pass key here" >&2; exit 1; }
  _st="$(store)" && mkdir -p "$_st/checks" || exit 1
  _at="$(date +%s)"
  printf 'v1\t%s\t%s\t%s\n' "$_at" "$(ctag "$_key" "$_at" "$_d")" "$1" > "$_st/checks/$_d.tmp.$$" && mv "$_st/checks/$_d.tmp.$$" "$_st/checks/$_d" || exit 1
  find "$_st/checks" -type f -mmin +$(( TTL / 60 + 1 )) -exec rm -f {} + 2>/dev/null || :
}

# ── verify, record, push ──────────────────────────────────────────────────────────────────────────────────────
# The head carries its review where gate-merge.sh reads it; a failed post costs only a re-run of the post.
gate_post_review() { # <sha> <remote>
  [ -e "${HARBOR_STATUS_DIR:-$HOME/.local/state/harbor}/push-review.off" ] || sh "$HERE/gate-review.sh" post "$1" "$2" \
    || log_note "[check:gate.push-review] agent-review not set on $(printf '%s' "$1" | cut -c1-12): gate-review post $1 $2"
}

# login_left <remote> -> the minutes left on the login git will use for it, found as git-credential.sh finds it; empty = not
# known. Line 1 of the cached file is the expiry; the token under it is never read.
login_left() {
  _lc="${HARBOR_ACCESS_CONFINEMENT_CACHE:-$HOME/.cache/harbor/confinement}"
  _lo="$(git config --get "remote.$1.url" 2>/dev/null)" || _lo=
  case "$_lo" in *github.com[:/]*) _lo="${_lo#*github.com[:/]}"; _lo="${_lo%%/*}" ;; *) return 0 ;; esac
  _la="$(awk -F'\t' -v o="$_lo" 'tolower($1) == tolower(o) { print $2; exit }' "$_lc/orgs.tsv" 2>/dev/null)" || _la=
  _lx=; { read -r _lx < "$_lc/gh-${_la:-VytCepas}"; } 2>/dev/null || :
  case "$_lx" in ''|*[!0-9]*) ;; *) echo $(( (_lx - $(date +%s)) / 60 )) ;; esac
}

# The open PR's body against the pushed diff (harbor#1847), after the push so a slow gh can never hold it. Advisory, and
# silent when gh, an OPEN PR, a Touches line (another repo's PR may not use the labels) or lint-pr is missing.
gate_lint_pr() { # <branch>
  [ -f "$HERE/lint-pr.sh" ] || return 0
  _pb="$(gh pr view "$1" --json body,state --jq 'select(.state=="OPEN").body' 2>/dev/null)" || return 0
  printf '%s\n' "$_pb" | grep -q '^\*\*Touches:\*\*' || return 0
  _pf="$(mktemp "${TMPDIR:-/tmp}/gate-push-pr.XXXXXX")"
  git diff --name-only 'origin/main...HEAD' > "$_pf" 2>/dev/null  # a failed diff leaves the list empty, which lint-pr does not judge
  printf '%s\n' "$_pb" | sh "$HERE/lint-pr.sh" --body-file - --files "$_pf" || :
  rm -f "$_pf"
}

run() {
  # --queued <epoch> <sha>:<branch>: this script's own second start, in the CPU slot it queued for at <epoch>. Every check
  # runs again, and only on the commit and branch that queued.
  _q=''; _qh=''
  if [ "${1:-}" = --queued ]; then
    _q="${2:-}"; _qh="${3:-}"
    case "$_q" in ''|*[!0-9]*) die "--queued is gate-push's own flag" "sh bin/gate-push.sh [-u] [<remote>]" 2 ;; esac
    case "$_qh" in *:?*) shift 3 ;; *) die "--queued is gate-push's own flag" "sh bin/gate-push.sh [-u] [<remote>]" 2 ;; esac
  fi
  _u=''; [ "${1:-}" = -u ] && { _u=-u; shift; }
  case "${1:-}" in -*) die "unknown option: $1" "sh bin/gate-push.sh [-u] [<remote>]" 2 ;; esac
  _top="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not inside a git work tree" "cd <repo> && sh bin/gate-push.sh" 2
  cd "$_top" || exit 2
  _br="$(git symbolic-ref --short -q HEAD)" || die "HEAD is detached: gate-push pushes the current branch" "git switch <branch>" 2
  _remote="${1:-$(git config "branch.$_br.remote" 2>/dev/null || echo origin)}"
  _ref="refs/heads/$_br:refs/heads/$_br"
  _sha="$(git rev-parse HEAD)"
  _s8="$(printf '%s' "$_sha" | cut -c1-12)"
  [ -z "$_q" ] || [ "$_qh" = "$_sha:$_br" ] \
    || die "this checkout moved to $_br at $_s8 while ${_qh#*:} was queued: nothing was pushed" "git switch ${_qh#*:}, then gate-push again"
  git diff --quiet HEAD -- 2>/dev/null \
    || die "uncommitted tracked changes: the checks would judge them, not $_s8" "commit them, or plain git push (its hook runs the full checks)"
  # The review fan-out runs before the push, so CI runs once on reviewed code (D-99). Check gate.push-review; off: the file.
  if [ ! -e "${HARBOR_STATUS_DIR:-$HOME/.local/state/harbor}/push-review.off" ]; then
    _rvw="$(sh "$HERE/gate-review.sh" check "$_sha")" \
      || die "[check:gate.push-review] no review covers $_s8, so nothing was checked or pushed" "spawn audit-review-fanout's lenses in the background now and keep working; fix what its verifiers confirm, commit, $(sh "$HERE/gate-review.sh" route 2>/dev/null || printf 'gate-review record (gate-review route prints its form)'), then gate-push again"
    log_ok "[check:gate.push-review] $_rvw"
  fi
  # A test the branch deleted, skipped or thinned, decided from the diff (check gate.test-edits): a WARN, never a refusal.
  if [ -f "$HERE/check-test-edits.sh" ]; then sh "$HERE/check-test-edits.sh" || :  # it prints its own WARN or skip line
  else log_skip "[check:gate.test-edits] $HERE/check-test-edits.sh is missing: the branch's tests were not judged"; fi
  # No hook, no checks to verify, but the head still needs its review status: a plain git push left it unset and
  # gate-merge refused the PR.
  if [ -z "$(hook_path)" ]; then
    log_note "no pre-push hook here: no checks to verify, pushing $_s8"
    git push $_u "$_remote" "$_ref" || die "the push of $_s8 failed" "sh bin/gate-push.sh $_u $_remote"
    log_ok "pushed $_s8 to $_remote"
    gate_post_review "$_sha" "$_remote"; gate_lint_pr "$_br"
    log_end; return
  fi
  # INSIDE THE SANDBOX (harbor/D-100): the key is out of reach, so no pass is recorded and nothing skips. The push runs
  # the pre-push hook's own checks (its default set, or HARBOR_GATE_PREPUSH_FULL=1's), the same the dry run would. A repo's .git/config is write-denied there,
  # so the push sets no upstream; a later `git branch --set-upstream-to` outside the wall can. A hook that queues each
  # check through ci-governor could wait once per check, all on the one token git read when it connected: one slot around the
  # push makes that a single wait (harbor#1865). A hook that never queues gets no slot, and
  # without HARBOR_GATE_PREPUSH_FULL=1 none does. The token has 55+ minutes left when the
  # command starts (hooks/access-confinement) and cannot be renewed inside it. The checks took 27 and 38 minutes on 2026-12-21,
  # so a queue that left under 30 stops before them. Checks that alone outlive the login still end in an HTTP 401.
  if ! { make_key && read_key >/dev/null; }; then
    log_note "the pass key under ${XDG_CACHE_HOME:-~/.cache}/harbor/secrets/ is out of reach here (the sandbox): pushing $_s8 with the pre-push hook running its checks"
    if [ -z "$_q" ] && [ "${HARBOR_GATE_PREPUSH_FULL:-0}" = 1 ] && [ -f "$HERE/ci-governor.sh" ] && grep -q 'ci-governor\.sh' "$(hook_path)" 2>/dev/null; then
      log_note "taking one CPU slot before git connects"
      exec sh "$HERE/ci-governor.sh" run --first -- sh "$HERE/gate-push.sh" --queued "$(date +%s)" "$_sha:$_br" $_u "$_remote"
    fi
    if [ -n "$_q" ] && [ $(( $(date +%s) - _q )) -ge 300 ]; then
      _ll="$(login_left "$_remote")"
      [ "${_ll:-30}" -ge 30 ] || die "the CPU queue used up the login ($_ll min left), so git was not started and nothing was pushed" "run gate-push again now, as is: a new command gets a new login"
    fi
    git push "$_remote" "$_ref" || die "the push of $_s8 failed: the pre-push checks above refused it, or the push itself did" "fix the red above, commit, run gate-push again; no check red and HTTP 401 above: the login expired, run gate-push again as is"
    log_ok "pushed $_s8 to $_remote (checked by the hook during the push)"
    [ -z "$_u" ] || git branch --set-upstream-to="$_remote/$_br" >/dev/null 2>&1 \
      || log_note "no upstream set for $_br: this checkout's .git/config is not writable here"
    gate_post_review "$_sha" "$_remote"; gate_lint_pr "$_br"
    log_end; return
  fi
  _fp1="$(fingerprint)"
  _cap="$(mktemp "${TMPDIR:-/tmp}/gate-push.XXXXXX")" || exit 2
  trap 'rm -f "$_cap"' EXIT
  log_head "verifying $_s8 ($_br) with this repo's pre-push, before any pack is sent"
  if ! HARBOR_GATE_PUSH_CAPTURE="$_cap" git push --dry-run "$_remote" "$_ref"; then
    die "the pre-push checks (or the dry run) failed on $_s8: nothing recorded, nothing pushed" "fix the red above, commit, run gate-push again"
  fi
  [ -s "$_cap" ] || die "the dry run passed but the hook never asked gate-push (not wired): nothing recorded, nothing pushed" \
                        "add the gate-push check call to the pre-push hook, or plain git push"
  _cr="$(sed -n 1p "$_cap")"; _cl="$(sed -n '2,$p' "$_cap" | grep -v '^[[:space:]]*$' || :)"
  set -f; set -- $_cl; set +f
  [ "$_cr" = "$_remote" ] && [ $# -eq 4 ] && [ "$2" = "$_sha" ] \
    || die "the hook saw a different push than gate-push asked for: nothing recorded" "sh bin/gate-push.sh again"
  _line="$1 $2 $3 $4"
  [ "$(git rev-parse HEAD)" = "$_sha" ] && git diff --quiet HEAD -- 2>/dev/null \
    || die "HEAD or the tree moved during the checks: nothing recorded" "sh bin/gate-push.sh again"
  [ "$(fingerprint)" = "$_fp1" ] || die "the check set changed during the run: nothing recorded" "sh bin/gate-push.sh again"
  _key="$(read_key)" || die "the pass key could not be read: nothing recorded" "run this outside the session sandbox" 3
  _st="$(store)" || exit 2
  mkdir -p "$_st" || exit 2
  _at="$(date +%s)"
  printf 'v1\t%s\t%s\t%s\t%s\t%s\n' "$_at" "$(tag "$_key" "$_at" "$_remote" "$_line" "$_fp1")" "$_fp1" "$_remote" "$_line" \
    > "$_st/$_sha.tmp.$$" && mv "$_st/$_sha.tmp.$$" "$_st/$_sha" || die "could not write the record under $_st" "ls -ld $_st"
  # Records past the TTL can never skip anything; keep the store to the live ones.
  find "$_st" -type f -mmin +$(( TTL / 60 + 1 )) -exec rm -f {} + 2>/dev/null || :
  log_ok "pass recorded for $_s8; pushing (the hook skips what just ran)"
  if git push $_u "$_remote" "$_ref"; then log_ok "pushed $_s8 to $_remote"
    gate_post_review "$_sha" "$_remote"; gate_lint_pr "$_br"
  else log_fail "the push of $_s8 failed after a recorded pass"; log_fix "sh bin/gate-push.sh $_u $_remote (the pass still covers this push for ${TTL}s)"; fi
  log_end
}

case "${1:-}" in
  check) shift; check "$@" ;;
  fingerprint) manifest; printf 'fingerprint %s\n' "$(fingerprint)" ;;
  reuse) shift; reuse "$@" ;;
  passed) shift; passed "$@" ;;
  -h|--help) awk 'NR<2{next} /^#/{ sub(/^# ?/,""); print; next } {exit}' "$0" ;;
  *) run "$@"; exit $? ;;
esac
