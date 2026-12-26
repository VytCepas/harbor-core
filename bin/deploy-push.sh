#!/usr/bin/env sh
# deploy-push.sh (harbor#1149, DESIGN.md v2.1) - `harbor deploy push`: share core. One snapshot commit of the core set, no history.
#
#   deploy-push.sh [--dry-run] <target>   target: a LOCAL git checkout (its top level), clean, not on `stable`
#   deploy-push.sh --ci-base <target>     the same, for a CI mirror's comparison base: pass-score and redteam are not run
#   --history-record=<file>               ci-mirror's two passes share one history scan: --ci-base writes the file, the other pass reads it
#
# The gate scans every staged file, tests and fixtures included (LEAKS_EXPORT=1), then gitleaks scans the same set.
# Core = the paths of contracts/layers.tsv at HEAD. They are staged, gated by `lint-leaks.sh --zero` and gitleaks on exactly that set,
# and only on green written into <target> as one commit naming the source sha. It never pushes, never touches a tag or
# `stable`, and refuses a URL, a dirty target, an unclassified path or a red gate. --dry-run lists the set and the gate.
# The staged contracts/repo-slug.txt is rewritten to the target's GitHub origin; no origin, or the source's own, refuses.
# The gate also reads the target's published history (a dry run too, when it names a target), the domain ratchet at zero
# and pass-score; it prints every release gate row on stderr, the two it does not run included (harbor#1274).
set -eu

case "$0" in */*) SRC="${0%/*}" ;; *) SRC=. ;; esac
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$SRC/.." && pwd)}"
. "$SRC/library-log.sh"
SCAN="$(CDPATH= cd -- "$SRC" && pwd)/gate-secrets.sh"  # absolute: the history scan runs inside the target
log_init deploy-push
# shellcheck disable=SC2034 # LOG_FD: read by library-log.sh
LOG_FD=2

DRY=0; TARGET=''; CIBASE=0; HRECF=''; HREC=''
for a in "$@"; do
  case "$a" in
    --dry-run) DRY=1 ;;
    --ci-base) CIBASE=1 ;;
    --history-record=?*) HRECF="${a#*=}" ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "deploy-push: unknown option '$a'" >&2; exit 2 ;;
    *) [ -z "$TARGET" ] || { echo "deploy-push: one target only" >&2; exit 2; }; TARGET="$a" ;;
  esac
done
[ "$DRY" = 1 ] || [ -n "$TARGET" ] || { echo "usage: deploy-push.sh [--dry-run] <local git checkout>" >&2; exit 2; }

refuse() { log_fail "$1"; [ -z "${2:-}" ] || log_fix "$2"; log_end || :; exit 1; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/deploy-push.XXXXXX")" || exit 2
trap 'rm -rf "$TMP"' EXIT INT TERM
# Read before the staged tree's own builders run below: they are the PR's code and could rewrite the file (harbor#1706).
# The base pass only writes the record and the head pass only reads it, so no pass that ran a PR's code can mint one.
if [ "$CIBASE" = 0 ] && [ -n "$HRECF" ] && [ -f "$HRECF" ] && [ ! -L "$HRECF" ]; then HREC="$(cat "$HRECF" 2>/dev/null)" || HREC=''; fi

# The target first: nothing is built for a destination that would be refused anyway.
if [ -n "$TARGET" ]; then
  case "$TARGET" in
    *://*|*@*:*|[A-Za-z0-9._-]*:*) refuse "the target '$TARGET' looks like a network remote" "name a local checkout path; this command never pushes" ;;
  esac
  [ -d "$TARGET" ] || refuse "the target '$TARGET' is not a directory" "create and git init the export checkout first"
  TDIR="$(CDPATH= cd -- "$TARGET" && pwd -P)"
  [ "$(git -C "$TDIR" rev-parse --show-toplevel 2>/dev/null || :)" = "$TDIR" ] || refuse "the target is not the top level of a git checkout" "git init $TARGET"
  [ "$TDIR" != "$(CDPATH= cd -- "$ROOT" && pwd -P)" ] || refuse "the target is the source checkout" "name the export checkout"
  [ -z "$(git -C "$TDIR" status --porcelain 2>/dev/null)" ] || refuse "the target has uncommitted or untracked changes" "commit or clean the target first"
  [ "$(git -C "$TDIR" symbolic-ref -q --short HEAD 2>/dev/null || :)" != stable ] || refuse "the target has stable checked out" "stable moves only by the operator's choice; switch the target to another branch"
  [ -n "$(git -C "$TDIR" symbolic-ref -q HEAD 2>/dev/null || :)" ] || refuse "the target HEAD is detached" "check out a branch in the target"
fi

SHA="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)" || refuse "$ROOT is not a git checkout with a commit" ""
RAW="$TMP/raw"; STAGE="$TMP/stage"; mkdir -p "$RAW" "$STAGE"
git -C "$ROOT" archive HEAD | tar -xf - -C "$RAW"
[ -f "$RAW/contracts/layers.tsv" ] || refuse "no contracts/layers.tsv at HEAD, so no core set" "commit contracts/layers.tsv"
git -C "$ROOT" ls-tree -r --name-only HEAD > "$TMP/all.files"
LAYERS_FILE="$RAW/contracts/layers.tsv" sh "$SRC/scope-layers.sh" --classify < "$TMP/all.files" > "$TMP/classes" ||
  refuse "contracts/layers.tsv is malformed" "sh bin/scope-layers.sh --check"
BAD="$(awk -F'\t' '$NF == "none" || $NF == "multi"' "$TMP/classes" | wc -l | tr -d ' ')"
[ "$BAD" = 0 ] || refuse "$BAD path(s) at HEAD match no layers.tsv row or two" "sh bin/scope-layers.sh --check names them"
awk -F'\t' '$NF == "core" { sub(/\t[^\t]*$/, ""); print }' "$TMP/classes" > "$TMP/core.files"
NCORE="$(wc -l < "$TMP/core.files" | tr -d ' ')"
[ "$NCORE" -gt 0 ] || refuse "the core set is empty" "check contracts/layers.tsv"
tar -cf - -C "$RAW" -T "$TMP/core.files" | tar -xf - -C "$STAGE"

# The export names itself, never the dev repo: lint-findings-run.sh fetches and runs what repo-slug.txt names (harbor#1149).
# The slug is the target's GitHub origin, the answer repo_slug gives inside a clone; none, or the source's own, refuses.
SLUGF="$STAGE/contracts/repo-slug.txt"; XSLUG=''; SLUGERR=''
if [ -f "$SLUGF" ]; then
  SSLUG="$(slug_of_url "$(git -C "$ROOT" config --get remote.origin.url 2>/dev/null || :)")"
  [ -n "$SSLUG" ] || SSLUG="$(_rs_pin "$SLUGF")"
  if [ -z "$TARGET" ]; then SLUGERR="no target, so the export's own slug is unknown"
  else
    XSLUG="$(slug_of_url "$(git -C "$TDIR" config --get remote.origin.url 2>/dev/null || :)")"
    if ! slug_valid "$XSLUG"; then XSLUG=''; SLUGERR="the target has no GitHub origin, so the export would name $SSLUG as its own repo"
    elif [ "$XSLUG" = "$SSLUG" ]; then SLUGERR="the target's origin is the source repo $SSLUG"; XSLUG=''
    else awk -v s="$XSLUG" '!d && $0 !~ /^[ \t]*(#|$)/ { print s; d = 1; next } { print }' "$SLUGF" > "$TMP/slug" && cat "$TMP/slug" > "$SLUGF"
    fi
  fi
fi
FIXSLUG="git -C <target> remote add origin https://github.com/<owner>/<export repo>.git"

# docs/index.html is built, not committed (harbor#1197), so HEAD has none and the core clone would open with a README that
# says `open docs/index.html` and no page. The stage's own builder makes it, before the gate so the gate scans it, and
# `git add -f` below carries it past the .gitignore. It is a build, not a source: it is not in core.files or the count.
if [ -f "$STAGE/bin/doc-index-generate.sh" ]; then
  sh "$STAGE/bin/doc-index-generate.sh" --apply > "$TMP/docs-gen.out" 2>&1 ||
    { sed 's/^/    /' "$TMP/docs-gen.out" >&2; refuse "docs-gen could not build docs/index.html in the staged core set" "sh bin/doc-index-generate.sh --check names the failure"; }
fi

# The gate runs on the staged set alone: it is a throwaway checkout whose every file is tracked, ignored or not.
git -C "$STAGE" init -q .
git -C "$STAGE" add -f -A
# docs/context-map.md is a census of the tracked tree, and the export drops the dev layer, so the copy from HEAD is
# stale in every core clone and its fresh-check refuses the run (harbor-core's first CI). The stage's own builder recounts it.
if [ -f "$STAGE/bin/standard-catalog.sh" ]; then
  ( cd "$STAGE" && sh bin/standard-catalog.sh --map ) > "$TMP/map.out" 2>&1 && git -C "$STAGE" add -f docs/context-map.md ||
    { sed 's/^/    /' "$TMP/map.out" >&2; refuse "standard-catalog could not rebuild docs/context-map.md in the staged core set" "sh bin/standard-catalog.sh --check names the failure"; }
fi
PRIV="${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}"
[ -d "${PRIV%/}" ] || refuse "no private layer, so the private terms cannot be checked" "set HARBOR_SCOPE_PRIVATE; the export gate is core patterns plus those terms"
GATE=0
LEAKS_EXPORT=1 HARBOR_SCOPE_ROOT="$STAGE" LEAKS_CORE_PATTERNS="$ROOT/contracts/leak-patterns.tsv" sh "$SRC/lint-leaks.sh" --zero || GATE=$?

# gitleaks over the same stage (harbor#1149): the token shapes no leak pattern names. Missing is a refusal, never a skip.
# The staged .gitleaks.toml decides, never an inherited GITLEAKS_CONFIG. 8.19+ says `dir`, 8.18 `detect --no-git`.
SECRETS=0
if ! command -v gitleaks >/dev/null 2>&1; then
  SECRETS=1; log_fail "gitleaks is missing, so the stage was not scanned for secrets"; log_fix "$(pkg_hint gitleaks)"
else
  set -- --no-banner --redact --exit-code 1 --report-format json --report-path "$TMP/gitleaks.json"
  [ ! -f "$STAGE/.gitleaks.toml" ] || set -- "$@" --config "$STAGE/.gitleaks.toml"
  if ( cd "$STAGE" || exit 2; unset GITLEAKS_CONFIG GITLEAKS_CONFIG_TOML
       if gitleaks dir --help >/dev/null 2>&1; then exec gitleaks dir "$@" .; else exec gitleaks detect --no-git "$@" --source .; fi
     ) > "$TMP/gitleaks.out" 2>&1; then
    log_ok "gitleaks: no secret in the $NCORE staged file(s)"
  else
    SECRETS=1
    # The report's fingerprints are file:rule:line, the secret itself redacted; no finding means gitleaks itself failed.
    sed -n 's/^ *"Fingerprint": "\(.*\)",\{0,1\}$/\1/p' "$TMP/gitleaks.json" 2>/dev/null > "$TMP/gitleaks.hits" || :
    if [ -s "$TMP/gitleaks.hits" ]; then
      while IFS= read -r _h; do log_note "gitleaks: $_h"; done < "$TMP/gitleaks.hits"
      log_fail "gitleaks: $(wc -l < "$TMP/gitleaks.hits" | tr -d ' ') secret(s) in the staged set"
      log_fix "take each one out of its tracked file; the notes above name it as file:rule:line"
    else
      log_fail "gitleaks could not scan the stage: $(tr -d '\033' < "$TMP/gitleaks.out" | sed 's/\[[0-9;]*m//g' | tail -n 1)"
      log_fix "gitleaks dir --redact . in a checkout of HEAD shows its error"
    fi
  fi
fi
FIXL="sh bin/lint-leaks.sh --list names each file:line and pattern id"
FIXS="clear the gitleaks finding or install gitleaks, as the fix above says"

# hist_scan <target>: its published history (harbor#1274) under the stage's leak patterns and gitleaks. A leak pushed
# once stays published, so one in any earlier export refuses the next. Notes name commit, path:line and pattern id only.
HIST=0; HISTN=0; HISTB=0; HISTS=0
hist_note() { # <hits file> <label>: at most 20 notes, then a count
  awk -v l="$2" 'NR <= 20 { print l ": " $0 } END { if (NR > 20) print l ": and " NR - 20 " more" }' "$1" |
    while IFS= read -r _l; do log_note "$_l"; done
}
hist_err() { log_fail "history: $1 failed, so the published history was not scanned"; log_fix "git fsck in the target names a broken object or ref"; return 1; }
# hist_rules <target>: one hash over everything that decides a history verdict (harbor#1706). Non-zero when any of it
# cannot be read, and then nothing is skipped or recorded.
hist_rules() {
  _gl="$(command -v gitleaks)" && [ -f "$_gl" ] || return 1
  # A config that extends another file is judged by a file not hashed here.
  if [ -f "$STAGE/.gitleaks.toml" ] && grep -Eq "(^|[^A-Za-z_])path[\"']?[[:space:]]*=" "$STAGE/.gitleaks.toml"; then return 1; fi
  { printf '%s\n' "$1" "$PATH" "${HOME:-}" "${LEAKS_OWN_USER-unset}" "${LC_ALL:-}/${LC_CTYPE:-}/${LANG:-}" && id -un && git --version && gitleaks version &&
    git -C "$1" config --list && git -C "$1" ls-files -s -- '*.gitattributes'; } > "$TMP/hist.rules" 2>/dev/null || return 1
  # git log -p obeys the target's attributes and gitleaks the stage's .gitleaksignore, so both are rules too.
  for _f in "$SRC/deploy-push.sh" "$SRC/lint-leaks.sh" "$SRC/library-log.sh" "$SRC/gate-secrets.sh" "$ROOT/contracts/leak-patterns.tsv" "$PRIV/leaks.tsv" "$PRIV/terms.tsv" \
            "$STAGE/.gitleaks.toml" "$_gl" "$STAGE/.gitleaksignore" "$(git -C "$1" rev-parse --path-format=absolute --git-path info/attributes)"; do
    if [ -e "$_f" ]; then git hash-object --no-filters -- "$_f" >> "$TMP/hist.rules" 2>/dev/null || return 1; else echo absent >> "$TMP/hist.rules"; fi
  done
  git hash-object --no-filters -- "$TMP/hist.rules"
}
# hist_new <rules>: the commits of $TMP/hist.all the record does not hold, into $TMP/hist.new. Non-zero, so a full scan,
# for a record of other rules, a malformed or cut one, one naming a commit the target lacks, or too many new commits for an argv.
hist_new() {
  [ -n "$1" ] || return 1
  printf '%s\n' "$HREC" | awk -v r="$1" '
    NR == 1 { if ($0 != "harbor-history-clean 1") bad = 1; next }
    NR == 2 { if ($0 != "rules " r) bad = 1; next }
    end { bad = 1 }
    /^end / { end = 1; if ($0 != "end " n) bad = 1; next }
    { if ($0 !~ /^[0-9a-f]+$/) bad = 1; n++; print }
    END { exit (bad || !end || !n) }' > "$TMP/hist.known" || return 1
  awk 'NR == FNR { cur[$0] = 1; o[++n] = $0; next } { if (!($0 in cur)) bad = 1; k[$0] = 1 }
       END { if (bad) exit 1; for (i = 1; i <= n; i++) if (!(o[i] in k)) { print o[i]; c++ } exit (c > 200) }' "$TMP/hist.all" "$TMP/hist.known" > "$TMP/hist.new"
}
hist_record() { # <rules>: every commit of this clean scan. A record that cannot be written costs the next pass a full scan.
  { printf 'harbor-history-clean 1\nrules %s\n' "$1" && cat "$TMP/hist.all" && printf 'end %s\n' "$HISTN"; } > "$HRECF.new" 2>/dev/null && mv -f "$HRECF.new" "$HRECF" ||
    { rm -f "$HRECF.new" "$HRECF"; log_note "history: the clean result could not be recorded"; }
}
hist_scan() {
  git -C "$1" rev-parse -q --verify HEAD >/dev/null || return 0  # no commit yet: nothing is published
  [ "$(git -C "$1" rev-parse --is-shallow-repository)" = false ] ||
    { log_fail "history: the target is a shallow clone, so its published history cannot all be read"; log_fix "git -C $1 fetch --unshallow"; return 1; }
  # GitHub keeps every pull request's head and merge commits public under refs/pull/*, closed or not, and a clone never
  # fetches them: harbor-core's mirror PRs held 199 of its 208 published commits (harbor#1149). A push fetches them; a
  # dry run touches no network (ci-mirror --dry-run's contract), so it reads only the ones already fetched and says so.
  if git -C "$1" remote get-url origin >/dev/null 2>&1; then
    if [ "$DRY" = 0 ]; then
      git -C "$1" fetch -q origin '+refs/pull/*:refs/remotes/origin/pull/*' 2>/dev/null ||
        { log_fail "history: the target's pull request refs could not be fetched, so its published history cannot all be read"
          log_fix "git -C $1 fetch origin '+refs/pull/*:refs/remotes/origin/pull/*'"; return 1; }
    else
      log_note "history: a dry run fetches nothing; it reads the $(git -C "$1" for-each-ref refs/remotes/origin/pull | wc -l | tr -d ' ') pull request ref(s) already fetched (git -C $1 fetch origin '+refs/pull/*:refs/remotes/origin/pull/*')"
    fi
  fi
  # Every commit HEAD, the tags and the remote branches reach: what a push publishes and what is already published.
  _t="$1"; set -- "$(git -C "$_t" rev-parse HEAD)" --tags --remotes  # a sha: the git directory below may hold another HEAD
  git -C "$_t" rev-list "$@" > "$TMP/hist.all" || { hist_err "listing the commits"; return 1; }
  HISTN="$(wc -l < "$TMP/hist.all" | tr -d ' ')"; _rules=''
  [ -z "$HRECF" ] || _rules="$(hist_rules "$_t")" || _rules=''
  # A commit this run's base pass scanned clean under the same rules is not scanned again; any doubt scans them all (harbor#1706).
  if [ -n "$HREC" ]; then
    if hist_new "$_rules"; then
      HISTS=$((HISTN - $(wc -l < "$TMP/hist.new" | tr -d ' ')))
      [ -s "$TMP/hist.new" ] || return 0
      # shellcheck disable=SC2046 # one sha per word
      set -- --no-walk=unsorted $(cat "$TMP/hist.new")
    else log_note "history: the base pass's record cannot be used (other rules, a broken or foreign record, or over 200 new commits), so every commit is scanned"; fi
  fi
  _h="$TMP/hist"; mkdir -p "$_h"; git -C "$_h" init -q . || { hist_err "the scan checkout"; return 1; }
  git -C "$_t" rev-parse --path-format=absolute --git-path objects > "$_h/.git/objects/info/alternates" || { hist_err "reaching the objects"; return 1; }
  # Each blob once, at <commit12>-<blob12>/<path> of the oldest commit holding it: one directory per blob, so paths that
  # differ only in case cannot overwrite each other on macOS. A symlink's target is read as text.
  git -C "$_t" -c core.quotePath=false log --reverse --root -m --raw --no-abbrev --no-renames --format='C %H' "$@" \
    > "$TMP/hist.raw" || { hist_err "reading the commits"; return 1; }
  awk '/^C [0-9a-f]+$/ { c = substr($0, 3, 12); next }
       /^:/ { t = index($0, "\t"); split(substr($0, 1, t - 1), M, " ")
              if (M[5] ~ /^D/ || M[2] == "160000" || M[4] ~ /^0+$/ || (M[4] in S)) next
              S[M[4]] = 1; printf "100644 %s\t%s-%s/%s\n", M[4], c, substr(M[4], 1, 12), substr($0, t + 1) }' "$TMP/hist.raw" > "$TMP/hist.index" ||
    { hist_err "listing the file versions"; return 1; }
  HISTB="$(wc -l < "$TMP/hist.index" | tr -d ' ')"
  { git -C "$_h" update-index --add --index-info < "$TMP/hist.index" && git -C "$_h" checkout-index -a -f; } || { hist_err "writing the file versions"; return 1; }
  # Commit messages are published too: each one as <commit12>.msg.
  git -C "$_t" log --format='%H%x01%B%x02' "$@" > "$TMP/hist.msgs" || { hist_err "reading the messages"; return 1; }
  awk -v d="$_h" 'BEGIN { RS = "\002" } { sub(/^\n/, ""); i = index($0, "\001"); if (!i) next
                  f = d "/" substr($0, 1, 12) ".msg"; printf "%s", substr($0, i + 1) > f; close(f) }' "$TMP/hist.msgs" ||
    { hist_err "writing the messages"; return 1; }
  git -C "$_h" add -f -A || { hist_err "indexing the messages"; return 1; }
  _r=0
  LEAKS_EXPORT=1 HARBOR_SCOPE_ROOT="$_h" LEAKS_CORE_PATTERNS="$ROOT/contracts/leak-patterns.tsv" sh "$SRC/lint-leaks.sh" --list \
    > "$TMP/hist.hits" 2> "$TMP/hist.err" || { _r=1; log_fail "history: the leak scan did not complete: $(grep -E 'FAIL' "$TMP/hist.err" | head -1 | sed 's/^ *//')"; log_fix "$FIXL"; }
  if [ -s "$TMP/hist.hits" ]; then
    # A terms.tsv row's id holds a colon (terms.tsv:L<n>), so it is matched whole before the plain id.
    _r=1; sed -e 's/^\([0-9a-f]\{12\}\)-[0-9a-f]\{12\}\/\(.*\):\(terms\.tsv:L[0-9]*\)$/commit \1 \2 pattern \3/' \
      -e 's/^\([0-9a-f]\{12\}\)\.\(msg:.*\):\(terms\.tsv:L[0-9]*\)$/commit \1 \2 pattern \3/' \
      -e 's/^\([0-9a-f]\{12\}\)-[0-9a-f]\{12\}\/\(.*\):\([^:]*\)$/commit \1 \2 pattern \3/' \
      -e 's/^\([0-9a-f]\{12\}\)\.\(msg:.*\):\([^:]*\)$/commit \1 \2 pattern \3/' "$TMP/hist.hits" > "$TMP/hist.named"
    hist_note "$TMP/hist.named" "history leak"
    log_fail "history: $(wc -l < "$TMP/hist.hits" | tr -d ' ') leak occurrence(s) in the target's published commits"; log_fix "$FIXH"
  fi
  command -v gitleaks >/dev/null 2>&1 || { log_fail "history: gitleaks is missing, so the published commits were not scanned for secrets"; log_fix "$(pkg_hint gitleaks)"; return 1; }
  # The stage's config decides, as for the stage; without one the defaults, never the target's own copy.
  _cfg="$STAGE/.gitleaks.toml"; [ -f "$_cfg" ] || { _cfg="$TMP/default.toml"; printf '[extend]\nuseDefault = true\n' > "$_cfg"; }
  # On the git directory, from the stage: no file in the target's working tree is obeyed; the stage's ignore file is, and a
  # config that extends a relative path reads the stage's copy.
  _tg="$(git -C "$_t" rev-parse --absolute-git-dir)" || { hist_err "preparing the secret scan"; return 1; }
  if ( cd "$STAGE" || exit 2; sh "$SCAN" history "$_tg" "$_cfg" "$TMP/hist-gl.json" --gitleaks-ignore-path "$STAGE" --log-opts="$*" ) > "$TMP/hist-gl.out" 2>&1; then :
  else
    _r=1
    sh "$SRC/gate-secrets.sh" hits "$TMP/hist-gl.json" > "$TMP/hist-gl.hits" || :
    if [ -s "$TMP/hist-gl.hits" ]; then
      hist_note "$TMP/hist-gl.hits" "history gitleaks (commit:file:rule:line)"
      log_fail "history: gitleaks: $(wc -l < "$TMP/hist-gl.hits" | tr -d ' ') secret(s) in the target's published commits"; log_fix "$FIXH"
    else log_fail "history: gitleaks could not scan the target: $(sh "$SRC/gate-secrets.sh" says "$TMP/hist-gl.out")"; log_fix "gitleaks git --redact in the target shows its error"; fi
  fi
  # Only a clean scan is recorded, and only by the base pass.
  if [ "$_r" = 0 ] && [ "$CIBASE" = 1 ] && [ -n "$_rules" ]; then hist_record "$_rules"; fi
  return "$_r"
}
FIXH="a leak already published is not removed by a new commit: before the announcement, recreate the export repo from a clean snapshot; after it, rotate the leaked value (harbor#1149)"
if [ -n "$TARGET" ]; then
  hist_scan "$TDIR" || HIST=1
  _skip=''; [ "$HISTS" = 0 ] || _skip=" in the $((HISTN - HISTS)) new one(s); $HISTS scanned clean by this run's base pass under the same rules"
  [ "$HIST" = 1 ] || log_ok "history: $HISTN published commit(s), $HISTB distinct file version(s), no leak and no secret$_skip"
fi

# Domain ratchet at zero over the stage (harbor#1274): core carries no workload tool's name.
DOMAIN=0
HARBOR_SCOPE_ROOT="$STAGE" sh "$SRC/lint-domain.sh" --zero >&2 || DOMAIN=1
# and no workload repo's name (harbor#1273): the ids come from the private registry, so none is named here
HARBOR_SCOPE_ROOT="$STAGE" sh "$SRC/lint-domain.sh" --repos --zero >&2 || DOMAIN=1
# pass-score (decision 17 on harbor#1149): HEAD's docs/explanation/admission-baseline.md, so its pass table, not the working tree's.
PASSS=0
# --ci-base (ci-mirror.sh): the PR's base, only the point a mirror's suites are selected against. The leak, secrets,
# history and domain rows still run, since the base is pushed to the public repo; the two release-quality rows do not.
if [ "$CIBASE" = 1 ]; then PASSV="not run: a CI comparison base, never a release"
elif [ -f "$RAW/bin/eval-pass-score.sh" ]; then
  sh "$RAW/bin/eval-pass-score.sh" > "$TMP/pass.out" 2>&1 || PASSS=1
  PASSV="$(grep -E '(ok|FAIL): VERDICT' "$TMP/pass.out" | head -1 | sed 's/^ *[A-Za-z]*: //')"
else PASSS=1; PASSV="no bin/eval-pass-score.sh at HEAD"; fi
# redteam-corpus (decision 23 on harbor#1149): the last run of the external corpora, read against HEAD's guards, pins and
# baseline. Red while a finding is unaccepted, a corpus was skipped, or HEAD's guards or pins differ from what was run.
# The overrides are dropped so no environment can point the gate at another baseline.
RTS=0
if [ "$CIBASE" = 1 ]; then RTV="not run: a CI comparison base, never a release"
elif [ -f "$RAW/bin/eval-redteam-corpus.sh" ]; then
  env -u HARBOR_EVAL_REDTEAM_BASELINE -u HARBOR_EVAL_REDTEAM_SOURCES -u HARBOR_SCOPE_CACHE_DIR sh "$RAW/bin/eval-redteam-corpus.sh" --print \
    > "$TMP/redteam.out" 2>&1 || RTS=1
  RTV="$(grep -cE '^  ok: ' "$TMP/redteam.out" | tr -d ' ') corpus line(s) ok, $(grep -cE '^  FAIL: ' "$TMP/redteam.out" | tr -d ' ') red"
else RTS=1; RTV="no bin/eval-redteam-corpus.sh at HEAD"; fi
FIXR="sh bin/eval-redteam-corpus.sh --print names each red corpus; adjudicate each finding on harbor#1313"
FIXD="sh bin/lint-domain.sh --list (and --repos --list) names each file and term (harbor#1273)"
FIXP="sh bin/eval-pass-score.sh shows the pass table; an adjudicated pass must leave zero criticals open (decision 23, harbor#1149)"

# The release gate (harbor#1274, decisions 17-18 on harbor#1149): every row named, none a silent pass. The rows run here
# refuse a push when red; the two too costly for a push are named with the command that settles them.
gate_row() { # <name> <0 green | 1 red> <detail> <fix>
  if [ "$2" = 0 ]; then log_ok "release gate · $1: green - $3"; else log_fail "release gate · $1: red - $3"; log_fix "$4"; fi
}
log_head "release gate"
gate_row "leak gate 0" "$GATE" "the staged set" "$FIXL"
gate_row "secrets 0" "$SECRETS" "gitleaks over the staged set" "$FIXS"
if [ -n "$TARGET" ]; then gate_row "export history" "$HIST" "$HISTN published commit(s) of the target" "$FIXH"
else log_skip "release gate · export history: not run - name the target: harbor deploy push --dry-run <target>"; fi
gate_row "domain ratchet 0" "$DOMAIN" "sh bin/lint-domain.sh --zero and --repos --zero over the staged set" "$FIXD"
if [ "$CIBASE" = 1 ]; then
  log_skip "release gate · pass-score: $PASSV"; log_skip "release gate · redteam-corpus: $RTV"
else
  gate_row "pass-score" "$PASSS" "${PASSV:-no verdict}" "$FIXP"
  gate_row "redteam-corpus" "$RTS" "$RTV" "$FIXR"
fi
log_skip "release gate · stranger install: not run here - its verdict for this sha: gh run list -w stranger-install.yml -c $SHA; to run it: gh workflow run stranger-install.yml"
log_skip "release gate · export suite: not run here (serial seconds: the sum of tests/suite-durations.tsv, harbor#1275) - in a clean clone of the target: sh bin/test-suite-run.sh"
RED=$((GATE + SECRETS + HIST + DOMAIN + PASSS + RTS))

if [ "$DRY" = 1 ]; then
  cat "$TMP/core.files"
  log_note "dry run: $NCORE core file(s) from ${SHA}$([ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ] || echo ', uncommitted changes are not in HEAD')"
  if [ -n "$XSLUG" ]; then log_note "repo-slug.txt exports as $XSLUG"; elif [ -n "$SLUGERR" ]; then log_note "repo-slug.txt: $SLUGERR; a push refuses until $FIXSLUG"; fi
  if [ "$RED" = 0 ]; then log_ok "gate: every row run here is green, a push would proceed"
  else log_fail "gate: red, a push would refuse"; log_fix "each red release gate row above names its fix"; RED=1; fi
  log_end || :; exit "$RED"
fi
[ "$GATE" = 0 ] || refuse "the leak gate is red; nothing was written to the target" "$FIXL"
[ "$SECRETS" = 0 ] || refuse "the secret scan is red or did not run; nothing was written to the target" "$FIXS"
[ "$HIST" = 0 ] || refuse "the target's published history carries a leak or could not be scanned; nothing was written to the target" "$FIXH"
[ "$DOMAIN" = 0 ] || refuse "the domain ratchet is above zero; nothing was written to the target" "$FIXD"
[ "$PASSS" = 0 ] || refuse "pass-score is not green; nothing was written to the target" "$FIXP"
[ "$RTS" = 0 ] || refuse "redteam-corpus is not green; nothing was written to the target" "$FIXR"
[ -z "$SLUGERR" ] || refuse "$SLUGERR; nothing was written to the target" "$FIXSLUG"

# Replace the target's tree with the staged set: one commit, parent = the target's own last export, no source history.
if [ -n "$(git -C "$TDIR" ls-files)" ]; then git -C "$TDIR" rm -rq --ignore-unmatch -- . ; fi
tar -cf - --exclude ./.git -C "$STAGE" . | tar -xf - -C "$TDIR"
git -C "$TDIR" add -f -A
if git -C "$TDIR" rev-parse -q --verify HEAD >/dev/null && git -C "$TDIR" diff --cached --quiet; then
  log_ok "the target already holds this core set; no commit"; log_end || :; exit 0
fi
if git -C "$TDIR" commit -q -m "export: core snapshot of $(printf '%s' "$SHA" | cut -c1-12)" -m "Source commit: $SHA ($NCORE files)

Refs: harbor#1149"; then
  log_ok "one snapshot commit in the target: $(git -C "$TDIR" rev-parse --short HEAD), $NCORE file(s) from $(printf '%s' "$SHA" | cut -c1-12); not pushed, tags and stable untouched"
  log_end || :; exit 0
fi
# Restore: the target was clean when we began, so HEAD is the state to return to.
if git -C "$TDIR" rev-parse -q --verify HEAD >/dev/null; then git -C "$TDIR" reset -q --hard HEAD; else git -C "$TDIR" rm -rqf --cached --ignore-unmatch -- . ; fi
git -C "$TDIR" clean -fdq
refuse "the commit in the target failed (identity or a hook); the target was restored" "set user.name and user.email in the target"
