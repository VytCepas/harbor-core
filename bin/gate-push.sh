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
# NO SECRET LEAVES (harbor#1895, check gate.push-secrets). On every push path, before the pushing connection, gitleaks
# reads each commit the push target does not advertise (git ls-remote). The allow-list files the branch carries are not
# read: .gitleaks.toml and .gitleaksignore come from the target's default branch. A `gitleaks:allow` comment on a pushed
# line IS honoured, so a branch can allow its own line. It cannot scan = it found something.
# Mode: its controls.tsv row (block when run from the pushed tree), or HARBOR_GATE_PUSH_SECRETS.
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
HERE="$(CDPATH= cd -- "$(dirname "$_self")" && pwd)"  # absolute: the scan runs from another directory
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

# ── no secret leaves ──────────────────────────────────────────────────────────────────────────────────────────
# secrets_mode: sets _smode and _sby, what decided it.
secrets_mode() {
  _sby=HARBOR_GATE_PUSH_SECRETS; _smode="${HARBOR_GATE_PUSH_SECRETS:-}"
  case "$_smode" in warn|block|off) return ;; esac
  # Run from the tree being pushed, that branch's own register row must not lower the mode.
  _stool="$(CDPATH= cd -P -- "$HERE/.." 2>/dev/null && pwd -P)"
  _stree="$(CDPATH= cd -P -- "$(git rev-parse --show-toplevel 2>/dev/null)" 2>/dev/null && pwd -P)"
  [ "$_stool" != "$_stree" ] || { _smode=block; return; }
  _sby='controls.tsv row check.gate-push-secrets'
  _smode="$(awk -F'\t' '$1 == "check.gate-push-secrets" { print $2 }' "$HERE/../standards/naming/controls.tsv" 2>/dev/null)"
  case "$_smode" in warn|off) ;; *) _smode=block ;; esac  # an unreadable register blocks
}
secrets_stop() { # <what> <fix>: block refuses the push, warn says it and lets it go
  [ "$_smode" = block ] && die "[check:gate.push-secrets] $1: nothing pushed" "$2"
  log_warn "[check:gate.push-secrets] $1 (warn mode: the push goes on)"; log_fix "$2"
}
secrets_gate() { # <sha> <remote>
  secrets_mode
  [ "$_smode" != off ] || { log_skip "[check:gate.push-secrets] off ($_sby): the commits were not scanned"; return 0; }
  command -v gitleaks >/dev/null 2>&1 || { secrets_stop "gitleaks is not on PATH, so nothing was scanned" "$(pkg_hint gitleaks)"; return 0; }
  _std="$(mktemp -d "${TMPDIR:-/tmp}/gate-push-secrets.XXXXXX")" || { secrets_stop "no scratch directory, so nothing was scanned" "check TMPDIR"; return 0; }
  trap 'rm -rf "$_std"' EXIT; trap 'exit 129' HUP; trap 'exit 130' INT; trap 'exit 143' TERM  # the report holds commit messages
  _sfix="git fsck names a broken object; git fetch $2 refreshes its refs; then gate-push again"; _smiss=0
  secrets_scan "$1" "$2"
  rm -rf "$_std"; trap - EXIT HUP INT TERM
  [ "$_smiss" = 0 ] || log_note "[check:gate.push-secrets] commits that $_smiss branch(es) or tag(s) on $2 point at are not in this checkout, so more history may be read than the push adds: git fetch $2"
  case "$_sres" in
    clean) log_ok "[check:gate.push-secrets] no secret in the $_sn commit(s) $2 lacks" ;;
    none) log_ok "[check:gate.push-secrets] $2 already has every commit: nothing to scan" ;;
    found) secrets_stop "gitleaks found $(printf '%s\n' "$_shits" | grep -c .) secret(s) in the commits this push would publish" \
      "rotate each one, then rewrite the unpushed commit that holds it (a later commit that deletes the line still publishes it). A false positive is the operator's to let through: an allow-list in the default branch's .gitleaks.toml, merged by its own PR (this branch's copy is not read), or gitleaks:allow on the line" ;;
    *) secrets_stop "could not scan: $_sres" "$_sfix" ;;
  esac
}
# secrets_range <sha> <remote>: what the push target advertises now, asked of the address the push goes to; a tracking
# ref can remember a commit the remote has since dropped. Sets _sx (the exclusions), _sn (commits left to read),
# _shead and _shref (the target's HEAD); on failure sets _sres and returns 1.
secrets_range() {
  _surls="$(git remote get-url --push --all "$2" 2>/dev/null)" \
    || _surls="$(git -c "remote.gate-push-url.url=$2" remote get-url --push gate-push-url 2>/dev/null)" || _surls="$2"
  printf '%s\n' "$_surls" > "$_std/urls"; _nurl=0; _shead=''; _shref=''
  _lsmax="${HARBOR_GATE_PUSH_LS_SECONDS:-60}"; case "$_lsmax" in ''|*[!0-9]*) _lsmax=60 ;; esac
  while IFS= read -r _url; do
    # No prompt and a bound: an address that asks or stalls must end the scan, not hang the push.
    # hub_bounded stands in for timeout(1); the subshell keeps what library-hub does when sourced to itself.
    ( . "$HERE/library-hub.sh" && hub_bounded "$_lsmax" env GIT_TERMINAL_PROMPT=0 git ls-remote --symref "$_url" ) < /dev/null > "$_std/ls" 2>/dev/null \
      || { _sres="git ls-remote could not list $2"; _sfix="check its address and your login (git ls-remote $2), then gate-push again"; return 1; }
    [ "$_nurl" != 0 ] || {
      _shead="$(awk -F'\t' '$2 == "HEAD" && $1 !~ /^ref: / { print $1 }' "$_std/ls")"
      _shref="$(awk -F'\t' '$2 == "HEAD" && $1 ~ /^ref: / { sub(/^ref: (refs\/heads\/)?/, "", $1); print $1 }' "$_std/ls")"
    }
    _nurl=$(( _nurl + 1 ))
    awk -F'\t' '$1 !~ /^ref: / { print $1 }' "$_std/ls" | sort -u >> "$_std/adv"
    cat "$_std/ls" >> "$_std/ls.all"
  done < "$_std/urls"
  # Excluded: only what every push address advertises and this checkout holds.
  sort "$_std/adv" | uniq -c | awk -v n="$_nurl" '$1 == n { print $2 "^{commit}" }' \
    | GIT_NO_REPLACE_OBJECTS=1 git cat-file --batch-check='%(objectname) %(objecttype)' > "$_std/have" \
    || { _sres="the advertised commits could not be read"; return 1; }
  # Only a branch or tag is worth a fetch: GitHub's refs/pull/* are never fetched, so they would raise the hint on every push.
  _smiss="$(awk 'NR == FNR { if ($NF == "missing") { sub(/\^.*/, "", $1); m[$1] = 1 }; next }
                 $2 ~ /^refs\/(heads|tags)\// && ($1 in m) { sub(/\^\{\}$/, "", $2); r[$2] = 1 } END { for (i in r) n++; print n + 0 }' "$_std/have" FS='\t' "$_std/ls.all")"
  awk '$2 == "commit" { print "^" $1 }' "$_std/have" > "$_std/excl"
  # A remote can advertise more refs than an argument list holds; the boundary of the range excludes the same commits.
  GIT_NO_REPLACE_OBJECTS=1 git rev-list --boundary "$1" --stdin < "$_std/excl" > "$_std/range" 2>/dev/null \
    || { _sres="the range of $1 is unreadable"; return 1; }
  _sn="$(grep -vc '^-' "$_std/range" || :)"
  _sx="$(sed -n 's/^-/^/p' "$_std/range" | tr '\n' ' ')"; _sx="${_sx% }"
}
# secrets_scan <sha> <remote>: sets _sres to clean, none, found (and notes each) or why it could not scan.
secrets_scan() {
  secrets_range "$1" "$2" || return 0
  [ "$_sn" != 0 ] || { _sres=none; return; }
  # Every setting that could hide a diff from the scanner is pinned: attributes, textconv, colour, prefixes, merges, root.
  # The branch's .gitattributes can hide a diff (`-diff`): git reads attributes from the empty tree instead. A git too old
  # for that (before 2.41) reads every file as text, which is complete but slow: 108 MB against 10 on a repo with images.
  _sa="$(git hash-object -t tree /dev/null)"; _stx=''
  git --attr-source="$_sa" rev-parse --git-dir >/dev/null 2>&1 || { _sa=''; _stx=' --text'; }
  # A merge's own changes: what differs from the automatic merge (git 2.36), else against each parent, which reads more.
  for _sdm in --diff-merges=remerge --diff-merges=separate -m; do git log -n 0 "$_sdm" "$1" >/dev/null 2>&1 && break; done
  _so="--no-color --no-decorate --no-show-signature --pretty=medium --date=default --root$_stx --no-textconv --no-ext-diff --submodule=short --src-prefix=a/ --dst-prefix=b/ $_sdm $1${_sx:+ $_sx}"  # no empty word: gitleaks hands it to git
  env GIT_NO_REPLACE_OBJECTS=1 ${_sa:+GIT_ATTR_SOURCE="$_sa"} git log -p -U0 $_so > /dev/null 2>&1 || { _sres="git cannot read every commit in the range"; return; }
  _sg="$(git rev-parse --git-common-dir 2>/dev/null)" && _sg="$(CDPATH= cd -- "$_sg" && pwd -P)" || { _sres="no git directory"; return; }
  # The allow-list is the one on the target's default branch: the pushed branch's copy would let it switch the scan off.
  printf '[extend]\nuseDefault = true\n' > "$_std/config.toml"
  if [ -n "$_shead" ]; then
    if git cat-file -e "$_shead^{commit}" 2>/dev/null; then
      _sl="$(git ls-tree --name-only "$_shead" -- .gitleaks.toml .gitleaksignore 2>/dev/null)" || { _sres="the default branch $_shref is unreadable"; return; }
      for _sf in $_sl; do
        _sd="$_std/$_sf"; [ "$_sf" != .gitleaks.toml ] || _sd="$_std/config.toml"
        git cat-file blob "$_shead:$_sf" > "$_sd" 2>/dev/null || { _sres="$_sf on $_shref is unreadable"; return; }
      done
    else log_note "[check:gate.push-secrets] $2's default branch $_shref is not in this checkout, so the default rules are used: git fetch $2"; fi
  fi
  # The source is the git directory and the cwd is empty, so gitleaks finds no file of the branch's to obey.
  _sr=0
  ( cd "$_std" && export GIT_NO_REPLACE_OBJECTS=1 && { [ -z "$_sa" ] || export GIT_ATTR_SOURCE="$_sa"; } && sh "$HERE/gate-secrets.sh" history "$_sg" "$_std/config.toml" "$_std/report.json" \
      --no-color --gitleaks-ignore-path "$_std" --log-opts="$_so" ) > "$_std/out" 2>&1 || _sr=$?
  _shits="$(sh "$HERE/gate-secrets.sh" hits "$_std/report.json" | LC_ALL=C tr -d '\001-\010\013-\037\177')"
  if [ -n "$_shits" ]; then
    printf '%s\n' "$_shits" | while IFS= read -r _h; do log_note "secret (commit:file:rule:line): $_h"; done
    _sres=found
  elif [ "$_sr" != 0 ] || grep -Eq ' (ERR|FTL) ' "$_std/out"; then  # gitleaks exits 0 when its git call fails
    _se="$(sed -n '/ \(ERR\|FTL\) /{p;q;}' "$_std/out")"; [ -n "$_se" ] || _se="$(sh "$HERE/gate-secrets.sh" says "$_std/out")"
    _sres="gitleaks failed (exit $_sr): $_se"
  else _sres=clean; fi
}
# The push sends the branch by name, so it goes only while the name still is the commit that was judged.
same_branch() {
  [ "$(git rev-parse -q --verify "refs/heads/$_br" 2>/dev/null)" = "$_sha" ] \
    || die "$_br moved from $_s8 while this push was judged: nothing was pushed" "gate-push again: the new commit is judged then"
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
    secrets_gate "$_sha" "$_remote"
    log_note "no pre-push hook here: no checks to verify, pushing $_s8"
    same_branch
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
    secrets_gate "$_sha" "$_remote"  # after the queue hand-over above, so each path scans once
    same_branch
    git push "$_remote" "$_ref" || die "the push of $_s8 failed: the pre-push checks above refused it, or the push itself did" "fix the red above, commit, run gate-push again; no check red and HTTP 401 above: the login expired, run gate-push again as is"
    log_ok "pushed $_s8 to $_remote (checked by the hook during the push)"
    [ -z "$_u" ] || git branch --set-upstream-to="$_remote/$_br" >/dev/null 2>&1 \
      || log_note "no upstream set for $_br: this checkout's .git/config is not writable here"
    gate_post_review "$_sha" "$_remote"; gate_lint_pr "$_br"
    log_end; return
  fi
  secrets_gate "$_sha" "$_remote"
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
  same_branch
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
