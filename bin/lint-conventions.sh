#!/usr/bin/env sh
# GOVERNANCE (harbor#3) — enforce standards/naming.md and the house style of the floor scripts.
# A convention nobody checks is a suggestion; this file is what makes them real.
#
#   sh lint-conventions.sh            # check, exit 1 on any violation
#   sh lint-conventions.sh --list     # show the rules and their status
#   sh lint-conventions.sh --ids      # each rule's id and the deprecated letter id it succeeds
#
# RULE IDS ARE <family>.<slug> (D-10, harbor#957): the first word of each `rule "…"` line, permanent (D-19).
# A deprecated letter is its function suffix (`rule_F1() {`, so `--only F1` still runs) and is never reused;
# newer rules have no letter and name the function after the id. lint.id-one-meaning holds the map.
# DELIBERATELY ONE FILE (docs/explanation/modularity.md): a flat list of independent
# rules. No rule can affect another, so a split would shrink no blast radius.
#
# Every rule states a CHECKABLE assertion and prints the offending path. Adding
# a rule here is how a convention becomes binding.
# Removed notes: docs/explanation/code-cases/bin-lint-conventions.md
set -u
# A direct run takes a CPU slot, as a suite does (harbor#1032: hand-run lint went ungoverned). Once per process tree:
# the governor's plain-exec paths set no slot variable, so this one breaks the loop.
case "${1:-}" in --list|--ids|-h|--help) ;; *)
  _gov="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/ci-governor.sh"
  if [ -z "${HARBOR_LINT_GOVERNED:-}" ] && [ -z "${HARBOR_CI_GOVERNOR_SLOT:-}" ] && [ -f "$_gov" ]; then
    HARBOR_LINT_GOVERNED=1; export HARBOR_LINT_GOVERNED
    exec sh "$_gov" run -- sh "$0" "$@"
  fi ;;
esac
ROOT="${HARBOR_SCOPE_ROOT:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)}"
FAIL=0
RULES=0
_ADV_M=note; _ADV_L=ADVISORY
say()  { printf '%s\n' "$1"; }
# ── the mode is the register's (harbor#1422, D-62, D-64) ─────────────────────────────────────────────────────────────────
# A rule's mode is its controls.tsv row, read once here: block fails the run, warn prints an advisory, shadow records and
# prints nothing. Promoting a rule is a one-cell edit in a person's PR. The register is the linter's OWN tree's (HARBOR_LINT_CONTROLS
# points a suite at another); an id with no row keeps the call's old default, so a tree without a register behaves as it did.
#   bad     a finding at the rule's mode (default block)      _adv   a finding the rule prints next, at its mode (default warn)
#   _hard   a failure no row lowers: an engine that judged nothing, or a verdict its own engine already moded
#   _advn   a note: the rule could not look, or a tier the rule keeps below its row; never a failure
# Printing a line is _advp (printf form) or _advm (a finished string) right after _adv/_advn, which choose its label.
_NL='
'
_CTL="${HARBOR_LINT_CONTROLS:-$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)/standards/naming/controls.tsv}"
_MODES=''
[ ! -f "$_CTL" ] || _MODES="$_NL$(awk -F'\t' '/^#/ || $3 != "lint" { next } { print $1 "=" $2 }' "$_CTL" 2>/dev/null)$_NL"
_mode_of() { # <id> → _MO: shadow, warn or block; empty when no row names the id
  _MO=''
  case "$_MODES" in *"$_NL$1="*) _MO="${_MODES#*"$_NL$1="}"; _MO="${_MO%%"$_NL"*}" ;; esac
  case "$_MO" in advisory|inform) _MO=warn ;; esac
}
_redlog() { [ -z "${LINT_REDLOG:-}" ] || printf '%s\n' "$1" >> "$LINT_REDLOG" 2>/dev/null || :; }
bad()  { _mode_of "$1"; _bm="${_MO:-block}"; _redlog "$1"
         case "$_bm" in
           block)  FAIL=$((FAIL+1)); printf '  VIOLATION [%s] %s\n' "$1" "$2" >&2; _bk=V ;;
           shadow) _bk=A ;;
           *)      printf '  %s [%s] %s\n' ADVISORY "$1" "$2" >&2; _bk=A ;;   # a warn finding has no subject-pairing line to keep (FL2)
         esac
         [ -z "${HARBOR_LINT_FINDINGS_OUT:-}" ] || { _fid="$1"; shift 2; _fsub "$_bk" "$_fid" "$@"; }; }  # <ID> <message> [subject…]
_hard() { FAIL=$((FAIL+1)); printf '  VIOLATION [%s] %s\n' "$1" "$2" >&2; _redlog "$1"
          [ -z "${HARBOR_LINT_FINDINGS_OUT:-}" ] || { _fid="$1"; shift 2; _fsub V "$_fid" "$@"; }; }  # <ID> <message> [subject…]
rule() { RULES=$((RULES+1)); printf '── %s\n' "$1"
         [ -z "${HARBOR_LINT_FINDINGS_OUT:-}" ] || printf 'R\t%s\n' "${1%% *}" >> "${HARBOR_LINT_FINDINGS_OUT:-}"; }

# ── the finding record (harbor#590, contracts/finding.md) ────────────────────
# `_adv <ID> <subject>…`: the subject is supplied here, never parsed from the message (a path or name, never a
# count, size or date; `-` continues the line above). LINT_REDLOG (harbor#577) collects ids that went red;
# it is not a HARBOR_* knob on purpose, so it reaches every suite linter past t_init (C10).
_adv() { _mode_of "$1"; _ADV_M="${_MO:-warn}"; _redlog "$1"   # <ID> <subject>… — the finding the next _advp/_advm prints
         case "$_ADV_M" in block) FAIL=$((FAIL+1)); _ADV_L=VIOLATION; _ak=V ;; shadow) _ADV_L=''; _ak=A ;; *) _ADV_L=ADVISORY; _ak=A ;; esac
         [ -z "${HARBOR_LINT_FINDINGS_OUT:-}" ] || _fsub "$_ak" "$@"; return 0; }
_advn() { _mode_of "$1"; _ADV_M=note; _ADV_L=ADVISORY; [ "$_MO" != shadow ] || _ADV_M=shadow; _redlog "$1"   # <ID> <subject>… — a note, never a failure
          [ -z "${HARBOR_LINT_FINDINGS_OUT:-}" ] || _fsub A "$@"; return 0; }
# shellcheck disable=SC2059 # the caller's string is the format, as with printf
_vmode() { _mode_of "$1"; _ADV_M="${_MO:-block}"; case "$_ADV_M" in block) _ADV_L=VIOLATION ;; shadow) _ADV_L='' ;; *) _ADV_L=ADVISORY ;; esac; }  # <ID> — the label a rule that prints its own lines uses
_vtally() { [ "$2" -gt 0 ] || return 0; _redlog "$1"; [ "$_ADV_M" != block ] || FAIL=$((FAIL + $2)); }  # <ID> <n> — n failures, counted at the rule's mode
_advp() { [ "$_ADV_M" != shadow ] || return 0; _apf="$1"; shift; _apf="${_apf#  ADVISORY}"; _apf="  $_ADV_L${_apf#  VIOLATION}"; printf "$_apf" "$@" >&2; }
_advm() { [ "$_ADV_M" != shadow ] || return 0; _apm="${1#  ADVISORY}"; printf '  %s%s\n' "$_ADV_L" "${_apm#  VIOLATION}" >&2; }
_fsub() { # <A|V> <ID> <subject>… — one `<kind> TAB <ID> TAB <subject>` line per subject
  _fk="$1"; _fr="$2"; shift 2
  [ "$#" -gt 0 ] || set -- "$_fr"   # a violation that names no subject is about its rule
  for _fs in "$@"; do
    [ -n "$_fs" ] && [ "$_fs" != - ] || continue
    case "$_fs" in "$ROOT"/*) _fs="${_fs#"$ROOT"/}" ;; esac
    case "$_fs" in *"$HOME"/*) _fs="${_fs%%"$HOME"/*}~/${_fs#*"$HOME"/}" ;; esac
    printf '%s\t%s\t%s\n' "$_fk" "$_fr" "$_fs" >> "${HARBOR_LINT_FINDINGS_OUT:-}"
  done
  return 0
}

# _rule_map [file] → `fn TAB id TAB letter` per rule, in file order: fn is what follows `rule_` in the
# function name, id the first word of the `rule "…"` line under it, letter the deprecated id or `-`.
_rule_map() {
  awk '/^rule_[A-Za-z0-9_]+\(\) \{$/ { fn = substr($0, 6); sub(/\(\) \{$/, "", fn); next }
       fn != "" && /^rule "/ { id = substr($2, 2); sub(/"$/, "", id)
                              printf "%s\t%s\t%s\n", fn, id, (fn ~ /^[A-Z]+[0-9]+[a-z]?$/ ? fn : "-"); fn = "" }' "${1:-$0}"
}
[ "${1:-}" = "--list" ] && { grep -n '^rule ' "$0" | sed 's/^[0-9]*:rule /  /' | tr -d '"'; exit 0; }
[ "${1:-}" = "--ids" ] && { printf 'id\tdeprecated\n'; _rule_map | cut -f2,3; exit 0; }

# ── --only <ID> · run exactly one rule (harbor#537) ──────────────────────────
# An unknown id is a hard error, never a quiet run of nothing that reports "0 violations".
# --help is answered here, before any rule runs: unknown options exit 2.
case "${1:-}" in
  -h|--help)
    printf '%s\n' \
      'lint-conventions.sh — enforce standards/naming.md and the house style (harbor#3)' \
      '' \
      '  sh lint-conventions.sh                 check every rule, exit 1 on any violation' \
      '  sh lint-conventions.sh --list          list the rules and their ids' \
      '  sh lint-conventions.sh --ids           each id and the deprecated letter id it succeeds (D-19)' \
      '  sh lint-conventions.sh --only <ID>     run exactly one rule, by id or deprecated letter (unknown: exit 2)' \
      '  sh lint-conventions.sh --help' \
      '' \
      'HARBOR_SCOPE_ROOT points the rules at a tree other than this checkout.' \
      'Writes nothing. Exit 0 clean, 1 on a violation, 2 on bad usage.'
    exit 0 ;;
esac

ONLY=""
case "${1:-}" in
  --only)   ONLY="${2:-}"
            [ -n "$ONLY" ] || { printf 'lint-conventions: --only needs a rule ID (see --list)\n' >&2; exit 2; } ;;
  --only=*) ONLY="${1#--only=}"
            [ -n "$ONLY" ] || { printf 'lint-conventions: --only needs a rule ID (see --list)\n' >&2; exit 2; } ;;
  "")       ;;
  *)        printf 'lint-conventions: unknown option: %s\n' "${1:-}" >&2; exit 2 ;;
esac

# BOTH SKILL HOMES: vendor/skills/ holds upstream skills, skills/ the authored ones; a new home is not
# governed because it looks like the governed one. V1 is deliberately NOT extended: an authored skill
# has no upstream to cite in PROVENANCE.
SKILL_HOMES="$ROOT/vendor/skills $ROOT/skills"

# The third home, plugins/<name>/skills/, is retired: most gates could not see it. X6 fails if it
# comes back (docs/explanation/no-authored-plugins.md).

# ── N1 · skill directories are kebab-case and match their name: field ────────

# ── shared across rules ──────────────────────────────────────────────────────
# Only what more than one rule uses (harbor#537): under --only, a helper defined inside another
# rule is undefined. The prose for each stays with the rule that owns the question.
ALLOWED='name|description|when_to_use|user-invocable|argument-hint|allowed-tools|disable-model-invocation|version|effort|context|model|license|metadata|owns-commands|owns-tools|owns-content|gate-commands|inline-section|reach|architecture'
PROV="$ROOT/vendor/skills/PROVENANCE.md"
CI="$ROOT/.github/workflows/governance.yml"
_MAN="$ROOT/contracts/suites.txt"
_man_list() { grep -vE '^[[:space:]]*(#|$)' "$_MAN" 2>/dev/null; }
# _export_tree <dev-path>...: true when contracts/layers.tsv lists every argument as a dev row and none is on
# disk or in the index (harbor#1149). Arguments are witnesses, not any dev path: core tells adopters to write
# some dev-named files, and the index counts so an uncommitted delete in a dev checkout stays red.
_export_tree() (
  [ -f "$ROOT/contracts/layers.tsv" ] && [ "$#" -gt 0 ] || exit 1
  for _et_p in "$@"; do
    awk -F'\t' -v p="$_et_p" '$1 == p && $2 == "dev" { f = 1 } END { exit !f }' "$ROOT/contracts/layers.tsv" || exit 1
    [ ! -e "$ROOT/$_et_p" ] || exit 1
    [ -z "$(git -C "$ROOT" ls-files -- "$_et_p" 2>/dev/null)" ] || exit 1
  done
)
_fx='evil\.com|example\.(com|org)|localhost|domain\.tld|interactsh|https://x[\\]?$|abc\.com|target\.com|https?://[^ ]*\*|https?://[^ ]*<|https?://[^ ]*\$[0-9]|https://www\.googleapis\.com/auth/'
# A skill an installed pack's manifest lists is tracked in that pack's own repo, so it is governed there (harbor#885, #889).
# The same test skill-catalog.sh applies; <config dir>/.harbor-packs/*.tsv col 2 is the installed path.
_pack_owns_skill() { # <config dir> <skill dir name>
  [ -d "$1/.harbor-packs" ] || return 1
  awk -F'\t' -v p="skills/$2/" 'index($2, p) == 1 { f = 1 } END { exit !f }' "$1"/.harbor-packs/*.tsv 2>/dev/null
}
_x8_mtime() { # <file> -> epoch seconds, or empty
  _v="$(stat -f %m "$1" 2>/dev/null || true)"
  case "$_v" in ''|*[!0-9]*) _v="$(stat -c %Y "$1" 2>/dev/null || true)" ;; esac
  case "$_v" in ''|*[!0-9]*) _v="" ;; esac
  printf '%s' "$_v"
}
_x8_repo_time() { # <file in $ROOT> -> epoch seconds, or empty
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 \
     && git -C "$ROOT" diff --quiet HEAD -- "$1" 2>/dev/null \
     && [ -z "$(git -C "$ROOT" ls-files --others --exclude-standard -- "$1" 2>/dev/null)" ]; then
    _rv="$(git -C "$ROOT" log -1 --format=%ct -- "$1" 2>/dev/null || true)"
    case "$_rv" in ''|*[!0-9]*) _rv="" ;; esac
    if [ -n "$_rv" ]; then printf '%s' "$_rv"; return 0; fi
  fi
  _x8_mtime "$1"
}
# The admission guards (harbor#961): every bin/admission-*.sh but the fail-closed wrapper and the family tools,
# plus library-admission.sh and any bin/guard-*.sh file; never a rename symlink, which is the same file again.
_admission_guards() {
  for _ag in "$ROOT"/bin/admission-*.sh "$ROOT"/bin/library-admission.sh "$ROOT"/bin/guard-*.sh; do   # a guard-*.sh that is a file, not a shim, is still a guard
    case "${_ag##*/}" in admission-hook.sh|admission-deny-hash.sh|admission-write-tier.sh|admission-observe-report.sh|admission-decide.sh|admission-replay.sh) continue ;; esac   # the last two are called, not wired: a decision function and a replay tool (harbor#1030)
    case "${_ag##*/}" in admission-deny.sh|admission-equivalence.sh|admission-install.sh|admission-observe.sh|admission-remove.sh|admission-verify.sh|admission-decider-set.sh) continue ;; esac   # the floor-* tools W7 renamed; decider-set is read, never wired (harbor#1097)
    [ -f "$_ag" ] && [ ! -L "$_ag" ] && printf '%s\n' "$_ag"
  done
}
# The installers: bin/*-install.sh, not a rename shim (an old name of one, harbor#961) and not the two scripts
# W3 named -install that install nothing (the collector's setup, the drift check of installs).
_installers() {
  for _ii in "$ROOT"/bin/*-install.sh; do
    [ -f "$_ii" ] && [ ! -L "$_ii" ] || continue
    case "${_ii##*/}" in audit-collector-install.sh|drift-install.sh) continue ;; esac
    printf '%s\n' "$_ii"
  done
}
_literal_payload() {
  sed -n 's/^FILES="\(.*\)"/\1/p'        $(_installers) 2>/dev/null
  sed -n 's/^REFRESH_ONLY="\(.*\)"/\1/p' $(_installers) 2>/dev/null
  sed -n "s/^GUARDS='\(.*\)'/\1/p"       $(_installers) 2>/dev/null
  sed -n "s/^PAYLOAD='\(.*\)'/\1/p"      $(_installers) 2>/dev/null
  # The approval-gate list, and a file the installer copies behind an opt-in flag: both are shipped, and both were read as
  # "no installer ships it" (harbor#888, #1450).
  sed -n "s/^GATES='\(.*\)'/\1/p"        $(_installers) 2>/dev/null
  grep -ohE 'il_install_exec "\$SRC/[a-z0-9-]+\.sh"' $(_installers) 2>/dev/null \
    | sed -E 's#.*/##; s/"$//'
  # Copied by name rather than through a list, so it cannot be derived above.
  grep -ohE 'cp "\$SRC/[a-z0-9-]+\.sh"'   $(_installers) 2>/dev/null \
    | sed -E 's#.*/##; s/"$//'
}
_installer_payload() {
  _literal_payload
  # The core share deploy-runtime-install.sh joins to FILES at run time (harbor#1436): in no list a sed can read.
  if grep -qs -- '--core-tools' "$ROOT/bin/deploy-runtime-install.sh" && [ -f "$ROOT/standards/naming/kit.tsv" ]; then
    sh "$ROOT/bin/standard-kit.sh" --root "$ROOT" --core-tools 2>/dev/null
  fi
}
LIVEBIN="${HARBOR_DEPLOY_LIVE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}/bin"
# The repo file an installed name ships from: bin/<name>, else its hook engine folder (D-88; il_src in bin/deploy-install-lib.sh).
_payload_src() { if [ -f "$ROOT/bin/$1" ] || [ ! -f "$ROOT/hooks/${1%.*}/$1" ]; then printf '%s' "$ROOT/bin/$1"; else printf '%s' "$ROOT/hooks/${1%.*}/$1"; fi; }
_x7_src_is_own_dir() { # <bin-relative script> [variable, default SRC]
  grep -qE '^'"${2:-SRC}"'="\$\(CDPATH= cd -- "\$\(dirname -- "\$0"\)" && pwd\)"' "$(_payload_src "$1")" 2>/dev/null
}
_x7_read_only() { # <bin-relative script> <referenced script>
  _x7ro="$(grep -v '^[[:space:]]*#' "$(_payload_src "$1")" 2>/dev/null \
           | grep -E '\$(SRC_DIR|SRC|DIR|CFG)(/bin)?/'"$2" || true)"
  [ -n "$_x7ro" ] || return 1
  # Any line that is not a read-tool invocation disqualifies the exemption.
  printf '%s\n' "$_x7ro" \
    | grep -qvE '(sed|grep|egrep|fgrep|cat|head|tail|wc|cut|sort|comm|cmp|diff)[[:space:]]' \
    && return 1
  return 0
}
# _justfile_bin_paths — every bin/ path the justfile names, sorted and unique: the ONE parser S5 and C8 share (harbor#474).
# awk, not grep -o or sed (grep here is ugrep; BSD sed lacks the alternation). `bin/` must start a word,
# or `#!/usr/bin/env sh` in a recipe body reads as a missing bin/env.
_justfile_bin_paths() {
  [ -f "$ROOT/justfile" ] || return 0
  awk '{ l = $0
         while (match(l, /(^|[^\/A-Za-z0-9_.-])bin\/[A-Za-z0-9_-][A-Za-z0-9._-]*/)) {
           t = substr(l, RSTART, RLENGTH); sub(/^[^b]/, "", t); print t
           l = substr(l, RSTART + RLENGTH)
         } }' "$ROOT/justfile" | sort -u
}


# ── the shellcheck pass · shared by F12 and F13, computed at most once (harbor#537) ──
# Whoever asks first pays, so `--only F13` works alone.
# The memo is a global, not a $( ): a cache written in a subshell is lost and every caller silently pays again.
_SC_RAW=''
# _sc_scope — the scripts F12 and F13 judge, into $_sc_files; the F12 -nt/-ot arm (harbor#811) reads the same list.
# Hook engines (D-88, harbor#1272) are hooks/<e>/<e>.sh, never the .test.sh: a rule over bin/*.sh reads them too.
_engines() {
  sh "$ROOT/bin/deploy-hooks.sh" --engines --root "$ROOT" 2>/dev/null || :
}
_sc_scope() {
  _sc_files=''
  # tests/*/*.sh: suites and the harness left bin/ for tests/ (harbor#667) and must stay POSIX.
  for f in "$ROOT"/bin/*.sh "$ROOT"/bin/harbor "$ROOT"/bin/gcx "$ROOT"/hooks/* "$ROOT"/hooks/*/*.sh \
           "$ROOT"/worklog/* "$ROOT"/skills/*/bin/*.sh "$ROOT"/tests/*/*.sh "$ROOT"/tests/*/*/*.sh; do
    [ -f "$f" ] || continue; case "$f" in *.md) continue ;; esac
    _sc_files="$_sc_files $f"
  done
}
_shellcheck_raw() {
  [ -n "${_SC_DONE:-}" ] && return 0
  _SC_DONE=1
  command -v shellcheck >/dev/null 2>&1 || return 0
  _sc_scope
  # The tool exits non-zero on ANY finding and this rule cares about one family, so the verdict is the filtered output.
  # NO COMMENT HERE MAY BEGIN WITH THE TOOL NAME: it is parsed as a directive, prose after it is a parse error,
  # and the error aborts the whole file, so the rule reads clean over code it never saw.
  _SC_RAW="$(_sc_run)"
}
# _sc_run — shellcheck over $_sc_files in ordered chunks, one per CPU slot (harbor#1085): the
# serial pass was 38 s of a 56 s lint on idle CPUs. Chunks are concatenated in list order, so the
# output is byte-for-byte the single call's; a chunk that fails to start is an empty one, as before.
_sc_cpus() { # the container's CPU quota (cgroup v2) when it has one, else the online CPUs
  _q="$(cat /sys/fs/cgroup/cpu.max 2>/dev/null || :)"
  case "$_q" in [0-9]*' '[0-9]*) printf '%s\n' "$_q" | awk '{ c = int(($1 + $2 - 1) / $2); print (c < 1 ? 1 : c) }'; return ;; esac
  getconf _NPROCESSORS_ONLN 2>/dev/null || echo 1
}
# THE CACHE: one file gets the same output for the same bytes, tool version, flags, SHELLCHECK_OPTS and rc files,
# so it is checked once per content under that key. A crashed run is never cached as clean.
# Output is byte-for-byte the uncached pass; LINT_CACHE=off (or no usable cache dir or git) is that pass.
_sc_key() {
  { shellcheck --version 2>/dev/null; printf 'flags=-s sh -f gcc\nopts=%s\n' "${SHELLCHECK_OPTS:-}"
    for _rc in "$HOME/.shellcheckrc" "${XDG_CONFIG_HOME:-$HOME/.config}/shellcheckrc"; do [ ! -f "$_rc" ] || { echo "$_rc"; cat "$_rc"; }; done
    find "$ROOT" -name .shellcheckrc -not -path '*/.git/*' 2>/dev/null | LC_ALL=C sort | while IFS= read -r _rc; do echo "${_rc#"$ROOT"}"; cat "$_rc"; done
  } | git hash-object --stdin 2>/dev/null
}
# _sc_chunk <chunk file of path<TAB>id> <cache dir>: check the chunk's files, split the output back per file, store each.
_sc_chunk() {
  _cf="$1"; _cc="$2"; set --
  while IFS='	' read -r _f _i; do set -- "$@" "$_f"; done < "$_cf"
  _rc=0; shellcheck -s sh -f gcc "$@" > "$_cf.out" 2>/dev/null || _rc=$?
  case "$_rc" in 0|1) ;; *) return 0 ;; esac   # 0 clean, 1 findings; anything else (unreadable, bad option) stores nothing
  awk -F '\t' -v out="$_cf.out" -v c="$_cc" -v t="$_cf" '
    { p[NR] = $1; id[NR] = $2; n = NR }
    END { while ((getline l < out) > 0) { hit = 0
            for (i = 1; i <= n; i++) if (index(l, p[i] ":") == 1) { print substr(l, length(p[i]) + 2) >> (t "." i); hit = 1; break }
            if (!hit) exit 1 }   # a line no path claims: store nothing from this chunk
          for (i = 1; i <= n; i++) { f = t "." i; printf "" >> f; close(f) }
          for (i = 1; i <= n; i++) print t "." i "\t" c "/" id[i] }' "$_cf" > "$_cf.mv" || return 0
  # Copied into the cache dir, then renamed there: one filesystem, so a concurrent reader sees a whole entry or none.
  _tn=0; while IFS='	' read -r _from _to; do _tn=$((_tn + 1))
    { cp "$_from" "$_cc/.tmp.$$.${_cf##*/}.$_tn" && mv -f "$_cc/.tmp.$$.${_cf##*/}.$_tn" "$_to"; } 2>/dev/null || rm -f "$_cc/.tmp.$$.${_cf##*/}.$_tn"
  done < "$_cf.mv"
}
_sc_run() {
  _scd="$(mktemp -d "${TMPDIR:-/tmp}/lint-sc.XXXXXX")" || { shellcheck -s sh -f gcc $_sc_files 2>/dev/null || :; return 0; }
  for f in $_sc_files; do printf '%s\n' "$f"; done > "$_scd/files"
  _scc=''
  if [ "${LINT_CACHE:-on}" != off ] && _sck="$(_sc_key)" && [ -n "$_sck" ] \
     && git hash-object --stdin-paths < "$_scd/files" > "$_scd/ids" 2>/dev/null \
     && [ "$(wc -l < "$_scd/ids")" = "$(wc -l < "$_scd/files")" ]; then
    _scc="${LINT_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/harbor/lint}/shellcheck/$_sck"
    { mkdir -p "$_scc" 2>/dev/null && [ -w "$_scc" ]; } || _scc=''
  fi
  if [ -z "$_scc" ]; then
    split -l 6 "$_scd/files" "$_scd/c."
    printf '%s\n' "$_scd"/c.?? | xargs -P "$(_sc_cpus)" -n 1 sh -c 'shellcheck -s sh -f gcc $(cat "$0") > "$0.out" 2>/dev/null || :' || :
    for f in "$_scd"/c.??.out; do [ ! -f "$f" ] || cat "$f"; done
    rm -rf "$_scd"; return 0
  fi
  # The misses, as path<TAB>id, checked in parallel chunks of 6 as before.
  paste "$_scd/files" "$_scd/ids" | while IFS='	' read -r f id; do [ -f "$_scc/$id" ] || printf '%s\t%s\n' "$f" "$id"; done > "$_scd/miss"
  if [ -s "$_scd/miss" ]; then
    split -l 6 "$_scd/miss" "$_scd/m."
    _scp="$(_sc_cpus)"; _scn=0
    for _ch in "$_scd"/m.??; do
      _sc_chunk "$_ch" "$_scc" &
      _scn=$((_scn + 1)); [ "$_scn" -lt "$_scp" ] || { wait; _scn=0; }
    done
    wait
  fi
  # Every file in list order: from the cache, or (its chunk stored nothing) checked here, uncached.
  paste "$_scd/files" "$_scd/ids" | while IFS='	' read -r f id; do
    if [ -f "$_scc/$id" ]; then awk -v p="$f" '{ print p ":" $0 }' "$_scc/$id"
    else shellcheck -s sh -f gcc "$f" 2>/dev/null || :; fi
  done
  rm -rf "$_scd"
}

rule_N1() {
rule "skill.dir-matches-name skill dirs are kebab-case and equal their name: field (standards/naming.md)"
for _h in $SKILL_HOMES; do
  [ -d "$_h" ] || continue
  for d in "$_h"/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    # letters spelled out: under en_NZ, macOS sh lets [a-z] match capitals (harbor#1149)
    case "$n" in
      *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) bad skill.dir-matches-name "skill dir not kebab-case: $n" ;;
    esac
    [ -f "$d/SKILL.md" ] || { bad skill.dir-matches-name "skill has no SKILL.md: $n"; continue; }
    v="$(grep -m1 '^name:' "$d/SKILL.md" 2>/dev/null | sed 's/^name:[[:space:]]*//')"
    [ "$v" = "$n" ] || bad skill.dir-matches-name "dir/name mismatch: $n has name: $v"
  done
done
}


# ── N3 · a NOT FOR handoff names a skill that exists (harbor#273, block since harbor#1010) ──
# Reads only the parenthesised names in a description NOT FOR clause: a wider match mangles ordinary words.
# Where nothing outside harbor can be listed (CI), an unresolved target is noted, not judged.
rule_N3() {
rule "skill.not-for-target-exists a NOT FOR handoff in a description names a skill that exists (harbor#273, #1010)"
_n3_known=""
for _h in $SKILL_HOMES; do
  [ -d "$_h" ] || continue
  for d in "$_h"/*/; do
    [ -d "$d" ] && _n3_known="$_n3_known $(basename "$d")"
  done
done
# A tracked slash command is invoked like a skill, so it is a handoff target too (harbor#1010: review-fanout -> harbor-merge).
for _c in "$ROOT"/commands/*.md; do [ -f "$_c" ] && _n3_known="$_n3_known $(basename "$_c" .md)"; done
# A NOT FOR target may live outside harbor (casefile, topology, claude-api): the workload packs the registry lists,
# the private layer's pack, and the operator's installed skills, which are only listed, never written (harbor#1010).
# Skills the Claude Code harness bundles are on no disk this rule can list; the set is short and named here (claude-api).
_n3_known="$_n3_known claude-api"
_n3_ext=0
_n3_rd="$(mktemp "${TMPDIR:-/tmp}/n3-roots.XXXXXX")" || _n3_rd=/dev/null
{ if [ -f "$ROOT/bin/scope-roots.sh" ]; then
    sh "$ROOT/bin/scope-roots.sh" --repos 2>/dev/null | awk -F'\t' '{ print $2 "/harbor-pack/skills" }'
    _n3_pv="$(sh "$ROOT/bin/scope-roots.sh" --private 2>/dev/null || :)"; [ -z "$_n3_pv" ] || printf '%s\n' "$_n3_pv/harbor-pack/skills"
  fi
  printf '%s\n' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills" "$HOME/.claude/skills"; } > "$_n3_rd" 2>/dev/null || :
while IFS= read -r _x; do
  [ -d "$_x" ] || continue
  _n3_ext=1
  for d in "$_x"/*/; do [ -d "$d" ] && _n3_known="$_n3_known $(basename "$d")"; done
done < "$_n3_rd"
rm -f "$_n3_rd"
_n3_open=0
# Only authored skills are judged as givers: a vendored skill keeps its upstream hand-offs (vendor/skills/PROVENANCE.md),
# but it is a known target above.
for _h in "$ROOT/skills"; do
  [ -d "$_h" ] || continue
  for d in "$_h"/*/; do
    [ -f "$d/SKILL.md" ] || continue
    _me="$(basename "$d")"
    _desc="$(awk 'NR==1 && $0 !~ /^---/ {exit} /^---[[:space:]]*$/ {n++; if (n>=2) exit; next} /^description:/ {print; exit}' "$d/SKILL.md")"
    case "$_desc" in *"NOT FOR"*) ;; *) continue ;; esac
    _tail="${_desc#*NOT FOR}"
    # Each parenthesised group in the NOT FOR clause, one per line.
    _refs="$(printf '%s\n' "$_tail" | tr '(' '\n' | sed -n 's/^\([^)]*\)).*/\1/p')"
    while IFS= read -r _ref; do
      _ref="${_ref#use }"
      _ref="$(printf '%s' "$_ref" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
      # A skill reference is one word, PascalCase or kebab. Anything with a space
      # is a description, not a name.
      case "$_ref" in
        ''|*[[:space:]]*|*,*) continue ;;
        *[!A-Za-z0-9-]*) continue ;;
      esac
      case " $_n3_known " in
        *" $_ref "*) continue ;;
      esac
      if [ "$_n3_ext" = 1 ]; then
        bad skill.not-for-target-exists "$_me hands off to \"$_ref\", which no skill in harbor, a registered pack or the installed skills provides" "$_me->$_ref"
      else
        _n3_open=$((_n3_open+1))   # nowhere outside harbor to look: not a verdict
      fi
    done <<N3EOF
$_refs
N3EOF
  done
done
[ "$_n3_open" -eq 0 ] || printf '  note: %s NOT FOR target(s) not in harbor were not judged: no pack checkout or installed skills dir on this host\n' "$_n3_open" >&2
}
# ── N2 · no NEW bespoke frontmatter keys ────────────────────────────────────
# version:/effort: are upstream legacy, recorded as known, so only new inventions are flagged.
rule_N2() {
rule "skill.frontmatter-keys frontmatter uses harness-defined keys only (known legacy allowed)"
# ALLOWED is defined in the shared section at the top (harbor#537) — another rule reads it.
_vmode skill.frontmatter-keys
for _h in $SKILL_HOMES; do
  [ -d "$_h" ] || continue
  for f in "$_h"/*/SKILL.md; do
    [ -f "$f" ] || continue
    awk '/^---$/{c++; next} c==1' "$f" 2>/dev/null \
      | grep -oE '^[A-Za-z_][A-Za-z0-9_-]*:' | tr -d ':' \
      | grep -vE "^($ALLOWED)$" \
      | while IFS= read -r k; do [ -n "$k" ] && _advp '  VIOLATION [skill.frontmatter-keys] bespoke frontmatter key "%s" in %s\n' "$k" "${f#$ROOT/}" >&2; done
  done
  c="$(for f in "$_h"/*/SKILL.md; do awk '/^---$/{c++; next} c==1' "$f" 2>/dev/null; done \
       | grep -oE '^[A-Za-z_][A-Za-z0-9_-]*:' | tr -d ':' | grep -vcE "^($ALLOWED)$")"
  [ "${c:-0}" -gt 0 ] && _vtally skill.frontmatter-keys 1
done
}

# ── N4 · every name passes the naming registry lint (warn, harbor#950) ──
# Only runs bin/lint-name.sh and relays; a lint that could not judge (missing, or exit above 1) is a VIOLATION.
# The red log carries the name.* ids, never N4, so each rule builds its own 4-week record.
rule_N4() {
rule "standard.names-conform every name passes bin/lint-name.sh against standards/naming/ (harbor#950)"
_n4="$ROOT/bin/lint-name.sh"
if [ ! -f "$_n4" ]; then _hard standard.names-conform "no bin/lint-name.sh in this tree, so no name was judged"; return 0; fi
_n4o="${TMPDIR:-/tmp}/n4.$$"; _n4rc=0; _n4red="${LINT_REDLOG:-}"
LINT_REDLOG="$_n4red" sh "$_n4" --root "$ROOT" > /dev/null 2> "$_n4o" || _n4rc=$?
if [ "$_n4rc" -gt 1 ]; then
  _hard standard.names-conform "bin/lint-name.sh exited $_n4rc and judged nothing: $(grep -m1 'FAIL:' "$_n4o" | sed 's/^ *FAIL: //')"
else
  _n4n=0; LINT_REDLOG=""   # the relay records findings, not reds: lint-name.sh already logged its ids
  while IFS= read -r _n4l; do
    case "$_n4l" in
      '  WARN: ['*) _n4n=$((_n4n + 1)); _n4s="${_n4l#*] }"; _n4s="${_n4s%% — *}"
                    _adv standard.names-conform "$_n4s"; _advp '  ADVISORY [standard.names-conform] %s\n' "${_n4l#  WARN: }" >&2 ;;
      '  FAIL: ['*) _n4s="${_n4l#*] }"; LINT_REDLOG="$_n4red"; _hard standard.names-conform "${_n4l#  FAIL: }" "${_n4s%% — *}"; LINT_REDLOG="" ;;
    esac
  done < "$_n4o"
  LINT_REDLOG="$_n4red"
  [ "$_n4n" -gt 0 ] || say "  $(tail -1 "$_n4o")"
fi
rm -f "$_n4o"
}

# ── standard.names-added · paths this branch adds pass bin/lint-name.sh (warn, harbor#968) ──
# Runs `lint-name.sh --added`; exit above 1 is a VIOLATION, a missing base is an advisory, never silence.
# The missing base is told apart by the `no base to compare against` FAIL line of lint-name.sh: keep the wording in step.
rule_standard_names_added() {
rule "standard.names-added every path the branch adds passes bin/lint-name.sh (harbor#968)"
_na="$ROOT/bin/lint-name.sh"
if [ ! -f "$_na" ]; then say "  skip: no bin/lint-name.sh in this tree, so no added path was judged"; return 0; fi
if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then say "  skip: not a git tree, so there is no branch to ask what it added"; return 0; fi
_nao="${TMPDIR:-/tmp}/na.$$"; _narc=0
sh "$_na" --root "$ROOT" --added > /dev/null 2> "$_nao" || _narc=$?
if [ "$_narc" -eq 3 ] && grep -q 'FAIL: no base to compare against' "$_nao"; then
  _nar="${LINT_REDLOG:-}"; LINT_REDLOG=""   # "could not look" is not the rule going red: its record stays honest
  _advn standard.names-added bin/lint-name.sh; _advp '  ADVISORY [standard.names-added] unchecked: no base to compare against (HARBOR_CI_BASE, else origin/main), so no added path was judged\n' >&2
  LINT_REDLOG="$_nar"
elif [ "$_narc" -gt 1 ]; then
  _hard standard.names-added "bin/lint-name.sh exited $_narc and judged nothing: $(grep -m1 'FAIL:' "$_nao" | sed 's/^ *FAIL: //')"
else
  _nan=0
  while IFS= read -r _nal; do
    case "$_nal" in
      '  WARN: ['*) _nan=$((_nan + 1)); _nas="${_nal#*] }"; _nas="${_nas%% — *}"
                    _adv standard.names-added "$_nas"; _advp '  ADVISORY [standard.names-added] %s\n' "${_nal#  WARN: }" >&2 ;;
      '  FAIL: ['*) _nas="${_nal#*] }"; _hard standard.names-added "${_nal#  FAIL: }" "${_nas%% — *}" ;;
    esac
  done < "$_nao"
  [ "$_nan" -gt 0 ] || say "  $(tail -1 "$_nao")"
fi
rm -f "$_nao"
}

# ── module.graph-conform · the reference graph passes bin/lint-module.sh (warn, harbor#996) ──
# Builds a temp graph (never a stale build/graph.tsv) and relays findings; rules and modes are lint-module.sh and
# controls.tsv. No python3 is an advisory, never silence; a tree with neither tool is skipped.
rule_module_graph_conform() {
rule "module.graph-conform the reference graph passes bin/lint-module.sh: system, family and layer edges (harbor#996)"
_mg="$ROOT/bin/lint-module.sh"; _mgg="$ROOT/bin/doc-graph-generate.sh"
if [ ! -f "$_mg" ] || [ ! -f "$_mgg" ]; then say "  skip: no bin/lint-module.sh and bin/doc-graph-generate.sh in this tree, so no graph was judged"; return 0; fi
_mgd="${TMPDIR:-/tmp}/mg.$$"; mkdir -p "$_mgd"; _mgrc=0
sh "$_mgg" --root "$ROOT" --out "$_mgd/graph.tsv" > /dev/null 2> "$_mgd/gen.err" || _mgrc=$?
if [ "$_mgrc" -eq 3 ]; then
  _advn module.graph-conform build/graph.tsv; _advp '  ADVISORY [module.graph-conform] unchecked: python3 is absent, so no module edge was judged (install python3)\n' >&2
elif [ "$_mgrc" -ne 0 ]; then
  _hard module.graph-conform "bin/doc-graph-generate.sh exited $_mgrc and built no graph: $(grep -m1 'FAIL:' "$_mgd/gen.err" | sed 's/^ *FAIL: //')"
else
  _mgred="${LINT_REDLOG:-}"; _mgrc=0
  LINT_REDLOG="$_mgred" sh "$_mg" --root "$ROOT" --graph "$_mgd/graph.tsv" > /dev/null 2> "$_mgd/out" || _mgrc=$?
  if [ "$_mgrc" -gt 1 ]; then
    _hard module.graph-conform "bin/lint-module.sh exited $_mgrc and judged nothing: $(grep -m1 'FAIL:' "$_mgd/out" | sed 's/^ *FAIL: //')"
  else
    _mgn=0; LINT_REDLOG=""   # the relay records findings, not reds: lint-module.sh already logged its ids
    while IFS= read -r _mgl; do
      case "$_mgl" in
        '  WARN: ['*) _mgn=$((_mgn + 1)); _mgs="${_mgl#*] }"; _mgs="${_mgs%% — *}"
                      _adv module.graph-conform "$_mgs"; _advp '  ADVISORY [module.graph-conform] %s\n' "${_mgl#  WARN: }" >&2 ;;
        '  FAIL: ['*) _mgs="${_mgl#*] }"; LINT_REDLOG="$_mgred"; _hard module.graph-conform "${_mgl#  FAIL: }" "${_mgs%% — *}"; LINT_REDLOG="" ;;
      esac
    done < "$_mgd/out"
    LINT_REDLOG="$_mgred"
    [ "$_mgn" -gt 0 ] || say "  $(tail -1 "$_mgd/out")"
  fi
fi
rm -rf "$_mgd"
}

# ── doc.refs-conform · the entry docs pass bin/doc-refs.sh (warn, harbor#996) ──
# Relays its findings; a citation it could not look at is counted NOT JUDGED. A tree without the tool is skipped.
rule_doc_refs_conform() {
rule "doc.refs-conform the entry docs pass bin/doc-refs.sh: cited paths resolve, docs are not left behind (harbor#996)"
_dr="$ROOT/bin/doc-refs.sh"
if [ ! -f "$_dr" ]; then say "  skip: no bin/doc-refs.sh in this tree, so no entry doc was judged"; return 0; fi
_drd="${TMPDIR:-/tmp}/dr.$$"; _drrc=0; _drred="${LINT_REDLOG:-}"
LINT_REDLOG="$_drred" sh "$_dr" --root "$ROOT" > /dev/null 2> "$_drd" || _drrc=$?
if [ "$_drrc" -gt 1 ]; then
  _hard doc.refs-conform "bin/doc-refs.sh exited $_drrc and judged nothing: $(grep -m1 'FAIL:' "$_drd" | sed 's/^ *FAIL: //')"
else
  _drn=0; LINT_REDLOG=""   # the relay records findings, not reds: doc-refs.sh already logged its ids
  while IFS= read -r _drl; do
    case "$_drl" in
      '  WARN: ['*) _drn=$((_drn + 1)); _drs="${_drl#*] }"; _drs="${_drs%% — *}"
                    _adv doc.refs-conform "$_drs"; _advp '  ADVISORY [doc.refs-conform] %s\n' "${_drl#  WARN: }" >&2 ;;
      '  FAIL: ['*) _drs="${_drl#*] }"; LINT_REDLOG="$_drred"; _hard doc.refs-conform "${_drl#  FAIL: }" "${_drs%% — *}"; LINT_REDLOG="" ;;
    esac
  done < "$_drd"
  LINT_REDLOG="$_drred"
  [ "$_drn" -gt 0 ] || say "  $(grep -m1 'no finding in' "$_drd" | sed -E 's/^ *(ok|note): //')"
fi
rm -f "$_drd"
}

# ── standard.shape-conform · every instance carries its kinds.tsv shapes (warn, harbor#996) ──
# Temp graph, then relays bin/standard-shape.sh. No python3 is an advisory; a tree with neither tool is skipped.
rule_standard_shape_conform() {
rule "standard.shape-conform every instance of a kind carries its kinds.tsv shapes, judged by bin/standard-shape.sh (harbor#996)"
_ss="$ROOT/bin/standard-shape.sh"; _ssg="$ROOT/bin/doc-graph-generate.sh"
if [ ! -f "$_ss" ] || [ ! -f "$_ssg" ]; then say "  skip: no bin/standard-shape.sh and bin/doc-graph-generate.sh in this tree, so no shape was judged"; return 0; fi
_ssd="${TMPDIR:-/tmp}/ss.$$"; mkdir -p "$_ssd"; _ssrc=0
sh "$_ssg" --root "$ROOT" --out "$_ssd/graph.tsv" > /dev/null 2> "$_ssd/gen.err" || _ssrc=$?
if [ "$_ssrc" -eq 3 ]; then
  _advn standard.shape-conform build/graph.tsv; _advp '  ADVISORY [standard.shape-conform] unchecked: python3 is absent, so no shape was judged (install python3)\n' >&2
elif [ "$_ssrc" -ne 0 ]; then
  _hard standard.shape-conform "bin/doc-graph-generate.sh exited $_ssrc and built no graph: $(grep -m1 'FAIL:' "$_ssd/gen.err" | sed 's/^ *FAIL: //')"
else
  _ssred="${LINT_REDLOG:-}"; _ssrc=0
  LINT_REDLOG="$_ssred" sh "$_ss" --root "$ROOT" --graph "$_ssd/graph.tsv" > /dev/null 2> "$_ssd/out" || _ssrc=$?
  if [ "$_ssrc" -gt 1 ]; then
    _hard standard.shape-conform "bin/standard-shape.sh exited $_ssrc and judged nothing: $(grep -m1 'FAIL:' "$_ssd/out" | sed 's/^ *FAIL: //')"
  else
    _ssn=0; LINT_REDLOG=""   # the relay records findings, not reds: standard-shape.sh already logged its id
    while IFS= read -r _ssl; do
      case "$_ssl" in
        '  WARN: ['*) _ssn=$((_ssn + 1)); _sss="${_ssl#*] }"; _sss="${_sss%% — *}"
                      _adv standard.shape-conform "$_sss"; _advp '  ADVISORY [standard.shape-conform] %s\n' "${_ssl#  WARN: }" >&2 ;;
        '  FAIL: ['*) _sss="${_ssl#*] }"; LINT_REDLOG="$_ssred"; _hard standard.shape-conform "${_ssl#  FAIL: }" "${_sss%% — *}"; LINT_REDLOG="" ;;
      esac
    done < "$_ssd/out"
    LINT_REDLOG="$_ssred"
    [ "$_ssn" -gt 0 ] || say "  $(grep -m1 'instances carry' "$_ssd/out" | sed -E 's/^ *(ok|note): //')"
  fi
fi
rm -rf "$_ssd"
}

# ── doc.shape-conform · docs carry one front matter shape, generated files one header (warn, harbor#1434, #1435) ──
# RUNS bin/doc-shape.sh and relays its findings as advisories, as standard.shape-conform does: the three rules
# (doc.kind-folder, doc.frontmatter-fields, doc.fresh-registered), their modes and ids are its and controls.tsv's.
rule_doc_shape_conform() {
rule "doc.shape-conform docs/**/*.md carry kind, owner and status, and a generated-by header equals its fresh-checks.tsv row, judged by bin/doc-shape.sh (harbor#1434, #1435)"
_dsh="$ROOT/bin/doc-shape.sh"
if [ ! -f "$_dsh" ]; then say "  skip: no bin/doc-shape.sh in this tree, so no doc was judged"; return 0; fi
_dso="${TMPDIR:-/tmp}/ds.$$"; _dsrc=0; _dsred="${LINT_REDLOG:-}"
sh "$_dsh" --root "$ROOT" > /dev/null 2> "$_dso" || _dsrc=$?
if [ "$_dsrc" -gt 1 ]; then
  _hard doc.shape-conform "bin/doc-shape.sh exited $_dsrc and judged nothing: $(grep -m1 'FAIL:' "$_dso" | sed 's/^ *FAIL: //')"
else
  _dsn=0; LINT_REDLOG=""   # the relay records findings, not reds: doc-shape.sh already logged its ids
  while IFS= read -r _dsl; do
    case "$_dsl" in
      '  WARN: ['*) _dsn=$((_dsn + 1)); _dss="${_dsl#*] }"; _dss="${_dss%% — *}"
                    _adv doc.shape-conform "$_dss"; _advp '  ADVISORY [doc.shape-conform] %s\n' "${_dsl#  WARN: }" >&2 ;;
      '  FAIL: ['*) _dss="${_dsl#*] }"; LINT_REDLOG="$_dsred"; _hard doc.shape-conform "${_dsl#  FAIL: }" "${_dss%% — *}"; LINT_REDLOG="" ;;
    esac
  done < "$_dso"
  LINT_REDLOG="$_dsred"
  [ "$_dsn" -gt 0 ] || say "  $(grep -m1 'carry the front matter shape' "$_dso" | sed -E 's/^ *(ok|note): //')"
fi
rm -f "$_dso"
}

# ── lint.comment-conform · the lines a branch adds pass bin/lint-comment.sh (warn, harbor#978) ──
# RUNS bin/lint-comment.sh and relays its findings as advisories, as N4 does (ids and modes are its and controls.tsv's).
# Exit 3, no base (a shallow clone), is an advisory, never silence or a failure; exit 2 or above 3 judged nothing.
rule_lint_comment_conform() {
rule "lint.comment-conform the lines a branch adds pass bin/lint-comment.sh: header line 2, comment runs (harbor#978)"
_lc="$ROOT/bin/lint-comment.sh"
if [ ! -f "$_lc" ]; then say "  skip: no bin/lint-comment.sh in this tree, so no added line was judged"; return 0; fi
_lco="${TMPDIR:-/tmp}/lc.$$"; _lcrc=0; _lcred="${LINT_REDLOG:-}"
LINT_REDLOG="$_lcred" sh "$_lc" --root "$ROOT" > /dev/null 2> "$_lco" || _lcrc=$?
if [ "$_lcrc" -eq 3 ]; then
  LINT_REDLOG=""   # "could not look" is not the rule going red
  _advn lint.comment-conform bin/lint-comment.sh; _advp '  ADVISORY [lint.comment-conform] unchecked: no base to compare against (HARBOR_CI_BASE, else origin/main), so no added line was judged\n' >&2
  LINT_REDLOG="$_lcred"
elif [ "$_lcrc" -gt 1 ]; then
  _hard lint.comment-conform "bin/lint-comment.sh exited $_lcrc and judged nothing: $(grep -m1 'FAIL:' "$_lco" | sed 's/^ *FAIL: //')"
else
  _lcn=0; _lcf=0; LINT_REDLOG=""   # the relay records findings, not reds: lint-comment.sh already logged its ids
  while IFS= read -r _lcl; do
    case "$_lcl" in
      '  WARN: ['*) _lcn=$((_lcn + 1)); _lcs="${_lcl#*] }"; _lcs="${_lcs%% — *}"
                    _adv lint.comment-conform "$_lcs"; _advp '  ADVISORY [lint.comment-conform] %s\n' "${_lcl#  WARN: }" >&2 ;;
      '  FAIL: ['*) _lcf=$((_lcf + 1)); _lcs="${_lcl#*] }"; LINT_REDLOG="$_lcred"; _hard lint.comment-conform "${_lcl#  FAIL: }" "${_lcs%% — *}"; LINT_REDLOG="" ;;
    esac
  done < "$_lco"
  LINT_REDLOG="$_lcred"
  # exit 1 with no [rule] FAIL line is the engine dying (a missing lib exits 1), not a finding: never a pass
  if [ "$_lcrc" -eq 1 ] && [ "$_lcf" -eq 0 ]; then _hard lint.comment-conform "bin/lint-comment.sh exited 1 with no finding and judged nothing: $(head -1 "$_lco")"; fi
  [ "$_lcn" -gt 0 ] || say "  $(grep -m1 'no added header' "$_lco" | sed -E 's/^ *(ok|note): //')"
fi
rm -f "$_lco"
}

# ── S1 · shell scripts: shebang, strict mode ────────────────────────────────
rule_S1() {
rule "posix.shebang-strict bin/*.sh use #!/usr/bin/env sh + strict mode (documented exceptions only)"
# EXEMPT by design: SOURCED libraries (library-*.sh, deploy-install-lib.sh, ci-runners-*-lib.sh, audit-stream-lib.sh),
# where `set -eu` would leak into every caller, and worklog-*.sh, contractually fail-open ("every path exits 0").
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  b="$(basename "$f")"
  head -1 "$f" | grep -q '^#!/usr/bin/env sh$' || bad posix.shebang-strict "wrong shebang: ${f#$ROOT/}"
  case "$b" in library-admission.sh|library-log.sh|deploy-install-lib.sh|library-fs.sh|library-gate.sh|library-hub.sh|library-git-safe.sh|library-board.sh|library-pack-version.sh|library-clipboard.sh|audit-stream-lib.sh|library-alert.sh|worklog-push.sh|ci-runners-fleet-lib.sh|ci-runners-provision-lib.sh|ci-runners-github-lib.sh|ci-runners-watch-lib.sh) continue ;; esac
  grep -qE '^set -(eu|u|euo)' "$f" || bad posix.shebang-strict "no strict mode: ${f#$ROOT/}"
done
# Extensionless executables are scripts too: a bin/*.sh glob left credentialed tools governed by nothing.
# A non-sh interpreter is allowed with a reason in the header (a zsh tool may need it for a leak-free token path).
for f in "$ROOT"/bin/*; do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  b="$(basename "$f")"
  case "$b" in *.sh|*.awk|*.md) continue ;; esac
  head -1 "$f" | grep -q '^#!' || continue          # data file, not a script
  if head -1 "$f" | grep -q '^#!/usr/bin/env sh$'; then
    grep -qE '^set -(eu|u|euo)' "$f" || bad posix.shebang-strict "no strict mode: ${f#$ROOT/}"
  else
    head -12 "$f" | grep -q 'INTERPRETER EXCEPTION:' \
      || bad posix.shebang-strict "non-sh shebang with no 'INTERPRETER EXCEPTION:' reason in the header: ${f#$ROOT/}"
  fi
done
}

# ── S2 · script filenames are kebab-case ────────────────────────────────────
rule_S2() {
rule "name.script-kebab-case bin/ filenames are kebab-case (standards/naming.md)"
for f in "$ROOT"/bin/*; do
  [ -f "$f" ] || continue
  b="$(basename "$f")"
  # letters spelled out: under en_NZ, macOS sh lets [a-z] match capitals (harbor#1149)
  case "${b%.*}" in
    *[!abcdefghijklmnopqrstuvwxyz0123456789-]*) bad name.script-kebab-case "not kebab-case: $b" ;;
  esac
done
}

# ── S3 · every script carries a ticket-traceable header ─────────────────────
rule_S3() {
rule "lint.script-ticket-header bin/ scripts name their ticket in the first 4 lines (B1/K1a/SEC-0/harbor#N)"
# Same extension blind spot as S1: a script is a script whether or not its name
# ends in .sh, and "which ticket asked for this" is the question a reader of an
# undocumented credentialed tool most needs answered.
for f in "$ROOT"/bin/*.sh "$ROOT"/bin/* $(_engines); do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in *.awk|*.md) continue ;; esac
  head -1 "$f" | grep -q '^#!' || continue
  head -4 "$f" | grep -qE '(harbor#[0-9]+|\b(B[1-6]|K1[ab]?|K2|G[12]|I1|J1|SEC-0|FLEET-0|SANDBOX|RECOVER|BOX-1|INSTALL|GOVERNANCE|CU-[1-9]|VIZ-1)\b)' \
    || bad lint.script-ticket-header "no ticket reference in header: ${f#$ROOT/}"
done
}

# ── S4 · every hand-invocable bin/ script answers --help (harbor#140) ───────
# Without a parser, --help does the work (some are mutators) or blocks on stdin, so the arm comes right after strict mode.
# Exempt: suites, harness hooks (no person types them; dead code on a guard hot path), sourced libraries,
# replay-worker. NOT exempt: installers and pinners, run by hand least often.
rule_S4() {
rule "lint.help-flag every hand-invocable bin/*.sh answers --help (harbor#140)"
_S4_HOOKS="admission-hook admission-observe context-resolve annotate-web prod-guard-ambient
worklog-push memory-harvest injection-rule eval-replay-worker admission-bash
admission-egress admission-self-edit admission-integrity admission-cloud admission-destroy library-admission
admission-deliverables admission-api-route admission-ask
admission-stop session-verdicts audit-triage failure-observe statusline ticket-note reply-shape reply-handover library-log deploy-install-lib library-fs library-alert library-hub library-git-safe library-board library-pack-version library-clipboard ci-runners-fleet-lib ci-runners-provision-lib ci-runners-github-lib ci-runners-watch-lib library-gate audit-stream-lib session-react-lib"
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (harbor#961) answers under its new name
  _s4b="$(basename "$f" .sh)"
  case "$_s4b" in *-test) continue ;; esac
  case " $(printf '%s' "$_S4_HOOKS" | tr '\n' ' ') " in *" $_s4b "*) continue ;; esac
  # A `case` PATTERN, not a mention. Comments are stripped first, trailing ` #…` too (harbor#579); `$#` survives.
  # This proves the arm exists, not that it answers: tests/lint/conventions/conventions.test.sh runs the flag.
  # An install-standard tool answers through il_parse: the call AND the source line must both be there.
  _s4c="$(sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' "$f")"
  if printf '%s\n' "$_s4c" | grep -qE '(^|[;&|[:space:]])il_parse[[:space:]]+"\$@"' \
     && printf '%s\n' "$_s4c" | grep -qE '(^|[;&|[:space:]])\.[[:space:]]+[^;]*deploy-install-lib\.sh'; then continue; fi
  printf '%s\n' "$_s4c" \
    | grep -qE '(^|[^a-zA-Z-])(-h\||-h\)|--help\)|--help\|)' \
    || bad lint.help-flag "answers no --help: ${f#"$ROOT"/}"
done
}

# ── S5 · the justfile names scripts that exist (harbor#140) ─────────────────
# A recipe naming a renamed script still prints in `just --list`. Not a completeness check: the justfile
# is what an operator types, not a second copy of bin/.
rule_S5() {
rule "lint.justfile-paths-resolve every bin/ path the justfile names resolves (harbor#140)"
_S5_JF="$ROOT/justfile"
if [ -f "$_S5_JF" ]; then
  # The parse is _justfile_bin_paths (shared with C8, harbor#474); S5 keeps only the verdict.
  _justfile_bin_paths > "${TMPDIR:-/tmp}/s5.$$"
  while IFS= read -r _s5p; do
    [ -n "$_s5p" ] || continue
    # `bin/{{ NAME }}-test.sh` is a parameterised recipe, not a path. It cannot
    # be resolved here and asserting on it would fail permanently, which is the
    # false positive that gets a rule deleted (§2.11).
    case "$_s5p" in *'{{'*|*'}}'*) continue ;; esac
    [ -e "$ROOT/$_s5p" ] || bad lint.justfile-paths-resolve "justfile names a path that does not exist: $_s5p"
  done < "${TMPDIR:-/tmp}/s5.$$"
  rm -f "${TMPDIR:-/tmp}/s5.$$"
fi
}

# ── S6 · a script that was executable stays executable (harbor#574) ───────
# The expectation is the base mode per file, not a list; only a file that still opens with `#!` counts.
# The base is the merge-base (not origin/main, which flags stale branches), diffed to the working tree.
rule_S6() {
rule "lint.exec-bit-kept a script that was executable on the base stays executable (harbor#574)"
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  _s6r=""
  for _s6c in origin/main main; do
    git -C "$ROOT" rev-parse --verify -q "$_s6c" >/dev/null 2>&1 && { _s6r="$_s6c"; break; }
  done
  _s6mb=""
  [ -z "$_s6r" ] || _s6mb="$(git -C "$ROOT" merge-base "$_s6r" HEAD 2>/dev/null || true)"
  if [ -n "$_s6mb" ]; then
    _s6out="${TMPDIR:-/tmp}/s6.$$"
    # Renames are followed (-M): with --no-renames a `git mv` that dropped the bit is a delete plus an add.
    # An unstaged plain `mv` is seen once committed.
    git -C "$ROOT" diff --raw -M "$_s6mb" -- 2>/dev/null \
      | awk -F'\t' '$1 ~ /^:100755 100644 / { print $NF }' > "$_s6out" || true
    while IFS= read -r _s6p; do
      [ -n "$_s6p" ] && [ -f "$ROOT/$_s6p" ] || continue
      case "$(head -n 1 "$ROOT/$_s6p" 2>/dev/null)" in '#!'*) ;; *) continue ;; esac
      bad lint.exec-bit-kept "lost its executable bit since the merge-base with $_s6r (100755 -> 100644): $_s6p" "$_s6p"
    done < "$_s6out"
    rm -f "$_s6out"
  else
    # NO BASE IS NOT A CLEAN RESULT: nothing was compared, so say so.
    _advn lint.exec-bit-kept no-base; _advp '  ADVISORY [lint.exec-bit-kept] no origin/main or main to compare against — NO file mode was inspected\n' >&2
  fi
fi
}

# ── lint.hidden-character · no character a reader cannot see in a tracked text file (harbor#484) ──
# C0 but TAB and LF, C1, soft hyphen, ALM, zero width, bidi controls, word joiner, BOM and Unicode tags, written as
# byte escapes, so this file exempts nothing of its own. A binary is what git calls binary AND a binary extension.
# U+200D is text only inside an emoji sequence: after U+FE0F or a four-byte emoji, before an emoji or a symbol.
rule_lint_hidden_character() {
rule "lint.hidden-character no tracked text file holds a zero-width, bidirectional-control, tag or other control character (harbor#484)"
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  _hc="${TMPDIR:-/tmp}/hidden.$$"; _hcx="$ROOT/contracts/hidden-character-exempt.tsv"
  [ -f "$_hcx" ] || _hcx=/dev/null
  _hcd="$ROOT/evals/hidden-character-exempt.txt"
  [ -f "$_hcd" ] || _hcd=/dev/null
  git -C "$ROOT" -c core.quotePath=false ls-files --eol 2>/dev/null \
    | awk -F'\t' '$1 ~ /(^| )[iw]\/-text/ && tolower($2) ~ /\.(gz|xz|bz2|zip|zst|db|sqlite|xlsx|docx|pptx|pdf|png|jpe?g|gif|webp|ico|woff2?|ttf|otf)$/ { print ":(exclude,literal)" $2 }' > "$_hc.skip"
  _hcifs="$IFS"; IFS="$_NL"; set -f
  # shellcheck disable=SC2046 # one pathspec per line
  set -- $(cat "$_hc.skip")
  set +f; IFS="$_hcifs"
  _hcrc=0
  ( : > "$_hc.raw" ) 2>/dev/null || _hcrc=temp
  [ "$_hcrc" = temp ] || LC_ALL=C git -C "$ROOT" -c core.quotePath=false grep --full-name --no-color -a -n -o -P \
    '[\x00-\x08\x0B-\x1F]|\xC2[\x80-\x9F\xAD]|\xD8\x9C|\xE2\x80[\x8B\x8C\x8E\x8F\xAA-\xAE]|(?<!\xEF\xB8\x8F)(?<!\xF0\x9F[\x80-\xBF][\x80-\xBF])\xE2\x80\x8D|\xE2\x80\x8D(?!\xF0\x9F|\xE2[\x98-\xAD])|\xE2\x81[\xA0\xA6-\xA9]|\xEF\xBB\xBF|\xF3\xA0[\x80\x81][\x80-\xBF]' \
    -- . "$@" > "$_hc.raw" 2>/dev/null || _hcrc=$?
  # 1 is no match; a git without PCRE exits 128, and that is not a clean tree, nor is a scan with no temp file or a failed awk.
  case "$_hcrc" in 0|1)
    # NUL reaches awk as TAB, which the pattern never matches.
    LC_ALL=C tr '\000' '\t' < "$_hc.raw" | LC_ALL=C awk -v dev="$_hcd" '
      BEGIN { for (i = 1; i < 256; i++) ord[sprintf("%c", i)] = i }
      FILENAME != "-" {
        if ($0 ~ /^[ \t]*(#|$)/) next
        split($0, c, "\t"); if (c[1] == "path") next
        list = (FILENAME == dev) ? "the dev-layer list" : "contracts/hidden-character-exempt.tsv"
        if (c[3] !~ /[^ \t]/) print "NOWHY\t" c[1] "\t" list "\t-"
        n = split(c[2], cp, " "); for (i = 1; i <= n; i++) allow[c[1] SUBSEP cp[i]] = list
        next
      }
      match($0, /:[0-9]+:[^:]*$/) {
        f = substr($0, 1, RSTART - 1); split(substr($0, RSTART + 1), p, ":"); m = p[2]
        len = length(m); v = (m == "\t") ? 0 : ord[substr(m, 1, 1)]
        if (len > 1) v = v % (len == 2 ? 32 : len == 3 ? 16 : 8)
        for (i = 2; i <= len; i++) v = v * 64 + ord[substr(m, i, 1)] % 64
        u = sprintf("U+%04X", v)
        if ((f SUBSEP u) in allow) { seen[f SUBSEP u] = 1; next }
        if (!((f, p[1], u) in done)) { done[f, p[1], u] = 1; print "HIT\t" f "\t" p[1] "\t" u }
      }
      END { for (k in allow) if (!(k in seen)) { split(k, q, SUBSEP); print "STALE\t" q[1] "\t" allow[k] "\t" q[2] } }
    ' "$_hcx" "$_hcd" - > "$_hc.hits" || _hcrc=awk
    while IFS='	' read -r _hck _hcp _hcn _hcc; do
      case "$_hck" in
        HIT)   bad lint.hidden-character "$_hcp:$_hcn $_hcc — remove it, or add a row with its reason to contracts/hidden-character-exempt.tsv" "$_hcp" ;;
        STALE) [ ! -f "$ROOT/$_hcp" ] || bad lint.hidden-character "$_hcn allows $_hcc in $_hcp, which holds none: drop it from the row" "$_hcp" ;;
        NOWHY) bad lint.hidden-character "$_hcn: the row for $_hcp has no reason" "$_hcp" ;;
      esac
    done < "$_hc.hits" ;;
  esac
  case "$_hcrc" in 0|1) ;; *) _hard lint.hidden-character "the scan did not run (git grep -P's exit, temp or awk: $_hcrc): no file was judged" ;; esac
  rm -f "$_hc.skip" "$_hc.raw" "$_hc.hits"
else
  _advn lint.hidden-character no-git; _advp '  ADVISORY [lint.hidden-character] not a git checkout — NO file was scanned\n'
fi
}

# ── F1 · the floor's kill-switch convention (docs/explanation/admission-baseline.md) ──────────────────────
rule_F1() {
rule "admission.kill-switch-first every wired decider's first live line is the HARBOR_ADMISSION_DISABLE check, or it is listed exempt with a reason (harbor#954)"
# THE SET IS bin/admission-decider-set.sh's, derived from the wiring floor-install writes (harbor#1003). It used to be
# `bin/guard-*.sh` + annotate-web.sh: 10 files that missed inject-hook.sh and prod-guard-ambient.sh, two
# wired deciders that read no switch. floor-test, floor-verify and B6's list are diffed against it.
_f1set="$ROOT/bin/admission-decider-set.sh"
[ -f "$_f1set" ] || { bad admission.kill-switch-first "bin/admission-decider-set.sh is missing, so the decider set cannot be derived"; return 0; }
_f1out="$(sh "$_f1set" --check 2>&1 || :)"
while IFS= read -r _l; do
  case "$_l" in *"FAIL: "*) bad admission.kill-switch-first "${_l#*FAIL: }" ;; esac
done <<F1EOF
$_f1out
F1EOF
for _s in $(sh "$_f1set" --switch); do
  f="$ROOT/bin/$_s"
  [ -f "$f" ] || { bad admission.kill-switch-first "wired decider is not in bin/: $_s"; continue; }
  line="$(grep -vE '^[[:space:]]*(#|$)' "$f" 2>/dev/null | grep -vE '^#!' | head -1)"
  case "$line" in
    *HARBOR_ADMISSION_DISABLE*) ;;
    *) bad admission.kill-switch-first "kill-switch is not the first live line: bin/$_s" ;;
  esac
done
# the second switch: a decider declared to record under shadow must reach floor_block or read the switch
for _s in $(sh "$_f1set" --records); do
  grep -qE 'floor_block|HARBOR_ADMISSION_SHADOW' "$ROOT/bin/$_s" 2>/dev/null \
    || bad admission.kill-switch-first "bin/$_s is declared to record under HARBOR_ADMISSION_SHADOW and reaches neither floor_block nor the switch"
done
}

# ── admission.wired-registered · every wired hook script is a control's engine (harbor#1272) ──
# A hook that runs in every session and has no controls.tsv row has no mode, owner or off switch a person can
# read, and the census never sees a guard that answers in JSON instead of floor_block. The set is F1's.
rule_admission_wired_registered() {
rule "admission.wired-registered every wired hook script (bin/admission-decider-set.sh) is the engine of a standards/naming/controls.tsv row (harbor#1272)"
_wrset="$ROOT/bin/admission-decider-set.sh"; _wrc="$ROOT/standards/naming/controls.tsv"
[ -f "$_wrset" ] && [ -f "$_wrc" ] || { _hard admission.wired-registered "bin/admission-decider-set.sh or standards/naming/controls.tsv is missing, so the wired set cannot be checked"; return 0; }
_wrl="$(sh "$_wrset" 2>/dev/null | cut -f1)"
[ -n "$_wrl" ] || { _hard admission.wired-registered "bin/admission-decider-set.sh listed no wired script, so nothing was checked"; return 0; }
for _s in $_wrl; do
  _wre="$(_payload_src "$_s")"; _wre="${_wre#"$ROOT"/}"  # a hook engine's row names its folder's file (D-88)
  awk -F'\t' -v e="$_wre" '/^#/ { next } $4 == e { f = 1; exit } END { exit !f }' "$_wrc" \
    || { _adv admission.wired-registered "$_wre"; _advp '  ADVISORY [admission.wired-registered] %s is wired as a hook and no standards/naming/controls.tsv row names it as its engine\n' "$_wre" >&2; }
done
}

# ── F5 · every floor_block call site carries a <rule>.<shape> id (harbor#41) ───
# Without one the block logs `unclassified` and cannot be counted.
rule_F5() {
rule "admission.block-id every floor_block passes a <rule>.<shape> id (harbor#41)"
_f5bad=0; _f5tot=0
# THE SCOPE IS EVERY GUARD (_admission_guards), not a hand list (harbor#588).
# Whole-line comments are dropped first, or prose naming floor_block counts as a call site.
for f in $(_admission_guards); do
  [ -f "$f" ] || continue
  # JOIN backslash continuations first, then test. Counting quotes line-by-line
  # was the first cut and it undercounted by exactly the 3 calls whose message
  # wraps — i.e. it passed the sites most likely to be edited carelessly.
  _j="$(sed '/^[[:space:]]*#/d' "$f" | awk '{ line=$0
               while (line ~ /\\$/) { sub(/\\$/,"",line); if ((getline nxt) <= 0) break; sub(/^[[:space:]]+/,"",nxt); line = line " " nxt }
               print line }')"
  _n="$(printf '%s\n' "$_j" | grep -cE '(^|[^a-z_])floor_block[[:space:]]' || true)"
  _g="$(printf '%s\n' "$_j" | grep -E '(^|[^a-z_])floor_block[[:space:]]' \
        | grep -cE '"[[:space:]]+[a-z0-9-]+\.[a-z]+[[:space:]]*;?[[:space:]]*\}?[[:space:]]*$' || true)"
  _f5tot=$((_f5tot + _n)); _f5bad=$((_f5bad + _n - _g))
done
[ "$_f5bad" -eq 0 ] || bad admission.block-id "$_f5bad of $_f5tot floor_block call site(s) carry no rule id"
}

# ── F16 · a refusal prints its narrowest remedy, not the kill-switch (harbor#482) ──
# The blanket hatch is the true remedy only in admission-integrity.sh (refuses the SESSION) and admission-hook.sh
# (fail-closed, no per-call remedy). Scope is derived: every guard plus what admission-install.sh GUARDS installs.
rule_F16() {
rule "admission.kill-switch-remedy no floor guard prints the kill-switch as its remedy, except where it is the true one (harbor#482)"
_f16g="$(sed -n "s/^GUARDS='\(.*\)'\$/\1/p" "$ROOT/bin/admission-install.sh" 2>/dev/null | head -1)"
[ -n "$_f16g" ] || { bad admission.kill-switch-remedy "bin/admission-install.sh has no GUARDS='…' line, so the floor's file set could not be derived"; return 0; }
_f16seen=" "
for f in $(_admission_guards) $(for _f16b in $_f16g; do printf '%s ' "$ROOT/bin/$_f16b"; done); do
  [ -f "$f" ] || continue
  _f16b="${f##*/}"
  case "$_f16seen" in *" $_f16b "*) continue ;; esac
  _f16seen="$_f16seen$_f16b "
  case "$_f16b" in admission-integrity.sh|admission-hook.sh) continue ;; esac
  _f16n="$(grep -vE '^[[:space:]]*#' "$f" 2>/dev/null | grep -cE '(HARBOR_ADMISSION_DISABLE)=1' || true)"
  [ "${_f16n:-0}" -eq 0 ] || bad admission.kill-switch-remedy "bin/$_f16b prints the kill-switch as a remedy on $_f16n code line(s); print the narrowest true one (a \`!\` command for one call)"
done
}

# ── G1 · large files carry their reason, and new ones stay small ───────────
# The permission to be large is argued in the file header, so it cannot spread by imitation (docs/explanation/modularity.md).
# 300 lines sits between p75 and p90 of bin/*.sh. ADVISORY: a promoted smell gets routed around.
rule_G1() {
rule "lint.long-file-reason files over 300 lines name their exemption reason in the header"
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  _tot="$(wc -l < "$f" | tr -d ' ')"
  # NON-COMMENT LINES: counting every line penalised the WHY header this rule asks for,
  # and made "delete the comments" the easiest fix.
  _n="$(grep -cvE '^[[:space:]]*(#|$)' "$f" 2>/dev/null || echo 0)"
  [ "$_n" -gt 300 ] || continue
  # The reason must be in the header: every leading comment or blank line, not a fixed window (harbor#578).
  # One kill-switch line in the first three lines belongs to the preamble, because F1 puts it there.
  if awk 'NR <= 3 && /HARBOR_ADMISSION_DISABLE/ { next }
          /^[[:space:]]*(#|$)/ { print; next } { exit }' "$f" \
       | grep -qiE 'deliberately (one file|monolithic)|single file by design|docs/explanation/modularity'; then
    :
  else
    # ADVISORY, not `bad` (docs/explanation/modularity.md): a file crossing the line is a note for the
    # next planning session, not a mid-task split.
    _adv lint.long-file-reason "${f#$ROOT/}"; _advp "  ADVISORY [lint.long-file-reason] %s is %s lines of code (%s total) and its header does not say why (docs/explanation/modularity.md)\n" "${f#$ROOT/}" "$_n" "$_tot"
  fi
done
}

# ── F4 · a test must never point a guard at the operator LIVE config (DE-13) ──
# A guard invoked without CLAUDE_CONFIG_DIR resolves to $HOME/.claude.
rule_F4() {
rule "test.config-dir-isolated no test spawns a guard without CLAUDE_CONFIG_DIR (its verdict would depend on the operator's live config)"
# Hermeticity: without CLAUDE_CONFIG_DIR a guard judges its surface rules against the real ~/.claude (harbor#343, #348).
# The suite list and spawn targets are derived (bin/*-test.sh, guards that exist, variables assigned a guard path),
# and comment lines are dropped, which also stops a trailing backslash in one widening the exemption.
_f4_names=""
for _g in $(_admission_guards) "$ROOT"/bin/guard-*.sh; do   # the guards, and their old names while the shims live (harbor#961 W6)
  [ -f "$_g" ] || continue
  _f4_names="$_f4_names $(basename "$_g")"
done
for _g in admission-hook.sh admission-observe.sh annotate-web.sh context-resolve.sh; do
  [ -f "$ROOT/bin/$_g" ] && _f4_names="$_f4_names $_g"
done
# One alternation, built from the names above. Dots escaped so `admission-bash.sh`
# cannot match `guard-bashXsh`.
_f4_alt=""
for _n in $_f4_names; do
  _e="$(printf '%s' "$_n" | sed 's/\./\\./g')"
  if [ -z "$_f4_alt" ]; then _f4_alt="$_e"; else _f4_alt="$_f4_alt|$_e"; fi
done
if [ -n "$_f4_alt" ]; then
  for f in "$ROOT"/bin/*-test.sh; do
    [ -f "$f" ] || continue
    # Comment lines are DROPPED, not printed — see defect 3.
    _j="$(awk '{ line=$0; n=NR
                 if (line ~ /^[[:space:]]*#/) { next }
                 while (line ~ /\\$/) { sub(/\\$/,"",line); if ((getline nxt) <= 0) break; sub(/^[[:space:]]+/,"",nxt); line = line " " nxt }
                 print n ":" line }' "$f")"
    # (a) the literal form — a guard filename on the spawn line. This half always
    #     worked; a planted literal escape fires against it today.
    _bad="$(printf '%s\n' "$_j" \
            | grep -E '(^|[^[:alnum:]_.-])sh[[:space:]]+"\$' \
            | grep -E "($_f4_alt)" \
            | grep -v 'CLAUDE_CONFIG_DIR' | cut -d: -f1 | tr '\n' ' ')"
    # (b) the variable form — collect NAMEs assigned one of OUR guard paths, then
    #     match `sh "$NAME"`. Two greps rather than one dynamic alternation, so a
    #     name containing a regex metacharacter cannot alter the pattern.
    _vars="$(printf '%s\n' "$_j" \
             | grep -E "^[0-9]+:[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=.*($_f4_alt)" \
             | sed -n 's/^[0-9]*:[[:space:]]*\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u)"
    for _v in $_vars; do
      _vb="$(printf '%s\n' "$_j" \
             | grep -E "(^|[^[:alnum:]_.-])sh[[:space:]]+\"\\\$$_v\"" \
             | grep -v 'CLAUDE_CONFIG_DIR' | cut -d: -f1 | tr '\n' ' ')"
      [ -z "$_vb" ] || _bad="$_bad$_vb"
    done
    [ -z "$_bad" ] || bad test.config-dir-isolated "${f#$ROOT/}: guard spawned with no CLAUDE_CONFIG_DIR — surface rules resolve against the live config — at line(s) $_bad"
  done
fi
}

# ── F2 · no mid-pattern ^ inside an alternation (BSD grep ignores it) ───────
# This silently disabled live rules while they passed under GNU grep by hand.
rule_F2() {
rule "posix.grep-alternation no mid-pattern (^| alternation — BSD grep never matches that branch"
# ANY TOKEN BEFORE THE GROUP, NOT ONLY `.*` (harbor#588): a caret after a consumed character never matches.
# Mid-pattern means the char before `(` is not quote, blank, `/`, `|` or `(`; a run of `(` is skipped over.
# Comment lines are dropped first. Not handled: `a(b|(^|c))`, which needs a parser.
for f in $(_admission_guards) "$ROOT"/bin/admission-hook.sh "$ROOT"/bin/floor-*.sh; do
  [ -f "$f" ] || continue
  sed '/^[[:space:]]*#/d' "$f" 2>/dev/null | grep -qE "[^'\"[:space:]/|(]\\(+\\^\\|" \
    && bad posix.grep-alternation "mid-pattern caret: ${f#$ROOT/}"
done
}

# ── F11 · `stat -f` is a DIALECT, and its failing branch is NOT silent ──────
rule_F11() {
rule "posix.stat-fallback no stat -f/-c fallback captured in one expression (GNU prints, then fails)"
# `stat -f` means "format" to BSD and "file system" to GNU, which PRINTS then fails, so `a || b` in one capture holds both.
# The discriminator is an assignment between the calls: two separate captures are correct.
# reference-check.test.sh is exempt by path (it holds the broken idiom as a fixture, harbor#226); do not widen to a glob.
_F11P="${TMPDIR:-/tmp}/.helm-f11.$$"
cat > "$_F11P" <<'F11AWK'
{
  if ($0 ~ /^[[:space:]]*#/) next
  i = index($0, "stat -f"); if (i == 0) next
  rest = substr($0, i + 7)
  j = index(rest, "stat -c"); if (j == 0) next
  if (index(substr(rest, 1, j - 1), "=\"$(") > 0) next
  print FILENAME ":" FNR
}
F11AWK
_f11=''
# tests/*/*.sh: a suite moved out of bin/ stays scanned, so the exemption stays one file (harbor#667).
for f in "$ROOT"/bin/*.sh "$ROOT"/hooks/* "$ROOT"/hooks/*/*.sh "$ROOT"/worklog/* "$ROOT"/skills/*/bin/*.sh "$ROOT"/tests/*/*.sh "$ROOT"/tests/*/*/*.sh; do
  [ -f "$f" ] || continue
  case "${f#"$ROOT"/}" in tests/drift/reference-check/reference-check.test.sh) continue ;; esac
  _f11hit="$(awk -f "$_F11P" "$f" 2>/dev/null || true)"
  [ -z "$_f11hit" ] || _f11="$_f11 ${_f11hit#$ROOT/}"
done
rm -f "$_F11P"
# THE PROBE MUST NOT BECOME THE FINDING (harbor#226): the message names one spelling only,
# or the rule reports its own text.
[ -z "$_f11" ] || bad posix.stat-fallback "a BSD-first stat fallback captured in one expression — on GNU the first spelling PRINTS filesystem fields and THEN fails, so the captured value is garbage plus the answer. Call bin/library-fs.sh (fs_mtime, fs_size, fs_mode, fs_uid), or validate the output and never the exit code, at:$_f11"
}

# ── F12 · no POSIX-compatibility violations under `sh` (shellcheck SC3xxx) ──
rule_F12() {
rule "posix.shellcheck every script is POSIX under sh — no shellcheck SC3xxx (a box without shellcheck gets a note)"
# WHY ONLY SC3xxx: at defaults the tool mostly reports house style, and a rule nobody can keep green gets switched off.
# SC3xxx is exactly "not POSIX sh", which dash boxes cannot parse; it complements F11 and started at zero.
# ADVISORY and loud when the tool is absent: a rule that passes for want of its instrument is worse than none.
if command -v shellcheck >/dev/null 2>&1; then
  _shellcheck_raw
  _F12RAW="$_SC_RAW"
  _F12="$(printf '%s\n' "$_F12RAW" | grep -E 'SC3[0-9]{3}' || true)"
  # A PARSE ABORT IS A SKIPPED FILE, AND SKIPPED READS AS CLEAN: SC1072/SC1073 mean the tool gave up
  # partway, so the SC3xxx grep is empty for every line after.
  _F12A="$(printf '%s\n' "$_F12RAW" | grep -E 'SC(1072|1073)' || true)"
  if [ -n "$_F12A" ]; then
    while IFS= read -r _l; do
      [ -n "$_l" ] || continue
      bad posix.shellcheck "shellcheck ABORTED here, so every check after this line was SKIPPED and F12 cannot speak for the rest of the file (a comment beginning with the tool's name is read as a directive): ${_l#"$ROOT"/}"
    done <<F12AEOF
$_F12A
F12AEOF
  fi
  # HEREDOC, NOT A PIPE: `printf | while read` puts the loop in a subshell, where every `bad` increment is lost
  # and the linter exits 0 while printing violations.
  if [ -n "$_F12" ]; then
    while IFS= read -r _l; do
      [ -n "$_l" ] || continue
      bad posix.shellcheck "not POSIX under sh: ${_l#"$ROOT"/}"
    done <<F12EOF
$_F12
F12EOF
  fi
  # SC3013 LEFT THE TOOL IN 0.11, SO ITS CLASS IS READ HERE (harbor#811). POSIX.1-2024
  # adopted test's -nt/-ot/-ef and 0.11 stopped reporting them; an older runner still
  # does, so F12 was green on the Mac and red on ubuntu-latest for the same line.
  _sc_scope
  _F12T="$(awk '/^[ \t]*#/ { next }
    /(^|[^A-Za-z0-9_-])(\[|test)[ \t][^];|&]*[ \t]-(nt|ot|ef)([ \t]|$)/ { print FILENAME ":" FNR }' $_sc_files 2>/dev/null || true)"
  if [ -n "$_F12T" ]; then
    while IFS= read -r _l; do
      [ -n "$_l" ] || continue
      bad posix.shellcheck "not POSIX under sh: test's mtime/identity operator (pre-2024 POSIX; use find -newer): ${_l#"$ROOT"/}"
    done <<F12TEOF
$_F12T
F12TEOF
  fi
else
  _advn posix.shellcheck shellcheck-absent; _advp '  ADVISORY [posix.shellcheck] shellcheck is not installed — this rule verified NOTHING.\n' >&2
  printf '           brew install shellcheck (or apt install shellcheck) to arm it.\n' >&2
fi
}

# ── F13 · an apostrophe inside a single-quoted program (harbor#299) ─────────
# An EVEN number of apostrophes re-balances the quoting: `sh -n` passes and the program silently gets other text.
# SC1011 has a real parser, so this reuses the F12 run through _shellcheck_raw (harbor#537), not a variable F12 set.
# The `rule "…"` line stays at column 0: status-generate.sh counts `^rule "` (harbor#117).
rule_F13() {
rule "posix.awk-apostrophe no apostrophe inside a single-quoted awk/jq program — it closes the quote (harbor#299)"
if command -v shellcheck >/dev/null 2>&1; then
  _shellcheck_raw
  _F13="$(printf '%s\n' "$_SC_RAW" | grep -E 'SC1011' || true)"
  if [ -n "$_F13" ]; then
    while IFS= read -r _l; do
      [ -n "$_l" ] || continue
      bad posix.awk-apostrophe "an apostrophe closes the single-quoted program here — the shell parses what follows as shell, and with an EVEN number of them every other gate stays green while the program is silently wrong: ${_l#"$ROOT"/}"
    done <<F13EOF
$_F13
F13EOF
  fi
else
  # It rides F12's run, so it verified nothing either, and says so rather than let a
  # silent skip read as green — the X1 defect found earlier the same day.
  _advn posix.awk-apostrophe shellcheck-absent; _advp '  ADVISORY [posix.awk-apostrophe] shellcheck is not installed — this rule verified NOTHING.\n' >&2
fi
}

# ── F10 · the settings.json baseline projection is ONE shape ────────────────
rule_F10() {
rule "deploy.baseline-projection every writer and reader of .sec0-baseline uses the SAME jq projection (harbor#221)"
# harbor#221: the jq projection B6 watches is copied into writers and reader. If they differ, B6 reports drift
# at every SessionStart and gets ignored, so the copies are compared as strings.
_f10n=0; _f10ref=""
for f in "$ROOT"/bin/deploy-harden.sh "$ROOT"/bin/admission-deny.sh "$ROOT"/bin/admission-integrity.sh; do
  [ -f "$f" ] || continue
  # Only the FULL baseline projection, which is the one keyed on `perms:`. The
  # narrower `{deny, locks}` teeth projection is a different question with a
  # different sidecar file and is deliberately not folded in here.
  while IFS= read -r _f10p; do
    _f10n=$((_f10n + 1))
    if [ -z "$_f10ref" ]; then _f10ref="$_f10p"
    elif [ "$_f10p" != "$_f10ref" ]; then
      bad deploy.baseline-projection "baseline projection differs from the first copy: ${f#$ROOT/}"
    fi
  done <<EOF
$(sed -n "s/.*\(-S '{perms:[^']*}'\).*/\1/p" "$f")
EOF
done
[ "$_f10n" -ge 3 ] || bad deploy.baseline-projection "expected the baseline projection in all three of deploy-harden.sh, admission-deny.sh and admission-integrity.sh; found $_f10n copy/copies"
}

# ── F3 · guards pin the interpreter they match with ────────────────────────
rule_F3() {
rule "admission.grep-wrapper guards use \$FLOOR_GREP, never a bare grep, for rule matching"
# A file that SOURCES guard-lib uses $FLOOR_GREP: a bare grep resolves to whatever is first in PATH,
# which can decide whether a gate blocks.
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  # TEST HARNESSES ARE EXEMPT: a test using $FLOOR_GREP would inherit the misconfiguration of its guard and
  # agree with it by construction.
  case "$(basename "$f")" in lint-conventions.sh|*-test.sh) continue ;; esac
  # SOURCES it, not merely mentions it. deploy-doctor.sh READS library-admission.sh to report
  # which grep the floor pins; admission-install.sh names it in a copy list. Neither
  # has $FLOOR_GREP in scope, so flagging them was the rule mis-scoping itself.
  grep -qE '^[[:space:]]*\.[[:space:]]+"[^"]*library-admission\.sh"' "$f" 2>/dev/null || continue
  grep -nE '(^|[|(;&[:space:]])grep[[:space:]]' "$f" 2>/dev/null | grep -vE '^[0-9]+: *#' | grep -q . \
    && bad admission.grep-wrapper "bare grep in a guard-lib consumer (use \$FLOOR_GREP): ${f#$ROOT/}"
done
}

# ── D1 · the config dir is resolved, never hardcoded ───────────────────────
# Two halves of RECOVER once disagreed about which dir they meant.
rule_D1() {
rule "deploy.config-dir scripts resolve \${CLAUDE_CONFIG_DIR:-\$HOME/.claude}, never a bare \$HOME/.claude"
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  # guard-selfedit deliberately protects the LIVE dir as well as the active one.
  # The suites that compare the sandbox against live left bin/ for tests/ (harbor#727).
  case "$(basename "$f")" in admission-self-edit.sh|lint-conventions.sh) continue ;; esac
  # A word boundary after .claude, or .claude-sandbox matches. `LIVE=`/`LIVE_DIR=` is the legitimate way to
  # NAME the live dir in order to refuse it.
  grep -nE '(\$\{HOME\}|\$HOME)/\.claude([^-a-zA-Z0-9]|$)' "$f" 2>/dev/null \
    | grep -v 'CLAUDE_CONFIG_DIR' | grep -v ':-' | grep -vE '^[0-9]+: *#' \
    | grep -vE '^[0-9]+:[[:space:]]*(LIVE|LIVE_DIR)=' | grep -q . \
    && bad deploy.config-dir "hardcoded live config dir: ${f#$ROOT/}"
done
}

# ── D2 · settings.json mutators gate the live dir ──────────────────────────
rule_D2() {
rule "deploy.live-flag every settings.json mutator requires an explicit --live for the live dir"
# `APPLY=1` was the only trigger, so pin-instructions.sh — which uses a MODE
# variable — was never checked, and it defaults its target to the LIVE dir. That
# is the file pass 10 walked through four different ways. Any script that writes
# a pin or a settings file counts, however it spells its apply flag.
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  # status-generate.sh has an --apply arm but writes docs/generated/status.md IN THE REPO — it never
  # touches a config dir, so a --live gate would be meaningless ceremony. The
  # rule is about scripts that can rewrite the LIVE config.
  # scope-marker-backfill.sh (H3) writes ONE line into OTHER repositories' descriptors
  # and never a config surface — it REFUSES any target that resolves inside the
  # config dir, so a --live gate would name a directory it is forbidden to
  # reach. The refusal is the control, not this exemption, and floor-test's H3
  # block fires the script at a config-dir target to keep that true.
  # worktree.sh (CI-4) is the THIRD exemption of the same shape, and three is the
  # finding. This rule triggers on `--apply)` / `APPLY=1` — an APPLY FLAG — and
  # then demands a control that only makes sense for a config-dir writer. It
  # removes git worktrees and never reads or writes a config surface at all, so a
  # `--live` gate would name a directory it has no business touching. Its
  # equivalent control is stronger and is asserted in tests/worktree/worktree/worktree.test.sh: `gc`
  # is a dry run unless `--apply`, and dirty / session-held / main-worktree are
  # refusals no flag overrides.
  #
  # doc-index-generate.sh (harbor#173) is the FOURTH exemption and is status-generate.sh's exact
  # shape: an --apply arm that writes a GENERATED FILE IN THE REPO (docs/index.html)
  # and never reads or writes a config surface. Four of these now, which is no
  # longer a run of special cases — it is the trigger being wrong. Recorded on
  # harbor#144, which already argues for keying this rule on the write.
  #
  # THE REAL FIX IS TO TRIGGER ON THE WRITE, NOT THE FLAG — key D2 on a script
  # that names a config dir or settings.json, so a new mutator is caught even if
  # it spells its apply flag some fourth way, and a non-mutator is never asked
  # for ceremony. That is a change to a floor-adjacent rule and does not belong
  # in the commit that tripped over it; filed rather than done here.
  # proposal.sh (harbor#44 follow-through) is the FIFTH of this exact shape: an
  # --apply arm that writes inside the REPO (proposals/ and, at apply, the tree
  # via `git apply`) and never reads or writes a config surface. It has its own
  # stronger controls, asserted in tests/proposal/proposal/proposal.test.sh: a dry run unless
  # --apply, a refusal on any refuted review, a refusal on a patch whose bytes
  # changed since review, and an unoverridable refusal on a patch touching the
  # packet machinery. Five exemptions is the same finding harbor#144 already
  # carries — the trigger is the flag when it should be the write.
  # A SUITE IS NOT A MUTATOR, as a class. `proposal-test.sh` was exempted here by
  # NAME, which is the sixth exemption of the flag-trigger's own shape: a suite
  # matches `--apply)` because it EXERCISES a mutator's apply arm, and then gets
  # asked for a gate protecting a dir it never writes. Keying on the class instead
  # of the name means the next suite that tests an --apply arm does not have to be
  # added here. A suite's control is its own assertions, and its config dir is a
  # sandbox by construction (library-admission.sh: a writer that cannot mkdir cannot
  # pollute what it cannot find).
  #
  # standard-issue-label.sh (harbor#512) is the SIXTH named exemption of one shape, and
  # six is past the point where the list is the finding. Its --apply arm writes
  # LABELS TO THE GITHUB TRACKER through `gh issue edit` — not a config dir, not a
  # settings file, nothing on this disk — so a --live gate would name a directory it
  # is not reaching. Its controls are stronger than a flag and are asserted in
  # tests/standard/issue-label/issue-label.test.sh: every label is checked against
  # contracts/issue-taxonomy.tsv and one outside it is refused, the refusal writes
  # NOTHING (asserted against an edit log, not inferred), --apply with no labels is
  # refused, and --suggest never applies what it prints.
  #
  # Six exemptions with one shape is harbor#144's argument finished: the trigger is
  # the flag when it should be the write. Recorded there rather than fixed here,
  # because keying D2 on a config-surface write is a change to a floor-adjacent rule
  # and does not belong in the commit that tripped over it.
  #
  # standard-label-sync.sh (harbor#1427) is the same shape, the seventh: --apply writes labels to GitHub through gh,
  # a dry run is the default, and tests/standard/label-sync/label-sync.test.sh asserts against a call log that the dry run writes nothing.
  case "$(basename "$f")" in
    *-test.sh) continue ;;
    status-generate.sh|doc-index-generate.sh|scope-marker-backfill.sh|worktree.sh|proposal.sh) continue ;;
    standard-frozen-generate.sh) continue ;;  # --apply writes standards/naming/frozen.tsv in the repo, never the live box (harbor#1276)
    standard-issue-label.sh) continue ;;
    standard-label-sync.sh) continue ;;  # --apply writes GitHub labels through gh, never a config dir (harbor#1427)
    # lint-findings.sh (harbor#590) writes GitHub issues and never a config dir; its --apply is gated
    # on the checkout being origin/main instead, asserted in tests/lint/findings/findings.test.sh. The
    # seventh of harbor#144's shape: the trigger is the flag when it should be the write.
    lint-findings.sh) continue ;;
    # ci-runners.sh (harbor#1060) writes docker containers and GitHub runner variables, never a config dir;
    # its gate is a dry run unless --apply, asserted in tests/ci/runners/runners.test.sh (the same finding, harbor#144).
    ci-runners.sh) continue ;;
    # ci-runners-watch-lib.sh is `tick`, sourced by ci-runners.sh and run only through it: the same gate, the same suite.
    ci-runners-watch-lib.sh) continue ;;
    # ci-runs-on.sh (harbor#1060) rewrites the workflow files of a checkout it is handed, never a config dir;
    # dry run unless --apply, asserted in tests/ci/runs-on/runs-on.test.sh (harbor#144's shape again).
    ci-runs-on.sh) continue ;;
    # access-browser-hosts-add.sh (harbor#900) writes one repo file, contracts/browser-agent-hosts.txt,
    # and never a config dir; the live box reads the deployed copy, so deploy.sh is its gate.
    access-browser-hosts-add.sh) continue ;;
    # bq-logs.sh (harbor#1278) writes harbor's logs warehouse as the loader account, and locally only its own cursor
    # under ~/.local/state, never a config dir; dry run unless --apply, asserted in tests/bq/logs/push.test.sh (harbor#144's shape).
    bq-logs.sh) continue ;;
  esac
  grep -qE 'APPLY=1|MODE="--apply"|\-\-apply\)' "$f" 2>/dev/null || continue
  # ON THE INSTALL STANDARD, the gate is install-lib's il_target and D7 holds the file to it; its
  # `"$(il_cmd --apply)"` hints match the trigger above and are not a second parser.
  _d2il="$(grep -v '^[[:space:]]*#' "$f" 2>/dev/null)"
  if printf '%s\n' "$_d2il" | grep -qE '(^|[;&|[:space:]])\.[[:space:]]+[^;]*deploy-install-lib\.sh' \
     && printf '%s\n' "$_d2il" | grep -qE '(^|[;&|[:space:]])il_target([;&|[:space:]]|$)'; then continue; fi
  # COMMENTS STRIPPED FIRST (harbor#212). This was a bare grep over the whole file,
  # so a mutator with no gate whatsoever passed if it merely MENTIONED the phrase in
  # prose — and the phrase appears in prose all over this tree, including in this
  # rule's own rationale. The house idiom is an executable refusal
  # (`echo "<tool>: refusing … without an explicit --live" >&2`), so the check has
  # to see code. Stripping comments is the narrowest thing that restores the
  # discrimination without guessing at the message's exact wording.
  _d2code="$(grep -v '^[[:space:]]*#' "$f" 2>/dev/null)"
  printf '%s\n' "$_d2code" | grep -q 'explicit --live' \
    || bad deploy.live-flag "mutator without a --live gate: ${f#$ROOT/}"
  # …and the gate must compare RESOLVED paths. A plain string compare is
  # defeated by a trailing slash, which pass 11 used to strip every hook from a
  # live config with no --live (P11-01). pin-instructions.sh had the right shape
  # and its own comment claimed the other four matched it; they did not, and
  # this rule was a string-presence check that could never notice.
  printf '%s\n' "$_d2code" | grep -q 'explicit --live' || continue
  # THIS CHECK READS $_d2code TOO (harbor#212, second half). The comment strip
  # was applied to the presence check above and not to this one, so the SAME
  # spoof survived one line lower: a mutator whose gate is real but compares raw
  # strings passes if `pwd -P` appears anywhere in its prose — and the phrase is
  # in this file's own rationale three lines up. No shipped mutator relies on it
  # today (all fourteen have the idiom in code), so this is latent, not a live
  # finding; it is fixed because "the rule reads code" was never true of half
  # the rule. The third check below needs no strip: its `^\s*if` anchor cannot
  # match a commented line, which is asserted rather than assumed in lint-test.
  # `$(path_phys ` is the same idiom through library-log.sh's shared copy (harbor#1860).
  printf '%s\n' "$_d2code" | grep -qE 'cd -P|pwd -P|\$\(path_phys ' \
    || bad deploy.live-flag "--live gate compares strings, not resolved paths: ${f#$ROOT/}"
  # …and it must read INTENT, not an argument's INDEX (harbor#52). All four gates
  # tested `${1:-}` while their own arg loops accepted --live anywhere, so
  # `<dir> --live --apply` was refused: explicit intent, correct dir, blocked.
  # That is a false positive on the one gate the operator has to pass, and
  # CONSTITUTION §2.11 calls that a defect — a gate that blocks ordinary work is
  # a gate that gets deleted. The previous two checks in this rule could not see
  # it: the gate existed and did compare resolved paths.
  grep -nE '^\s*if .*_phys .*(&&|\]).*\$\{?1' "$f" \
    | grep -q '\-\-live' \
    && bad deploy.live-flag "--live gate reads \$1 instead of a flag set by the arg loop: ${f#$ROOT/}"
done
}

# ── D6 · a printed command is one its own gate accepts (harbor#142) ─────────
# Violation: a full --apply invocation of a live-gated mutator, printed or executed, with neither --live nor a computed target.
# A `$DIR` target passes with a --live sibling or a `_phys` compare within TWO lines; 3 accepted the defect it targets.
rule_D6() {
rule "deploy.printed-command-valid every command a mutator PRINTS is one its own gate would accept"
_D6_MUT='admission-install|admission-remove|admission-deny|floor-install|floor-uninstall|floor-deny|sec0-harden|pin-instructions|runtime-install|prod-guard-install|restore'
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  # The suites EXECUTE these tools and quote them in assertion labels; neither is
  # a hint to an operator. Their own coverage of the printed hints is floor-test's
  # WIRE-2 section, which runs the tools and reads what they actually print.
  case "$(basename "$f")" in *-test.sh) continue ;; esac
  # A script whose target can never be live (a _phys compare against $LIVE, no --live escape) needs no
  # --live spelling: test-sandbox-make.sh is the case.
  if ! grep -q -- '--live)' "$f" && grep -qE '_phys[^#]*"\$LIVE' "$f"; then continue; fi
  # Candidate lines: an echo/printf naming a gated mutator AND --apply. Read from a file, not a pipe:
  # bad() in a pipeline subshell is lost and the script exits 0.
  _d6t="${TMPDIR:-/tmp}/lint-d6.$$"
  grep -nE '('"$_D6_MUT"')\.sh[^#]*--apply' "$f" \
    | grep -vE '^[0-9]+:[[:space:]]*#' > "$_d6t" 2>/dev/null || true
  [ -s "$_d6t" ] || { rm -f "$_d6t"; continue; }
  while IFS=: read -r _ln _txt; do
    case "$_txt" in
      *--live*|*_target_spelling*|*'$_hint'*|*'$_vt'*|*'$_pin_tgt'*) continue ;;
      # install-lib's spelling of the run's own target (the install standard): --live or --dir '<t>',
      # printed (il_spell, il_cmd) or executed (il_run).
      *il_spell*|*il_cmd*|*il_run\ *) continue ;;
      # A usage line teaches the flag NAMES, not a target — `<dir>|--live` is the
      # whole point of it, and it carries no path to get wrong.
      *usage:*) continue ;;
    esac
    _lo=$((_ln - 2)); [ "$_lo" -lt 1 ] && _lo=1
    if sed -n "${_lo},$((_ln + 2))p" "$f" \
         | grep -qE '('"$_D6_MUT"')\.sh[^#]*--live|--live[^#]*--apply|_phys[^#]*LIVE_DIR'; then
      continue
    fi
    bad deploy.printed-command-valid "printed command its own gate refuses (no --live, no computed target): ${f#$ROOT/}:$_ln"
  done < "$_d6t"
  rm -f "$_d6t"
done
}

# ── D7 · one interface, parsed once (the install standard, harbor#765) ────────
# A second parser is how `<sandbox> --live --apply` wrote live and how a typo became a target.
rule_D7() {
rule "deploy.target-from-lib every installer takes its target from deploy-install-lib.sh: il_parse, il_target, no second parser, no env target"
# floor-deny, floor-verify and renew-check name a config dir too (harbor#800): the same one parser.
for f in "$ROOT"/bin/*-install.sh "$ROOT"/bin/admission-remove.sh "$ROOT"/bin/deploy-restore.sh \
         "$ROOT"/bin/pin-instructions.sh "$ROOT"/bin/deploy-harden.sh \
         "$ROOT"/bin/admission-deny.sh "$ROOT"/bin/admission-verify.sh "$ROOT"/bin/drift-renew-check.sh; do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  # harbor#961 W3 gave two non-installers an -install name: the collector's setup and the drift check of installs
  # member-install.sh targets the managed root for a named member, never a config dir (harbor#1278).
  case "${f##*/}" in audit-collector-install.sh|drift-install.sh|member-install.sh) continue ;; esac
  _d7="${f#"$ROOT"/}"
  _d7c="$(sed -e '/^[[:space:]]*#/d' -e 's/[[:space:]]#.*$//' "$f")"
  if ! printf '%s\n' "$_d7c" | grep -qE '(^|[;&|[:space:]])\.[[:space:]]+[^;]*deploy-install-lib\.sh'; then
    bad deploy.target-from-lib "$_d7 does not source bin/deploy-install-lib.sh"; continue
  fi
  printf '%s\n' "$_d7c" | grep -qE '(^|[;&|[:space:]])il_parse[[:space:]]+"\$@"' \
    || bad deploy.target-from-lib "$_d7 never calls il_parse \"\$@\""
  printf '%s\n' "$_d7c" | grep -qE '(^|[;&|[:space:]])il_target([;&|[:space:]]|$)' \
    || bad deploy.target-from-lib "$_d7 never calls il_target"
  # A case arm, at a line's start or after `in`: never `"$(il_cmd --apply)"`, which is a hint.
  printf '%s\n' "$_d7c" \
    | grep -qE '(^[[:space:]]*|[[:space:]]in[[:space:]]+)\(?([^)]*\|)?(--apply|--live|--dir|--accept-loss)(\|[^)]*)?\)' \
    && bad deploy.target-from-lib "$_d7 parses a standard flag itself — il_parse owns --apply, --live, --dir and --accept-loss"
  printf '%s\n' "$_d7c" | grep -qE '\$\{CLAUDE_CONFIG_DIR:-' \
    && bad deploy.target-from-lib "$_d7 reads CLAUDE_CONFIG_DIR as a default target — it never picks the target"
done
}

# ── D3 · exit-code polarity ────────────────────────────────────────────────
# `exit 2` belongs only in floor_block(): open-coded in a PostToolUse or SessionStart hook it is a silent no-op.
# ── D4 · no deny entry the harness never consults ──────────────────────────
# Path rules are checked against `Edit(path)` and `Read(path)` only; `Write(path)` is accepted and ignored.
# A bare tool name (`"Write"`) IS consulted, so the pattern requires a `(`.
rule_D4() {
rule "deploy.deny-consulted no writer emits a deny entry the harness never consults (Write/NotebookEdit/MultiEdit/Glob path rules)"
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  # The mode that REMOVES these has to name them to match them. Skip comments;
  # scan code only. floor-test, which builds fixtures from them, left bin/ (harbor#727).
  case "$(basename "$f")" in admission-deny.sh|admission-remove.sh) continue ;; esac
  grep -v '^[[:space:]]*#' "$f" 2>/dev/null \
    | grep -qE '"(Write|NotebookEdit|MultiEdit|Glob)\([^"]+\)"' \
    && bad deploy.deny-consulted "deny entry for a tool whose path rules are never consulted — use Edit(path)/Read(path): ${f#$ROOT/}" \
    || true
done
}

# ── D5 · a Read deny does not cover every writer (harbor#88) ────────────────
# A Read deny blocks Edit but not Write or NotebookEdit, so Read-without-Edit is a writable secret.
# One direction only: Edit-without-Read is a posture (the pins are meant to be readable).
rule_D5() {
rule "deploy.deny-read-edit-pair every path a writer denies for Read also has an Edit twin (Read does not cover Write/NotebookEdit)"
_d5src="$ROOT/bin/admission-deny.sh $ROOT/bin/deploy-harden.sh"
# Comments are stripped first: both files QUOTE deny entries while explaining
# them, and a rule that reads its own documentation as data is the substring
# defect DE-22 records.
_d5body="$(grep -vh '^[[:space:]]*#' $_d5src 2>/dev/null || true)"
_d5reads="$(printf '%s\n' "$_d5body" | grep -oE '"Read\([^"]+\)"' | sed 's/^"Read(//; s/)"$//' | sort -u)"
_d5edits="$(printf '%s\n' "$_d5body" | grep -oE '"Edit\([^"]+\)"' | sed 's/^"Edit(//; s/)"$//' | sort -u)"
# A `while read` loop, never `for p in $list`: these paths are globs, and an
# unquoted expansion PATHNAME-EXPANDS them against the linter's own cwd — the
# same zsh/sh word-splitting trap this repo has already been bitten by.
_d5miss="$(printf '%s\n' "$_d5reads" | while IFS= read -r _p; do
    [ -n "$_p" ] || continue
    printf '%s\n' "$_d5edits" | grep -qxF -- "$_p" || printf '%s\n' "$_p"
  done)"
if [ -n "$_d5miss" ]; then
  _vmode deploy.deny-read-edit-pair
  printf '%s\n' "$_d5miss" | while IFS= read -r _p; do
    [ -n "$_p" ] || continue
    _advp '  VIOLATION [deploy.deny-read-edit-pair] Read-denied but WRITABLE by Write/NotebookEdit — add "Edit(%s)": bin/admission-deny.sh\n' "$_p" >&2
  done
  _vtally deploy.deny-read-edit-pair "$(printf '%s\n' "$_d5miss" | grep -c . || true)"
fi
}

# ── TS1 · the TypeScript tool tree stays zero-setup and writes nothing (harbor#6) ──
# No install step (imports are allowlisted) and the index is never persisted (contracts/memory-format.md).
# harbor#737: a tools/<x>/ with package.json AND bun.lock may import what it names; the write ban is unchanged.
rule_TS1() {
rule "lint.typescript-tool-shape tools/*.ts are kebab-case + ticketed, import nothing off-disk, and write nothing (harbor#6)"
for f in "$ROOT"/tools/*/*.ts; do
  [ -f "$f" ] || continue
  # letters spelled out: under en_NZ, macOS sh lets [a-z] match capitals (harbor#1149)
  case "$(basename "$f")" in
    *[!abcdefghijklmnopqrstuvwxyz0123456789.-]*) bad lint.typescript-tool-shape "tools/ filename not kebab-case: ${f#$ROOT/}" ;;
  esac
  head -4 "$f" | grep -qE 'harbor#[0-9]+|B[0-9]+|K1a|SEC-0' \
    || bad lint.typescript-tool-shape "no ticket reference in the first 4 lines: ${f#$ROOT/}"
  # Captured into a variable, NOT piped into `while ... bad`: `bad` increments
  # FAIL, and a pipeline runs its right-hand side in a SUBSHELL, so the counter
  # increment is discarded and the rule prints a violation while exiting 0.
  _ts_all="$(grep -nE '^[[:space:]]*(import|export)[^;]*[[:space:]]from[[:space:]]*['"'"'"]' "$f" 2>/dev/null || true)"
  _ts_dir="$(dirname "$f")"
  _ts_deps=""
  if [ -f "$_ts_dir/package.json" ] && [ -f "$_ts_dir/bun.lock" ] && command -v jq >/dev/null 2>&1; then
    _ts_deps="$(jq -r '(.dependencies // {}) + (.devDependencies // {}) | keys[]' "$_ts_dir/package.json" 2>/dev/null || :)"
  fi
  # Judged on the specifier only: the FIRST quoted string, which must follow `from`, so a comment later on the line decides nothing.
  _ts_imp=""
  _ts_nl='
'
  while IFS= read -r _ts_l; do
    [ -n "$_ts_l" ] || continue
    _ts_spec="$(printf '%s' "$_ts_l" | sed -n "s/^[^\"']*[[:space:]]from[[:space:]]*[\"']\([^\"']*\)[\"'].*/\1/p")"
    case "$_ts_spec" in ./*|../*|bun:*|node:*|bun) continue ;; esac
    case "$_ts_spec" in @*/*) _ts_pkg="$(printf '%s' "$_ts_spec" | cut -d/ -f1-2)" ;; *) _ts_pkg="${_ts_spec%%/*}" ;; esac
    [ -n "$_ts_spec" ] && [ -n "$_ts_deps" ] && printf '%s\n' "$_ts_deps" | grep -Fxq -- "$_ts_pkg" && continue
    _ts_imp="$_ts_imp$_ts_l$_ts_nl"
  done <<TSIMP
$_ts_all
TSIMP
  [ -z "$_ts_imp" ] || bad lint.typescript-tool-shape "off-disk import (would need npm) in ${f#$ROOT/}: $(printf '%s' "$_ts_imp" | head -1 | cut -c1-80)"
  # process.stdout/stderr.write is output, not a filesystem write, and is excluded.
  _ts_wr="$(grep -nE '(writeFileSync|appendFileSync|mkdirSync|createWriteStream|Bun\.write|\.write\(|rmSync|unlinkSync)' "$f" 2>/dev/null \
            | grep -vE '^[0-9]+:[[:space:]]*(\*|//)' \
            | grep -vE 'process\.(stdout|stderr)\.write' || true)"
  [ -z "$_ts_wr" ] || bad lint.typescript-tool-shape "filesystem write in ${f#$ROOT/} — the derived index is in-memory by contract: $(printf '%s' "$_ts_wr" | head -1 | cut -c1-80)"
done
}

# ── CLI1 · the harbor verb surface matches its contract (harbor#42) ─────────
# bin/harbor embeds its own table so recovery need not parse markdown; the equality check here keeps that copy honest.
rule_CLI1() {
rule "lint.cli-contract harbor's verbs, its contract, and bin/ agree (contracts/cli.md)"
_cli="$ROOT/contracts/cli.md"
_disp="$ROOT/bin/harbor"
if [ -f "$_cli" ] && [ -f "$_disp" ]; then
  # (1) + (2): the dispatcher's verb<TAB>script pairs vs the contract's table rows.
  _d_pairs="$(awk '/^VERBS="/{f=1;next} /^"$/{f=0} f && NF' "$_disp" \
              | awk -F'\t' 'NF>=2 {print $1"="$2}' | sort)"
  # A script may carry fixed words after it (`deploy.sh --only floor`, harbor#800): the pair keeps them.
  _c_pairs="$(grep -E '^\| `harbor [a-z-]+` \| `[a-z0-9.-]+\.sh( [a-z0-9-]+)*` \|' "$_cli" \
              | sed -E 's/^\| `harbor ([a-z-]+)` \| `([a-z0-9.-]+\.sh( [a-z0-9-]+)*)` \|.*/\1=\2/' | sort)"
  if [ "$_d_pairs" != "$_c_pairs" ]; then
    bad lint.cli-contract "bin/harbor's verb table and contracts/cli.md disagree:"
    printf '%s\n' "$_d_pairs" > "${TMPDIR:-/tmp}/cli-d.$$"
    printf '%s\n' "$_c_pairs" > "${TMPDIR:-/tmp}/cli-c.$$"
    diff "${TMPDIR:-/tmp}/cli-d.$$" "${TMPDIR:-/tmp}/cli-c.$$" | sed 's/^/      /' >&2 || true
    rm -f "${TMPDIR:-/tmp}/cli-d.$$" "${TMPDIR:-/tmp}/cli-c.$$"
  fi
  # NOT `printf | while read … bad`: the pipeline subshell drops the FAIL increment (PR #62).
  # A here-doc, not `for _pair in $_d_pairs`: a pair holds a space once a verb carries fixed words.
  _cli_missing=""
  while IFS= read -r _pair; do
    _v="${_pair%%=*}"
    _s="${_pair#*=}"; _s="${_s%% *}"
    [ -n "${_s:-}" ] || continue
    [ -f "$ROOT/bin/$_s" ] || _cli_missing="$_cli_missing $_v=$_s"
  done <<CLIEOF
$_d_pairs
CLIEOF
  for _m in $_cli_missing; do
    bad lint.cli-contract "verb '${_m%%=*}' dispatches to bin/${_m#*=}, which does not exist"
  done
  # (2b) THE `--json` COLUMN: bin/harbor refuses --json where it says `no`, so the column is behaviour and
  # must equal the contract too.
  _d_json="$(awk '/^VERBS="/{f=1;next} /^"$/{f=0} f && NF' "$_disp" \
             | awk -F'\t' 'NF>=3 {print $1"="$3}' | sort)"
  _c_json="$(grep -E '^\| `harbor [a-z-]+` \| `[a-z0-9.-]+\.sh( [a-z0-9-]+)*` \|' "$_cli" \
             | sed -E 's/^\| `harbor ([a-z-]+)` \| `[a-z0-9.-]+\.sh( [a-z0-9-]+)*` \| *([a-z]+) *\|.*/\1=\3/' | sort)"
  if [ "$_d_json" != "$_c_json" ]; then
    bad lint.cli-contract "bin/harbor and contracts/cli.md disagree about which verbs take --json:"
    printf '%s\n' "$_d_json" > "${TMPDIR:-/tmp}/cli-dj.$$"
    printf '%s\n' "$_c_json" > "${TMPDIR:-/tmp}/cli-cj.$$"
    diff "${TMPDIR:-/tmp}/cli-dj.$$" "${TMPDIR:-/tmp}/cli-cj.$$" | sed 's/^/      /' >&2 || true
    rm -f "${TMPDIR:-/tmp}/cli-dj.$$" "${TMPDIR:-/tmp}/cli-cj.$$"
  fi
  # AND THE COLUMN MUST PARSE AT ALL: two empty sides compare equal, so the count is asserted too.
  _n_json="$(printf '%s\n' "$_d_json" | grep -c '=' || true)"
  [ "${_n_json:-0}" -ge 10 ] \
    || bad lint.cli-contract "could only parse ${_n_json:-0} --json column value(s) out of bin/harbor's VERBS table — the row format changed and the comparison above verified NOTHING"

  # (3) every bin/*.sh is classified — a verb, or internal WITH A REASON. A script
  # that is in neither table is an orphan nobody decided about, which is how a
  # front door quietly stops being the front door.
  for f in "$ROOT"/bin/*.sh $(_engines); do
    [ -f "$f" ] || continue
    b="$(basename "$f")"
    grep -qF "\`$b\`" "$_cli" || bad lint.cli-contract "${f#"$ROOT"/} appears in no contracts/cli.md table — verb or internal?"
  done
fi
}

rule_D3() {
rule "admission.exit-codes exit 2 appears only in floor_block(); every hook ends with exit 0"
# HOOK scripts only: exit 2 is the usage code for a CLI. A hook whose filename escapes this glob has a
# fail-open contract nothing checks.
for f in $(_admission_guards) "$ROOT"/bin/annotate-web.sh "$ROOT"/hooks/memory-harvest/memory-harvest.sh; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in library-admission.sh) continue ;; esac
  grep -nE '(^|[[:space:];&|])exit 2([[:space:]]|$)' "$f" 2>/dev/null | grep -vE '^[0-9]+: *#' | grep -q . \
    && bad admission.exit-codes "hook open-codes 'exit 2' instead of floor_block(): ${f#$ROOT/}"
done
for f in $(_admission_guards) "$ROOT"/bin/annotate-web.sh "$ROOT"/hooks/worklog-push/worklog-push.sh "$ROOT"/hooks/memory-harvest/memory-harvest.sh; do
  [ -f "$f" ] || continue
  case "$(basename "$f")" in library-admission.sh) continue ;; esac
  [ "$(tail -1 "$f")" = "exit 0" ] || bad admission.exit-codes "hook does not end with 'exit 0': ${f#$ROOT/}"
done
}

# ── P1 · ported corpora carry provenance ───────────────────────────────────
rule_P1() {
rule "admission.upstream-sha-cited guards that port upstream corpora cite the pinned SHA (A2 provenance)"
for f in "$ROOT"/bin/admission-bash.sh "$ROOT"/bin/admission-egress.sh "$ROOT"/bin/admission-self-edit.sh "$ROOT"/bin/annotate-web.sh; do
  [ -f "$f" ] || continue
  grep -q 'a4e8e74' "$f" || bad admission.upstream-sha-cited "no upstream SHA cited: ${f#$ROOT/}"
done
}

# ── V1 · vendored-copy freshness ────────────────────────────────────────────
# A MANIFEST check, not a content diff against upstream (CI has no pinned clone): set and provenance agree.
rule_V1() {
rule "skill.vendor-provenance every vendored skill is listed in vendor/skills/PROVENANCE.md (and vice versa)"
# PROV is defined in the shared section at the top (harbor#537) — another rule reads it.
if [ -f "$PROV" ]; then
  for d in "$ROOT"/vendor/skills/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    # A TABLE ROW, NOT A SUBSTRING (harbor#447): prose in PROVENANCE names skills, so a bare grep
    # passed with their rows deleted.
    grep '^|' "$PROV" 2>/dev/null \
      | grep -qiE "(^|[^a-z0-9-])$n([^a-z0-9-]|$)" \
      || bad skill.vendor-provenance "vendored skill has no vendor/skills/PROVENANCE.md table ROW: $n (a prose mention is not a listing)"
  done
  # ── THE REVERSE WALK — a row whose directory is gone (harbor#7) ───────────
  # Anchored to per-skill table rows with a lowercase kebab first field, so prose naming
  # skills never taken is not judged.
  sed -n 's/^|[[:space:]]*\([a-z][a-z0-9-]*\)[[:space:]]*|.*|.*|.*/\1/p' "$PROV" \
  | sort -u > "${TMPDIR:-/tmp}/v1-rows.$$"
  while IFS= read -r _row; do
    [ -n "$_row" ] || continue
    [ -d "$ROOT/vendor/skills/$_row" ] && continue
    bad skill.vendor-provenance "vendor/skills/PROVENANCE.md has a row for '$_row' but vendor/skills/$_row is gone — delete the row in the same commit as the directory"
  done < "${TMPDIR:-/tmp}/v1-rows.$$"
  rm -f "${TMPDIR:-/tmp}/v1-rows.$$"
elif _export_tree vendor/skills/; then
  printf '  (skipped: vendor/skills/ is dev-layer and this tree carries none of it, so there is no vendored copy to need provenance)\n'
else
  bad skill.vendor-provenance "vendor/skills/PROVENANCE.md missing — vendored copies have no provenance"
fi
}

rule_V2() {
rule "admission.upstream-sha-pinned vendor/skills/PROVENANCE.md pins an upstream SHA, and the guards cite the same one"
if [ -f "$PROV" ]; then
  psha="$(grep -oE '\b[0-9a-f]{7,40}\b' "$PROV" | head -1)"
  [ -n "$psha" ] || bad admission.upstream-sha-pinned "vendor/skills/PROVENANCE.md declares no upstream SHA"
  if [ -n "$psha" ]; then
    short="$(printf '%s' "$psha" | cut -c1-7)"
    for f in "$ROOT"/bin/admission-bash.sh "$ROOT"/bin/admission-egress.sh; do
      [ -f "$f" ] || continue
      grep -q "$short" "$f" || bad admission.upstream-sha-pinned "guard cites a different upstream SHA than vendor/skills/PROVENANCE.md ($short): ${f#$ROOT/}"
    done
  fi
fi
}

# ── C1 · every contract declares its status and owner ──────────────────────
rule_C1() {
rule "doc.contract-index contracts/*.md are listed in contracts/README.md"
if [ -d "$ROOT/contracts" ]; then
  for f in "$ROOT"/contracts/*.md; do
    b="$(basename "$f")"
    [ "$b" = "README.md" ] && continue
    [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is not a contract (harbor#961)
    grep -q "$b" "$ROOT/contracts/README.md" || bad doc.contract-index "contract not indexed in README: $b"
  done
fi
}

# ── M1 · ONE marker implementation, never a private re-walk ────────────────
# contracts/marker.md is one spec: a hook that walks for `.agents` itself can be silenced by a planted
# zero-byte file. Use floor_in_repo.
rule_M1() {
rule "scope.marker-walk-once the marker walk lives ONLY in floor_in_repo (contracts/marker.md)"
for f in "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (harbor#961) is the file it links to, judged under that name
  b="$(basename "$f")"
  # guard-lib DEFINES it; the linter names it to forbid it. marker-test left bin/ (harbor#727).
  case "$b" in library-admission.sh|lint-conventions.sh) continue ;; esac
  # COMMENT LINES ARE NOT CODE: comments quoting the old predicate would trip the rule.
  grep -nE '\[[[:space:]]+-[edfL][[:space:]]+"?\$[a-zA-Z_]+/\.agents' "$f" 2>/dev/null \
    | grep -qvE '^[0-9]+:[[:space:]]*#' \
    && bad scope.marker-walk-once "private marker walk (call floor_in_repo instead): ${f#$ROOT/}"
done
}

# ── M2 · every governed-repo stand-down is declared, and the five never yield (harbor#581) ──
# Each floor_in_repo / floor_repo_wires / floor_engine_stand_down call in bin/ has a row in contracts/marker.md and back;
# one per file and function, or a second call inherits the first tier. Whether a tier is TRUE is judgement.
rule_M2() {
rule "scope.stand-down-declared every governed-repo stand-down in bin/ and the hook engines is declared in contracts/marker.md, and a constitutional one names its ticket (harbor#581)"
_m2_doc="$ROOT/contracts/marker.md"
if [ ! -f "$_m2_doc" ]; then
  bad scope.stand-down-declared "contracts/marker.md is missing — no stand-down can be checked"; return 0
fi
_m2_rows="${TMPDIR:-/tmp}/harbor-m2-rows.$$"; _m2_code="${TMPDIR:-/tmp}/harbor-m2-code.$$"
# The table, one row per line: file|fn|tier|ticket. `|` and not a tab, because a
# tab is IFS whitespace and an empty cell would collapse into its neighbour.
awk '/^## What stands down inside a governed repo/ { s = 1; next }
     s && /^## / { s = 0 }
     s && /^\| `(bin|hooks)\// { print }' "$_m2_doc" \
  | awk -F'|' '{ for (i = 2; i <= 6; i++) { gsub(/^[ \t]+|[ \t]+$/, "", $i); gsub(/`/, "", $i) }
                 print $2 "|" $3 "|" $4 "|" $6 }' > "$_m2_rows"
[ -s "$_m2_rows" ] \
  || bad scope.stand-down-declared "contracts/marker.md has no rows under \"What stands down inside a governed repo\""
# The shell scripts among the files given: a `.sh` name, or a first line that is
# a sh-family shebang. One awk reads only line 1 of each file. Regular files only: mawk stops at the first
# directory operand (bin/harbor-app), so every later script went unread and two live rows read stale (harbor#1149).
_m2_shells() {
  for _m2_a in "$@"; do shift; [ ! -f "$_m2_a" ] || set -- "$@" "$_m2_a"; done
  [ "$#" -gt 0 ] || return 0
  awk 'FNR == 1 { if (FILENAME ~ /\.sh$/ || $0 ~ /^#!.*[\/ ](ba|z|da|k)?sh([ \t]|$)/) print FILENAME; nextfile }' "$@" 2>/dev/null
}
# The code: file|fn for every call on a line that is not a comment.
: > "$_m2_code"
_m2_list="${TMPDIR:-/tmp}/harbor-m2-list.$$"
_m2_eng="$(_engines)"  # the hook engines are scanned as bin/ is (D-88, harbor#1272)
_m2_nl='
'
_m2_shells "$ROOT"/bin/* $_m2_eng > "$_m2_list"
while IFS= read -r f; do
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  b="$(basename "$f")"
  # guard-lib DEFINES them; the linter names them to check them; a suite drives them.
  case "$b" in library-admission.sh|lint-conventions.sh|*-test.sh) continue ;; esac
  for _m2_fn in floor_in_repo floor_repo_wires floor_engine_stand_down; do
    _m2_n="$(grep -E "(^|[^A-Za-z0-9_])${_m2_fn}([^A-Za-z0-9_]|\$)" "$f" 2>/dev/null \
      | grep -cvE '^[[:space:]]*#' || :)"
    [ "${_m2_n:-0}" -gt 0 ] || continue
    printf '%s|%s\n' "${f#"$ROOT"/}" "$_m2_fn" >> "$_m2_code"
    [ "$_m2_n" -eq 1 ] \
      || bad scope.stand-down-declared "${f#"$ROOT"/} calls $_m2_fn $_m2_n times — a row covers one stand-down, so a second call would inherit the first one's tier; keep one call per file and function"
  done
done < "$_m2_list"
while IFS='|' read -r _m2_f _m2_fn; do
  awk -F'|' -v f="$_m2_f" -v fn="$_m2_fn" '$1 == f && $2 == fn { hit = 1 } END { exit !hit }' "$_m2_rows" \
    || bad scope.stand-down-declared "$_m2_f stands down via $_m2_fn inside a governed repo, and contracts/marker.md does not declare it — add a row with its tier"
done < "$_m2_code"
while IFS='|' read -r _m2_f _m2_fn _m2_tier _m2_tk; do
  case "$_m2_tier" in
    project|engine|report) ;;
    constitutional)
      printf '%s' "$_m2_tk" | grep -qE 'harbor#[0-9]+' \
        || bad scope.stand-down-declared "$_m2_f is a CONSTITUTIONAL stand-down with no ticket — the five never yield (harbor#581), so name the ticket that owns this exception" ;;
    *) bad scope.stand-down-declared "$_m2_f declares tier '$_m2_tier' — it must be project, engine, report or constitutional" ;;
  esac
  awk -F'|' -v f="$_m2_f" -v fn="$_m2_fn" '$1 == f && $2 == fn { hit = 1 } END { exit !hit }' "$_m2_code" \
    || bad scope.stand-down-declared "contracts/marker.md declares $_m2_f standing down via $_m2_fn, and no such call exists — a stale row reads as coverage"
done < "$_m2_rows"
# The scope premise: nothing outside bin/ can reach any of them. Read from a
# file, not a pipe: `bad` inside `find | while` runs in a subshell, prints its
# line, and loses the FAIL it counted — a violation that cannot fail the run.
find "$ROOT" -type f -not -path "$ROOT/bin/*" -not -path '*/.git/*' -print0 2>/dev/null \
  | xargs -0 awk 'FNR == 1 { if (FILENAME ~ /\.sh$/ || $0 ~ /^#!.*[\/ ](ba|z|da|k)?sh([ \t]|$)/) print FILENAME; nextfile }' 2>/dev/null \
  > "$_m2_list"
while IFS= read -r f; do
  # The suite that drives floor_in_repo, exempt here as it was in bin/ (harbor#727).
  case "${f#$ROOT/}" in tests/scope/marker/marker.test.sh) continue ;; esac
  case "$_m2_nl$_m2_eng$_m2_nl" in *"$_m2_nl$f$_m2_nl"*) continue ;; esac  # an engine, scanned above
  grep -qE '^[[:space:]]*(\.|source)[[:space:]].*library-admission\.sh' "$f" 2>/dev/null \
    && bad scope.stand-down-declared "${f#$ROOT/} sources library-admission.sh from outside bin/ and the hook engines — M2 scans only those, so widen it"
done < "$_m2_list"
say "  $(wc -l < "$_m2_rows" | tr -d ' ') stand-down site(s) declared, $(grep -c '|constitutional|' "$_m2_rows" || :) of them a constitutional exception."
rm -f "$_m2_rows" "$_m2_code" "$_m2_list"
}

# ── F14 · every .helm-* name in bin/ is classified, and the layers agree (harbor#779) ──
# contracts/control-plane-state.md has one row per name, both directions; guard-bash FILES, is_protected() and the
# floor-deny ADD list each hold exactly the integrity rows (<cfg>/bin/ rows are covered by the bin/ arm).
rule_F14() {
rule "admission.state-file-registered every .helm-* name in bin/ has a row in contracts/control-plane-state.md, and the three layers protect exactly its integrity rows (harbor#779)"
_f14_doc="$ROOT/contracts/control-plane-state.md"
if [ ! -f "$_f14_doc" ]; then
  bad admission.state-file-registered "contracts/control-plane-state.md is missing, so no .helm-* name can be classified"; return 0
fi
_f14_rows="${TMPDIR:-/tmp}/harbor-f14-rows.$$"; _f14_code="${TMPDIR:-/tmp}/harbor-f14-code.$$"
_f14_lay="${TMPDIR:-/tmp}/harbor-f14-lay.$$"
# name<TAB>where<TAB>class, one per row under "## The table".
awk '/^## The table/ { s = 1; next } s && /^## / { s = 0 }
     s && /^\| `\.helm-/ { split($0, c, "|"); for (i = 2; i <= 4; i++) gsub(/^[ \t]+|[ \t]+$|`/, "", c[i])
                           print c[2] "\t" c[3] "\t" c[4] }' "$_f14_doc" > "$_f14_rows"
[ -s "$_f14_rows" ] || bad admission.state-file-registered "contracts/control-plane-state.md has no rows under \"The table\""
awk -F'\t' '{ n[$1]++ } n[$1] == 2 { print $1 }' "$_f14_rows" > "$_f14_lay"
while IFS= read -r _f14_n; do bad admission.state-file-registered "contracts/control-plane-state.md has two rows for $_f14_n"; done < "$_f14_lay"
while IFS='	' read -r _f14_n _f14_w _f14_c; do
  case "$_f14_c" in integrity|cache|scratch) ;;
    *) bad admission.state-file-registered "contracts/control-plane-state.md classes $_f14_n as '$_f14_c': it must be integrity, cache or scratch" ;;
  esac
done < "$_f14_rows"
# _f14_names: every .helm-* token on stdin, one per line. A regex spells a dot
# as `\\.`, so backslashes before a dot go first: FILES names
# `\\.helm-instructions\\.sha256`, which is .helm-instructions.sha256.
_f14_names() {
  LC_ALL=C awk '{ gsub(/\\+\./, "."); s = $0
    while (match(s, /\.helm-[A-Za-z0-9_.-]*[A-Za-z0-9_]/)) { print substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH) } }'
}
# The code: file<TAB>name for every name in any file under bin/, comments included.
: > "$_f14_code"
find "$ROOT/bin" -type f 2>/dev/null | LC_ALL=C sort > "$_f14_lay"
while IFS= read -r f; do
  _f14_names < "$f" | LC_ALL=C sort -u | while IFS= read -r _f14_n; do
    printf '%s\t%s\n' "${f#"$ROOT"/}" "$_f14_n"; done >> "$_f14_code"
done < "$_f14_lay"
while IFS='	' read -r _f14_f _f14_n; do
  awk -F'\t' -v n="$_f14_n" '$1 == n { hit = 1 } END { exit !hit }' "$_f14_rows" \
    || bad admission.state-file-registered "$_f14_f names $_f14_n, which has no row in contracts/control-plane-state.md; classify it integrity, cache or scratch"
done < "$_f14_code"
while IFS='	' read -r _f14_n _f14_w _f14_c; do
  awk -F'\t' -v n="$_f14_n" '$2 == n { hit = 1 } END { exit !hit }' "$_f14_code" \
    || bad admission.state-file-registered "contracts/control-plane-state.md has a row for $_f14_n and no file in bin/ names it; a stale row reads as coverage"
done < "$_f14_rows"
# The layers: layer<TAB>name for every .helm-* name each one protects.
: > "$_f14_lay"
_f14_layer() { # <layer> <file> <awk program printing the protecting lines>
  if [ ! -f "$2" ]; then bad admission.state-file-registered "${2#"$ROOT"/} is missing, so the $1 layer cannot be checked"; return 0; fi
  awk "$3" "$2" | _f14_names | LC_ALL=C sort -u | while IFS= read -r _f14_n; do
    printf '%s\t%s\n' "$1" "$_f14_n"; done >> "$_f14_lay"
}
_f14_layer guard-bash "$ROOT/bin/admission-bash.sh" '/^FILES="/ { print }'
_f14_layer guard-selfedit "$ROOT/bin/admission-self-edit.sh" '/^is_protected\(\) *\{/ { s = 1; next } s && /^\}/ { s = 0 } s && !/^[ \t]*#/ { sub(/[ \t]#.*$/, ""); print }'
_f14_layer floor-deny "$ROOT/bin/admission-deny.sh" "/^ADD='\\[/ { s = 1; next } s && /^\\]'/ { s = 0 } s { print }"
while IFS='	' read -r _f14_n _f14_w _f14_c; do
  [ "$_f14_c" = integrity ] || continue
  case "$_f14_w" in "<cfg>/bin/"*) continue ;; esac
  for _f14_l in guard-bash guard-selfedit floor-deny; do
    awk -F'\t' -v l="$_f14_l" -v n="$_f14_n" '$1 == l && $2 == n { hit = 1 } END { exit !hit }' "$_f14_lay" \
      || bad admission.state-file-registered "$_f14_n is an integrity row and $_f14_l does not protect it"
  done
done < "$_f14_rows"
while IFS='	' read -r _f14_l _f14_n; do
  _f14_c="$(awk -F'\t' -v n="$_f14_n" '$1 == n { print $3; exit }' "$_f14_rows")"
  [ "$_f14_c" = integrity ] \
    || bad admission.state-file-registered "$_f14_l protects $_f14_n, which contracts/control-plane-state.md classes as '${_f14_c:-no row}'; protect only integrity rows"
done < "$_f14_lay"
say "  $(wc -l < "$_f14_rows" | tr -d ' ') .helm-* name(s) classified, $(awk -F'\t' '$3 == "integrity"' "$_f14_rows" | wc -l | tr -d ' ') of them integrity."
rm -f "$_f14_rows" "$_f14_code" "$_f14_lay"
}

# ── F15 · no script a hook runs resolves its own directory through $(dirname) (harbor#813) ──
# A failed $(dirname) leaves DIR as the session cwd, which then gets sourced; use `${0%/*}` (harbor#810).
# The set is derived from installer wirings and contracts/hooks-external.tsv; repo packs are out (same author).
rule_F15() {
rule "admission.no-dirname no script a hook runs resolves its own directory through \$(dirname) (harbor#813)"
_f15t="${TMPDIR:-/tmp}"; _f15t="${_f15t%/}/harbor-f15.$$"; rm -rf "$_f15t"; mkdir -p "$_f15t"
_f15_code() { sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//' "$1"; }  # comments blanked, lines kept
: > "$_f15t/wired"
for _f15i in "$ROOT"/bin/*install*.sh; do
  [ -f "$_f15i" ] && [ ! -L "$_f15i" ] || continue   # not a rename shim (harbor#961)
  _f15_code "$_f15i" | awk -v src="${_f15i#"$ROOT"/}" '
    /\(\) *\{ *cat <<.?ROWS.?$/ { t = 1; next }
    t && /^ROWS$/ { t = 0; next }
    t { if ($0 ~ /^[A-Z][A-Za-z]+;/ && split($0, f, ";") >= 3) { m = split(f[3], a, " ")
          for (i = 1; i <= m; i++) if (a[i] !~ /^-/) print "bin/" a[i] "\t" src }
        next }
    /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*="?[$][{]?DIR[}]?\/bin\/[A-Za-z0-9_.-]+"?[[:space:]]*$/ {
      k = $0; sub(/^[[:space:]]*/, "", k); v = k; sub(/=.*/, "", k); sub(/^[^=]*=["]?[$][{]?DIR[}]?\/bin\//, "", v)
      sub(/["]?[[:space:]]*$/, "", v); PV[k] = v }
    { l = $0
      while (match(l, /(=|--arg[[:space:]]+[A-Za-z_]+[[:space:]]+)"\/bin\/sh[[:space:]]+(\\")?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?(\/bin\/[A-Za-z0-9_.-]+)?/)) {
        s = substr(l, RSTART, RLENGTH); l = substr(l, RSTART + RLENGTH)
        sub(/^.*"\/bin\/sh[[:space:]]+(\\")?[$][{]?/, "", s)
        if (index(s, "/bin/")) { sub(/^[^\/]*\/bin\//, "", s); print "bin/" s "\t" src }
        else { sub(/[}]$/, "", s); U[s] = 1 } } }
    END { for (k in U) if (k in PV) print "bin/" PV[k] "\t" src }' >> "$_f15t/wired"
  if _f15_code "$_f15i" | grep -q 'context-rules/user'; then
    for _f15p in "$ROOT"/context-rules/user/*.md; do
      [ -f "$_f15p" ] || continue
      awk 'NR == 1 && !/^---/ { exit } NR > 1 && /^---/ { exit } /^(run|spoke):[[:space:]]*/ { sub(/^(run|spoke):[[:space:]]*/, ""); print }' "$_f15p" \
        | while IFS= read -r _f15r; do
            [ -z "$_f15r" ] || printf 'context-rules/user/%s\t%s\n' "$_f15r" "${_f15i#"$ROOT"/} (box pack ${_f15p##*/})" >> "$_f15t/wired"
          done
    done
  fi
done
# A hook engine's manifest is its wiring (D-88): bin/deploy-hooks.sh renders a command for each wire row.
for _f15m in "$ROOT"/hooks/*/manifest.tsv; do
  [ -f "$_f15m" ] && grep -q '^wire	' "$_f15m" || continue
  _f15d="${_f15m%/manifest.tsv}"; printf '%s\t%s\n' "${_f15d#"$ROOT"/}/${_f15d##*/}.sh" "${_f15m#"$ROOT"/}" >> "$_f15t/wired"
done
_f15_x="$ROOT/contracts/hooks-external.tsv"
if [ -f "$_f15_x" ]; then
  grep -vE '^[[:space:]]*(#|$)' "$_f15_x" > "$_f15t/ext"
  while IFS='	' read -r _f15s _f15e _f15y; do  # not in a pipe: bad() counts in this shell
    [ -n "$_f15e" ] || bad admission.no-dirname "contracts/hooks-external.tsv: $_f15s names no event"
    printf '%s\t%s\n' "$_f15s" "contracts/hooks-external.tsv, $_f15e" >> "$_f15t/wired"
  done < "$_f15t/ext"
fi
# The closure: <rel> of each file a member runs or sources, judged on code outside quotes.
_f15_runs() { # <rel>
  _f15_code "$ROOT/$1" | awk -v me="$1" '
    function outside(l, p,   i, c, sp) { sp = 0; ST[0] = "n"
      for (i = 1; i < p; i++) { c = substr(l, i, 1)
        if (ST[sp] == "s") { if (c == "\047") sp--; continue }
        if (c == "\\") { i++; continue }
        if (ST[sp] == "d") { if (c == "\"") sp--; else if (c == "$" && substr(l, i + 1, 1) == "(") { ST[++sp] = "n"; i++ }; continue }
        if (c == "\"") ST[++sp] = "d"; else if (c == "\047") ST[++sp] = "s"
        else if (c == "(") ST[++sp] = "n"; else if (c == ")" && sp > 0) sp-- }
      return ST[sp] == "n" }
    function tail(v) { sub(/["]?[[:space:]]*$/, "", v); return v }
    /^[[:space:]]*[A-Za-z_][A-Za-z0-9_]*=.*\/[A-Za-z0-9_.-]+\.sh"?[[:space:]]*$/ {
      k = $0; sub(/^[[:space:]]*/, "", k); v = k; sub(/=.*/, "", k); V[k] = tail(v) }
    { l = $0; o = 0
      while (match(substr(l, o + 1), /(^|[;&|({`[:space:]])(\.|sh|bash|exec)[[:space:]]+"?[$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?[^;&|)[:space:]"]*"?/)) {
        p = o + RSTART; s = substr(l, p, RLENGTH); o = p + RLENGTH - 1
        if (substr(s, 1, 1) !~ /[.a-z]/) { p++; s = substr(s, 2) }
        if (!outside(l, p)) continue
        sub(/^(\.|sh|bash|exec)[[:space:]]+"?/, "", s); s = tail(s)
        if (s ~ /\//) f = s; else { sub(/^[$][{]?/, "", s); sub(/[}]$/, "", s); if (!(s in V)) continue; f = V[s] }
        b = f; sub(/.*\//, "", b); if (b !~ /^[A-Za-z0-9_.-]+\.sh$/) continue
        print (f ~ /\/bin\/[^\/]*$/ ? "bin" : "here") "\t" b } }' | while IFS='	' read -r _f15w _f15b; do
    _f15d="${1%/*}"
    if [ "$_f15w" = here ] && [ -f "$ROOT/$_f15d/$_f15b" ]; then printf '%s/%s\n' "$_f15d" "$_f15b"
    elif [ -f "$ROOT/bin/$_f15b" ]; then printf 'bin/%s\n' "$_f15b"; fi
  done
}
awk -F'\t' '!s[$1]++' "$_f15t/wired" > "$_f15t/set"
cp "$_f15t/set" "$_f15t/todo"
while [ -s "$_f15t/todo" ]; do
  : > "$_f15t/next"
  while IFS='	' read -r _f15m _f15why; do
    [ -f "$ROOT/$_f15m" ] || { bad admission.no-dirname "$_f15m is wired by $_f15why and does not exist"; continue; }
    _f15_runs "$_f15m" | while IFS= read -r _f15c; do
      awk -F'\t' -v c="$_f15c" '$1 == c { f = 1 } END { exit !f }' "$_f15t/set" "$_f15t/next" 2>/dev/null \
        || printf '%s\t%s\n' "$_f15c" "run by $_f15m" >> "$_f15t/next"
    done
  done < "$_f15t/todo"
  cat "$_f15t/next" >> "$_f15t/set"; mv "$_f15t/next" "$_f15t/todo"
done
while IFS='	' read -r _f15m _f15why; do
  [ -f "$ROOT/$_f15m" ] || continue
  case "$_f15m" in *.sh) ;; *) continue ;; esac
  _f15_hit="$(_f15_code "$ROOT/$_f15m" | awk '/(\$\(|`)[[:space:]]*dirname[[:space:]]+(--[[:space:]]+)?["]?[$][{]?0([^0-9A-Za-z_]|$)/ { printf "%s%d", (n++ ? "," : ""), NR }')"
  [ -z "$_f15_hit" ] || bad admission.no-dirname "$_f15m:$_f15_hit resolves its own directory through \$(dirname) and a hook runs it ($_f15why): a failed fork or a dirname off PATH makes it the session's cwd — use \${0%/*} (harbor#810)"
done < "$_f15t/set"
say "  $(grep -c . "$_f15t/set" | tr -d ' ') script(s) a hook runs, $(grep -c . "$_f15t/wired" | tr -d ' ') wiring(s): $(cut -f1 "$_f15t/set" | sed 's#.*/##' | LC_ALL=C sort | tr '\n' ' ')"
rm -rf "$_f15t"
}

# ── C3 · every test suite is actually wired into CI ────────────────────────
# A suite nobody runs is already broken.
rule_C3() {
rule "test.suite-in-manifest every tracked *-test.sh is in the suite manifest, and the manifest is consumed"
# The list is contracts/suites.txt because .github/workflows/** is guarded (harbor#61). Both directions.
# Every *-test.sh and *.test.sh in the tree, not only bin/ (harbor#695, #1272): bin/ by name, elsewhere by path.
# evals/ is exempt: benchmark data, never a gate. CI, _MAN and _man_list are shared, defined at the top.
if [ -f "$_MAN" ]; then
  _c3l="${TMPDIR:-/tmp}/c3.$$"
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$ROOT" ls-files -- '*-test.sh' '*.test.sh' > "$_c3l" 2>/dev/null || :
  else
    ( cd "$ROOT" && find . \( -name '*-test.sh' -o -name '*.test.sh' \) -not -path './.git/*' | sed 's#^\./##' ) > "$_c3l"
  fi
  while IFS= read -r _c3p; do
    case "$_c3p" in ''|evals/*) continue ;; esac
    [ -f "$ROOT/$_c3p" ] || continue
    [ -L "$ROOT/$_c3p" ] && continue   # a rename shim (renames.tsv remove_by) is an old name, not a second suite (harbor#961)
    case "$_c3p" in bin/*/*) _c3k="$_c3p" ;; bin/*) _c3k="${_c3p#bin/}" ;; *) _c3k="$_c3p" ;; esac
    _man_list | grep -Fxq "$_c3k" || bad test.suite-in-manifest "test suite missing from contracts/suites.txt: $_c3p"
  done < "$_c3l"
  rm -f "$_c3l"
  while IFS= read -r _b; do
    [ -n "$_b" ] || continue
    case "$_b" in */*) _bp="$_b" ;; *) _bp="bin/$_b" ;; esac
    [ -f "$ROOT/$_bp" ] || bad test.suite-in-manifest "contracts/suites.txt names a suite that does not exist: $_bp"
  done <<C3MAN
$(_man_list)
C3MAN
else
  bad test.suite-in-manifest "contracts/suites.txt is missing — the suite manifest is the source of truth"
fi
# A MANIFEST NOBODY READS IS DECORATION: until CI iterates it, accept either it or the per-suite wiring,
# never less than one.
if [ -f "$CI" ]; then
  if grep -q 'contracts/suites.txt' "$CI"; then
    :
  else
    # EVERY MANIFEST ENTRY, PATH ENTRIES INCLUDED (Codex on #701): walking only
    # bin/*-test.sh here let a skill-local suite sit in the manifest, unnamed by
    # a workflow that does not read the manifest, with this rule green.
    while IFS= read -r _b; do
      [ -n "$_b" ] || continue
      case "$_b" in */*) _bp="$_b" ;; *) _bp="bin/$_b" ;; esac
      grep -qF -- "$_b" "$CI" \
        || bad test.suite-in-manifest "suite in the manifest but not run by CI, and CI does not read the manifest: $_bp"
    done <<C3CI
$(_man_list)
C3CI
  fi
fi
}

rule_C4() {
rule "test.ci-tools-probed every tool CI preflights is probed by deploy-doctor.sh (one dependency list, not two)"
# "Is this binary present" is listed in CI preflight and in deploy-doctor.sh; a divergence fails the build.
DOC="$ROOT/bin/deploy-doctor.sh"
if [ -f "$CI" ] && [ -f "$DOC" ]; then
  # the `for t in ... ; do` list inside preflight's existence check
  _tools="$(sed -n 's/.*for t in \(.*\); do.*/\1/p' "$CI" | head -1)"
  if [ -z "$_tools" ]; then
    bad test.ci-tools-probed "could not find preflight's tool list in governance.yml — the rule is now blind, which is worse than absent"
  else
    for t in $_tools; do
      grep -qE "^probe $t([[:space:]]|$)" "$DOC" \
        || bad test.ci-tools-probed "CI preflights '$t' but bin/deploy-doctor.sh does not probe it — a fresh box passes doctor and fails CI"
    done
  fi
fi
}

# ── C5 · every suite declares which changes select it (harbor#150) ──────────
# A wrong declaration makes a run shorter and still green, so both directions are checked.
rule_C5() {
rule "test.suite-paths every manifest suite declares its selecting paths (contracts/suite-paths.txt)"
_DECL="$ROOT/contracts/suite-paths.txt"
_decl_keys() { awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$_DECL" 2>/dev/null; }
if [ ! -f "$_DECL" ]; then
  bad test.suite-paths "contracts/suite-paths.txt is missing — the change-class table is the source of truth for what CI may skip"
elif [ -f "$_MAN" ]; then
  # HEREDOCS, NOT PIPES, throughout: `bad` in a `| while` subshell is lost and the rule exits 0.
  while IFS= read -r _b; do
    [ -n "$_b" ] || continue
    awk -v k="$_b" '$1 == k { f = 1 } END { exit !f }' "$_DECL" \
      || bad test.suite-paths "suite declares no paths in contracts/suite-paths.txt: $_b"
  done <<C5MAN
$(_man_list)
C5MAN
  while IFS= read -r _k; do
    [ -n "$_k" ] || continue
    case "$_k" in '@no-suite') continue ;; esac
    _man_list | grep -Fxq "$_k" \
      || bad test.suite-paths "contracts/suite-paths.txt declares a suite the manifest does not list: $_k"
  done <<C5DECL
$(_decl_keys)
C5DECL
  # A key with nothing after it reads as a declaration and behaves as an absent
  # one — the selector treats it as undeclared and runs the suite always, so the
  # file would claim a narrowing that is not happening.
  while IFS= read -r _k; do
    [ -n "$_k" ] || continue
    bad test.suite-paths "declares a key with no globs (write 'always' if that is what you mean): $_k"
  done <<C5EMPTY
$(awk '!/^[[:space:]]*(#|$)/ && NF < 2 { print $1 }' "$_DECL" 2>/dev/null)
C5EMPTY
  while IFS= read -r _k; do
    [ -n "$_k" ] || continue
    bad test.suite-paths "declared twice — the first line wins silently: $_k"
  done <<C5DUP
$(_decl_keys | sort | uniq -d)
C5DUP
  # Without it every changed path is unclassified, so every suite runs. That is
  # the SAFE failure, which is exactly why it needs saying out loud: the table
  # would be inert and CI would look unchanged.
  _decl_keys | grep -Fxq '@no-suite' \
    || bad test.suite-paths "no @no-suite line — every path is then unclassified and nothing is ever narrowed"
fi
# NOT A VIOLATION, because the workflow edit is an operator round-trip (D-98), but an inert table
# reads as a working control, so it is reported every run.
if [ -f "$CI" ] && [ -f "$_DECL" ] && ! grep -q 'suite-select' "$CI"; then
  _advn test.suite-paths governance.yml; _advp '  ADVISORY [test.suite-paths] governance.yml does not call bin/test-suite-select.sh yet — the declarations are inert until patches/governance-change-class.patch.md is applied\n'
fi
}

# ── C6 · every prove target is gate-shaped ─────────────────────────────────
# prove.sh refuses a bad declaration only when run; this checks at lint speed, reading `prove.sh --mutators`.
# It does not demand a target per checker, nor judge a control: it checks `varies:` and `why:` exist.
rule_C6() {
rule "test.prove-target-shape every prove target is gate-shaped (skills/test-strength/targets/)"
_PT="$ROOT/skills/test-strength/targets"
_PROVE="$ROOT/skills/test-strength/bin/prove.sh"
if [ -d "$_PT" ]; then
  if [ ! -x "$_PROVE" ] && [ ! -f "$_PROVE" ]; then
    bad test.prove-target-shape "targets are declared but skills/test-strength/bin/prove.sh is missing — the declarations are inert"
  else
    # HEREDOCS, NOT PIPES. `bad` increments FAIL, and a `| while` loop runs in a
    # subshell where that increment is discarded — every violation on stderr and
    # exit 0. C3 and C5 above are shaped this way for the same reason.
    _c6_lib="$(sh "$_PROVE" --mutators 2>/dev/null)"
    [ -n "$_c6_lib" ] || bad test.prove-target-shape "prove.sh --mutators printed nothing — C6 cannot resolve a mutator name and is now blind, which is worse than absent"
    _c6_names=""
    while IFS= read -r _t; do
      [ -n "$_t" ] || continue
      _b="$(basename "$_t" .target)"

      _c6_get() { awk -v k="$1" '$1 == k { sub(/^[^[:space:]]*[[:space:]]*/, ""); print; exit }' "$_t"; }
      _c6_cnt() { awk -v k="$1" '$1 == k { n++ } END { print n + 0 }' "$_t"; }

      for _k in target subject-kind lane cost seed place checker-cmd green red; do
        _n="$(_c6_cnt "$_k")"
        [ "$_n" -eq 1 ] || bad test.prove-target-shape "$_b: directive '$_k' appears $_n time(s), want exactly 1"
      done

      [ "$(_c6_get target)" = "$_b" ] \
        || bad test.prove-target-shape "$_b: target name '$(_c6_get target)' does not equal the file basename"
      # THE KIND LIST IS READ FROM THE ENGINE, NEVER RESTATED: a copy turned a lawful target into a violation.
      # tests/lint/conventions/suites.test.sh pins the pair.
      _c6_kind="$(_c6_get subject-kind)"
      printf '%s\n' "$_c6_lib" | awk '{ print $1 }' | /usr/bin/grep -qx -- "$_c6_kind" \
        || bad test.prove-target-shape "$_b: unknown subject-kind '$_c6_kind' — prove.sh --mutators knows: $(printf '%s\n' "$_c6_lib" | awk '{ print $1 }' | sort -u | tr '\n' ' ')"
      case "$(_c6_get lane)" in fast|deep) ;;
        *) bad test.prove-target-shape "$_b: lane must be fast or deep, got '$(_c6_get lane)'" ;; esac
      case "$(_c6_get cost)" in ''|*[!0-9]*) bad test.prove-target-shape "$_b: cost must be an integer" ;; esac

      # No duplicate target NAME across files, and no duplicate id within one.
      case " $_c6_names " in *" $_b "*) bad test.prove-target-shape "$_b: two files declare the same target name" ;; esac
      _c6_names="$_c6_names $_b"
      _dupid="$(awk '$1 == "plant" || $1 == "manual" || $1 == "control" || $1 == "mutate" { print $2 }' "$_t" \
                | sort | uniq -d | tr '\n' ' ')"
      [ -z "$(printf '%s' "$_dupid" | tr -d '[:space:]')" ] \
        || bad test.prove-target-shape "$_b: duplicate id(s) within the target: $_dupid"

      # Every seed and control file resolves. `repo:` is the repo root, absolute
      # is itself, anything else is relative to the .target file — one rule,
      # stated once in contracts/prove-targets.md and applied here.
      _tdir="$(dirname "$_t")"
      _c6_path() {
        case "$1" in
          repo:*) printf '%s' "$ROOT/${1#repo:}" ;;
          /*)     printf '%s' "$1" ;;
          *)      printf '%s' "$_tdir/$1" ;;
        esac
      }
      _sd="$(_c6_get seed)"
      [ -f "$(_c6_path "$_sd")" ] || bad test.prove-target-shape "$_b: seed does not exist: $_sd"

      # AT LEAST ONE CONTROL, EACH WITH ITS TWO REASONS: a rule that refuses everything kills every mutant,
      # and only a valid but unusual input can see it.
      _nc="$(_c6_cnt control)"
      [ "$_nc" -ge 1 ] || bad test.prove-target-shape "$_b: no control declared — a target without a control is not a target"

      while IFS= read -r _cf; do
        [ -n "$_cf" ] || continue
        [ -f "$(_c6_path "$_cf")" ] || bad test.prove-target-shape "$_b: control names a file that does not exist: $_cf"
      done <<C6CF
$(awk '$1 == "control" && $3 == "file" { print $4 }' "$_t")
C6CF

      # `varies:` and `why:` are continuations, so they are counted against the
      # directive they follow rather than globally — a file with three controls
      # and one shared why: would otherwise pass.
      _miss="$(awk '
        function flush(  ) {
          if (last == "control" && (!v || !w)) print "control " id " is missing " (!v ? "varies:" : "") (!v && !w ? " and " : "") (!w ? "why:" : "")
          if (last == "plant" && !w) print "plant " id " is missing why:"
          last = ""; v = 0; w = 0
        }
        /^[[:space:]]/ {
          if ($0 ~ /^[[:space:]]+varies:[[:space:]]*[^[:space:]]/) v = 1
          if ($0 ~ /^[[:space:]]+why:[[:space:]]*[^[:space:]]/)    w = 1
          next
        }
        { flush(); if ($1 == "control" || $1 == "plant") { last = $1; id = $2 } }
        END { flush() }
      ' "$_t")"
      while IFS= read -r _m; do
        [ -n "$_m" ] || continue
        bad test.prove-target-shape "$_b: $_m"
      done <<C6WHY
$_miss
C6WHY

      # A manual with no description is an UNPROVEN line that says nothing.
      while IFS= read -r _m; do
        [ -n "$_m" ] || continue
        bad test.prove-target-shape "$_b: manual $_m has no description"
      done <<C6MAN
$(awk '$1 == "manual" && NF < 3 { print $2 }' "$_t")
C6MAN

      # Every mutate names a mutator the ENGINE has, for the target's own kind.
      _kind="$(_c6_get subject-kind)"
      while IFS= read -r _mn; do
        [ -n "$_mn" ] || continue
        printf '%s\n' "$_c6_lib" | awk -v k="$_kind" -v n="$_mn" '$1 == k && $2 == n { f = 1 } END { exit !f }' \
          || bad test.prove-target-shape "$_b: mutate names '$_mn', which prove.sh --mutators does not list for $_kind"
      done <<C6MUT
$(awk '$1 == "mutate" { print $3 }' "$_t")
C6MUT

      # A checker-cmd naming a script that has moved is a gate pointed at
      # nothing, and it reads exactly like a working one until someone runs it.
      while IFS= read -r _tok; do
        [ -n "$_tok" ] || continue
        case "$_tok" in \$WORK*|\$\{WORK\}*|\$TDIR*|\$\{TDIR\}*) continue ;; esac
        [ -f "$ROOT/$_tok" ] || [ -f "$_tok" ] \
          || bad test.prove-target-shape "$_b: checker-cmd names a script that does not resolve: $_tok"
      done <<C6CC
$(awk '$1 == "checker-cmd" { for (i = 2; i <= NF; i++) if ($i ~ /\.sh$/) print $i }' "$_t")
C6CC
    done <<C6T
$(find "$_PT" -maxdepth 1 -name '*.target' -type f | sort)
C6T
  fi
fi
}

# ── C7 · the ledger's guard enum equals the guards that write to it ────────
rule_C7() {
rule "audit.decision-token-listed every guard token logged is in FLOOR_OBS_GUARDS, and vice versa (harbor#320)"
# A token passed to the decision log but not listed is coerced to `other`; a listed token never passed is a guard
# that reads as installed and silent. Both directions, literal call sites only; *-test.sh is excluded on purpose.
_GL="$ROOT/bin/library-admission.sh"
if [ -f "$_GL" ]; then
  _enum="$(sed -n "s/^FLOOR_OBS_GUARDS='\(.*\)'.*/\1/p" "$_GL" | head -1)"
  if [ -z "$_enum" ]; then
    bad audit.decision-token-listed "bin/library-admission.sh has no readable FLOOR_OBS_GUARDS line — the ledger's guard enum is the source of truth and could not be parsed"
  else
    # COMMAND POSITION, NOT MERE PRESENCE: the name must open a line or follow ; { && || ( or !,
    # or prose and this rule message string match.
    _sites() {
      grep -rhE --exclude='*-test.sh' \
           '(^|[;{}&|()!])[[:space:]]*floor_log_decision +[a-z0-9-]+' \
           "$ROOT/bin" "$ROOT/hooks" 2>/dev/null \
        | grep -vE '^[[:space:]]*#' \
        | sed -E 's/.*floor_log_decision +([a-z0-9-]+).*/\1/'
    }
    # → direction 1: passed but not listed.
    for _tok in $(_sites | sort -u); do
      case " $_enum " in
        *" $_tok "*) ;;
        *) bad audit.decision-token-listed "guard token '$_tok' is passed to floor_log_decision but is NOT in FLOOR_OBS_GUARDS — every record it writes is silently filed as g=other" ;;
      esac
    done
    # → direction 2: listed but never passed.
    _seen="$(_sites | sort -u)"
    for _tok in $_enum; do
      case "
$_seen
" in
        *"
$_tok
"*) ;;
        *) bad audit.decision-token-listed "FLOOR_OBS_GUARDS lists '$_tok' but no guard passes it to floor_log_decision — a dead dispatch arm reads as a guard that never fires" ;;
      esac
    done
  fi
fi
}

# ── C8 · a tool nothing runs is a DECLARED state, never a silent one (harbor#466) ──
# Called = a non-test self-running file (CI, launchd, hooks, packs, scripts, bin/harbor, justfile) names it in
# command position; a test is not a caller. The manifest is the exact complement, so each finding has one fix.
rule_C8() {
rule "lint.tool-has-caller every bin/ tool has a caller or a declared reason it has none (harbor#466)"
_C8_MAN="$ROOT/contracts/idle-tools.txt"
_C8_N="${TMPDIR:-/tmp}/c8-names.$$"
_C8_C="${TMPDIR:-/tmp}/c8-called.$$"
_C8_D="${TMPDIR:-/tmp}/c8-declared.$$"
if [ -f "$_C8_MAN" ]; then
  for _f in "$ROOT"/bin/*.sh; do
    [ -f "$_f" ] || continue
    case "${_f##*/}" in *-test.sh) continue ;; esac
    printf '%s\n' "${_f##*/}"
  done > "$_C8_N"
  awk '!/^[[:space:]]*(#|$)/ { print $1 }' "$_C8_MAN" | sort -u > "$_C8_D"
  # ONE awk over the whole surface, driven from line tokens, not from the names. -print0/xargs -0 for paths.
  # hooks/ prose is not a call (harbor#1272); context-rules keeps its .md, whose run: lines are real calls.
  find "$ROOT/.github/workflows" "$ROOT/launchd" "$ROOT/context-rules" \
       -type f -print0 2>/dev/null > "${TMPDIR:-/tmp}/c8-surf.$$"
  find "$ROOT/hooks" -type f ! -name '*.md' -print0 2>/dev/null >> "${TMPDIR:-/tmp}/c8-surf.$$"
  find "$ROOT/bin" -type f -name '*.sh' ! -name '*-test.sh' -print0 2>/dev/null \
       >> "${TMPDIR:-/tmp}/c8-surf.$$"
  # bin/harbor is named BY PATH: the glob above cannot see it (no extension), and it is the
  # dispatcher, the largest caller of bin/ there is (harbor#474). A path that is not a file prints nothing.
  find "$ROOT/bin/harbor" -type f -print0 2>/dev/null >> "${TMPDIR:-/tmp}/c8-surf.$$"
  { xargs -0 awk -v NAMES="$(tr '\n' ',' < "$_C8_N")" '
    BEGIN { k = split(NAMES, a, ","); for (i = 1; i <= k; i++) if (a[i] != "") names[a[i]] = 1 }
    /^[[:space:]]*#/ { next }                    # a comment is not a call
    {
      line = $0
      gsub(/<[^>]*>/, " ", line)                 # a plist wraps its argv in tags
      m = split(line, F, /[[:space:]]+/)
      for (i = 1; i <= m; i++) {
        t = F[i]
        gsub(/^[^A-Za-z0-9_.$\/~-]+/, "", t)     # quoting is not part of a path
        gsub(/[^A-Za-z0-9_.\/~-]+$/, "", t)
        if (t !~ /\.sh$/) continue
        b = t; sub(/.*\//, "", b)
        if (!(b in names)) continue
        # A SCRIPT NAMING ITSELF IS NOT A CALLER: a usage() heredoc would mark every tool CALLED (harbor#466).
        if (index(FILENAME, "/" b) == length(FILENAME) - length(b)) continue
        if (t ~ /\//) { print b; continue }      # a PATH is command position
        p = (i > 1) ? F[i-1] : ""
        if (p == "sh" || p == "bash" || p == "exec") { print b; continue }
        # A BARE NAME IN ANOTHER bin/ SCRIPT OR THE DISPATCHER IS A WIRING (payload lists, `for h in`, VERBS rows,
        # harbor#474). A plist or workflow naming a script it does not run is noise.
        if (FILENAME ~ /\/bin\/([^\/]*\.sh|harbor)$/) print b
      }
    }' < "${TMPDIR:-/tmp}/c8-surf.$$" 2>/dev/null
    # THE JUSTFILE is the operator's surface and the recipes are its calls. Its parser is S5's,
    # shared, so the two rules cannot disagree about which bin/ paths the justfile names (harbor#474).
    _justfile_bin_paths | sed 's#.*/##'
  } | sort -u > "$_C8_C"
  rm -f "${TMPDIR:-/tmp}/c8-surf.$$"
  # A sweep that found NOTHING did not run: every tool would read as idle.
  if [ ! -s "$_C8_C" ]; then
    bad lint.tool-has-caller "the caller sweep found no invocation anywhere — the surface list is broken, and every tool would falsely read as idle"
  else
    # awk, not grep, for the membership tests: two of the four are NEGATIVES,
    # and on this box grep is a ugrep wrapper carrying flags this file does not
    # control. A missed line here silently clears a violation.
    awk -v D="$_C8_D" '
         NR == FNR     { called[$0] = 1; next }
         FILENAME == D { decl[$0] = 1; next }
         { if ($0 in called) { if ($0 in decl) print "X\t" $0 }
           else             { if (!($0 in decl)) print "M\t" $0 } }' \
        "$_C8_C" "$_C8_D" "$_C8_N" > "${TMPDIR:-/tmp}/c8-verdict.$$"
    while IFS='	' read -r _k _b; do
      [ -n "${_b:-}" ] || continue
      case "$_k" in
        M) bad lint.tool-has-caller "nothing calls bin/$_b and it is not declared in contracts/idle-tools.txt — a tool nobody runs must say so out loud" ;;
        X) bad lint.tool-has-caller "contracts/idle-tools.txt calls bin/$_b idle, but something invokes it — delete the line, the declaration has gone stale" ;;
      esac
    done < "${TMPDIR:-/tmp}/c8-verdict.$$"
    rm -f "${TMPDIR:-/tmp}/c8-verdict.$$"
    while IFS= read -r _b; do
      [ -n "$_b" ] || continue
      [ -f "$ROOT/bin/$_b" ] || bad lint.tool-has-caller "contracts/idle-tools.txt names a tool that does not exist: bin/$_b"
    done < "$_C8_D"
  fi
  rm -f "$_C8_N" "$_C8_C" "$_C8_D"
else
  bad lint.tool-has-caller "contracts/idle-tools.txt is missing — 'nothing runs this' becomes a state a tool can be in silently"
fi
}

# ── C9 · every rule in this file has been watched go red (harbor#517, #577) ──
# Untested rules fail by being inert. The universe is the rule_<ID>() definitions (harbor#625), advisory ones too,
# with no exemption list. A mention in the suite satisfies it, so it is a lower bound. It counts itself.
rule_C9() {
rule "lint.rule-has-test every rule in this file has a mention in the lint suite, tests/lint/conventions/*.test.sh or an assertion in tests/lint/**/*.test.sh — a rule added without an arm fails the build (the #577 ratchet)"
_C9_L="$ROOT/bin/lint-conventions.sh"
_C9_T="$ROOT/tests/lint/conventions"
_C9_D="$ROOT/tests/lint"
# The suite is conventions.test.sh and its <part>.test.sh parts (harbor#667; moved from tests/checks/lint*-test.sh by
# harbor#961 W2, lint.name-test.sh to tests/lint/name/): a mention in any part counts.
_c9_all="${TMPDIR:-/tmp}/c9-suite.$$"
{ find "$_C9_T" -maxdepth 1 -type f -name '*.test.sh' ! -name 'mktemp-template.test.sh'
  [ -f "$ROOT/tests/lint/name/name.test.sh" ] && printf '%s\n' "$ROOT/tests/lint/name/name.test.sh"
} 2>/dev/null | while IFS= read -r _c9f; do cat "$_c9f"; done > "$_c9_all" 2>/dev/null
# D-14 puts a rule's own suite at tests/lint/<subject>/<aspect>.test.sh. There a mention counts only as an
# assertion: comment lines and anything under fixtures/ are not read, so a note cannot arm a rule.
[ -d "$_C9_D" ] && find "$_C9_D" -type f -name '*.test.sh' -not -path '*/fixtures/*' \
  -exec grep -hv '^[[:space:]]*#' {} + >> "$_c9_all" 2>/dev/null
if [ -f "$_C9_L" ] && [ -s "$_c9_all" ]; then
  _c9_un=''
  _c9_tot=0
  # A mention is the rule's id or its deprecated letter (harbor#957), as a whole token: the suites
  # still say `lint1 F1`, and `grep -w` would let `drift.skill-tier` match inside `drift.skill-tier-x`.
  for _c9_p in $(_rule_map "$_C9_L" | awk -F'\t' '{ print $2 ":" $3 }' | sort -u); do
    _c9_id="${_c9_p%%:*}"; _c9_lt="${_c9_p#*:}"
    _c9_tot=$(( _c9_tot + 1 ))
    { [ "$_c9_lt" != - ] && grep -qw -- "$_c9_lt" "$_c9_all" 2>/dev/null; } \
      || awk -v s="$_c9_id" 'function tok(   r, p, i, c, d, e, n) { n = length(s); r = $0; p = 0
             while ((i = index(r, s)) > 0) { p += i; c = (p > 1) ? substr($0, p - 1, 1) : ""
               d = substr($0, p + n, 1); e = substr($0, p + n + 1, 1)
               if (c !~ /[A-Za-z0-9_.-]/ && d !~ /[A-Za-z0-9_]/ && !((d == "." || d == "-") && e ~ /[A-Za-z0-9]/)) return 1
               r = substr($0, p + 1) }
             return 0 }
           tok() { f = 1; exit } END { exit !f }' "$_c9_all" 2>/dev/null \
      || _c9_un="$_c9_un $_c9_id"
  done
  if [ -n "$_c9_un" ]; then
    _c9_n=$(printf '%s' "$_c9_un" | wc -w | tr -d ' ')
    bad lint.rule-has-test "$_c9_n of $_c9_tot rules are never mentioned in tests/lint/conventions/*.test.sh or tests/lint/**/*.test.sh — never watched fail (harbor#577): add a red-proof arm in tests/lint/conventions/redproof*.test.sh for$_c9_un" $_c9_un
  fi
else
  bad lint.rule-has-test "cannot read the linter or its suite — C9 has nothing to compare"
fi
rm -f "$_c9_all"
}

# ── lint.id-one-meaning · one id per rule, one rule per id (harbor#957, D-10) ──
# Every rule_<fn>() has a `rule` line (or it never runs); no id or letter is shared, here or with lint-name.sh;
# ids are kebab segments joined by `.` under a registered family. Runs on the file it is pointed at, so fixtures can plant.
rule_lint_id_one_meaning() {
rule "lint.id-one-meaning every rule has one <family>.<slug> id, no id or deprecated letter names two rules, and none is also a bin/lint-name.sh id (harbor#957)"
_im_l="$ROOT/bin/lint-conventions.sh"; _im_t="$ROOT/standards/naming/terms.tsv"; _im_r="$ROOT/standards/naming/controls.tsv"
if [ ! -f "$_im_l" ] || [ ! -f "$_im_t" ]; then
  bad lint.id-one-meaning "cannot read bin/lint-conventions.sh or standards/naming/terms.tsv — no id was judged"
  return 0
fi
_im_fn="$(grep -c '^rule_[A-Za-z0-9_]*() {$' "$_im_l" | tr -d ' ')"
_im_out="$(_rule_map "$_im_l" | awk -F'\t' -v T="$_im_t" -v R="$_im_r" -v nfn="$_im_fn" '
  BEGIN { while ((getline l < T) > 0) { if (l ~ /^#/) continue; split(l, c, "\t")
            if (c[2] ~ /(^|,)(family|subject)(,|$)/) fam[c[1]] = 1 }
          while ((getline l < R) > 0) { if (l ~ /^#/) continue; split(l, c, "\t"); if (c[1] != "id" && c[4] == "bin/lint-name.sh") nm[c[1]] = 1 } }
  { n++
    if ($2 in by) print $2 "\tthe id " $2 " names two rules: rule_" by[$2] " and rule_" $1
    else by[$2] = $1
    if ($3 != "-") { if ($3 in lt) print $3 "\tthe deprecated id " $3 " names two rules: rule_" lt[$3] " and rule_" $1
                     else lt[$3] = $1 }
    if ($2 !~ /^[a-z][a-z0-9]*(-[a-z0-9]+)*(\.[a-z][a-z0-9]*(-[a-z0-9]+)*)+$/)
      print $2 "\trule_" $1 " has the id " $2 ": an id is <family>.<slug>, lowercase kebab segments joined by . (D-10)"
    else { split($2, sg, "."); if (!(sg[1] in fam))
      print $2 "\trule_" $1 " has the id " $2 ": " sg[1] " is not a family or lint subject in standards/naming/terms.tsv (D-10)" }
    if ($2 in nm) print $2 "\tthe id " $2 " is also a bin/lint-name.sh rule in standards/naming/controls.tsv"
  }
  END { for (x in lt) if (x in by) print x "\tthe deprecated id " x " is also the id of rule_" by[x]
        if (n != nfn) print "-\t" nfn " rule functions and " n " ids: a rule_<fn>() { with no rule \"<id> …\" line under it never runs" }')"
while IFS='	' read -r _im_s _im_m; do
  [ -n "$_im_m" ] || continue
  bad lint.id-one-meaning "$_im_m" "$_im_s"
done <<IMOUT
$_im_out
IMOUT
}

# ── C10 · a suite never inherits a HARBOR_* knob (harbor#773) ───────────────
# Finds what t_init clearing misses: a knob run through T_PASS_ENV or off the harness, and a knob read after
# t_init emptied it. Static: a program reached through another is not seen.
rule_C10() {
rule "test.knobs-cleared a suite never inherits a HARBOR_* knob: t_init clears them, and a suite clears what it runs unset (harbor#773)"
_c10t="${TMPDIR:-/tmp}/c10.$$"; rm -rf "$_c10t"; mkdir -p "$_c10t"
# lineno<TAB>code: comments dropped, single-quoted text and escaped $ blanked, a quoted heredoc's body
# dropped; quotes nest inside $( ), so a fixture quoted inside a command substitution stays text.
_c10_lex() {
  awk '
    BEGIN { sp = 0; st[0] = "U"; hd = "" }
    {
      line = $0
      if (hd != "") {
        t = line; if (hdt) sub(/^\t+/, "", t)
        if (t == hd) { hd = ""; next }
        if (!hdq) { gsub(/\\\$/, "", line); print NR "\t" line }
        next
      }
      out = ""; n = length(line); nh = ""
      for (i = 1; i <= n; i++) {
        c = substr(line, i, 1); top = st[sp]
        if (top == "S") { if (c == "\047") { sp--; out = out c } else out = out " "; continue }
        if (c == "\\") { out = out (substr(line, i + 1, 1) == "$" ? "  " : substr(line, i, 2)); i++; continue }
        if (c == "$" && substr(line, i + 1, 1) == "(") { st[++sp] = "C"; dep[sp] = 1; out = out "$("; i++; continue }
        if (top == "D") { if (c == "\"") sp--; out = out c; continue }
        if (c == "\047") { st[++sp] = "S"; out = out c; continue }
        if (c == "\"") { st[++sp] = "D"; out = out c; continue }
        if (top == "C" && c == "(") dep[sp]++
        if (top == "C" && c == ")" && --dep[sp] == 0) sp--
        if (c == "#" && (i == 1 || substr(line, i - 1, 1) ~ /[[:space:];&|()]/)) break
        if (nh == "" && c == "<" && match(substr(line, i), /^<<-?[[:space:]]*[\\\047"]?[A-Za-z_][A-Za-z0-9_]*/)) {
          nh = substr(line, i, RLENGTH)
        }
        out = out c
      }
      if (nh != "") {
        hdt = (nh ~ /^<<-/); hdq = (nh ~ /[\\\047"]/); sub(/^<<-?[[:space:]]*[\\\047"]?/, "", nh); hd = nh
      }
      print NR "\t" out
    }' "$1" 2>/dev/null
}
# A lexer that cannot run reads every suite as empty, and a rule that sees nothing is green.
printf 'a=${HARBOR_TEST_Z:-} # c\n' > "$_c10t/canary"
[ "$(_c10_lex "$_c10t/canary" | cut -f2-)" = 'a=${HARBOR_TEST_Z:-} ' ] \
  || bad test.knobs-cleared "its lexer cannot read a one-line script, so every suite would read as empty"
_c10_pass="$(sed -n "s/^T_PASS_ENV='\\([^']*\\)'.*/\\1/p" "$ROOT/tests/lib/core.sh" 2>/dev/null)"
# The knobs: every `${HARBOR_<NAME>` + a default operator in a shell program the repo ships.
for _c10p in "$ROOT"/bin/* "$ROOT"/hooks/* $(_engines) "$ROOT"/skills/*/bin/*; do
  [ -f "$_c10p" ] || continue
  [ -L "$_c10p" ] && continue   # a rename shim (harbor#961): its knobs are its target's, read under the new name
  case "${_c10p##*/}" in *-test.sh|*-fixture.sh) continue ;; *.sh) ;; *.*) continue ;;
    *) case "$(head -1 "$_c10p")" in '#!'*sh*) ;; *) continue ;; esac ;; esac
  _c10_lex "$_c10p" | cut -f2- | grep -oE '[$][{]HARBOR_[A-Z0-9_]+:?[-+=?]' \
    | sed -e 's/^..//' -e 's/:*[-+=?]$//' | sort -u | sed "s#^#${_c10p##*/}	#"
done > "$_c10t/knobs"
_c10_src() { # <file> — the fixtures it sources under tests/, one path per line (not the harness)
  _c10_lex "$1" | cut -f2- | grep -E '(^|[;&|[:space:]])[.][[:space:]]' | grep -oE '[A-Za-z0-9_.-]+[.]sh' \
    | while IFS= read -r _c10b; do
      case "$_c10b" in core.sh) continue ;; esac
      for _c10c in "${1%/*}/$_c10b" "$ROOT/tests/lib/$_c10b" "$ROOT"/tests/*/"$_c10b" "$ROOT"/tests/*/*/"$_c10b"; do
        [ -f "$_c10c" ] && { printf '%s\n' "$_c10c"; break; }
      done
    done
}
grep -vE '^[[:space:]]*(#|$)' "$ROOT/contracts/suites.txt" 2>/dev/null > "$_c10t/suites"
while IFS= read -r _c10s; do
  case "$_c10s" in */*) _c10f="$ROOT/$_c10s" ;; *) _c10f="$ROOT/bin/$_c10s" ;; esac
  [ -f "$_c10f" ] || continue
  # The suite, then the fixtures it sources, two levels deep, each tagged with its file.
  { _c10_src "$_c10f"; _c10_src "$_c10f" | while IFS= read -r _c10x; do _c10_src "$_c10x"; done; } \
    | awk '!seen[$0]++' > "$_c10t/fx"
  { _c10_lex "$_c10f" | sed "s#^#${_c10f#"$ROOT"/}	#"
    while IFS= read -r _c10x; do _c10_lex "$_c10x" | sed "s#^#${_c10x#"$ROOT"/}	#"; done < "$_c10t/fx"
  } > "$_c10t/code"
  _c10h=no
  _c10_lex "$_c10f" | cut -f2- | grep -E '(^|[;&|[:space:]])[.][[:space:]]' | grep -qE '(^|[/"[:space:]])core[.]sh' \
    && cut -f3- "$_c10t/code" | grep -qE '(^|[;&|[:space:]])t_init([;&|[:space:]]|$)' && _c10h=yes
  awk -F'\t' -v suite="${_c10f#"$ROOT"/}" -v harness="$_c10h" -v pass=" $_c10_pass " '
    function word(s, v,   p, r) {  # 1 when v occurs in s as a whole name
      r = s
      while ((p = index(r, v)) > 0) {
        if ((p == 1 || substr(r, p - 1, 1) !~ /[A-Za-z0-9_]/) && substr(r, p + length(v), 1) !~ /[A-Za-z0-9_]/) return 1
        r = substr(r, p + length(v))
      }
      return 0
    }
    function assigns(s, v,   i, n, c, dq, dp, k, rest) {  # 1 when a statement in s is only assignments, one to v
      n = split(s, st, /;|&&|[|][|]|[|]|[(]|[)]|[{]|[}]|(^|[[:space:]])(then|do|else)[[:space:]]/)
      for (k = 1; k <= n; k++) {
        rest = st[k]; sub(/^[[:space:]]+/, "", rest); sub(/^export[[:space:]]+/, "", rest)
        hit = 0
        while (match(rest, /^[A-Za-z_][A-Za-z0-9_]*=/)) {
          if (substr(rest, 1, RLENGTH - 1) == v) hit = 1
          rest = substr(rest, RLENGTH + 1); dq = 0; dp = 0
          for (i = 1; i <= length(rest); i++) {
            c = substr(rest, i, 1)
            if (c == "\\") { i++; continue }
            if (c == "\"") { dq = !dq; continue }
            if (c == "$" && substr(rest, i + 1, 1) == "(") { dp++; i++; continue }
            if (c == ")" && dp > 0) { dp--; continue }
            if (!dq && !dp && c ~ /[[:space:]]/) break
          }
          rest = substr(rest, i); sub(/^[[:space:]]+/, "", rest)
        }
        if (hit && rest == "") return 1
      }
      return 0
    }
    function runs(p,   i, r, k, e, v, pre, w) {  # 1 when the code runs the program p (directly or through a variable)
      for (i = 1; i <= last; i++) {
        r = code[i]
        while ((k = index(r, "/" p)) > 0) {
          e = substr(r, k + length(p) + 1, 1)
          if (e !~ /[A-Za-z0-9_.-]/) {
            pre = substr(r, 1, k - 1)
            if (pre ~ /(^|[^A-Za-z0-9_])(sh|bash|dash|exec)[[:space:]]+(-[A-Za-z]+[[:space:]]+)*"?[^[:space:]"]*$/ \
                || pre ~ /(^|[;&|(!]|then[[:space:]]|do[[:space:]])[[:space:]]*"?[^[:space:]"=]*$/) return 1
            if (match(pre, /[A-Za-z_][A-Za-z0-9_]*="?[^[:space:]"]*$/)) {
              v = substr(pre, RSTART); sub(/=.*/, "", v); via[v] = 1
            }
          }
          r = substr(r, k + 1)
        }
      }
      for (v in via) for (i = 1; i <= last; i++) {
        w = code[i]
        if (w ~ ("(^|[^A-Za-z0-9_])(sh|bash|dash|exec)[[:space:]]+(-[A-Za-z]+[[:space:]]+)*\"?[$][{]?" v "([^A-Za-z0-9_]|$)") \
            || w ~ ("(^|[;&|(!]|then[[:space:]]|do[[:space:]])[[:space:]]*\"?[$][{]?" v "[}]?\"?([[:space:]]|$)")) { delete via; return 1 }
      }
      delete via
      return 0
    }
    FILENAME == ARGV[1] { knob[$1] = knob[$1] " " $2; next }
    { f[NR] = $1; ln[NR] = $2; code[NR] = substr($0, length($1) + length($2) + 3); last = NR }
    END {
      for (i = 1; i <= last; i++) {
        if (f[i] == suite && tinit == 0 && code[i] ~ /(^|[;&|[:space:]])t_init([;&|[:space:]]|$)/) tinit = ln[i]
        if (code[i] ~ /(^|[;&|[:space:](])unset[[:space:]]/) { s = code[i]; sub(/.*unset[[:space:]]/, "", s); nu = split(s, U, /[^A-Za-z0-9_]+/); for (u = 1; u <= nu; u++) cleared[U[u]] = 1 }
      }
      for (p in knob) {
        if (!runs(p)) continue
        nk = split(knob[p], K, " ")
        for (j = 1; j <= nk; j++) {
          v = K[j]; if (v == "" || done[v]) continue
          if (harness == "yes" && index(pass, " " v " ") == 0) continue
          if (cleared[v]) continue
          set = 0; for (i = 1; i <= last && !set; i++) if (assigns(code[i], v)) set = 1
          if (set) continue
          done[v] = 1
          printf "%s runs %s, which reads %s unset by default, and %s — unset it at the top (harbor#773)\n", suite, p, v, \
            (harness == "yes" ? "t_init passes it through (T_PASS_ENV) and the suite never clears it" : "the suite is off the harness and never clears it")
        }
      }
      if (harness != "yes") exit
      for (i = 1; i <= last; i++) {
        if (f[i] == suite && ln[i] <= tinit) continue
        r = code[i]
        while (match(r, /[$][{]?HARBOR_[A-Z0-9_]+/)) {
          v = substr(r, RSTART, RLENGTH); sub(/^[$][{]?/, "", v); r = substr(r, RSTART + RLENGTH)
          if (index(pass, " " v " ") || seen[f[i] SUBSEP v]) continue
          set = 0
          for (a = 1; a <= i && !set; a++) if (f[a] == f[i] && ln[a] <= ln[i] && (assigns(code[a], v) || (a < i && code[a] ~ ("(^|[^A-Za-z0-9_])" v "=")))) set = 1
          if (set) continue
          seen[f[i] SUBSEP v] = 1
          printf "%s:%s reads %s after t_init cleared it — read it before t_init (harbor#773)\n", f[i], ln[i], v
        }
      }
    }' "$_c10t/knobs" "$_c10t/code" >> "$_c10t/msgs"
done < "$_c10t/suites"
: >> "$_c10t/msgs"; while IFS= read -r _c10m; do bad test.knobs-cleared "$_c10m"; done < "$_c10t/msgs"
say "  $(grep -c . "$_c10t/suites") suites, $(cut -f2 "$_c10t/knobs" | sort -u | grep -c .) HARBOR_* knobs read with a default, T_PASS_ENV: ${_c10_pass:-none}."
rm -rf "$_c10t"
}

# ── T1 · docs/generated/status.md is generated and current ────────────────────────────────
# A count in prose is a copy of a fact in the code, and copies drift while reading correct.
rule_T1() {
rule "doc.status-generated docs/generated/status.md is regenerated, not hand-edited (the single source for counts)"
# --check-fast: the linter runs on every commit, and the full check RUNS all
# three suites (minutes). CI runs the full one, so a suite that silently stops
# reporting is still caught — at push time rather than at commit time.
if _export_tree docs/generated/status.md docs/reports/platform-build-tickets.md; then
  printf '  (skipped: docs/generated/status.md is dev-layer and this tree carries none of the dev layer, so there is no docs/generated/status.md to judge)\n'
else
  sh "$ROOT/bin/status-generate.sh" --check-fast >/dev/null 2>&1 \
    || bad doc.status-generated "docs/generated/status.md is stale — run: sh bin/status-generate.sh --apply"
fi
}

rule_F9() {
rule "test.negative-has-control a NEGATIVE assertion on a tool's prose needs a positive control (harbor#145)"
# `grep -q 'phrase' && bad || ok` PASSES after a reword (harbor#142), so a positive assertion on the same phrase
# must exist in the same file (harbor#145). Only pipeline-fed greps: a grep of a FILE reads code shape.
# tests/ spell it t_hasnt / t_has; only the suites moved by harbor#961 are read, via renames.tsv.
_nhc_moved="$(awk -F'\t' -v R="$ROOT" '$1 ~ /^rename-/ && $2 ~ /^tests\/[^\/]+\/[^\/]+-test\.sh$/ { print R "/" $3 }' "$ROOT/standards/naming/renames.tsv" 2>/dev/null)"
# shellcheck disable=SC2086 # the moved list is one path a line, none with a space
for f in "$ROOT"/bin/*-test.sh "$ROOT"/tests/*/*-test.sh $_nhc_moved "$ROOT"/hooks/*/*.test.sh; do
  [ -f "$f" ] || continue
  # Phrase from every pipeline-fed `grep -q` whose assertion reaches `&& bad` within two lines.
  # Same-line first, and `--` is part of the invocation (PR #237). Line continuations are joined first,
  # or a positive control split over two lines is invisible.
  _f9_j="${TMPDIR:-/tmp}/f9j.$$"
  awk '{ l=$0; while (l ~ /\\$/ && (getline n) > 0) { sub(/\\$/, "", l); sub(/^[ \t]+/, "", n); l = l " " n } print l }' "$f" > "$_f9_j"
  _f9_neg="$(awk '
    /(^|[;[:space:]])t_hasnt / {
      q = "(\"[^\"]*\"|\x27[^\x27]*\x27)"
      if (match($0, "t_hasnt +" q " +" q " +" q)) {
        s = substr($0, RSTART, RLENGTH)
        if (match(s, q "$")) { ph = substr(s, RSTART + 1, RLENGTH - 2); if (ph != "") print ph }
      }
      next
    }
    /\| *grep -q/ && !/grep -q[^\x27"]*[a-z]\.sh/ {
      line=$0; ph=""
      if (match(line, /grep -q[EFqi]*( +--)? *\x27[^\x27]+\x27/)) { ph=substr(line, RSTART, RLENGTH); sub(/grep -q[EFqi]*( +--)? *\x27/, "", ph); sub(/\x27$/, "", ph) }
      else if (match(line, /grep -q[EFqi]*( +--)? *"[^"]+"/)) { ph=substr(line, RSTART, RLENGTH); sub(/grep -q[EFqi]*( +--)? *"/, "", ph); sub(/"$/, "", ph) }
      if (ph != "") {
        if (line ~ /&& *bad|&& *no /) { print ph; pend=""; next }
        if (line ~ /&& *ok/)          { pend=""; next }
        pend=ph; nl=NR+2; next
      }
    }
    pend != "" && NR <= nl { if ($0 ~ /&& *bad|&& *no /) { print pend; pend="" } else if ($0 ~ /&& *ok/) { pend="" } }
    pend != "" && NR > nl { pend="" }
  ' "$_f9_j" | sort -u)"
  [ -n "$_f9_neg" ] || { rm -f "$_f9_j"; continue; }
  printf '%s\n' "$_f9_neg" | while IFS= read -r _ph; do
    [ -n "$_ph" ] || continue
    # PROSE ONLY: two or more words of 2+ letters after punctuation, whatever the case. A regex
    # metacharacter disqualifies (a pattern is a contract); a "$VAR" reference stays in scope (PR #237).
    case "$_ph" in
      '$'*) ;;                                    # a variable — the good shape, still checked
      *[\\\(\)\[\]\|\^\$\*\+\?]*) continue ;;     # a regex, not a wording
      *) _f9_words=0
         for _f9_w in $_ph; do
           _f9_w="$(printf '%s' "$_f9_w" | tr -cd 'A-Za-z')"
           [ "${#_f9_w}" -ge 2 ] && _f9_words=$((_f9_words + 1))
         done
         [ "$_f9_words" -ge 2 ] || continue ;;
    esac
    # THE KEY IS THE VARIABLE, WHEN THERE IS ONE: in "$_FV_HDR--live" no positive can assert the literal,
    # and the wording that can rot is the variable.
    _f9_key="$_ph"
    case "$_ph" in
      *'$'*) _f9_key="$(printf '%s' "$_ph" | sed -n 's/.*\(\$[A-Za-z_][A-Za-z0-9_]*\).*/\1/p')"
             [ -n "$_f9_key" ] || _f9_key="$_ph" ;;
    esac
    # The positive must assert the token (a t_has needle, or a grep -q with `&& ok`); a line that merely
    # holds it kept a dead negative green.
    if ! awk -v k="$_f9_key" '
      function pat(l,   q) {
        q = "(\"[^\"]*\"|\x27[^\x27]*\x27)"
        if (match(l, "grep -[A-Za-z]*q[A-Za-z]*( +--)? *" q)) { l = substr(l, RSTART, RLENGTH); sub(/^grep -[A-Za-z]*q[A-Za-z]*( +--)? */, "", l); return l }
        return ""
      }
      /(^|[;[:space:]])t_has / {
        q = "(\"[^\"]*\"|\x27[^\x27]*\x27)"
        # past the label: the haystack may nest quotes, so only the label is cut away
        if (match($0, "t_has +" q)) { if (index(substr($0, RSTART + RLENGTH), k)) { f = 1; exit } }
      }
      { ph = pat($0) }
      ph != "" && index(ph, k) { if ($0 ~ /&& *ok/) { f = 1; exit } if ($0 !~ /&& *(bad|no) /) { pend = 1; nl = NR + 2 }; next }
      pend && NR <= nl { if ($0 ~ /&& *ok/) { f = 1; exit } if ($0 ~ /&& *(bad|no) /) pend = 0 }
      pend && NR > nl { pend = 0 }
      END { exit !f }
    ' "$_f9_j"; then
      printf 'F9-MISS\t%s\t%s\n' "${f#"$ROOT"/}" "$_ph"
    fi
  done > "${TMPDIR:-/tmp}/f9.$$"
  while IFS="$(printf '\t')" read -r _tag _file _phrase; do
    [ "${_tag:-}" = "F9-MISS" ] || continue
    bad test.negative-has-control "$_file asserts a phrase is ABSENT with no positive control on it: '$_phrase' — reword the message and this assertion passes forever while nothing is checked"
  done < "${TMPDIR:-/tmp}/f9.$$"
  rm -f "${TMPDIR:-/tmp}/f9.$$" "$_f9_j"
done
}

rule_T1b() {
rule "doc.site-generated docs/index.html builds from docs/src with no unknown hole (harbor#1197)"
# docs/index.html is derived from the repo, so --check runs here: CI workflow edits are agent-denied and
# pre-commit catches it earlier. Full --check, no fast variant: it takes seconds.
# harbor#1197: the page is not committed, so --check builds to a temp path and fails on an error or unknown hole.
_ds="$(sh "$ROOT/bin/doc-index-generate.sh" --check 2>&1)" \
  || bad doc.site-generated "docs/index.html cannot be built: $(printf '%s\n' "$_ds" | grep -m1 'FAIL' | sed 's/^ *FAIL: //') — run: sh bin/doc-index-generate.sh --check"
}

# ── H1 · a colour token defined for light is redefined in every dark branch ──
# An omission can look identical in light mode. Only values that ARE colours count, and a file with no dark
# branch is fine. Brace depth, not proximity, decides what a dark block encloses.
rule_H1() {
rule "doc.dark-tokens every colour token has a value in each dark branch its file declares"
for f in "$ROOT"/docs/*.html "$ROOT"/bin/*.sh $(_engines) "$ROOT"/skills/*/bin/*.sh "$ROOT"/build/*.html; do
  [ -f "$f" ] || continue
  # vendor/ is not ours to lint (the V1 argument, one rule over).
  case "$f" in "$ROOT"/vendor/*) continue ;; esac
  # A *-test.sh IS EXEMPT AS A CLASS: its fixtures hold CSS that fails the rule on purpose.
  case "$(basename "$f")" in *-test.sh) continue ;; esac
  # A FILE THAT EMITS A STYLESHEET: without the <style> half the rule scans its own source.
  grep -q '<style' "$f" 2>/dev/null || continue
  grep -qE ':root[[:space:]]*\{' "$f" 2>/dev/null || continue
  # ONE parse, captured: two copies of a parser drift and the report disagrees with the verdict.
  _h1out="$(LC_ALL=C awk '
    function iscolour(v) {
      return (v ~ /#[0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]/ || v ~ /rgba?\(/ ||
              v ~ /hsla?\(/ || v ~ /oklch\(/ || v ~ /oklab\(/ || v ~ /color\(/)
    }
    { buf = buf $0 "\n" }
    END {
      n = length(buf); depth = 0; sel = ""; nblk = 0
      for (i = 1; i <= n; i++) {
        c = substr(buf, i, 1)
        if (c == "{") {
          depth++
          dark[depth] = (sel ~ /prefers-color-scheme/ && sel ~ /dark/) ||
                        (sel ~ /data-theme=.?dark/)
          if (depth > 1 && dark[depth-1]) dark[depth] = 1
          root[depth] = (sel ~ /:root/); body[depth] = ""; sel = ""
          continue
        }
        if (c == "}") {
          if (depth > 0) {
            if (root[depth]) {
              if (dark[depth]) nblk++
              b = body[depth]
              while (match(b, /--[A-Za-z0-9_-]+[[:space:]]*:[^;}]*/)) {
                decl = substr(b, RSTART, RLENGTH); b = substr(b, RSTART + RLENGTH)
                name = substr(decl, 1, index(decl, ":") - 1)
                sub(/[[:space:]]+$/, "", name)
                val = substr(decl, index(decl, ":") + 1)
                if (!iscolour(val)) continue
                if (dark[depth]) seen[nblk "|" name] = 1; else light[name] = 1
              }
            }
            depth--
          }
          sel = ""; continue
        }
        sel = sel c
        if (length(sel) > 400) sel = substr(sel, length(sel) - 300)
        for (d = 1; d <= depth; d++) if (root[d]) body[d] = body[d] c
      }
      if (nblk == 0) exit 0
      for (name in light)
        for (k = 1; k <= nblk; k++)
          if (!((k "|" name) in seen)) printf "%s in dark branch %d of %d\n", name, k, nblk
    }
  ' "$f")"
  [ -n "$_h1out" ] || continue
  # Report and tally read the SAME capture, outside any pipeline, or FAIL is lost in the subshell.
  _vmode doc.dark-tokens
  [ "$_ADV_M" = shadow ] || printf '%s\n' "$_h1out" | sed "s|^|  $_ADV_L [doc.dark-tokens] ${f#$ROOT/}: |;s|\$| has no value|" >&2
  _vtally doc.dark-tokens 1
done
}

# ── T2 · no other document restates a countable fact ───────────────────────
# Link to docs/generated/status.md instead. Only its counts in numeral form; dated records keep their
# numbers, because they are accounts of the past.
rule_T2() {
rule "doc.counts-in-status-only only docs/generated/status.md states a countable fact in numerals (link to it instead)"
# `[[:space:]]+`, not a literal space: two spaces or a table cell walked past the rule.
# A newline is out of reach of a line-oriented grep anyway.
COUNTABLE='[0-9]+[[:space:]]+(lint rules|vendored skills|frozen contracts|floor guards|marker fixtures)'
_vmode doc.counts-in-status-only
for f in "$ROOT"/*.md "$ROOT"/contracts/*.md "$ROOT"/docs/explanation/*.md; do
  [ -f "$f" ] || continue
  b="$(basename "$f")"
  # docs/generated/status.md is the source. docs/explanation/admission-baseline.md and docs/reports/qa-plan.md are dated records of what
  # was true at each pass — their numbers are evidence, not claims about now.
  case "$b" in docs/generated/status.md|docs/explanation/admission-baseline.md|docs/reports/qa-plan.md) continue ;; esac
  grep -nEi "$COUNTABLE" "$f" 2>/dev/null | grep -v 'docs/generated/status.md' | head -3 \
    | while IFS= read -r hit; do
        [ -n "$hit" ] && _advp '  VIOLATION [doc.counts-in-status-only] %s restates a docs/generated/status.md count: %s\n' "${f#$ROOT/}" "$(printf '%s' "$hit" | cut -c1-90)" >&2
      done
  if grep -qEi "$COUNTABLE" "$f" 2>/dev/null; then _vtally doc.counts-in-status-only 1; fi
done
}

# ── T4 · no document names a GitHub repo that does not exist ───────────────
# Checked offline, not through `gh`: a network call in CI or pre-commit is a flake.
rule_T4() {
rule "doc.repos-exist documents name only repos that exist (VytCepas/*)"
# The existence proof is docs/reference/citations.md, 2xx/3xx rows only (harbor#86), not a list typed here.
# Read the VIA column: private repos answer 200 to `gh` and 404 to `curl`.
_t4_cited="$(grep -E '^\| `https://github\.com/VytCepas/[^`]+` \| *[23][0-9][0-9] ' "$ROOT/docs/reference/citations.md" 2>/dev/null \
             | sed -E 's|.*github\.com/VytCepas/([A-Za-z0-9_.-]+).*|\1|' | sort -u | tr '\n' '|' | sed 's/|$//')"
# Repos that exist and no document cites by URL live in contracts/repos-uncited.txt (harbor#999).
# Remove a row once a repo is renamed, or the list certifies a name nothing uses.
_t4_uncited="$(grep -vE '^[[:space:]]*(#|$)' "$ROOT/contracts/repos-uncited.txt" 2>/dev/null | tr -d ' \t' | grep -E '^[A-Za-z0-9_.-]+$' | tr '\n' '|' | sed 's/|$//')"
KNOWN_REPOS="$_t4_cited${_t4_cited:+${_t4_uncited:+|}}$_t4_uncited"
for f in "$ROOT"/*.md "$ROOT"/contracts/*.md "$ROOT"/docs/explanation/*.md; do
  [ -f "$f" ] || continue
  # Trailing sentence punctuation is stripped: `.` is a repo name character.
  for r in $(grep -oE 'VytCepas/[A-Za-z0-9_.-]+' "$f" 2>/dev/null | sed 's|VytCepas/||' \
             | sed 's/[.,;:!?]*$//' | sort -u); do
    printf '%s' "$r" | grep -qE "^($KNOWN_REPOS)$" && continue
    # A line that NEGATES the repo is the fix, not the defect. The trailing boundary keeps `<owner>/helm` off
    # `<owner>/helm-<suffix>`; `\.?` lets a sentence-ending dot be a boundary.
    grep -nE "VytCepas/$r\.?([^A-Za-z0-9_.-]|\$)" "$f" | grep -qviE 'no |never|not a fork|does not exist|~~' \
      && bad doc.repos-exist "${f#$ROOT/} names a repo that does not exist: VytCepas/$r"
  done
done
}

# ── T5 · the CLI is `harbor`; nothing describes a `helm` command ───────────
# standards/naming.md §6.4: helm is the layer; a `helm` binary collides with Kubernetes, whose uninstall
# prod_guard.py blocks.
rule_T5() {
rule "doc.no-legacy-cli the CLI is \`harbor\` — no document describes a \`helm\` command"
# Only verbs that can mean Harbor alone are flagged (harbor#83): contracts/cli.md verbs minus the Kubernetes
# helm verbs. An ambiguous `helm status` is left; "the `helm` command" always fires.
_t5_k8s='completion|create|dependency|docs|env|get|help|history|install|lint|list|package|plugin|pull|push|registry|repo|rollback|search|show|status|template|test|uninstall|upgrade|verify|version'
_t5_verbs="$(grep -E '^\| `harbor [a-z-]+` \|' "$ROOT/contracts/cli.md" 2>/dev/null \
             | sed -E 's/^\| `harbor ([a-z-]+)`.*/\1/' | grep -vxE "$_t5_k8s" \
             | sort -u | tr '\n' '|' | sed 's/|$//')"
if [ -z "$_t5_verbs" ]; then
  # No contract to derive from ⇒ fall back to the OLD broad pattern. Fail toward
  # noise, never toward silence: a rule that quietly stops checking because its
  # input moved is worse than one that over-reports, and the fallback is visible.
  _t5_verbs='[a-z]+'
  printf '  (T5: no verb table in contracts/cli.md — falling back to the broad pattern)\n'
fi
for f in "$ROOT"/*.md "$ROOT"/contracts/*.md "$ROOT"/docs/explanation/*.md; do
  [ -f "$f" ] || continue
  # naming.md records the decision; docs/reports/rejected-approaches.md records the REJECTED alternative
  case "$(basename "$f")" in naming.md|docs/reports/rejected-approaches.md) continue ;; esac
  # A backticked `helm` followed by one of HARBOR'S verbs, or "the `helm` command".
  grep -nE "\`helm ($_t5_verbs)([^a-z]|\$)|the \`helm\` command" "$f" 2>/dev/null \
    | grep -qviE 'not |never|~~|instead of' \
    && bad doc.no-legacy-cli "${f#$ROOT/} describes a \`helm\` CLI — the binary is \`harbor\` (standards/naming.md §6.4)"
done
}

# ── T8 · every upstream hook has a disposition ─────────────────────────────
# docs/reference/coverage.md makes a gap visible: an OPEN row passes, a missing row does not.
rule_T8() {
rule "doc.coverage-row-per-hook every upstream hook has a row in docs/reference/coverage.md (gaps must be visible)"
_mir="${HARBOR_LINT_UPSTREAM_MIRROR:-$HOME/.harbor-upstream}"
_up="$_mir"
for _d in "$_mir"/*/install/hooks; do [ -d "$_d" ] && { _up="$_d"; break; }; done
if [ -d "$_up" ] && [ -f "$ROOT/docs/reference/coverage.md" ]; then
  for h in "$_up"/*.hook.*; do
    [ -f "$h" ] || continue
    n="$(basename "$h")"; n="${n%%.hook.*}"
    grep -qF "\`$n\`" "$ROOT/docs/reference/coverage.md" \
      || bad doc.coverage-row-per-hook "upstream hook with no disposition in docs/reference/coverage.md: $n"
  done
elif [ ! -d "$_up" ]; then
  printf '  (skipped: no upstream mirror at %s)\n' "$_up"
fi
}

# ── T7 · every external citation is on the verified list ───────────────────
# Offline: was this URL ever verified (bin/doc-cite-verify.sh does the network half); fixtures are skipped.
# `_fx` below is the ONE list: doc-cite-verify.sh reads that very line out of this file. Edit it here.
rule_T7() {
rule "doc.urls-cited every external URL a doc cites is listed in docs/reference/citations.md"
# Not citations: a URL with `*` (harbor#255), a `<NAME>` or `$1` placeholder, a quoted command operand,
# and a googleapis.com/auth/ OAuth scope. Skipping code spans was rejected: real citations sit in them.
# Bare product hostnames are answered by annotation in citations.md. _fx is defined at the top.
_t7_tmp="${TMPDIR:-/tmp}/harbor-t7.$$"
# Tracked .md when this is a checkout; a plain walk otherwise, so the rule can be
# pointed at a fixture tree via HARBOR_SCOPE_ROOT the way X6 uses HARBOR_SCOPE_FLEET_FILE.
_t7_files() {
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    (cd "$ROOT" && git ls-files '*.md' ':!vendor/*' ':!docs/reference/citations.md' 2>/dev/null | sed "s|^|$ROOT/|")
  else
    find "$ROOT" -name '*.md' -not -path '*/vendor/*' -not -name 'docs/reference/citations.md' 2>/dev/null
  fi
  # The access cards are private data (harbor#1149), so where the register exists they are judged
  # in place, as they were when they sat in the tree; where it does not, the rule says it skipped them.
  [ -z "$_t7_acc" ] || find "$_t7_acc" -maxdepth 1 -name '*.md' 2>/dev/null
}
_t7_acc=''
# The resolver beside this script, not $ROOT/bin: a HARBOR_SCOPE_ROOT fixture holds no scope-roots.sh, and the
# resolver would then read the fixture's table instead of its own.
_t7_acc="$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --access 2>/dev/null || :)"
[ -n "$_t7_acc" ] || printf '  (skipped: no private layer, so the access cards were not scanned)\n'
# An empty register would make the case patterns below read /*.md, which is every file.
_t7_accp="${_t7_acc:-/no-access-register}"
# The ledger is docs/reference/citations.md plus the private layer's citations.md: the rows for hosts core does not name (harbor#1149).
# Read beside the core file, never instead of it; absent is the core ledger alone.
_t7_pcit="$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --private 2>/dev/null || :)"
[ -z "$_t7_pcit" ] || _t7_pcit="$_t7_pcit/citations.md"
if [ -f "$ROOT/docs/reference/citations.md" ]; then
  cat "$ROOT/docs/reference/citations.md" > "$_t7_tmp.cit"
  [ -z "$_t7_pcit" ] || [ ! -f "$_t7_pcit" ] || cat "$_t7_pcit" >> "$_t7_tmp.cit"
  _t7_files > "$_t7_tmp.files" 2>/dev/null || : > "$_t7_tmp.files"
  : > "$_t7_tmp.url"; : > "$_t7_tmp.host"
  # BARE HOSTNAMES TOO (harbor#82). The right-hand boundary and email exclusion stop `permissions.deny` matching;
  # the TLD list omits `.sh` and `.md`. Card route fields are skipped (check-routes.sh verifies them), prose is not.
  # The field list is read from the checker; unreadable means no carve-out, so failure is stricter.
  _t7_routes=''
  if [ -f "$ROOT/skills/access-ledger/bin/check-routes.sh" ]; then
    # OPTIONAL_FIELDS too: `ui-hosts:` is a route field a card may omit, and its hosts are addresses (harbor#1507).
    _t7_routes="$(awk "/^(REQUIRED|OPTIONAL)_FIELDS='/,/'[[:space:]]*\$/" \
        "$ROOT/skills/access-ledger/bin/check-routes.sh" 2>/dev/null \
      | tr -d "'" | sed -E 's/^(REQUIRED|OPTIONAL)_FIELDS=//' \
      | awk 'NF { printf "%s%s", sep, $1; sep = "|" }')"
  fi
  while IFS= read -r _f; do
    [ -f "$_f" ] || continue
    # The file the extractors actually read. For a card it is a filtered copy;
    # for everything else it is the file itself, so the default corpus is
    # untouched by this block.
    _t7_src="$_f"
    case "$_f" in
      "$_t7_accp"/DISPATCH.md|"$_t7_accp"/ACCOUNTS.md)
        # DISPATCH.md and ACCOUNTS.md are generated from the cards: their table rows are skipped, their prose is not.
        _t7_src="$_t7_tmp.card"
        grep -v '^[[:blank:]]*|' "$_f" > "$_t7_src" 2>/dev/null || : > "$_t7_src" ;;
      "$_t7_accp"/*.md)
        if [ -n "$_t7_routes" ]; then
          _t7_src="$_t7_tmp.card"
          grep -vE "^[[:blank:]]*($_t7_routes):" "$_f" > "$_t7_src" 2>/dev/null \
            || : > "$_t7_src"
        fi ;;
    esac
    grep -ohE 'https?://[^ )>"`]+' "$_t7_src" 2>/dev/null >> "$_t7_tmp.url"
    awk '
      /^[[:space:]]*```/ { infence = !infence; next }
      infence { next }
      {
        line = $0
        gsub(/https?:\/\/[^ )>"`]+/, " ", line)          # the URL half already has these
        gsub(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+/, " ", line)  # an email is not a citation
        while (match(line, /[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9-]+)*\.(com|org|net|io|dev|ai|app|cloud|edu|gov|co|uk|de|lt|eu|info|tech)([^A-Za-z0-9.-]|$)/)) {
          tok = substr(line, RSTART, RLENGTH)
          sub(/[^A-Za-z0-9]$/, "", tok)
          print tok
          line = substr(line, RSTART + RLENGTH)
        }
      }' "$_t7_src" 2>/dev/null >> "$_t7_tmp.host"
  done < "$_t7_tmp.files"
  rm -f "$_t7_tmp.card"
  for u in $(sed 's/[.,;]*$//' "$_t7_tmp.url" | grep -vE "$_fx" | sort -u); do
    grep -qF "$u" "$_t7_tmp.cit" \
      || bad doc.urls-cited "cited but never verified: $u (add it via sh bin/doc-cite-verify.sh)"
  done
  # A host already appearing anywhere in the ledger — including inside a listed
  # URL — counts as listed. Otherwise every doc naming `github.com` would owe a
  # row for a host the file already carries thirty times.
  for h in $(grep -vE "$_fx" "$_t7_tmp.host" 2>/dev/null | sort -u); do
    grep -qF "$h" "$_t7_tmp.cit" \
      || bad doc.urls-cited "cited as a bare hostname and never verified: $h (add it via sh bin/doc-cite-verify.sh)"
  done
  rm -f "$_t7_tmp.files" "$_t7_tmp.url" "$_t7_tmp.host" "$_t7_tmp.cit"
fi
}

# ── T6 · a "not taken" list must not name something we took ────────────────
# Prose in docs/reference/provenance.md restates a fact on disk (vendor/skills/<slug>), so check it against disk.
rule_T6() {
rule "skill.not-taken-consistent no document lists a skill as not-taken while vendor/skills/ holds it"
for f in "$ROOT"/*.md "$ROOT"/contracts/*.md "$ROOT"/docs/explanation/*.md; do
  [ -f "$f" ] || continue
  # The section runs from the NOT-taken heading to the next heading.
  sec="$(sed -n '/^## What was NOT taken/,/^## [^W]/p' "$f" 2>/dev/null)"
  [ -n "$sec" ] || continue
  # Only BACKTICKED names count as claims, so a correction note in prose does not fire.
  # PascalCase → the kebab-case directory convention (standards/naming.md).
  for n in $(printf '%s' "$sec" | grep -oE '`[A-Z][a-zA-Z]{3,}`' | tr -d '`' | sort -u); do
    slug="$(printf '%s' "$n" | sed 's/\([a-z0-9]\)\([A-Z]\)/\1-\2/g' | tr 'A-Z' 'a-z')"
    [ -d "$ROOT/vendor/skills/$slug" ] \
      && bad skill.not-taken-consistent "${f#$ROOT/} lists $n as not taken, but vendor/skills/$slug exists"
  done
done
}

# ── T6b · every vendored asset has an intake row (A4) ──────────────────────
# The check is bin/lint-adoption.sh, shared with the A4 falsifier. Guarded on vendor/skills existing,
# because fixture roots have none.
rule_T6b() {
rule "skill.vendor-provenance-row every vendor/skills/ directory has a row in its PROVENANCE, and vice versa"
if [ -d "$ROOT/vendor/skills" ] && [ -x "$ROOT/bin/lint-adoption.sh" ]; then
  _ac="$(sh "$ROOT/bin/lint-adoption.sh" 2>&1)" || {
    printf '%s\n' "$_ac" | while IFS= read -r _l; do
      case "$_l" in "  FAIL: "*) bad skill.vendor-provenance-row "${_l#  FAIL: }" ;; esac
    done
  }
fi
}

# ── T3 · every repo path a document cites resolves ─────────────────────────
# K1 does this for the constitution alone; the class is not constitution-specific.
rule_T3() {
rule "doc.paths-resolve every ./path cited by a tracked doc resolves (generalises K1)"
# Both `./` and `../`, every link on a line (grep -o; a greedy sed kept only the last), over every tracked .md
# (harbor#1149): a glob list left exported files unread. The export test reuses this; core names dev files in code
# font, never links them. _t3_deliberate holds the files that cite a dead path on purpose, by name.
_t3_deliberate='fixtures/memory/corpus/KNOWLEDGE/Research/dead-path-citer.md'
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  _t3_docs="$(git -C "$ROOT" -c core.quotePath=false ls-files -- '*.md' 2>/dev/null)"
else
  _t3_docs="$(cd "$ROOT" && find . -name .git -prune -o -type f -name '*.md' -print 2>/dev/null | sed 's#^\./##')"
fi
while IFS= read -r _t3_rel; do
  [ -n "$_t3_rel" ] && [ "$_t3_rel" != "$_t3_deliberate" ] || continue
  f="$ROOT/$_t3_rel"
  [ -f "$f" ] || continue
  [ -L "$f" ] && continue   # a rename shim reads relative to the wrong directory; its target is judged (harbor#961)
  d="$(dirname "$f")"
  # `set -f` around the loop ONLY: other rules need pathname expansion, and a link target with a glob
  # character would otherwise expand against cwd.
  set -f
  for p in $(grep -oE '\]\(\.\.?/[^)#]*' "$f" 2>/dev/null | sed 's/^](//' | sort -u); do
    [ -n "$p" ] || continue
    # RELATIVE TO THE CITING FILE, not to the repo root. `./marker.md` inside
    # contracts/README.md means contracts/marker.md — resolving it against $ROOT
    # made this rule fire on six correct links the first time it ran.
    [ -e "$d/$p" ] || bad doc.paths-resolve "${f#$ROOT/} cites a path that does not exist: $p"
  done
  set +f
done <<EOF_T3
$_t3_docs
EOF_T3
}

# ── X2 · the LIVE install must not drift from the repo ─────────────────────
# Stale copies broke the recovery path once; live state is not written here, ask the box (harbor#91).
# Advisory, and skipped without a live copy: a machine may be mid-deploy.
# ── X4 · the INSTALLED skill surface vs the governed one (advisory) ─────────
# Vendored and installed skills can differ unseen. Advisory like X2: the operator decides when to reconcile.
# Tier agreement matters most: a demoted skill still ambient live claims a saving never made.
rule_X4() {
rule "drift.skill-tier every installed skill has a governed counterpart, and their tiers agree"
_sk_live="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
if [ -d "$_sk_live" ]; then
  _x4_missing=0; _x4_tier=0; _x4_uninst=0; _x4_noskill=0; _x4_synced=0
  tier_of() { grep -q '^disable-model-invocation:[[:space:]]*true' "$1" 2>/dev/null && echo invoked || echo ambient; }
  for d in "$_sk_live"/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    # A dir with no top-level SKILL.md is never skipped silently: `synced/` (harness account sync) is counted,
    # any other is an advisory (harbor#527, #528).
    if [ ! -f "$d/SKILL.md" ]; then
      _x4_below="$(find "$d" -name SKILL.md 2>/dev/null | awk 'END { print NR+0 }')"
      if [ "$n" = synced ]; then
        _x4_synced="$_x4_below"
      else
        _adv drift.skill-tier "no-skill-md:$n"; _advm "  ADVISORY [drift.skill-tier] installed directory with no top-level SKILL.md, so it is not a skill X4 can compare: $n ($_x4_below SKILL.md below it)" >&2
        _x4_noskill=$(( _x4_noskill + 1 ))
      fi
      continue
    fi
    # CamelCase → kebab, then the squashed form too: `ArXiv` vendors as `arxiv`,
    # not `ar-xiv`, so a single mapping would report a false divergence.
    k="$(printf '%s' "$n" | sed -E 's/([a-z0-9])([A-Z])/\1-\2/g' | tr '[:upper:]' '[:lower:]')"
    ks="$(printf '%s' "$k" | tr -d '-')"
    src=""
    for cand in "$ROOT/vendor/skills/$k" "$ROOT/vendor/skills/$ks" "$ROOT/skills/$n" "$ROOT/skills/$k"; do
      [ -f "$cand/SKILL.md" ] && { src="$cand"; break; }
    done
    if [ -z "$src" ] && _pack_owns_skill "${_sk_live%/skills}" "$n"; then
      _x4_pack=$(( ${_x4_pack:-0} + 1 )); continue
    fi
    if [ -z "$src" ]; then
      _adv drift.skill-tier "ungoverned:$n"; _advm "  ADVISORY [drift.skill-tier] installed skill under no governed copy: $n" >&2
      _x4_missing=$(( _x4_missing + 1 )); continue
    fi
    _lt="$(tier_of "$d/SKILL.md")"; _st="$(tier_of "$src/SKILL.md")"
    if [ "$_lt" != "$_st" ]; then
      _adv drift.skill-tier "tier:$n"; _advm "  ADVISORY [drift.skill-tier] tier mismatch: $n is $_lt live but $_st in ${src#$ROOT/}" >&2
      _x4_tier=$(( _x4_tier + 1 ))
    fi
  done
  # The other direction: governed but never installed. Not a defect on its own —
  # a vendored skill may be deliberately unshipped — but silence about it is how
  # three of them sat unnoticed.
  for d in "$ROOT"/vendor/skills/*/; do
    [ -d "$d" ] || continue
    v="$(basename "$d")"; [ -f "$d/SKILL.md" ] || continue
    c="$(printf '%s' "$v" | awk -F- '{for(i=1;i<=NF;i++) printf "%s%s", toupper(substr($i,1,1)), substr($i,2)}')"
    cs="$(printf '%s' "$v" | tr -d '-')"
    _found=0
    for cand in "$_sk_live/$c" "$_sk_live/$v" "$_sk_live/$cs"; do
      [ -f "$cand/SKILL.md" ] && { _found=1; break; }
    done
    # Case-insensitive last resort: the live names differ from the vendored ones by
    # more than hyphens on this box (ArXiv/arxiv, ISA/isa).
    [ "$_found" -eq 0 ] && [ -n "$(find "$_sk_live" -maxdepth 1 -iname "$cs" -o -maxdepth 1 -iname "$c" 2>/dev/null)" ] && _found=1
    # A skill marked `harbor: DORMANT` is a decision, not a gap: an advisory nobody can clear trains
    # the reader to skim.
    if [ "$_found" -eq 0 ] && grep -q 'harbor:[[:space:]]*DORMANT' "$d/SKILL.md" 2>/dev/null; then
      _found=2   # not installed, deliberately — say so once, do not count it
      echo "  (X4) vendored and deliberately DORMANT, not a gap: $v"
    fi
    [ "$_found" -eq 0 ] && { _adv drift.skill-tier "uninstalled:$v"; _advm "  ADVISORY [drift.skill-tier] vendored but not installed: $v" >&2; _x4_uninst=$(( _x4_uninst + 1 )); }
  done
  [ "$(( _x4_missing + _x4_tier + _x4_uninst + _x4_noskill ))" -eq 0 ] \
    && echo "  installed and governed surfaces agree." \
    || echo "  $_x4_missing ungoverned, $_x4_tier tier mismatch(es), $_x4_uninst not installed, $_x4_noskill directory(ies) with no SKILL.md."
  [ "${_x4_pack:-0}" -eq 0 ] || echo "  ${_x4_pack} pack-owned skill(s) counted, not compared — each is tracked in its pack's repo."
  [ -d "$_sk_live/synced" ] && echo "  $_x4_synced harness-synced skill(s) under synced/ counted, not compared — the harness rewrites them on sync."
fi

# ── shared: how old is each side? (used by X2, X8 and CM3) ─────────────────
# A deliberate copy of alert-probe.sh mtime(): `stat -f` on GNU prints then fails, so digits or nothing.
# The repo side is dated from git (a worktree checkout restamps mtime and inverts the verdict, harbor#139);
# a dirty or untracked file keeps its mtime. Outside git this is _x8_mtime. Both are defined at the top.

# ── THE INSTALLER PAYLOADS, ENUMERATED ONCE ────────────────────────────────
# Derived from bin/*-install.sh, not named: two hand lists missed a third installer.
# The three payload spellings are each read where they live. _installer_payload is defined at the top.
}

rule_X2() {
rule "drift.config-bin the live ~/.claude/bin does not lag the repo"
# The config dir honours CLAUDE_CONFIG_DIR, as skill-install.sh does; HARBOR_DEPLOY_LIVE_DIR still wins.
# LIVEBIN is defined at the top.
# <checkout file> <live file> <path under ~/.claude>: the direction verdict bin/ and SUITE share (harbor#753).
_x2_side() {
  _x2_rm="$(_x8_repo_time "$1")"; _x2_lm="$(_x8_mtime "$2")"
  if [ -n "$_x2_rm" ] && [ -n "$_x2_lm" ] && [ "$_x2_lm" -gt "$_x2_rm" ]; then
    _adv drift.config-bin "live-newer:~/.claude/$3"; _advp "  ADVISORY [drift.config-bin] LIVE IS NEWER — this checkout lags the box; capture it, do NOT reinstall over it: ~/.claude/%s\\n" "$3"
  elif [ -n "$_x2_rm" ] && [ -n "$_x2_lm" ] && [ "$_x2_rm" -gt "$_x2_lm" ]; then
    _adv drift.config-bin "repo-newer:~/.claude/$3"; _advp "  ADVISORY [drift.config-bin] repo is newer — the box lags; run the installer that ships it: ~/.claude/%s\\n" "$3"
  else
    _adv drift.config-bin "undecidable:~/.claude/$3"; _advp "  ADVISORY [drift.config-bin] differs, direction UNDECIDABLE — read the diff before either copy: ~/.claude/%s\\n" "$3"
  fi
}
if [ -d "$LIVEBIN" ]; then
  for f in "$ROOT"/bin/*.sh $(_engines); do
    [ -f "$f" ] || continue
    b="$(basename "$f")"
    [ -f "$LIVEBIN/$b" ] || continue          # not deployed is a choice, not drift
    # A file no installer ships is UNOWNED, not orphaned (harbor#384): never advise removal, an alias may use it.
    # Direction cannot be told from `cmp`: a checkout behind main reports newer live copies as stale, and
    # reinstalling would put old guards over new ones (harbor#115).
    if ! cmp -s "$f" "$LIVEBIN/$b"; then
      if _installer_payload | tr ' ' '\n' | grep -Fxq "$b"; then
        _x2_side "$f" "$LIVEBIN/$b" "bin/$b"
      else
        _adv drift.config-bin "unowned:~/.claude/bin/$b"; _advp "  ADVISORY [drift.config-bin] UNOWNED: ~/.claude/bin/%s — no installer ships it there, so no install can refresh it and it is frozen at whatever version it was born with. Find what references it BEFORE removing it: this rule reads the two installer payloads and NOTHING else\\n" "$b"
      fi
    fi
  done
fi
# SUITE pairs (<checkout path>:<config-dir path>) do not keep bin/'s same-name layout, so the loop
# above never saw them. An installer ships every pair, so no UNOWNED arm. Parsed here, not in
# _installer_payload: its bare names would let X7 accept $DIR/core.sh for lib/core.sh (harbor#753).
_x2_cfg="${LIVEBIN%/bin}"
for _x2p in $(sed -n 's/^SUITE="\(.*\)"$/\1/p' $(_installers) 2>/dev/null); do
  case "$_x2p" in ?*:?*) ;; *) continue ;; esac
  _x2s="$ROOT/${_x2p%%:*}"; _x2d="${_x2p#*:}"
  [ -f "$_x2s" ] && [ -f "$_x2_cfg/$_x2d" ] || continue   # not deployed is a choice, not drift
  cmp -s "$_x2s" "$_x2_cfg/$_x2d" || _x2_side "$_x2s" "$_x2_cfg/$_x2d" "$_x2d"
done
}

# ── X2b · the OTHER install prefix, ~/.local/bin ────────────────────────────
# Says "differs", not "lags": the live copy has been the newer one, with work never landed here.
# Advisory: the subject is outside the repo.
rule_X2b() {
rule "drift.local-bin the ~/.local/bin installs do not differ from the repo"
# HARBOR_SCOPE_LOCAL_BIN, the name deploy-runtime-install.sh takes, so both can be pointed at one fixture (harbor#384).
_localbin="${HARBOR_SCOPE_LOCAL_BIN:-$HOME/.local/bin}"
if [ -d "$_localbin" ]; then
  # THE LIST IS READ, NOT TYPED: the one-word links come from contracts/shims.tsv (harbor#708) and the copied
  # payload from the installer. A copy such as `harbor` can go stale and lose verbs; a link cannot.
  _x2b_owned="$(sed 's/#.*//' "$ROOT/contracts/shims.tsv" 2>/dev/null \
    | awk -F'\t' 'NF >= 3 && $1 != "name" && $3 ~ /^bin\// { sub(/^bin\//, "", $3); printf "%s:%s ", $3, $1 }')"
  _x2b_stamp="${HARBOR_DEPLOY_LIVE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}/$(awk -F\" '/^STAMP_NAME=/{print $2; exit}' "$ROOT/bin/deploy-install-stamp.sh" 2>/dev/null || printf '.helm-install-stamp')"
  # access-github-app-install.sh's copies into ~/.local/bin (`put <bin/access-github-app file> "$BIN/<name>"`), read from its own put
  # lines: the gh shim lagged its #1381 fix for nine days and the sweep could not read 7 repos (2026-10-27). Compared
  # only (DIFFERS or DANGLING): their absence is the operator's choice not to install the App, never NEVER DEPLOYED.
  _x2b_app="$(awk '$1 == "put" && $3 ~ /^"\$BIN\// { d = $3; gsub(/"/, "", d); sub(/^\$BIN\//, "", d); printf "access-github-app/%s:%s ", $2, d }' "$ROOT/bin/access-github-app-install.sh" 2>/dev/null)"
  # source .sh -> installed one-word name
  for _pair in $_x2b_owned $_x2b_app; do
    _src="$ROOT/bin/${_pair%%:*}"
    _dst="$_localbin/${_pair#*:}"
    [ -f "$_src" ] || continue
    # A DANGLING LINK IS THE WORST STATE: `-f` follows it, so it once read like an absent file.
    if [ -L "$_dst" ] && [ ! -e "$_dst" ]; then
      _adv drift.local-bin "dangling:~/.local/bin/${_pair#*:}"; _advp "  ADVISORY [drift.local-bin] DANGLING: ~/.local/bin/%s points at %s, which does not exist — re-run the installer\\n" \
        "${_pair#*:}" "$(readlink "$_dst" 2>/dev/null || printf '?')"
      continue
    fi
    # NEVER DEPLOYED differs from deliberately not deployed (harbor#384): report it only when the stamp shows
    # the owning installer has run on this box.
    if [ ! -e "$_dst" ]; then
      case " $_x2b_owned " in
        *" $_pair "*)
          if [ -f "$_x2b_stamp" ] && grep -q '^runtime-install ' "$_x2b_stamp" 2>/dev/null; then
            _adv drift.local-bin "never-deployed:~/.local/bin/${_pair#*:}"; _advp "  ADVISORY [drift.local-bin] NEVER DEPLOYED: ~/.local/bin/%s is absent, though deploy-runtime-install.sh ships it and has run on this box — re-run it\\n" "${_pair#*:}"
          fi ;;
      esac
      continue
    fi
    # A LINK INTO THE REPO CANNOT DRIFT, which is why it is the shipped form.
    [ -L "$_dst" ] && continue
    cmp -s "$_src" "$_dst" \
      || { _adv drift.local-bin "differs:~/.local/bin/${_pair#*:}"; _advp "  ADVISORY [drift.local-bin] installed copy DIFFERS (either direction): ~/.local/bin/%s vs bin/%s\\n" \
           "${_pair#*:}" "${_pair%%:*}"; }
  done
fi
}

# ── X11 · the hand-installed work-log pre-push gate against its source (harbor#511) ──
# A stale copy can block every push. DIFFERS, since either side can be newer; advisory, and it never
# copies: installing a hook in another repository is the operator act.
rule_X11() {
rule "drift.work-log-hook the installed work-log pre-push hook does not differ from worklog/pre-push"
_x11s="$ROOT/worklog/pre-push"
_x11r="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/MEMORY"
case "$_x11r" in "$HOME"/*) _x11v="~/${_x11r#"$HOME"/}" ;; *) _x11v="$_x11r" ;; esac
[ -f "$_x11s" ] || { say "  no worklog/pre-push in this tree"; return 0; }
# Where GIT runs the hook, which core.hooksPath or a gitdir file can move (review #942).
# Asked with the operator's own git config: the findings run exports GIT_CONFIG_* (hooksPath=/dev/null, no global config)
# for its throwaway clone, and that made this answer "/dev/null/pre-push" on every reconcile (harbor#973).
_x11h="$(env -u GIT_CONFIG_COUNT -u GIT_CONFIG_NOSYSTEM -u GIT_CONFIG_GLOBAL -u GIT_CONFIG_KEY_0 -u GIT_CONFIG_VALUE_0 -u GIT_CONFIG_KEY_1 -u GIT_CONFIG_VALUE_1 \
  git -C "$_x11r" rev-parse --git-path hooks/pre-push 2>/dev/null)" || _x11h=""
case "$_x11h" in /*) ;; "") _x11h="$_x11r/.git/hooks/pre-push" ;; *) _x11h="$_x11r/$_x11h" ;; esac
case "$_x11h" in "$HOME"/*) _x11hv="~/${_x11h#"$HOME"/}" ;; *) _x11hv="$_x11h" ;; esac
if [ ! -e "$_x11r/.git" ]; then
  say "  work-log pre-push: no work-log repository at $_x11v, nothing to compare"
elif [ ! -f "$_x11h" ]; then
  _adv drift.work-log-hook absent:worklog-pre-push; _advp '  ADVISORY [drift.work-log-hook] the work-log repository has no pre-push hook, so its gitleaks gate is not installed — review worklog/pre-push, then copy it to %s\n' "$_x11hv"
elif cmp -s "$_x11s" "$_x11h"; then
  say "  work-log pre-push: the installed copy matches worklog/pre-push"
else
  _adv drift.work-log-hook differs:worklog-pre-push; _advp '  ADVISORY [drift.work-log-hook] the installed work-log pre-push differs from worklog/pre-push — review both, then copy the right one to %s\n' "$_x11hv"
fi
}

# ── X8 · an installed Harbor-authored skill matches its tracked source ──────
# Recursive: `cp -R` onto an existing dir nests a copy that a SKILL.md compare cannot see.
# vendor/skills/ is in scope (repo vs installed drift, harbor#214); not-installed is X4.
rule_X8() {
rule "drift.skill-bytes an installed skill (authored or vendored) is byte-identical to its tracked source, and drift names its DIRECTION"
# The installer rewrites `name:` and `description:` of vendored skills, so both are ignored there; authored
# skills compare strictly. A FUNCTION, not $OPTS, which may expand to an argument under sh.
# Generated caches are skipped as skills-install _diff_r does (harbor#1109).
_x8_phys() { # <dir> -> its physical path, or nothing when it is not there
  ( CDPATH= cd -P -- "$1" 2>/dev/null && pwd -P )
}
_x8_differs() { # <repo-dir> <live-dir> <tier> -> 0 when they differ
  if [ "$3" = vendored ]; then
    ! diff -r -x __pycache__ -x '*.pyc' -x .DS_Store -I '^name:' -I '^description:' "$1" "$2" >/dev/null 2>&1
  else
    ! diff -r -x __pycache__ -x '*.pyc' -x .DS_Store "$1" "$2" >/dev/null 2>&1
  fi
}
_x8_detail() { # <repo-dir> <live-dir> <tier>
  if [ "$3" = vendored ]; then
    diff -rq -x __pycache__ -x '*.pyc' -x .DS_Store -I '^name:' -I '^description:' "$1" "$2" 2>&1
  else
    diff -rq -x __pycache__ -x '*.pyc' -x .DS_Store "$1" "$2" 2>&1
  fi
}
# DIRECTION COMES FROM THE FILES THAT DIFFER, not SKILL.md or every file (harbor#333), with -I per file for vendored.
# BRANCH SKEW IS NOT INSTALL DRIFT: the compare is against the working tree, so the advisory also names
# which ref the live copy matches.
_x8_live_manifest() { # <live-dir> <out> -> "<blob> <path>" per file, sorted; 1 when there is none
  [ -d "$1" ] || return 1
  _x8m_tmp="$(mktemp "${TMPDIR:-/tmp}/harbor.XXXXXX")"
  ( cd "$1" && find . -name __pycache__ -prune -o -type f ! -name '*.pyc' ! -name .DS_Store -print | sed 's|^\./||' | LC_ALL=C sort ) > "$_x8m_tmp"
  [ -s "$_x8m_tmp" ] || { rm -f "$_x8m_tmp"; return 1; }
  while IFS= read -r _x8m_f; do
    [ -n "$_x8m_f" ] || continue
    printf '%s %s\n' "$(git -C "$ROOT" hash-object "$1/$_x8m_f" 2>/dev/null)" "$_x8m_f"
  done < "$_x8m_tmp" | LC_ALL=C sort > "$2"
  rm -f "$_x8m_tmp"
}
_x8_ref_match() { # <live-dir> <repo-rel> -> first ref whose tree equals the live copy, or nothing
  _x8r_live=$1; _x8r_rel=$2
  _x8r_want="$(mktemp "${TMPDIR:-/tmp}/harbor.XXXXXX")"
  _x8_live_manifest "$_x8r_live" "$_x8r_want" || { rm -f "$_x8r_want"; return 0; }
  _x8r_got="$(mktemp "${TMPDIR:-/tmp}/harbor.XXXXXX")"; _x8r_hit=''
  for _x8r_ref in $(git -C "$ROOT" for-each-ref --format='%(refname)' refs/heads refs/remotes 2>/dev/null); do
    git -C "$ROOT" ls-tree -r --format='%(objectname) %(path)' "$_x8r_ref" -- "$_x8r_rel" 2>/dev/null \
      | sed "s| $_x8r_rel/| |" | LC_ALL=C sort > "$_x8r_got"
    if cmp -s "$_x8r_want" "$_x8r_got"; then _x8r_hit="${_x8r_ref#refs/}"; break; fi
  done
  rm -f "$_x8r_want" "$_x8r_got"
  [ -n "$_x8r_hit" ] && printf '%s\n' "$_x8r_hit"
  return 0
}
# A leftover squash-merged branch still holds the old bytes, so a ref match alone called a lagging
# box BRANCH SKEW (harbor#647). 0 when the live copy is an origin/main version older than its tip.
_x8_main_superseded() { # <live-dir> <repo-rel>
  _x8s_base="${HARBOR_CI_BASE:-origin/main}"
  git -C "$ROOT" rev-parse --verify -q "$_x8s_base^{commit}" >/dev/null 2>&1 || return 1
  _x8s_want="$(mktemp "${TMPDIR:-/tmp}/harbor.XXXXXX")"
  _x8_live_manifest "$1" "$_x8s_want" || { rm -f "$_x8s_want"; return 1; }
  _x8s_got="$(mktemp "${TMPDIR:-/tmp}/harbor.XXXXXX")"; _x8s_rc=1; _x8s_tip=1
  for _x8s_c in $(git -C "$ROOT" rev-list "$_x8s_base" -- "$2" 2>/dev/null); do
    git -C "$ROOT" ls-tree -r --format='%(objectname) %(path)' "$_x8s_c" -- "$2" 2>/dev/null \
      | sed "s| $2/| |" | LC_ALL=C sort > "$_x8s_got"
    if cmp -s "$_x8s_want" "$_x8s_got"; then [ "$_x8s_tip" = 1 ] || _x8s_rc=0; break; fi
    _x8s_tip=0
  done
  rm -f "$_x8s_want" "$_x8s_got"
  return "$_x8s_rc"
}

_x8_same_file() { # <repo-file> <live-file> <tier> -> 0 when equal for X8's purposes
  if [ "$3" = vendored ]; then
    diff -q -I '^name:' -I '^description:' "$1" "$2" >/dev/null 2>&1
  else
    cmp -s "$1" "$2"
  fi
}
_x8_dir_times() { # <repo-dir> <live-dir> <tier> -> "<repo-newest> <live-newest>"
  _x8t_r=""; _x8t_l=""
  while IFS= read -r _x8t_rel; do
    [ -n "$_x8t_rel" ] || continue
    _x8t_rf="$1/$_x8t_rel"; _x8t_lf="$2/$_x8t_rel"
    if [ -f "$_x8t_rf" ] && [ -f "$_x8t_lf" ]; then
      if _x8_same_file "$_x8t_rf" "$_x8t_lf" "$3"; then continue; fi
    fi
    if [ -f "$_x8t_rf" ]; then
      _x8t_v="$(_x8_repo_time "$_x8t_rf")"
      case "$_x8t_v" in ''|*[!0-9]*) ;; *)
        if [ -z "$_x8t_r" ] || [ "$_x8t_v" -gt "$_x8t_r" ]; then _x8t_r="$_x8t_v"; fi ;;
      esac
    fi
    if [ -f "$_x8t_lf" ]; then
      _x8t_v="$(_x8_mtime "$_x8t_lf")"
      case "$_x8t_v" in ''|*[!0-9]*) ;; *)
        if [ -z "$_x8t_l" ] || [ "$_x8t_v" -gt "$_x8t_l" ]; then _x8t_l="$_x8t_v"; fi ;;
      esac
    fi
  done <<X8_RELPATHS
$( { ( cd "$1" 2>/dev/null && find . -name __pycache__ -prune -o -type f ! -name '*.pyc' ! -name .DS_Store -print 2>/dev/null ); ( cd "$2" 2>/dev/null && find . -name __pycache__ -prune -o -type f ! -name '*.pyc' ! -name .DS_Store -print 2>/dev/null ); } | sed 's|^\./||' | sort -u )
X8_RELPATHS
  printf '%s %s' "$_x8t_r" "$_x8t_l"
}
_x8_live="${CLAUDE_CONFIG_DIR:-$HOME/.claude}/skills"
if [ -d "$_x8_live" ]; then
  _x8_drift=0; _x8_checked=0; _x8_seen=''; _x8_orphan=0
  for d in "$ROOT"/skills/*/ "$ROOT"/vendor/skills/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    [ -f "$d/SKILL.md" ] || continue
    # WHICH TIER: authored copies are peers (mtime decides), but never capture a VENDORED live copy into
    # the repo, which would import upstream persona text back.
    case "$d" in "$ROOT"/vendor/skills/*) _x8_tier=vendored ;; *) _x8_tier=authored ;; esac
    # Resolve the INSTALLED name as X4 does: a skill can be installed CamelCase, and an exact match
    # silently exempts it.
    _x8_c="$(printf '%s' "$n" | awk -F- '{for(i=1;i<=NF;i++) printf "%s%s", toupper(substr($i,1,1)), substr($i,2)}')"
    _x8_s="$(printf '%s' "$n" | tr -d '-')"
    _x8_dst=""
    for cand in "$_x8_live/$n" "$_x8_live/$_x8_c" "$_x8_live/$_x8_s"; do
      [ -f "$cand/SKILL.md" ] && { _x8_dst="$cand"; break; }
    done
    # ── TRACKED BUT NOT INSTALLED (harbor#252) ──
    # Reported, never `bad`: a skill deliberately absent from this box is legitimate.
    _x8_norm="$(printf '%s' "$n" | tr 'A-Z' 'a-z' | sed 's/[_-]//g')"
    _x8_seen="$_x8_seen $_x8_norm"
    if [ -z "$_x8_dst" ]; then
      _adv drift.skill-bytes "uninstalled:${d#$ROOT/}"; _advm "  ADVISORY [drift.skill-bytes] tracked here, installed on no box: ${d#$ROOT/} — intended, or a deploy nobody ran?" >&2
      continue
    fi
    _x8_checked=$(( _x8_checked + 1 ))
    # A GENERATED SKILL HAS NO AUTHORITATIVE COPY, ONLY A GENERATOR: moving bytes either way is wrong, so
    # regenerate. Detected from the marker the generator writes.
    _x8_gen="$(sed -n 's/^Generated by `\([^`]*\)`.*/\1/p' "$d/SKILL.md" 2>/dev/null | head -1)"
    if [ -n "$_x8_gen" ]; then
      # The installed catalog is composed from its own config dir, so it differs by design (harbor#1149):
      # ask the generator (`install --check`), and fall back to a byte diff.
      if [ -f "$ROOT/$_x8_gen" ]; then
        _x8_cfg="${_x8_live%/skills}"
        if [ "$(_x8_phys "$_x8_cfg")" = "$(_x8_phys "$HOME/.claude")" ]; then
          sh "$ROOT/$_x8_gen" install --check --live >/dev/null 2>&1; _x8_grc=$?
        else
          sh "$ROOT/$_x8_gen" install --check --dir "$_x8_cfg" >/dev/null 2>&1; _x8_grc=$?
        fi
        case "$_x8_grc" in
          0) ;;
          1) _adv drift.skill-bytes "generated:$n"; _advm "  ADVISORY [drift.skill-bytes] GENERATED — the installed copy is not what the generator writes for this config dir; do not copy either way, regenerate: $n -> sh $_x8_gen install --apply" >&2
             _x8_drift=$(( _x8_drift + 1 )) ;;
          *) _advn drift.skill-bytes "generator-failed:$n"; _advm "  ADVISORY [drift.skill-bytes] GENERATED — the generator FAILED (rc=$_x8_grc), so $n was not judged: sh $_x8_gen install --check --live" >&2 ;;
        esac
      elif _x8_differs "$d" "$_x8_dst" "$_x8_tier"; then
        _adv drift.skill-bytes "generated:$n"; _advm "  ADVISORY [drift.skill-bytes] GENERATED — do not copy either way, regenerate: $n -> sh $_x8_gen" >&2
        _x8_drift=$(( _x8_drift + 1 ))
      fi
      continue
    fi
    if _x8_differs "$d" "$_x8_dst" "$_x8_tier"; then
      # DIRECTION, NOT JUST DIFFERENCE (harbor#139): "differs" reads as "reinstall", and `cp -R` would
      # delete newer live work, so compare mtimes too.
      _x8_times="$(_x8_dir_times "$d" "$_x8_dst" "$_x8_tier")"
      _x8_rm="${_x8_times% *}"
      _x8_lm="${_x8_times#* }"
      if _x8_main_superseded "$_x8_dst" "skills/$n"; then
        _adv drift.skill-bytes "repo-newer:$n"; _advm "  ADVISORY [drift.skill-bytes] repo is newer — the box lags; reinstalling is the right direction: $n -> ${_x8_dst##*/}" >&2
        echo "             the live bytes are an older ${HARBOR_CI_BASE:-origin/main} version of this skill, whatever branch also holds them" >&2
      elif [ -n "$_x8_rm" ] && [ -n "$_x8_lm" ] && [ "$_x8_lm" -gt "$_x8_rm" ] \
         && [ "$_x8_tier" = vendored ]; then
        _adv drift.skill-bytes "vendored-live-newer:$n"; _advm "  ADVISORY [drift.skill-bytes] VENDORED and live is newer — INSPECT, do not capture blind: $n -> ${_x8_dst##*/}" >&2
        echo "             the repo copy is the de-persona'd intake artefact; a blind capture reimports upstream persona text" >&2
      elif [ -n "$_x8_rm" ] && [ -n "$_x8_lm" ] && [ "$_x8_lm" -gt "$_x8_rm" ]; then
        # THE MARKER GOES ON THE ADVISORY LINE: every reader greps it, and a continuation line is filtered out.
        _x8_ref="$(_x8_ref_match "$_x8_dst" "skills/$n")"
        if [ -n "$_x8_ref" ]; then
          _adv drift.skill-bytes "branch-skew:$n"; _advm "  ADVISORY [drift.skill-bytes] BRANCH SKEW — the live bytes are committed verbatim on $_x8_ref, so this is NOT newer work: $n -> ${_x8_dst##*/}" >&2
          echo "             this tree is older than $_x8_ref; capturing would re-import that ref, not rescue anything" >&2
        else
          _adv drift.skill-bytes "live-newer:$n"; _advm "  ADVISORY [drift.skill-bytes] LIVE IS NEWER — capture it into the repo, do NOT reinstall: $n -> ${_x8_dst##*/}" >&2
        fi
      elif [ -n "$_x8_rm" ] && [ -n "$_x8_lm" ] && [ "$_x8_rm" -gt "$_x8_lm" ]; then
        _x8_ref="$(_x8_ref_match "$_x8_dst" "skills/$n")"
        if [ -n "$_x8_ref" ]; then
          _adv drift.skill-bytes "branch-skew:$n"; _advm "  ADVISORY [drift.skill-bytes] BRANCH SKEW — the live bytes are committed verbatim on $_x8_ref, so the box is NOT lagging: $n -> ${_x8_dst##*/}" >&2
          echo "             this tree is newer than $_x8_ref; installing from here is a branch decision, not a repair" >&2
        else
          _adv drift.skill-bytes "repo-newer:$n"; _advm "  ADVISORY [drift.skill-bytes] repo is newer — the box lags; reinstalling is the right direction: $n -> ${_x8_dst##*/}" >&2
        fi
      else
        # SAME MTIME, OR UNREADABLE: say so; guessing is how the wrong copy gets destroyed.
        _adv drift.skill-bytes "undecidable:$n"; _advm "  ADVISORY [drift.skill-bytes] differs, direction UNDECIDABLE — read the diff before either copy: $n -> ${_x8_dst##*/}" >&2
      fi
      _x8_detail "$d" "$_x8_dst" "$_x8_tier" | sed "s|$HOME|~|g;s|^|      |" >&2
      _x8_drift=$(( _x8_drift + 1 ))
    fi
  done
  # ── THE OTHER UNPAIRED DIRECTION (harbor#252): installed, tracked nowhere ──
  # No history and no second copy, since ~/.claude is never pushed. Names are case-folded and separators
  # dropped (the installer renames); `tr -d` keeps the hyphen LAST for BSD tr.
  for _x8_l in "$_x8_live"/*/; do
    [ -f "$_x8_l/SKILL.md" ] || continue
    _x8_ln="$(basename "$_x8_l")"
    _x8_lnorm="$(printf '%s' "$_x8_ln" | tr 'A-Z' 'a-z' | sed 's/[_-]//g')"
    case " $_x8_seen " in *" $_x8_lnorm "*) continue ;; esac
    # a pack's skill is tracked in the pack's repo, which is the second copy this branch asks for (harbor#889)
    ! _pack_owns_skill "${_x8_live%/skills}" "$_x8_ln" || continue
    _x8_ref="$(_x8_ref_match "$_x8_l" "skills/$_x8_ln")"
    if [ -n "$_x8_ref" ]; then
      _adv drift.skill-bytes "branch-skew:$_x8_ln"; _advm "  ADVISORY [drift.skill-bytes] not in THIS working tree, but committed on $_x8_ref — branch skew, not drift: $_x8_ln" >&2
    else
      _adv drift.skill-bytes "untracked:$_x8_ln"; _advm "  ADVISORY [drift.skill-bytes] INSTALLED BUT TRACKED NOWHERE — no review path and no second copy, on any ref: $_x8_ln" >&2
    fi
    _x8_orphan=$(( _x8_orphan + 1 ))
  done
  if [ "$_x8_checked" -eq 0 ]; then
    echo "  no Harbor-authored skill is installed here — nothing to compare."
  elif [ "$_x8_drift" -eq 0 ]; then
    echo "  $_x8_checked installed skill(s) match their tracked source."
  else
    echo "  $_x8_drift of $_x8_checked installed skill(s) have drifted."
  fi
  [ "$_x8_orphan" -gt 0 ] && \
    echo "  $_x8_orphan installed skill(s) are tracked nowhere — capture, or accept they exist on one disk."
fi

# ── X7 · every script an INSTALLED script calls is itself installed ─────────
# Advisory: the repair is a blast-radius call. $SRC counts as the config dir only when a payload script sets it
# to its own directory (harbor#313). A reference is exempt only when EVERY occurrence is a read; guarded calls
# are NOT exempt, since the guard is what hid the founding case. Helpers are defined at the top.
}
rule_X7() {
rule "drift.payload-closure every script that an installed script invokes is itself in an installer payload"
# ONE ENUMERATOR, SHARED WITH X2 — see its header for the third installer both
# rules were blind to. The alias is kept so this rule's later references read as
# they always did.
_x7_payload() { _installer_payload; }
# `grep -c .` prints 0 AND exits 1 on empty input, so `|| echo 0` yields two lines and the test errors
# into the else branch. The literal lists alone: the core share comes from another file (harbor#888).
_X7P="$(_literal_payload | tr ' ' '\n' | grep -c . 2>/dev/null || true)"
_X7P="$(printf '%s' "${_X7P:-0}" | tr -dc '0-9')"
if [ "${_X7P:-0}" -lt 10 ]; then
  # A payload that came back empty would make every check below vacuously pass —
  # the shape CONSTITUTION №2.10 calls worse than no test. Say so instead.
  _advn drift.payload-closure payloads-unreadable; _advp '  ADVISORY [drift.payload-closure] could not read the installer payloads (got %s entries) — this rule verified NOTHING\n' "${_X7P:-0}" >&2
else
  # OUT OF $ROOT: a scratch file in the repo is picked up by the tracked-file
  # rules further down and by anything reading `git status`.
  _X7F="${TMPDIR:-/tmp}/.helm-x7-payload.$$"
  _x7_payload | tr ' ' '\n' | grep . | sort -u > "$_X7F"
  # sort -u on the SCAN list too. admission-integrity.sh reaches the payload twice —
  # once via REFRESH_ONLY, once via floor-install's by-name cp — and an undeduped
  # loop reported its one finding twice, which reads as two defects.
  for _t in $(_x7_payload | tr ' ' '\n' | grep . | sort -u); do
    [ -f "$(_payload_src "$_t")" ] || continue
    # Single-quoted ERE: in double quotes `\$` reaches grep as an end anchor and silently matches nothing.
    # $SRC joins the set only where it provably means the config dir (_x7_src_is_own_dir).
    _x7vars='(DIR|CFG)'
    _x7_src_is_own_dir "$_t" && _x7vars='(DIR|CFG|SRC)'
    # $SRC_DIR is the same variable under the name status-fleet-snapshot-refresh.sh (and the scripts launchd runs) use. The pattern above
    # read `$DIR` and `$SRC` only, so a call through `$SRC_DIR/` was never scanned: status-obligations.sh sat out of every payload
    # while its sibling callees were in it (harbor#1115). Same proviso as $SRC: only where it provably is the script's own dir.
    _x7_src_is_own_dir "$_t" SRC_DIR && _x7vars="${_x7vars%)}|SRC_DIR)"
    grep -v '^[[:space:]]*#' "$(_payload_src "$_t")" 2>/dev/null \
      | grep -oE '\$'"$_x7vars"'(/bin)?/[a-z0-9-]+\.(sh|awk)' \
      | sed -E 's#^\$([A-Z_]+).*/#\1 #' | sort -u | while read -r _v _r; do
          [ "$_r" = "$_t" ] && continue
          grep -Fxq "$_r" "$_X7F" 2>/dev/null && continue
          _x7_read_only "$_t" "$_r" && continue
          _adv drift.payload-closure "bin/$_t->$_r"; _advp '  ADVISORY [drift.payload-closure] bin/%s invokes $%s/%s, which no installer ships — the call resolves to nothing on a real box\n' "$_t" "$_v" "$_r" >&2
        done
  done
  # A SUITE pair ships a suite that runs on the box and calls its subjects through $B/, the installed
  # bin/ (recover-test's B="$T_ROOT/bin"), which the loop above never read (harbor#756).
  for _x7p in $(sed -n 's/^SUITE="\(.*\)"$/\1/p' $(_installers) 2>/dev/null | tr ' ' '\n' | grep ':' | sort -u); do
    _x7s="${_x7p%%:*}"
    if [ ! -f "$ROOT/$_x7s" ]; then
      _adv drift.payload-closure "suite-missing:$_x7s"; _advp '  ADVISORY [drift.payload-closure] SUITE %s is not in this checkout — its calls were NOT checked\n' "$_x7s" >&2; continue
    fi
    grep -v '^[[:space:]]*#' "$ROOT/$_x7s" 2>/dev/null | grep -oE '\$B/[a-z0-9-]+\.(sh|awk)' | sed 's#^\$B/##' | sort -u \
      | while read -r _r; do
          grep -Fxq -- "$_r" "$_X7F" 2>/dev/null && continue
          _adv drift.payload-closure "$_x7s->$_r"; _advp '  ADVISORY [drift.payload-closure] SUITE %s (installed as %s) invokes $B/%s, which no installer ships — the call resolves to nothing on a real box\n' "$_x7s" "${_x7p#*:}" "$_r" >&2
        done
  done
  rm -f "$_X7F"
fi
}

# ── the folders macOS guards are never walked (harbor#658) ─────────────────
# TCC blocks rather than refusing, so a find under them hangs for hours behind a consent prompt.
# Only these exact paths are pruned: a fleet root inside one is still walked.
guarded_find() { # guarded_find <root> <maxdepth> <find expression...>
  _gf_r="$1"; _gf_d="$2"; shift 2
  find "$_gf_r" -maxdepth "$_gf_d" \( -path "$HOME/Library" -o -path "$HOME/Music" \
    -o -path "$HOME/Pictures" -o -path "$HOME/Movies" -o -path "$HOME/Desktop" \
    -o -path "$HOME/Documents" -o -path "$HOME/Downloads" -o -path "$HOME/.Trash" \) \
    -prune -o "$@"
}

# ── X5 · no deployed prod_guard.py diverges from the plugin it came from ───
# A scaffolded copy once lagged, missing a symlink refusal (PI-903). Advisory: it reads paths outside this
# repo, so it lives here and not in a hermetic suite (harbor#696).
rule_X5() {
rule "drift.prod-policy-copy every deployed prod_guard.py matches the AUTHORITATIVE copy"
# THE BASELINE CAN ITSELF BE STALE: the marketplace mirror once lagged upstream (yard#904), which inverted
# the verdict between the vulnerable and the fixed copy.
_CFG="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
_SRC="${PROJECT_INIT_SRC:-$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_SCAFFOLDER 2>/dev/null || :)}/templates/base/dot_agents/hooks/prod_guard.py"  # harbor#966
_spl() { awk -F'\t' -v k="$1" '$1 == k { print $2; exit }' "$(dirname -- "$0")/../contracts/scaffolder-plugins.tsv" 2>/dev/null; }   # yard's plugin names, harbor's own contract beside this linter (harbor#999)
_MIRROR="$_CFG/plugins/marketplaces/$(_spl marketplace)/plugins/$(_spl workflow)/hooks/prod_guard.py"
if [ -f "$_SRC" ]; then _BASE="$_SRC"; _BKIND="source repo"
else _BASE="$_MIRROR"; _BKIND="marketplace mirror"; fi
if [ -f "$_BASE" ]; then
  # The channel first: a stale mirror means every NEW scaffold is born wrong, which
  # no per-copy comparison can show.
  if [ -f "$_SRC" ] && [ -f "$_MIRROR" ] && ! cmp -s "$_SRC" "$_MIRROR"; then
    _adv drift.prod-policy-copy mirror-stale; _advp '  ADVISORY [drift.prod-policy-copy] the marketplace mirror is STALE against the source repo — new scaffolds inherit it\n'
  fi
  _n=0
  # Depth-bounded, and ~/Library pruned: TCC BLOCKS a runner there, which -maxdepth does not stop, and no
  # checkout lives there. The port root is walked too (harbor#619): from $HOME the copies sit at depth 5
  # and the walk finds none, silently.
  for _c in "$_CFG/hooks/prod_guard.py" \
            $(for _gr in "$HOME" "${PORT_ROOT:-$HOME/port}"; do
                guarded_find "$_gr" 4 -path '*/.agents/hooks/prod_guard.py' \
                  -not -path '*/plugins/*' -print 2>/dev/null
              done); do
    [ -f "$_c" ] || continue
    _n=$((_n+1))
    cmp -s "$_BASE" "$_c" && continue
    # Direction matters: a copy missing the refusal is a live weakness, a copy that
    # merely differs may be ahead of the baseline.
    if ! grep -q 'is_symlink' "$_c"; then
      _adv drift.prod-policy-copy "missing-refusal:${_c#$HOME/}"; _advp '  ADVISORY [drift.prod-policy-copy] MISSING the PI-903 symlink refusal: %s\n' "${_c#$HOME/}"
    else
      _adv drift.prod-policy-copy "differs:${_c#$HOME/}"; _advp '  ADVISORY [drift.prod-policy-copy] differs from the %s (has the refusal): %s\n' "$_BKIND" "${_c#$HOME/}"
    fi
  done
  printf '  %s deployed copy/copies checked against the %s.\n' "$_n" "$_BKIND"
else
  printf '  no authoritative prod_guard.py on this machine — nothing to compare.\n'
fi
}

# ── X9 · every registered check has a plist in a commit, and it matches (harbor#436) ──
# launchd keeps the job it LOADED, so a missing or stale plist looks healthy until reboot. Advisory (reads $HOME).
# The list is the register, never a glob of launchd/; core plus the private layer (harbor#1149).
_registry() {
  if [ -f "$ROOT/bin/check-registry-generate.sh" ]; then sh "$ROOT/bin/check-registry-generate.sh" --core "$ROOT/docs/reference/checks.md"
  else cat "$ROOT/docs/reference/checks.md" 2>/dev/null; fi
}
_plist_of() { # <id> -> the plist path, or nothing
  for _po_d in "$ROOT/launchd" "${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}/jobs"; do
    [ -f "$_po_d/com.harbor.$1.plist" ] && { printf '%s' "$_po_d/com.harbor.$1.plist"; return 0; }
  done
  return 0
}
rule_X9() {
rule "drift.launchd-plist every launchd-scheduled docs/reference/checks.md check has a tracked plist, the installed copy matches, and every tracked com.harbor.* plist is a row of the composed register (advisory; the reverse direction is harbor#1433)"
# THE SCHEDULE CELL DECIDES: a NEGATIVE list of non-launchd kinds, so an unknown phrasing errs loud; neither
# that nor a launchd time reads UNREADABLE (harbor#592). An "inside <id> run" rider needs its HOST plist
# (finding #890). A malformed row keeps the strict behaviour.
_x9_la="$HOME/Library/LaunchAgents"
_x9_reg="$(_registry 2>/dev/null)" || { _adv drift.launchd-plist registry-refused; _advp '  ADVISORY [drift.launchd-plist] the private layer'"'"'s checks.md does not compose into the register (sh bin/check-registry-generate.sh names the line), so core docs/reference/checks.md alone was read\n'; _x9_reg="$(cat "$ROOT/docs/reference/checks.md" 2>/dev/null)"; }
_x9_rows="$(printf '%s\n' "$_x9_reg" | awk -F'|' '
  /^\| `[a-z0-9.-]+` \|/ {
    id = $2; gsub(/[` ]/, "", id)
    if (NF != 7) { print id " shape"; next }
    sched = $4
    # The schedule only, never its falsifier: a launchd row whose falsifier mentions a SQL
    # "singular test" or a "CI gate" must still owe its plist (review #929).
    sub(/falsifier.*/, "", sched)
    # A manual job (operator decision 2026-12-05): no plist is owed, but the row must be one of contracts/manual-jobs.tsv, checked below.
    if (sched ~ /\*\*manual: /) print id " manual"
    else if (sched ~ /not scheduled/ || sched ~ /every commit and push/ || sched ~ /SessionStart/ \
        || sched ~ /singular test/ || sched ~ /CI gate/)
      print id " other"
    else if (match(sched, /inside `[a-z0-9.-]+`\047s run/)) {
      h = substr(sched, RSTART + 8); sub(/`.*/, "", h); print id " rides:" h
    } else if (sched ~ /hourly|every [0-9]+ ?s([^a-z]|$)|[0-9][0-9]:[0-9][0-9]|daily|weekly|launchd/)
      print id " launchd"
    else
      print id " unread"
  }' 2>/dev/null)"
if [ -z "$_x9_rows" ]; then
  _adv drift.launchd-plist no-rows; _advp '  ADVISORY [drift.launchd-plist] docs/reference/checks.md has no registry rows this rule can read — the register or its table shape moved\n'
else
  _x9_n=0; _x9_other=0; _x9_untracked=0; _x9_drift=0; _x9_unread=0
  # The private layer's manual jobs (harbor#1630) count as manual jobs too: its manual-jobs.tsv, judged by the runner that reads it. A row it refuses is said here, so a
  # typo is never read as "this job is not manual".
  _x9_privok=" "; _x9_pf="${HARBOR_SCOPE_PRIVATE:-${PORT_ROOT:-$HOME/port}/harbor-private}/manual-jobs.tsv"
  if [ -e "$_x9_pf" ] && [ -f "$ROOT/bin/check-manual-run.sh" ]; then
    _x9_pr="$(sh "$ROOT/bin/check-manual-run.sh" --private-rows --file "$_x9_pf" 2>/dev/null)" || _x9_pr=""
    _x9_privok="$(printf '%s\n' "$_x9_pr" | awk -F'\t' 'BEGIN { printf " " } $1 == "ok" { printf "%s ", $2 }')"
    _x9_pbad="$(printf '%s\n' "$_x9_pr" | awk -F'\t' '$1 == "bad" { print $2 "\t" $3 }')"
    while IFS="$(printf '\t')" read -r _x9_ln _x9_why; do
      [ -n "$_x9_ln" ] || continue
      _adv drift.launchd-plist "manual-private-row:$_x9_ln"; _advp '  ADVISORY [drift.launchd-plist] the private layer'"'"'s manual-jobs.tsv line %s is refused (%s), so it is no manual job\n' "$_x9_ln" "$_x9_why"
    done <<EOF_X9
$_x9_pbad
EOF_X9
  fi
  _x9_tmp="${TMPDIR:-/tmp}/harbor-x9.$$"
  printf '%s\n' "$_x9_rows" | { while read -r _x9_id _x9_kind; do
    [ -n "$_x9_id" ] || continue
    _x9_n=$(( _x9_n + 1 ))
    if [ "$_x9_kind" = shape ]; then
      _adv drift.launchd-plist "shape:$_x9_id"; _advp '  ADVISORY [drift.launchd-plist] %s: the row has the wrong column count, so its schedule cannot be read — checked strictly\n' "$_x9_id"
    elif [ "${_x9_kind#rides:}" != "$_x9_kind" ]; then
      _x9_host="${_x9_kind#rides:}"
      if [ -n "$(_plist_of "$_x9_host")" ]; then _x9_other=$(( _x9_other + 1 )); continue; fi
      _adv drift.launchd-plist "rides-unscheduled:$_x9_id"; _advp '  ADVISORY [drift.launchd-plist] %s runs inside %s, which has no tracked plist — so neither has a schedule in any commit\n' "$_x9_id" "$_x9_host"
      _x9_untracked=$(( _x9_untracked + 1 )); continue
    elif [ "$_x9_kind" = manual ]; then
      # Accepted instead of a plist, and only when it is a row of contracts/manual-jobs.tsv: a register row that says "manual" with no
      # row there is a job nobody is ever told is due. One that still has a tracked plist is not manual, it is scheduled.
      if ! awk -F'\t' -v id="$_x9_id" '$1 == id { f = 1 } END { exit !f }' "$ROOT/contracts/manual-jobs.tsv" 2>/dev/null \
         && case "$_x9_privok" in *" $_x9_id "*) false ;; *) true ;; esac; then
        _adv drift.launchd-plist "manual-unlisted:$_x9_id"; _advp '  ADVISORY [drift.launchd-plist] %s says it is manual but is no row of contracts/manual-jobs.tsv or of the private layer'"'"'s manual-jobs.tsv, so nothing will ever suggest it\n' "$_x9_id"
        _x9_untracked=$(( _x9_untracked + 1 )); continue
      fi
      if [ -n "$(_plist_of "$_x9_id")" ]; then
        _adv drift.launchd-plist "manual-scheduled:$_x9_id"; _advp '  ADVISORY [drift.launchd-plist] %s is a manual job and still has a tracked plist, which would run it by itself\n' "$_x9_id"
        _x9_untracked=$(( _x9_untracked + 1 )); continue
      fi
      _x9_other=$(( _x9_other + 1 )); continue
    elif [ "$_x9_kind" = other ]; then
      # Registered, governed, and not a launchd job. Counted so the register's
      # own arithmetic stays visible: silence about these would make the total
      # disagree with docs/reference/checks.md for no stated reason.
      _x9_other=$(( _x9_other + 1 )); continue
    elif [ "$_x9_kind" = unread ] && [ -z "$(_plist_of "$_x9_id")" ]; then
      # a tracked plist is evidence enough that it is a launchd job; without one, say what is unknown
      _adv drift.launchd-plist "unreadable:$_x9_id"; _advp '  ADVISORY [drift.launchd-plist] %s: its schedule names no launchd time and no non-launchd kind, so whether it owes a plist cannot be read — say "not scheduled", the host it runs inside, or its time\n' "$_x9_id"
      _x9_unread=$(( _x9_unread + 1 )); continue
    fi
    _x9_repo="$(_plist_of "$_x9_id")"
    if [ -z "$_x9_repo" ]; then
      _adv drift.launchd-plist "uncommitted:com.harbor.$_x9_id.plist"; _advp '  ADVISORY [drift.launchd-plist] registered but in NO COMMIT: %s — launchd keeps what it loaded, so this shows at reboot\n' "com.harbor.$_x9_id.plist"
      _x9_untracked=$(( _x9_untracked + 1 )); continue
    fi
    # Absent installed copy is NOT drift: a check may legitimately be registered
    # and not loaded on this particular box. `launchctl list` answers whether the
    # SCHEDULE is healthy; this rule answers whether the DEFINITION is governed.
    [ -f "$_x9_la/com.harbor.$_x9_id.plist" ] || continue
    # The tracked plist is a TEMPLATE (launchd/ names no home, harbor#630); what was installed is what it renders to on this
    # box, so that is what is compared. One that does not render is compared as it stands, which reads as drift.
    if sh "$ROOT/bin/deploy-launchd-render.sh" "$_x9_repo" > "$_x9_tmp" 2>/dev/null; then
      cmp -s "$_x9_tmp" "$_x9_la/com.harbor.$_x9_id.plist" && continue
    else
      cmp -s "$_x9_repo" "$_x9_la/com.harbor.$_x9_id.plist" && continue
    fi
    _adv drift.launchd-plist "differs:com.harbor.$_x9_id.plist"; _advp '  ADVISORY [drift.launchd-plist] installed copy differs from what the repo renders to: %s — render it again (sh bin/deploy-launchd-render.sh), or commit what the box is running\n' "com.harbor.$_x9_id.plist"
    _x9_drift=$(( _x9_drift + 1 ))
  done
  rm -f "$_x9_tmp"
  # The reverse direction (harbor#1433): a tracked plist whose id is no row of the composed register is a job nobody registered.
  for _x9_p in "$ROOT"/launchd/com.harbor.*.plist; do
    [ -f "$_x9_p" ] || continue
    _x9_b="${_x9_p##*/com.harbor.}"; _x9_b="${_x9_b%.plist}"
    printf '%s\n' "$_x9_reg" | grep -qF "| \`$_x9_b\` |" && continue
    _adv drift.launchd-plist "unregistered:com.harbor.$_x9_b.plist"; printf '  ADVISORY [drift.launchd-plist] tracked but in no register row: %s — a scheduled job with no row has no owner and no disable command\n' "com.harbor.$_x9_b.plist"
  done
  printf '  %s registered check(s): %s not launchd-scheduled, %s untracked, %s drifted from the installed copy, %s unreadable.\n' \
    "$_x9_n" "$_x9_other" "$_x9_untracked" "$_x9_drift" "$_x9_unread"; }
fi
}
# ── X3 · the always-on context surface stays under its ceiling ─────────────
# Advisory: a hard failure on an arguable threshold gets commented out.
# ── T9 · the skill catalog matches the skills on disk ──────────────────────────
# A hand index drifts, and a session that cannot see the skills trusts it.
# ── T10 · every authored skill is answered for in skills/README.md ──────────
# HARD: the subject is in the repo and the remedy is one row. Matches the backticked NAME, not the link.
rule_T10() {
rule "skill.readme-row every skills/ entry has a row in skills/README.md (why it exists)"
if [ -d "$ROOT/skills" ] && [ -f "$ROOT/skills/README.md" ]; then
  for d in "$ROOT"/skills/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"
    grep -qF "\`$n\`" "$ROOT/skills/README.md" \
      || bad skill.readme-row "skills/$n has no row in skills/README.md — no recorded reason to exist"
  done
fi
}

# T9 is the generated-document rule for the catalog. Advisory: the subject is ~/.claude/skills, outside the repo.
# ── T11 · a skill the router cannot match is a skill nobody reaches ─────────
# context-rules/user/repo-skills.sh routes hidden skills by their `USE WHEN` triggers, so they must exist.
# HARD. Reads FRONTMATTER only, or prose about the phrase would satisfy it.
rule_T11() {
rule "skill.use-when every tracked skill's description carries USE WHEN trigger phrases"
for _t11d in "$ROOT"/skills/*/ "$ROOT"/vendor/skills/*/; do
  [ -d "$_t11d" ] || continue
  _t11f="$_t11d/SKILL.md"
  [ -f "$_t11f" ] || continue
  _t11n="$(basename "$_t11d")"
  _t11desc="$(awk 'NR==1 && $0 !~ /^---[[:space:]]*$/ { exit }
                   NR>1  && $0 ~  /^---[[:space:]]*$/ { exit }
                   NR>1' "$_t11f" \
             | awk '/^description:[[:space:]]*/ { sub(/^description:[[:space:]]*/, ""); print; exit }')"
  [ -n "$_t11desc" ] || { bad skill.use-when "skills/$_t11n has no description: the router has nothing to match on"; continue; }
  case "$_t11desc" in
    *"USE WHEN"*) : ;;
    *) bad skill.use-when "skills/$_t11n description carries no USE WHEN triggers — repo-skills.sh can only emit its prose, which is what left 25 of 27 skills unopened in 600 sessions" ;;
  esac
done
}

rule_T9() {
rule "skill.book-current the tracked skill catalog is current against the skills this checkout tracks"
# The tracked book reads nothing outside the checkout (harbor#1149), so this needs no config dir and gives one verdict on every machine.
# That is asserted, not assumed: tests/skill/catalog/catalog.test.sh poisons HOME, the config dir, the tool dir and the private layer and requires the same verdict (harbor#158).
if [ -f "$ROOT/bin/skill-catalog.sh" ]; then
  # Stale (exit 1) is told apart from a broken generator: the STALE remedy runs it in WRITE mode and would
  # commit broken output. Both streams are kept (harbor#1149).
  _t9_err="${TMPDIR:-/tmp}/t9.$$"
  sh "$ROOT/bin/skill-catalog.sh" --check >"$_t9_err" 2>&1; _t9_rc=$?
  case "$_t9_rc" in
    0) ;;
    1) _adv skill.book-current skills/skill-catalog/SKILL.md; _advp '  ADVISORY [skill.book-current] skills/skill-catalog/SKILL.md is STALE — run: sh bin/skill-catalog.sh\n' ;;
    *) _adv skill.book-current generator-failed; _advp '  ADVISORY [skill.book-current] the generator FAILED (rc=%s) — do NOT run it to "fix" this:\n' "$_t9_rc"
       sed 's/^/      /' "$_t9_err" | head -5 ;;
  esac
  rm -f "$_t9_err"
fi
}

# ── T12 · a magnitude quoted from a tool carries the date it was measured (harbor#520) ──
# Only the slice where a number is plainly a snapshot of tool output: "every magnitude" fires on specs,
# thresholds and examples, and gets muted.
#
# The tool vocabulary is derived from bin/, never listed, so a script that does not exist cannot match.
rule_T12() {
rule "doc.magnitude-dated a magnitude quoted beside one of this repo's tools names the date it was measured (harbor#520)"
_T12_CMDS="$(find "$ROOT/bin" -maxdepth 1 -name '*.sh' 2>/dev/null \
  | sed 's|.*/||; s|[.]sh$||' | sort -u | tr '\n' '|' | sed 's/|$//')"
if [ -n "$_T12_CMDS" ]; then
  # Single quotes around the backticks so no escaping is needed, and [.] rather
  # than \. because awk's -v processes escape sequences and \. is not one of them.
  _T12_CRE='`('"$_T12_CMDS"')([.]sh)?( --?[a-z-]+)*`'
  _T12_MRE='(^|[^0-9A-Za-z.:#-])([0-9]+ of [0-9]+|[0-9]+([.][0-9]+)?[ ]?%|[0-9][0-9]?[0-9]?(,[0-9][0-9][0-9])+|[0-9]+ (B|KB|MB|GB)|[0-9]+ (rules?|files?|lines?|skills?|checks?|violations?|copies|repos?|scripts?|assertions?))'
  _T12="$(
    find "$ROOT/contracts" "$ROOT/docs/explanation" -maxdepth 1 -name '*.md' 2>/dev/null | sort |
    while IFS= read -r _t12f; do
      # A DATE ANYWHERE IN THE PARAGRAPH SATISFIES IT, and for a markdown table
      # that means one stamp in the header covers every row — which is the right
      # granularity, because a table of measurements was taken in one sitting.
      awk -v cmdre="$_T12_CRE" -v magre="$_T12_MRE" -v file="${_t12f#"$ROOT"/}" '
        # A LIST ITEM IS SCOPED TO ITSELF: in a bullet list a dated bullet would shelter an undated one.
        # A table header date still covers its rows.
        function dated(lo, hi,   i, s) {
          s = ""
          for (i = lo; i <= hi; i++) s = s "\n" txt[i]
          return (s ~ /20[0-9][0-9]-[0-9][0-9]-[0-9][0-9]/)
        }
        function itemlo(i,   j) {
          for (j = i; j >= 1; j--) if (txt[j] ~ /^[ \t]*([-*+]|[0-9]+[.])[ \t]/) return j
          return 0
        }
        function itemhi(i,   j) {
          for (j = i + 1; j <= n; j++) if (txt[j] ~ /^[ \t]*([-*+]|[0-9]+[.])[ \t]/) return j - 1
          return n
        }
        function flush(   i, lo) {
          for (i = 1; i <= n; i++) {
            if (txt[i] !~ cmdre || txt[i] !~ magre) continue
            lo = itemlo(i)
            # Inside a list item, only the lines of THAT item count as its date.
            # (No apostrophes in here: this awk program lives inside a single-quoted shell string.)
            if (lo > 0) { if (!dated(lo, itemhi(i))) printf "%s:%d\n", file, lno[i] }
            else if (!dated(1, n))                   printf "%s:%d\n", file, lno[i]
          }
          n = 0; para = ""
        }
        BEGIN { fence = 0; n = 0; para = "" }
        {
          if ($0 ~ /^[ \t]*```/) { fence = 1 - fence; next }
          if (fence) next
          if ($0 ~ /^[ \t]*$/) { flush(); next }
          para = para "\n" $0
          n++; lno[n] = FNR; txt[n] = $0
        }
        END { flush() }
      ' "$_t12f"
    done
  )"
  # HEREDOC, NOT A PIPE — the F10/F12 trap: a `bad` inside a piped `while` runs in
  # a SUBSHELL, so FAIL dies with it and the linter exits 0 while printing.
  if [ -n "$_T12" ]; then
    while IFS= read -r _t12l; do
      [ -n "$_t12l" ] || continue
      bad doc.magnitude-dated "a magnitude quoted beside one of this repo's own tools with no date in its paragraph — it reads as current and was current then: $_t12l"
    done <<T12EOF
$_T12
T12EOF
  fi
else
  bad doc.magnitude-dated "cannot derive the tool vocabulary from bin/ — T12 has nothing to match against"
fi
}

rule_X3() {
rule "context.budget-ceiling the always-on context surface stays under its ceiling"
# ── THE BASELINE VERDICT COMES FIRST (harbor#183) ───────────────────────────
# The ceiling has no referent, so the primary verdict is regrowth against a recorded measurement.
# The subject is the verdict KIND (harbor#585), so grew and shrank re-open an accepted finding.
if [ -f "$ROOT/bin/context-budget.sh" ]; then
  _x3b="$(sh "$ROOT/bin/context-budget.sh" --check --kind 2>&1)" || {
    _x3k="$(printf '%s\n' "$_x3b" | sed -n 's/^kind=\([a-z-]*\)$/\1/p' | tail -1)"
    _x3m="$(printf '%s\n' "$_x3b" | grep -v '^kind=' | head -1)"
    _adv context.budget-ceiling "${_x3k:-verdict-unreadable}:registries/context-baseline.tsv"; _advp '  ADVISORY [context.budget-ceiling] %s\n' "$_x3m"; }
fi
if [ -x "$ROOT/bin/context-budget.sh" ] || [ -f "$ROOT/bin/context-budget.sh" ]; then
  # Match the verdict LINE, not a position: the OVER branch prints a blank line
  # first, so `tail -3 | head -1` returned "" and the rule silently never fired
  # on the one case it exists for.
  _cb="$(sh "$ROOT/bin/context-budget.sh" 2>/dev/null | grep -E '^(OVER by|[0-9]+% of ceiling)' | head -1)"
  case "$_cb" in
    OVER*) _adv context.budget-ceiling context-ceiling; _advp '  ADVISORY [context.budget-ceiling] %s\n' "$_cb"
           # Name WHICH surface to trim, not the tool that just printed this line, which only repeats the total.
           _advn context.budget-ceiling -; _advp '  ADVISORY [context.budget-ceiling] the breakdown, and what to trim: sh bin/memory-store-check.sh\n' ;;
    *%*)   printf '  %s\n' "$_cb" ;;
  esac
fi
}

# ── X10 · the authored-plugin tier stays retired ────────────────────────────
# A plugin was always-on at user scope and unseen by most gates, and skills/ can do all it does.
# Harbor-AUTHORED only: the floor watching third-party plugins is untouched. To allow distribution, delete
# this rule and say why in docs/explanation/no-authored-plugins.md.
rule_X10() {
rule "policy.no-authored-plugins no Harbor-authored plugin tier (docs/explanation/no-authored-plugins.md)"
if [ -d "$ROOT/plugins" ]; then
  bad policy.no-authored-plugins "plugins/ is back — capability belongs in skills/ + bin/; see docs/explanation/no-authored-plugins.md"
fi
if [ -f "$ROOT/.claude-plugin/marketplace.json" ]; then
  bad policy.no-authored-plugins "marketplace.json is back — it buys only off-repo install; see docs/explanation/no-authored-plugins.md"
fi
for _pm in "$ROOT"/skills/*/.claude-plugin/plugin.json "$ROOT"/vendor/skills/*/.claude-plugin/plugin.json; do
  # A manifest INSIDE a skill dir is the sanctioned escape hatch (it loads as
  # <name>@skills-dir and stays under every gate), so this is a note, not a
  # failure — but an unannounced one is a tier growing back by accident.
  [ -f "$_pm" ] && printf '  NOTE  [policy.no-authored-plugins] skills-dir plugin manifest: %s (sanctioned — stays under skills/ governance)\n' "${_pm#$ROOT/}"
done
unset _pm
}

# ── X6 · a governed repo the fleet scan cannot reach ────────────────────────
# Advisory (reads $HOME). Drift means inside an `exclude:` tree, not merely deep: depth alone was mostly false
# positives (caches, mirrors). The walk is bounded to depth 4, and the clean message says so.
rule_X6() {
rule "scope.repo-discoverable every governed repo is reachable by fleet.yaml's own discovery"
# ASK THE QUESTION THE FLEET ASKS: discovery lists ONE LEVEL under each root and drops by directory NAME,
# plus explicit `projects:`. A roots x exclude cross product kept firing after its own remedy was applied.
_FLEET="$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_FLEET_FILE 2>/dev/null || :)"  # harbor#966
if [ -f "$_FLEET" ]; then
  # One awk pass, TAB-tagged by key, so the shell can tell the three lists apart
  # without word-splitting a path. awk and not a YAML library: this layer is
  # POSIX sh with no Bun and no Python.
  _x6_cfg="$(awk '
    /^roots:/    { m="R"; next }
    /^exclude:/  { m="E"; next }
    /^projects:/ { m="P"; next }
    m!="" && /^[[:space:]]*-[[:space:]]/ {
      gsub(/^[[:space:]]*-[[:space:]]*|["\047]/,""); print m "\t" $0; next }
    /^[^[:space:]#]/ { m="" }
  ' "$_FLEET")"
  _x6_roots="$(printf '%s\n' "$_x6_cfg" | sed -n 's/^R\t//p')"
  _x6_excl="$(printf '%s\n' "$_x6_cfg"  | sed -n 's/^E\t//p')"
  _x6_projs="$(printf '%s\n' "$_x6_cfg" | sed -n 's/^P\t//p')"

  # Reachable iff one level under a root with a NAME that survives the exclude fnmatch patterns (`case`),
  # or listed in projects:.
  _x6_reachable() { # <repo-dir>
    _rp="$1"; _rparent="$(dirname "$_rp")"; _rname="$(basename "$_rp")"
    printf '%s\n' "$_x6_projs" | grep -Fxq "$_rp" && return 0
    printf '%s\n' "$_x6_roots" | grep -Fxq "$_rparent" || return 1
    # READ LOOP, NOT `for _e in $_x6_excl`. An exclude entry may contain a space
    # ("My Docs"), and word-splitting it silently turns one pattern into two that
    # match nothing — the exact regression lint-test pins.
    _x6_ok=0
    while IFS= read -r _e; do
      [ -n "$_e" ] || continue
      case "$_rname" in $_e) _x6_ok=1; break ;; esac
    done <<X6EXCL
$_x6_excl
X6EXCL
    [ "$_x6_ok" -eq 0 ]
  }

  _x6=0
  # Search every root SUBTREE, including what discovery cannot see. A root may contain a space, so read
  # line by line, never word-split.
  _x6_hits=""
  while IFS= read -r _r; do
    [ -n "$_r" ] || continue
    [ -d "$_r" ] || continue
    # Guarded folders are pruned (guarded_find, harbor#658): TCC blocks instead of refusing, and a
    # ROOT can be $HOME.
    _x6_found="$(guarded_find "$_r" 4 \
      -type d -name .agents \
      -not -path "*/.*/*" -not -path "*/node_modules/*" -print 2>/dev/null)"
    [ -n "$_x6_found" ] && _x6_hits="${_x6_hits}${_x6_found}
"
  done <<X6ROOTS
$_x6_roots
X6ROOTS
  while IFS= read -r _m; do
    [ -n "$_m" ] || continue
    _repo="$(dirname "$_m")"
    _x6_reachable "$_repo" && continue
    _adv scope.repo-discoverable "$_repo"; _advp '  ADVISORY [scope.repo-discoverable] governed repo the fleet cannot reach: %s\n' "$_repo" >&2
    _x6=$((_x6+1))
  done <<X6HITS
$_x6_hits
X6HITS
  if [ "$_x6" -eq 0 ]; then
    echo "  every governed repo under a fleet root is reachable (walked to depth 4, hidden pruned)."
  else
    _advn scope.repo-discoverable -; _advp '  ADVISORY [scope.repo-discoverable] %d unreachable — add the PARENT dir to roots:, or list the repo under projects:, in %s\n' \
      "$_x6" "$_FLEET" >&2
  fi
fi
}

# ── K1 · the constitution may not cite a path that does not exist ──────────
# A dead citation makes every other rule suspect, and a relative pointer could even resolve into the
# excluded upstream mirror.
rule_K1() {
rule "policy.constitution-paths every repo path cited by policy/constitution.md resolves"
CON="$ROOT/policy/constitution.md"
if [ -f "$CON" ]; then
  # Citations are markdown (./path) links or backticked `./path` (the file is deployed, where repo links dangle).
  # `./` only, never `../`, resolved against $ROOT. A `for`, not `| while read`, which loses `bad`.
  # One parser, bin/doc-cited-paths.awk, shared with REF-5 (harbor#462); a missing one is not a clean sweep.
  set -f
  # FROM THE LINTER OWN DIRECTORY, NOT $ROOT: $ROOT is overridable, and an inspected tree must not choose
  # what the checker can see.
  _K1_AWK="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)/doc-cited-paths.awk"
  if [ ! -f "$_K1_AWK" ]; then
    bad policy.constitution-paths "bin/doc-cited-paths.awk is missing — NO citation in policy/constitution.md was checked, and this is not a pass"
  fi
  _k1_cited() {
    [ -f "$_K1_AWK" ] || return 0
    # ./ ONLY, prefix stripped to resolve against $ROOT; the filter lives here so the extractor holds no policy.
    awk -f "$_K1_AWK" "$CON" | sed -n 's|^\./||p' | sed 's/#.*//' | sort -u
  }
  for p in $(_k1_cited); do
    [ -n "$p" ] || continue
    [ -e "$ROOT/$p" ] || bad policy.constitution-paths "policy/constitution.md cites a path that does not exist: $p"
  done
  set +f
fi
}

# ── MAG1 · a magnitude in the constitution carries the command that derives it (harbor#583) ──
# A magnitude is a DIGIT token in prose; dates, refs, list markers and code are not, spelled-out numbers are not read.
# PASS = its paragraph or the next holds a fence (declared, not proven correct). The examined count is printed.
rule_MAG1() {
rule "policy.magnitude-derived a magnitude in policy/constitution.md carries the command that derives it (harbor#583)"
CON="$ROOT/policy/constitution.md"
if [ -f "$CON" ]; then
  _cm1="$(awk '
    function strip(t) {
      gsub(/`[^`]*`/, " ", t); gsub(/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]/, " ", t)
      gsub(/[A-Za-z_#\/.№-][A-Za-z_#\/.№-]*[0-9][0-9.]*/, " ", t)
      gsub(/[Rr]ule [0-9]+/, " ", t); gsub(/[0-9]+×[0-9]+/, " ", t); gsub(/\([0-9]+\)/, " ", t); sub(/^ *[0-9]+\. /, " ", t)
      return t
    }
    /^```/ { if (!fence) { has[para] = 1 } fence = !fence; next }
    fence { next }
    /^[ \t]*$/ { para++; next }
    /^[ \t]*([-*] |[0-9]+\. |>)/ { if (!/^>/ || prevq == 0) para++ }
    { prevq = /^>/ ? 1 : 0 }
    { t = strip($0); if (match(t, /[0-9]+/)) { n++; at[n] = NR; tok[n] = substr(t, RSTART, RLENGTH); pp[n] = para } }
    END {
      for (i = 1; i <= n; i++) if (!(pp[i] in has) && !((pp[i] + 1) in has)) print "BAD " at[i] " " tok[i]
      print "EXAMINED " n+0
    }' "$CON")"
  for _l in $(printf '%s\n' "$_cm1" | sed -n 's/^BAD \([0-9]*\) .*/\1/p'); do
    _t="$(printf '%s\n' "$_cm1" | sed -n "s/^BAD $_l //p")"
    bad policy.magnitude-derived "policy/constitution.md:$_l states the magnitude '$_t' with no fenced derive command beside it — add the command, or remove the number and keep the sentence (harbor#583)"
  done
  say "  $(printf '%s\n' "$_cm1" | sed -n 's/^EXAMINED //p') digit magnitude(s) examined in policy/constitution.md; spelled-out numbers are not read."
else
  bad policy.magnitude-derived "policy/constitution.md is missing — NO magnitude was checked, and this is not a pass"
fi
}

# ── X1 · the dev sandbox must not drift from the repo ──────────────────────
# A stale sandbox validates an old floor, so staleness is a VIOLATION. No sandbox at all is fine.
rule_X1() {
rule "drift.sandbox-copy the dev sandbox's guards are byte-identical to bin/ (QA-PLAN R8)"
# harbor#517: no sandbox is an ADVISORY, never silent green. The required file list is derived from bin/,
# not typed; the rebuild copies the whole dir, so a good sandbox cannot fail it.
SBX="${HARBOR_TEST_SANDBOX_DIR:-$HOME/.claude-sandbox}"
# DERIVED, NOT LISTED, for the guards. The four non-guard floor components are
# named because no glob selects exactly those four — but they are named ONCE now,
# and the presence check and the byte check read the same list instead of two.
_X1_WANT="$(
  _admission_guards | sed 's|.*/||' | sort
  printf '%s\n' annotate-web.sh admission-normalize.awk admission-hook.sh pin-instructions.sh
)"
# KEYED ON THE DIRECTORY ALONE: absent is advisory, present but without guards is broken and reports every
# missing file.
if [ -d "$SBX/bin" ]; then
  # HEREDOC, NOT A PIPE — the F10/F12 trap: a `bad` inside a piped `while` runs in a
  # SUBSHELL, so FAIL dies with it and the linter exits 0 while printing violations.
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    # Every file the repo ships into the floor must be PRESENT in the sandbox, or
    # the sandbox tests a smaller floor than the one being shipped — R8 exactly.
    if [ ! -f "$SBX/bin/$b" ]; then
      bad drift.sandbox-copy "sandbox is missing $b (rebuild: sh bin/test-sandbox-make.sh --fresh --with-floor)"
      continue
    fi
    [ -f "$ROOT/bin/$b" ] || continue
    cmp -s "$SBX/bin/$b" "$ROOT/bin/$b" || bad drift.sandbox-copy "sandbox copy is stale: $b (rebuild: sh bin/test-sandbox-make.sh --fresh --with-floor)"
  done <<X1EOF
$_X1_WANT
X1EOF
  # …and wired THROUGH the fail-closed wrapper, not called directly (B9).
  if command -v jq >/dev/null 2>&1 && [ -f "$SBX/settings.json" ]; then
    jq -e '[.hooks.PreToolUse[]?.hooks[]?.command] | map(select(test("(guard-(bash|egress|selfedit)|admission-(bash|egress|self-edit))\\.sh")))
           | map(select(test("(floor|admission)-hook\\.sh") | not)) | length == 0' "$SBX/settings.json" >/dev/null 2>&1 \
      || bad drift.sandbox-copy "sandbox wires a guard directly instead of through admission-hook.sh (rebuild the sandbox)"
  fi
else
  _advn drift.sandbox-copy no-dev-sandbox; _advp '  ADVISORY [drift.sandbox-copy] no dev sandbox at %s — this rule verified NOTHING.\n' "$SBX" >&2
  printf '           build one: sh bin/test-sandbox-make.sh --fresh --with-floor\n' >&2
fi
}

# ── IJ1 · every rule pack is well-formed ───────────────────────────────────
# The engine fails safe on a broken pack, so broken and "decided not to fire" look alike; this says which.
# Tracked packs plus the private layer (harbor#1149, #1010), via _inj_load: _INJ_DIR, _INJ_BOX, _INJ_REG (empty if none).
_inj_load() {
  [ -z "${_INJ_LOADED:-}" ] || return 0
  _INJ_LOADED=1
  _INJ_DIR="$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --inject 2>/dev/null || :)"
  _INJ_REG=''; _INJ_BOX=''
  if [ -n "$_INJ_DIR" ]; then
    _INJ_BOX="$_INJ_DIR/user"
    [ ! -f "$_INJ_BOX/projects.tsv" ] || _INJ_REG="$_INJ_BOX/projects.tsv"
  fi
}
rule_IJ1() {
rule "context.pack-shape every tracked rule pack declares an event, a predicate and a body (contracts/injection-rule.md)"
_inj_load
_ij_fm() { awk 'NR==1 && $0 !~ /^---[[:space:]]*$/ { exit }
                NR>1  && $0 ~  /^---[[:space:]]*$/ { exit }
                NR>1' "$1"; }
for f in "$ROOT"/context-rules/*/*.md "${_INJ_DIR:-/nonexistent}"/*/*.md; do
  [ -f "$f" ] || continue
  case "$f" in "$ROOT"/*) _rel="${f#$ROOT/}" ;; *) _rel="private:${f#"${_INJ_DIR%/*}"/}" ;; esac
  # THE ID IS THE FILE NAME AND ORDER IS A KEY (D-43, harbor#1010): a tracked rule carries no NN- prefix and no id: that
  # repeats its name, and an order: is a whole number. The private layer is judged once it moves to context-rules/.
  case "$_rel" in
    context-rules/*|private:context-rules/*)
      _nm="${f##*/}"; _nm="${_nm%.md}"
      case "$_nm" in [0-9]*-*) bad context.pack-shape "rule file name carries an NN- prefix; order is an order: key (D-43): $_rel" ;; esac
      [ "$(_ij_fm "$f" | awk -F': *' '$1=="id"{print $2;exit}')" != "$_nm" ] \
        || bad context.pack-shape "rule repeats its file name in id:; the id is derived (D-43): $_rel"
      _or="$(_ij_fm "$f" | awk -F': *' '$1=="order"{print $2;exit}')"
      case "$_or" in ''|*[!0-9]*) [ -z "$_or" ] || bad context.pack-shape "order: is not a whole number ($_or): $_rel" ;; esac ;;
  esac
  # repo/<id> is a repo tier's ledger key, so no id may hold a slash (harbor#1906).
  case "$(_ij_fm "$f" | awk -F': *' '$1=="id"{print $2;exit}')" in */*) bad context.pack-shape "id: has a slash, which the ledger key reserves: $_rel" ;; esac
  _ev="$(_ij_fm "$f" | awk -F': *' '$1=="event"{print $2;exit}')"
  case "$_ev" in
    PreToolUse|PostToolUse|PostToolUseFailure|SessionStart|SubagentStart|PreCompact|SessionEnd) ;;
    '') bad context.pack-shape "pack declares no event: $_rel" ; continue ;;
    *)  bad context.pack-shape "pack declares an event the engine never sees ($_ev): $_rel" ; continue ;;
  esac
  # An event that rejects additionalContext discards the whole pack output, so such a pack never reaches
  # the model; its audience must be declared with `mode: notify`.
  case "$_ev" in
    PreCompact|SessionEnd)
      [ "$(_ij_fm "$f" | awk -F': *' '$1=="mode"{print $2;exit}')" = notify ] \
        || bad context.pack-shape "pack targets $_ev, which carries no model-visible channel, without mode: notify: $_rel" ;;
  esac
  # `description` says what the rule is for, one line, so an operator can retire it without reading its
  # body (harbor#957). A tracked pack is refused; a private one is only reported, because it is not in this
  # tree to fix.
  if [ -z "$(_ij_fm "$f" | awk -F': *' '$1=="description"{print $2;exit}')" ]; then
    case "$_rel" in
      private:*) _advn context.pack-shape "$_rel"; _advp '  ADVISORY [context.pack-shape] pack has no description: %s\n' "$_rel" >&2 ;;
      *) bad context.pack-shape "pack has no description: $_rel" ;;
    esac
  fi
  _n="$(_ij_fm "$f" | grep -c '^when:' || true)"
  [ "${_n:-0}" -ge 1 ] || { bad context.pack-shape "pack has no when: predicate, so it can never fire: $_rel"; continue; }
  # THE PREDICATE VOCABULARY IS FIXED, and an unrecognised one is silent at run
  # time. Checking it here is the difference between a typo caught at commit and
  # a rule that has quietly never fired since the day it was written.
  _vmode context.pack-shape
  _ij_fm "$f" | sed -n 's/^when:[[:space:]]*//p' | while IFS= read -r _w; do
    _w="${_w#not }"
    case "${_w%% *}" in
      always|cmd-prefix|cmd-word|cmd-contains|path-contains|content-contains|payload-contains|writes-file|repo-has|tool-is|source-is|injected-instruction) ;;
      *) _advp '  VIOLATION [context.pack-shape] unknown predicate "%s": %s\n' "${_w%% *}" "$_rel" >&2
         printf 'x' >> "${TMPDIR:-/tmp}/ij1.$$" ;;
    esac
  done
  _r="$(_ij_fm "$f" | awk -F': *' '$1=="run"{print $2;exit}')"
  if [ -n "$_r" ]; then
    [ -f "$(dirname "$f")/$_r" ] \
      || bad context.pack-shape "pack names a run: script that is not beside it: $_rel -> $_r"
  else
    _b="$(awk 'BEGIN{n=0} /^---[[:space:]]*$/ {n++; next} n>=2' "$f" | tr -d '[:space:]')"
    [ -n "$_b" ] || bad context.pack-shape "pack has neither a body nor a run: — it would emit nothing: $_rel"
  fi
  # `spoke:` is judged as the engine judges it, because the engine's refusal is silent and the script just never runs (harbor#1485).
  _sp="$(_ij_fm "$f" | awk -F': *' '$1=="spoke"{print $2;exit}')"
  case "$_sp" in
    '') ;;
    /*|*..*) bad context.pack-shape "pack's spoke: must be a plain filename beside it: $_rel -> $_sp" ;;
    *) [ -f "$(dirname "$f")/$_sp" ] || bad context.pack-shape "pack names a spoke: script that is not beside it: $_rel -> $_sp" ;;
  esac
  # `needs:` is a frozen enum (harbor#1805): the engine ignores a value it does not know, so a typo keeps the hint engine starting.
  _nd="$(_ij_fm "$f" | awk -F': *' '$1=="needs"{print $2;exit}')"
  case "$_nd" in ''|other-tree) ;; *) bad context.pack-shape "pack declares needs: $_nd — the one value is other-tree: $_rel" ;; esac
  # `scope:` is a frozen enum and `box` needs a tool call (harbor#599): a near miss reads as consent to a
  # human while the engine, comparing exactly, keeps the pack home.
  _sc="$(_ij_fm "$f" | awk -F': *' '$1=="scope"{print $2;exit}')"
  case "$_sc" in
    ''|repo) ;;
    box)
      case "$_ev" in
        PreToolUse|PostToolUse|PostToolUseFailure) ;;
        *) bad context.pack-shape "pack declares scope: box on $_ev, which carries no tool call to reach a tree with: $_rel" ;;
      esac ;;
    *) bad context.pack-shape "pack declares scope: $_sc — the values are repo and box: $_rel" ;;
  esac
done
# A pack outside context-rules/*/*.md is never read (harbor#588), so every .md found under both trees must sit
# at an accepted depth; README is docs. Read line by line (a name may hold a space), through a file so `bad` counts.
_ijl="${TMPDIR:-/tmp}/ij1loc.$$"
for _ijd in "$ROOT/context-rules" "$ROOT/inject.d" "$ROOT/.claude/inject.d" ${_INJ_DIR:+"$_INJ_DIR"}; do
  [ -d "$_ijd" ] || continue
  find "$_ijd" -type f -name '*.md' 2>/dev/null
done | sort > "$_ijl"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  case "$f" in "$ROOT"/*) _rel="${f#$ROOT/}"; _lbl="$_rel" ;; *) _rel="${f#"${_INJ_DIR%/*}"/}"; _lbl="private:$_rel" ;; esac
  case "${_rel##*/}" in README.md) continue ;; esac
  # Core's old layout is retired (harbor#1010): the installer no longer reads it, so a rule there never ships.
  case "$_lbl" in inject.d/*|.claude/inject.d/*)
    bad context.pack-shape "rule sits in the retired inject.d/ layout, which nothing installs; move it to context-rules/<scope>/<id>.md: $_lbl"; continue ;; esac
  [ "$(printf '%s' "$_rel" | awk -F/ '{ print NF }')" -eq 3 ] \
    || bad context.pack-shape "pack sits where nothing installs or reads it (contracts/injection-rule.md names context-rules/<scope>/): $_lbl"
done < "$_ijl"
rm -f "$_ijl"
# The subshell above cannot increment FAIL — the same defect CLI1's header
# records three times over — so its violations are counted through a file.
if [ -f "${TMPDIR:-/tmp}/ij1.$$" ]; then
  _vtally context.pack-shape "$(wc -c < "${TMPDIR:-/tmp}/ij1.$$" | tr -d ' ')"
  rm -f "${TMPDIR:-/tmp}/ij1.$$"
fi
}

# ── IJ2 · the project registry and the pack directories agree ──────────────
# Both directions: a pack dir with no row is never seeded, and a row with no dir is advertised every session.
rule_IJ2() {
rule "context.registry-dirs context-rules/<project>/ and the box tier's projects.tsv name the same projects"
# The registry and the project pack folders are the private layer's (harbor#1149): <private>/context-rules/user/projects.tsv
# and <private>/context-rules/<project>/ (harbor#1010). Core ships neither, so with no private layer there is nothing to compare, and
# the rule says it did not look rather than passing.
_inj_load
_reg="$_INJ_REG"
if [ -n "$_reg" ]; then
  for d in "$_INJ_DIR"/*/; do
    [ -d "$d" ] || continue
    n="$(basename "$d")"; case "$n" in box|user) continue ;; esac
    awk -F'\t' -v k="$n" '$1 == k { found = 1 } END { exit !found }' "$_reg" \
      || bad context.registry-dirs "${_INJ_DIR##*/}/$n/ has no row in projects.tsv, so nothing ever seeds it"
  done
  while IFS='	' read -r _n _p _rest; do
    case "$_n" in ''|'#'*) continue ;; esac
    [ -n "$_p" ] || { bad context.registry-dirs "projects.tsv row '$_n' has no path"; continue; }
    case "$_p" in '~/'*) ;; *) bad context.registry-dirs "projects.tsv path is not ~-relative ('$_p') — CONSTITUTION §3" ;; esac
    # A row is covered when EITHER home holds packs (harbor#177: the repo itself keeps them in its own tree),
    # derived rather than declared. A repo absent from this box is UNDECIDABLE, never green.
    _abs="$HOME/${_p#\~/}"
    if [ -d "$_INJ_DIR/$_n" ]; then
      :   # seeded from the private layer
    elif [ ! -d "$_abs" ]; then
      _advn context.registry-dirs "$_p"; _advp '  ADVISORY [context.registry-dirs] %s is not on this box — cannot tell whether anything governs %s\n' "$_p" "$_n"
    elif [ -n "$(find "$_abs/context-rules" -path "$_abs/context-rules/user" -prune -o -name '*.md' -print 2>/dev/null | head -1)" ]; then
      :   # self-seeded: the packs live in the project's own tree (harbor#1010)
    else
      bad context.registry-dirs "projects.tsv row '$_n' has no packs — none in the private ${_INJ_DIR##*/}/$_n/ and none in $_p/context-rules/ — so the pointer advertises it in every session and no rule of its own can fire"
    fi
  done < "$_reg"
elif [ -n "$_INJ_DIR" ]; then
  bad context.registry-dirs "the private layer's ${_INJ_BOX#"${_INJ_DIR%/*}"/}/projects.tsv is missing — the pointer has no registry"
else
  printf '  no private layer with a context-rules/ on this box, so there is no registry to compare against the pack folders — not checked.\n'
fi
}

# ── T1c · the plan completion state is generated, not stated (harbor#117) ──
# docs/generated/plan.md derives from each ticket `- Evidence:` line and must be current.
# The advisory counts UNDECLARED tickets: how much of the plan is still prose.
rule_T1c() {
rule "doc.plan-generated docs/generated/plan.md is regenerated, not hand-edited (harbor#117)"
if _export_tree docs/reports/platform-build-tickets.md; then
  printf '  (skipped: docs/generated/plan.md is generated from docs/reports/platform-build-tickets.md, which is dev-layer and not in this tree, so there is nothing to regenerate it from)\n'
elif [ -f "$ROOT/bin/status-plan-generate.sh" ]; then
  if ! sh "$ROOT/bin/status-plan-generate.sh" --check >/dev/null 2>&1; then
    bad doc.plan-generated "docs/generated/plan.md is stale — run: sh bin/status-plan-generate.sh"
  fi
  _t1c="$(sh "$ROOT/bin/status-plan-generate.sh" --summary 2>/dev/null || true)"
  case "$_t1c" in
    *' 0 UNDECLARED'*) printf '  every plan ticket names a falsifier.\n' ;;
    *UNDECLARED*)      _advn doc.plan-generated undeclared-falsifiers; _advp '  ADVISORY [doc.plan-generated] %s — an UNDECLARED ticket cannot be proven finished\n' "$_t1c" ;;
  esac
fi
}

# ── IJ3 · the registry against the ESTATE, not against itself ──────────────
# An unregistered governed repo is invisible to IJ2 and never named to a session. Advisory: governing it
# is the operator call. Governed = a git repo with .agents/ or .claude/, depth 1 under PORT_ROOT (harbor#1278).
rule_IJ3() {
rule "context.repo-registered every governed repo on this box has a registry row"
_inj_load
_ij3_reg="$_INJ_REG"
_ij3_home="${HARBOR_LINT_ESTATE_ROOT:-$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --port-root 2>/dev/null || :)}"
if [ -f "$_ij3_reg" ] && [ -d "$_ij3_home" ]; then
  _ij3_missing=0; _ij3_total=0
  for _r in "$_ij3_home"/*/; do
    [ -d "$_r/.git" ] || continue
    { [ -d "$_r/.agents" ] || [ -d "$_r/.claude" ]; } || continue
    _rn="$(basename "$_r")"
    _ij3_total=$(( _ij3_total + 1 ))
    # Match on the NAME column, the same key IJ2 uses, so the two rules cannot
    # disagree about what "registered" means.
    awk -F'\t' -v k="$_rn" '$1 == k { found = 1 } END { exit !found }' "$_ij3_reg" && continue
    _ij3_extra=''
    [ -d "$_r/.claude/skills" ] && _ij3_extra=' — and it carries .claude/skills nothing outside can see'
    _adv context.repo-registered "$_rn"; _advp '  ADVISORY [context.repo-registered] governed but unregistered: %s%s\n' "$_rn" "$_ij3_extra"
    _ij3_missing=$(( _ij3_missing + 1 ))
  done
  if [ "$_ij3_missing" -eq 0 ]; then
    printf '  all %s governed repo(s) on this box have a registry row.\n' "$_ij3_total"
  else
    printf '  %s of %s governed repo(s) are unregistered — the pointer names the rest.\n' \
      "$_ij3_missing" "$_ij3_total"
  fi
fi
}

# ── IJ4 · a tracked project pack must actually be seeded to its project ────
# Seeding is opt-in, so a committed pack can sit undelivered while nothing consults the installer status.
# ADVISORY: it reads sibling repos, which a CI runner lacks.
rule_IJ4() {
rule "drift.pack-installed every tracked pack is installed where the engine reads it — box and project"
_inj_load
_ij4_reg="$_INJ_REG"
_ij4_home="${HARBOR_LINT_ESTATE_ROOT:-$HOME}"
_ij4_bad=0; _ij4_seen=0
# THE PROJECT PACKS ARE THE PRIVATE LAYER'S (harbor#1149): <private>/context-rules/<name>/ (or inject.d/<name>/) seeded by `context-injection-install.sh
# --projects`. With no registry there is nothing to seed them by, and the box tier below is still judged.
if [ -n "$_ij4_reg" ]; then
  for _d in "$_INJ_DIR"/*/; do
    [ -d "$_d" ] || continue
    _n="$(basename "$_d")"; case "$_n" in box|user) continue ;; esac
    _t="$(awk -F'\t' -v k="$_n" '$1 == k { print $2; exit }' "$_ij4_reg" 2>/dev/null || true)"
    case "$_t" in '~/'*) _t="$_ij4_home/${_t#'~/'}" ;; esac
    # No row, or no such directory on this box, is IJ2's business and IJ3's.
    { [ -n "$_t" ] && [ -d "$_t" ]; } || continue
    _ij4_seen=$(( _ij4_seen + 1 ))
    # Seeded into the repo's own context-rules/<name>/ since harbor#1010.
    _ij4_sd="context-rules/$_n"
    if [ ! -d "$_t/$_ij4_sd" ]; then
      _adv drift.pack-installed "never-seeded:$_n"; _advp '  ADVISORY [drift.pack-installed] %s pack is tracked but NEVER SEEDED: %s/%s does not exist\n' \
        "$_n" "${_t#"$_ij4_home"/}" "$_ij4_sd"
      _ij4_bad=$(( _ij4_bad + 1 ))
    elif ! diff -r "$_d" "$_t/$_ij4_sd" >/dev/null 2>&1; then
      _adv drift.pack-installed "drifted:$_n"; _advp '  ADVISORY [drift.pack-installed] %s pack has drifted from the repo copy: %s/%s\n' \
        "$_n" "${_t#"$_ij4_home"/}" "$_ij4_sd"
      _ij4_bad=$(( _ij4_bad + 1 ))
    fi
  done
fi
# THE BOX TIER TOO, since box packs load in every session. It is core context-rules/user plus the private
# box files (harbor#1149, #1010); only what the installer takes (.md and projects.tsv) is compared.
_ij4_cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
if [ -d "$ROOT/context-rules/user" ] && [ -d "$_ij4_cfg" ]; then
  _ij4_u="${TMPDIR:-/tmp}/ij4u.$$"; mkdir -p "$_ij4_u"; cp -R "$ROOT/context-rules/user/." "$_ij4_u/" 2>/dev/null || :
  if [ -n "$_INJ_BOX" ]; then
    for _pf in "$_INJ_BOX"/*.md "$_INJ_BOX"/projects.tsv; do [ -f "$_pf" ] && cp "$_pf" "$_ij4_u/"; done
  fi
  _ij4_seen=$(( _ij4_seen + 1 ))
  if [ ! -d "$_ij4_cfg/context-rules/user" ]; then
    _adv drift.pack-installed box-never-installed; _advp '  ADVISORY [drift.pack-installed] the BOX packs are tracked but NEVER INSTALLED: %s/context-rules/user does not exist\n' \
      "${_ij4_cfg#"$HOME"/}"
    _ij4_bad=$(( _ij4_bad + 1 ))
  elif ! diff -r "$_ij4_u" "$_ij4_cfg/context-rules/user" >/dev/null 2>&1; then
    _adv drift.pack-installed box-drifted; _advp '  ADVISORY [drift.pack-installed] the BOX packs have drifted from the repo copy: %s/context-rules/user\n' \
      "${_ij4_cfg#"$HOME"/}"
    _ij4_bad=$(( _ij4_bad + 1 ))
  fi
  rm -rf "$_ij4_u"
fi
if [ "$_ij4_seen" -gt 0 ]; then
  if [ "$_ij4_bad" -eq 0 ]; then
    printf '  all %s tracked pack set(s) present on this box are installed and current.\n' "$_ij4_seen"
  else
    printf '  %s of %s need: sh bin/context-injection-install.sh --live --apply --projects\n' "$_ij4_bad" "$_ij4_seen"
  fi
fi
}

# ── CM1 · a slash command script must resolve from the session cwd ──────────
# Commands install globally and run in any cwd, so a repo-relative `sh bin/x.sh` is a call into nothing,
# which X7 (scripts only) cannot see.
# ── IJ5 · the registry against the DISK, in the direction nothing else walks ─
# A renamed repo keeps a stale row that project-pointer.sh drops silently. Fires only when at least one row
# resolves (a bare CI checkout resolves none). ADVISORY: repair or retire is the operator call.
rule_IJ5() {
rule "context.registry-resolves every registry row still resolves to a directory"
_inj_load
_ij5_reg="$_INJ_REG"
_ij5_home="${HARBOR_LINT_ESTATE_ROOT:-$HOME}"
if [ -f "$_ij5_reg" ]; then
  _ij5_live=0; _ij5_dead=0; _ij5_names=''
  while IFS='	' read -r _n _p _rest; do
    case "$_n" in ''|'#'*) continue ;; esac
    [ -n "$_p" ] || continue
    case "$_p" in '~/'*) _pa="$_ij5_home/${_p#'~/'}" ;; *) _pa="$_p" ;; esac
    if [ -d "$_pa" ]; then
      _ij5_live=$(( _ij5_live + 1 ))
    else
      _ij5_dead=$(( _ij5_dead + 1 ))
      _ij5_names="$_ij5_names$_n ($_p)
"
    fi
  done < "$_ij5_reg"
  if [ "$_ij5_live" -eq 0 ]; then
    printf '  no registry row resolves here, so this box cannot tell a stale row from an absent checkout — not checked.\n'
  elif [ "$_ij5_dead" -eq 0 ]; then
    printf '  all %s registry row(s) resolve to a directory on this box.\n' "$_ij5_live"
  else
    printf '%s' "$_ij5_names" | while IFS= read -r _row; do
      [ -n "$_row" ] || continue
      _adv context.registry-resolves "$_row"; _advp '  ADVISORY [context.registry-resolves] registry row points at nothing: %s — the pointer DROPS it in silence, so every session is told a count that excludes it\n' "$_row"
    done
  fi
fi
}

# context-rules/ is NOT scanned: injection-rule.sh wraps every `run:` in `cd "$REPO"`, so relative is correct there.
# ── IJ6 · a governed repo whose sessions load NO memory (advisory) ──────────
# The memory store is keyed by cwd. This is the C8 caller of memory-route.sh (harbor#466). Its exit 3
# (or 2, before D-49) means it stood down, not a finding. ADVISORY: the remedy writes into the config dir.
rule_IJ6() {
rule "memory.repo-reachable every governed repo's sessions can load the memory store"
_ij6_tool="$ROOT/bin/memory-route.sh"
_ij6_cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
if [ -x "$_ij6_tool" ] || [ -f "$_ij6_tool" ]; then
  if [ -d "$_ij6_cfg/projects" ]; then
    _ij6_out="$(HARBOR_SCOPE_REPO="$ROOT" sh "$_ij6_tool" --dir "$_ij6_cfg" --quiet 2>/dev/null)"; _ij6_rc=$?
    case "$_ij6_rc" in
      0) printf '  every governed repo on this box loads the memory store.\n' ;;
      1) _ij6_blind="$(HARBOR_SCOPE_REPO="$ROOT" sh "$_ij6_tool" --dir "$_ij6_cfg" 2>/dev/null | sed -n 's/^  BLIND[[:space:]]*\([^[:space:]]*\).*/\1/p')"
         _ij6_n="$(printf '%s\n' "$_ij6_blind" | grep -c .)"
         # The ledger records this once, as check/memory.route, from the receipt the run above just
         # wrote (harbor#896); a lint/IJ6 finding over the same repos would file it twice.
         _adv memory.repo-reachable -; _advp '  ADVISORY [memory.repo-reachable] %s governed repo(s) start with NO memory — sh bin/memory-route.sh --live --apply\n' "$_ij6_n" ;;
      3) : ;;   # stood down (D-29 unchecked): not a live box, and never a finding
      2) : ;;   # D-49 window: the code a stood-down run exited before D-49 (and a usage error today): read the same
      *) : ;;   # anything else is no verdict either
    esac
  fi
fi
}

rule_CM1() {
rule "skill.command-script-resolves every script a slash command invokes resolves from the session's cwd, not just the repo root"
# SHAPE ONLY, never existence on the ambient filesystem: stat under $HOME grades another tree than the one
# linted. Existence is checked only when the path lands inside $ROOT.
_cm_scripts="${TMPDIR:-/tmp}/.helm-cm1.$$"
for f in "$ROOT"/commands/*.md; do
  [ -f "$f" ] || continue
  _cmb="${f#"$ROOT"/}"
  # `sh`, an optional flag, then the path. Prose counts on purpose: a command file
  # that TELLS the operator to run `sh bin/x.sh` hands them a line that fails from
  # where they are standing.
  grep -oE 'sh +(-[a-z]+ +)?[^ `|)]+\.sh' "$f" 2>/dev/null \
    | sed -E 's/^sh +(-[a-z]+ +)?//' | sort -u > "$_cm_scripts" || :
  while IFS= read -r _cmp; do
    [ -n "$_cmp" ] || continue
    # A LEADING QUOTE IS NOT PART OF THE PATH, or `sh "$HOME/x.sh"` reads as repo-relative.
    _cmp="${_cmp#\"}"; _cmp="${_cmp#\'}"
    _cmp="${_cmp%\"}"; _cmp="${_cmp%\'}"
    [ -n "$_cmp" ] || continue
    case "$_cmp" in
      /*)    _cma="$_cmp" ;;
      '~/'*) _cma="" ;;    # absolute by shape; whose $HOME is not this rule's business
      '$'*)  continue ;;   # a variable is the operator's to resolve; not decidable here
      *)
        # A `cd` earlier in the same command makes a relative path correct, as for context-rules.
        if grep -qE '(cd [^&|;]+(&&|;) *)?sh +(-[a-z]+ +)?["'"'"']?'"$(printf '%s' "$_cmp" | sed 's/[.[\*^$/]/\\&/g')" "$f" 2>/dev/null \
           && grep -qE 'cd [^&|;]+(&&|;) *sh +(-[a-z]+ +)?["'"'"']?'"$(printf '%s' "$_cmp" | sed 's/[.[\*^$/]/\\&/g')" "$f" 2>/dev/null; then
          continue
        fi
        bad skill.command-script-resolves "$_cmb invokes \`sh $_cmp\` — repo-relative with no preceding cd, and a slash command runs in the session's cwd"
        continue ;;
    esac
    # Only a path that lands inside the tree under test can be checked for
    # existence here. Anything else is a claim about another machine.
    case "$_cma" in
      "$ROOT"/*) [ -f "$_cma" ] || bad skill.command-script-resolves "$_cmb invokes \`sh $_cmp\`, which does not exist in this tree" ;;
    esac
  done < "$_cm_scripts"
done
rm -f "$_cm_scripts"
}

# ── CM2 · a command allowed-tools must PERMIT the command it runs ───────────
# `allowed-tools` matches by PREFIX with `:*` as argument wildcard, so ask whether ANY grant permits the call;
# a bare `Bash` permits all. Read every Bash(...) in the whole frontmatter, or a YAML list disables the rule.
rule_CM2() {
rule "skill.command-tools-allowed a slash command's allowed-tools permits the invocation in its body"
for f in "$ROOT"/commands/*.md; do
  [ -f "$f" ] || continue
  _cmb="${f#"$ROOT"/}"
  # The frontmatter block only: line 1 `---` up to the closing `---`.
  _cm_fm="${TMPDIR:-/tmp}/.helm-cm2fm.$$"
  awk 'NR==1 && $0=="---" {inx=1; next} inx && $0=="---" {exit} inx {print}' "$f" > "$_cm_fm" 2>/dev/null || :
  # A bare `Bash` (no parentheses) permits every Bash call — nothing to check.
  if grep -qE '(^|[[:space:],-])Bash([[:space:],]|$)' "$_cm_fm" 2>/dev/null; then
    rm -f "$_cm_fm"; continue
  fi
  _cm_grants="${TMPDIR:-/tmp}/.helm-cm2g.$$"
  grep -oE 'Bash\([^)]*\)' "$_cm_fm" 2>/dev/null \
    | sed -E 's/^Bash\(//; s/\)$//; s/:\*$//' | sort -u > "$_cm_grants" || :
  rm -f "$_cm_fm"
  # No allowed-tools at all is not this rule's business — the harness prompts, and
  # a command file may legitimately declare none.
  if [ ! -s "$_cm_grants" ]; then rm -f "$_cm_grants"; continue; fi
  _cm_inv="${TMPDIR:-/tmp}/.helm-cm2i.$$"
  # The whole invocation, not just its path: prefix matching needs the real string.
  sed -n 's/^!`\(.*\)`.*/\1/p' "$f" 2>/dev/null | sort -u > "$_cm_inv" || :
  while IFS= read -r _cmi; do
    [ -n "$_cmi" ] || continue
    _cm_ok=0
    while IFS= read -r _cmg; do
      [ -n "$_cmg" ] || continue
      case "$_cmi" in "$_cmg"*) _cm_ok=1; break ;; esac
    done < "$_cm_grants"
    [ "$_cm_ok" -eq 1 ] || bad skill.command-tools-allowed "$_cmb runs \`$_cmi\` and no allowed-tools grant is a prefix of it — every use prompts"
  done < "$_cm_inv"
  rm -f "$_cm_grants" "$_cm_inv"
done
}

# ── CM3 · the installed slash commands must not drift from the repo (harbor#214) ──
# Advisory like X2 and X8: direction is a judgement. By mtime, and UNDECIDABLE is said, not guessed.
rule_CM3() {
rule "drift.slash-commands the installed slash commands do not drift from the repo"
_cm3_live="${HARBOR_DEPLOY_LIVE_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}}/commands"
_cm3_n=0
for f in "$ROOT"/commands/*.md; do
  [ -f "$f" ] || continue
  _cm3_b="$(basename "$f")"
  _cm3_d="$_cm3_live/$_cm3_b"
  # NOT INSTALLED IS A CHOICE, the same call X2 makes — a command can be tracked
  # and deliberately not deployed. Drift is a comparison, and there is nothing to
  # compare against.
  [ -f "$_cm3_d" ] || continue
  cmp -s "$f" "$_cm3_d" && continue
  # _x8_repo_time / _x8_mtime, not a third copy: the `stat -f` trap, and the worktree checkout stamp that
  # would advise reinstalling over newer live work.
  _cm3_rm="$(_x8_repo_time "$f")"; _cm3_lm="$(_x8_mtime "$_cm3_d")"
  if [ -n "$_cm3_rm" ] && [ -n "$_cm3_lm" ] && [ "$_cm3_lm" -gt "$_cm3_rm" ]; then
    _adv drift.slash-commands "live-newer:$_cm3_b"; _advm "  ADVISORY [drift.slash-commands] LIVE IS NEWER — capture it into the repo, do NOT reinstall: $_cm3_b" >&2
  elif [ -n "$_cm3_rm" ] && [ -n "$_cm3_lm" ] && [ "$_cm3_rm" -gt "$_cm3_lm" ]; then
    _adv drift.slash-commands "repo-newer:$_cm3_b"; _advm "  ADVISORY [drift.slash-commands] repo is newer — the box lags; reinstall is the right direction: $_cm3_b" >&2
  else
    _adv drift.slash-commands "undecidable:$_cm3_b"; _advm "  ADVISORY [drift.slash-commands] differs, direction UNDECIDABLE — read the diff before either copy: $_cm3_b" >&2
  fi
  _cm3_n=$(( _cm3_n + 1 ))
done
[ "$_cm3_n" -eq 0 ] || echo "  $_cm3_n installed command(s) have drifted — sh bin/skill-install.sh commands --all --live" >&2
}

# ── C2 · no Claude attribution in commit messages ──────────────────────────
rule_C2() {
rule "git.no-ai-attribution no AI attribution in commits on THIS branch (main's older commits get a note)"
# THE PATTERN IS READ FROM hooks/commit-msg, its one owner: the hook can prevent a trailer, C2 only count it.
# A missing hook is itself the violation, never an inline fallback copy.
_c2_hook="$ROOT/hooks/commit-msg"
_c2_ere=''
if [ -f "$_c2_hook" ]; then
  _c2_ere="$(sed -n "s/^HARBOR_LINT_ATTRIBUTION_ERE='\(.*\)'$/\1/p" "$_c2_hook" | head -1)"
  [ -n "$_c2_ere" ] || bad git.no-ai-attribution "hooks/commit-msg no longer defines HARBOR_LINT_ATTRIBUTION_ERE — C2 has no pattern to enforce"
else
  bad git.no-ai-attribution "hooks/commit-msg is missing — the attribution rule has a linter but no mechanism"
fi
# Three ways C2 once inspected nothing (harbor#307): .git is a FILE in a worktree (ask rev-parse); main..HEAD
# is empty on main (anchor on the pushed tip, origin/main); the advisory window was too short (read all history).
# The pattern is line-anchored, so prose about the trailer does not count.
if [ -n "$_c2_ere" ] && git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  base=""
  for _c2b in origin/main main; do
    git -C "$ROOT" rev-parse --verify -q "$_c2b" >/dev/null 2>&1 && { base="$_c2b"; break; }
  done
  if [ -n "$base" ]; then
    n="$(git -C "$ROOT" log --format='%B' "$base..HEAD" 2>/dev/null | grep -ciE "$_c2_ere" || true)"
    [ "${n:-0}" -gt 0 ] && bad git.no-ai-attribution "$n commit(s) not yet on $base carry AI attribution (rewritable — they are unpushed)"
    # Pushed history is reported, never blocking: fixing it needs a force-push to
    # a shared branch, which is the operator's decision. FULL history: a
    # window would miss an older trailer.
    m="$(git -C "$ROOT" log --format='%B' "$base" 2>/dev/null | grep -ciE "$_c2_ere" || true)"
    [ "${m:-0}" -gt 0 ] && { _advn git.no-ai-attribution "attributed-commits:$base"; _advp '  ADVISORY [git.no-ai-attribution] %s pre-existing commit(s) on %s carry attribution (needs a force-push to fix)\n' "$m" "$base"; }
  else
    # A REPO WITH NO BASE REF IS NOT A CLEAN REPO: no commit was read, so say so.
    _advn git.no-ai-attribution no-base; _advp '  ADVISORY [git.no-ai-attribution] no origin/main or main ref in this checkout — NO commit was inspected\n' >&2
  fi
  # Only hooks/commit-msg can PREVENT a trailer, so its install is read on every run (harbor#490).
  # Advisory: installing is not the linter act. Silent under GITHUB_ACTIONS and HARBOR_LINT_DISPOSABLE
  # (throwaway clone with hooksPath=/dev/null, harbor#879).
  if [ -z "${GITHUB_ACTIONS:-}" ] && [ -z "${HARBOR_LINT_DISPOSABLE:-}" ] && [ -f "$_c2_hook" ]; then
    _c2_hp="$(git -C "$ROOT" config --get core.hooksPath 2>/dev/null || true)"
    # RESOLVED AGAINST $ROOT, because --git-common-dir answers relative and would join onto the caller cwd
    # (harbor#307).
    _c2_gd="$(git -C "$ROOT" rev-parse --git-common-dir 2>/dev/null || echo .git)"
    case "$_c2_gd" in /*) ;; *) _c2_gd="$ROOT/$_c2_gd" ;; esac
    # git runs hooks from core.hooksPath when set, else <common-dir>/hooks; a worktree's hooksPath names the main
    # checkout's hooks by absolute path, which the old `hooks|$ROOT/hooks` test called "not installed" (harbor#879).
    case "$_c2_hp" in
      "") _c2_hd="$_c2_gd/hooks" ;;
      /*) _c2_hd="$_c2_hp" ;;
      *) _c2_hd="$ROOT/$_c2_hp" ;;
    esac
    case "$_c2_hp" in
      hooks|"$ROOT/hooks") ;;
      *) # ALL THREE TRACKED HOOKS, not just commit-msg. The state first measured
         # Every hook is checked, listed from hooks/: pre-push is the only local run of the leak rules.
         # The message names no hook in prose, or a suite arm asserting the name passes on that sentence.
         _c2_missing=''
         for _c2_h in "$ROOT"/hooks/*; do
           [ -f "$_c2_h" ] || continue
           _c2_hn="${_c2_h##*/}"
           [ -e "$_c2_hd/$_c2_hn" ] || _c2_missing="$_c2_missing $_c2_hn"
         done
         [ -z "$_c2_missing" ] \
           || { _advn git.no-ai-attribution $_c2_missing; _advp '  ADVISORY [git.no-ai-attribution] tracked hook(s) NOT installed (core.hooksPath=%s):%s — the counter is not the mechanism; these are. Install them: git -C %s config core.hooksPath hooks\n' \
                "${_c2_hp:-unset}" "$_c2_missing" "$ROOT"; } ;;
    esac
  fi
fi
}

# ── HP1 · no tracked file names this machine's home directory (harbor#602) ──
rule_HP1() {
rule "lint.no-home-path no tracked file names the running user's home directory by absolute path"
# harbor#602: a test naming its author home passes vacuously elsewhere. The pattern is derived from $HOME,
# never written here; a literal /Users/ ban would flag deliberate fixtures. Use $HOME, ~ or @HOME@.
# Excluded: evals/ and skills EVALS runs (captured records) and admission-baseline.md (measured payloads).
_hp1_home="${HOME:-}"
case "$_hp1_home" in
  ''|/) _advn lint.no-home-path home-unset; _advp '  ADVISORY [lint.no-home-path] $HOME is "%s" — NO file was inspected\n' "$_hp1_home" >&2 ;;
  *)
    if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
      # To a file, not a pipe, or `bad` is lost. git grep exit is read: 1 is no match, 128 inspected nothing.
      _hp1_tmp="${TMPDIR:-/tmp}/harbor-hp1.$$"
      _hp1_rc=0
      git -C "$ROOT" grep -n -I -F -e "$_hp1_home" -- . \
        ':(exclude)evals' ':(exclude,glob)skills/*/EVALS/RUN-*/**' \
        ':(exclude)docs/explanation/admission-baseline.md' > "$_hp1_tmp" 2>/dev/null || _hp1_rc=$?
      [ "$_hp1_rc" -le 1 ] || bad lint.no-home-path "git grep exited $_hp1_rc — NO file was inspected, and this is not a pass"
      # The path and line only: the matched text carries the home it is about.
      while IFS=: read -r _hp1_f _hp1_n _hp1_rest; do
        bad lint.no-home-path "$_hp1_f:$_hp1_n names this machine's home — write \$HOME or ~ (in a corpus fixture, @HOME@)"
      done < "$_hp1_tmp"
      rm -f "$_hp1_tmp"
    else
      _advn lint.no-home-path not-a-checkout; _advp '  ADVISORY [lint.no-home-path] %s is not a git checkout — NO file was inspected\n' "$ROOT" >&2
    fi ;;
esac
}

# ── ROOT1 · every root default agrees with contracts/roots.tsv (harbor#630) ──
rule_ROOT1() {
rule "scope.root-defaults every repo-root default matches contracts/roots.tsv"
# Repo paths named by hand had already diverged (two variables, one repo). The comparison lives in
# scope-roots.sh --check alone; this rule only runs it. Its suite is tests/scope/roots/roots.test.sh.
_root1_out="${TMPDIR:-/tmp}/harbor-root1.$$"
if sh "$ROOT/bin/scope-roots.sh" --check > "$_root1_out" 2>&1; then
  say "  $(tail -1 "$_root1_out")"
else
  # scope-roots.sh --check logs its disagreements through bin/library-log.sh (harbor#771): each is a
  # "  FAIL: <what>" line, not the pre-LOG1 "ROOTS  <what>" this used to key on.
  while IFS= read -r _root1_l; do
    case "$_root1_l" in
      '  FAIL: '*) bad scope.root-defaults "${_root1_l#  FAIL: }" ;;
    esac
  done < "$_root1_out"
fi
rm -f "$_root1_out"
}

# ── SHIM1 · the operator's PATH shims still point at a file (advisory) ───────
rule_SHIM1() {
rule "drift.shim-targets every shim in contracts/shims.tsv points where the table says"
# ADVISORY: nothing creates the ~/.local/bin shims, so a fresh clone has none; it catches a shim never installed
# or left dangling (harbor#619). A COUNT, not a list. The install standard dry run only reads (harbor#765).
_shim1_out="${TMPDIR:-/tmp}/harbor-shim1.$$"
sh "$ROOT/bin/deploy-shim-install.sh" --live > "$_shim1_out" 2>&1 || :
_shim1_n="$(grep -cE '^  (note: [^ ]+: would (link|repoint) |FAIL: )' "$_shim1_out" || true)"
if [ "${_shim1_n:-0}" -eq 0 ] && grep -q '^  ok: ' "$_shim1_out"; then
  say "  all $(grep -c '^  ok: ' "$_shim1_out") shim(s) point where the table says."
else
  _adv drift.shim-targets shims; _advp '  ADVISORY [drift.shim-targets] %s shim(s) missing, mispointed or blocked — sh bin/deploy-shim-install.sh --live, then --apply --live\n' \
    "${_shim1_n:-0}" >&2
fi
grep -E '^  WARN: .* is unmanaged' "$_shim1_out" 2>/dev/null | while IFS= read -r _shim1_u; do
  _adv drift.shim-targets "unmanaged:${_shim1_u%% is unmanaged*}"; _advp '  ADVISORY [drift.shim-targets] %s\n' "${_shim1_u#  WARN: }" >&2
done
rm -f "$_shim1_out"
}

# ── LOG1 · one log format: log-lib, FAIL-then-fix, and a ratchet (harbor#771) ─
# contracts/logging.md is the rule; this makes it binding over every shell program in bin/. A floor
# file (channel 2), a protocol row (channel 3) and the two named files below are in it by other means.
rule_LOG1() {
rule "lint.log-contract bin/ logs through library-log.sh, every FAIL has a fix, and contracts/log-exempt.tsv only shrinks (contracts/logging.md)"
_l1t="${TMPDIR:-/tmp}/log1.$$"; rm -rf "$_l1t"; mkdir -p "$_l1t"; : > "$_l1t/msgs"; : > "$_l1t/rows"
_l1_tsv="$ROOT/contracts/log-exempt.tsv"
[ ! -f "$_l1_tsv" ] || grep -vE '^[[:space:]]*(#|$)' "$_l1_tsv" | awk -F'\t' 'NR > 1 || $1 != "path"' > "$_l1t/rows"
# The library and this linter print a parsed protocol, not a run log; the other libraries print only a value
# (harbor#1278, #1597), and library-alert.sh one stderr line that IS the notification.
_l1_named='bin/library-log.sh bin/lint-conventions.sh bin/library-fs.sh bin/library-alert.sh bin/library-hub.sh bin/library-board.sh bin/library-git-safe.sh bin/library-clipboard.sh'
_l1_code() { sed -e 's/^[[:space:]]*#.*$//' -e 's/[[:space:]]#.*$//' "$1"; }  # comments blanked, lines kept
_l1_uses() { _l1_code "$1" | grep -qE '(^|[;&|[:space:]])\.[[:space:]]+[^;]*library-log\.sh'; }
_l1_floor() { # channel 2: library-admission.sh, or F1's mark of an installed floor file
  [ "${1##*/}" = library-admission.sh ] && return 0
  grep -vE '^[[:space:]]*(#|$)' "$1" 2>/dev/null | head -1 | grep -qE 'HARBOR_ADMISSION_DISABLE'
}
# Channel 3 evidence that the harness reads a file's stdout (harbor#771): an installer composes it as a
# harness command (not in an echoed instruction), a rule pack runs it, or it builds Claude Code hook JSON.
_l1_harness() { # <rel>
  _l1h="${1##*/}"
  # A hook engine is harness-run when its manifest binds it: bin/deploy-hooks.sh renders that wiring (D-88).
  case "$1" in hooks/*/*.sh) grep -q '^wire	' "$ROOT/${1%/*}/manifest.tsv" 2>/dev/null && return 0 ;; esac
  for _l1i in "$ROOT"/bin/*install*.sh; do
    [ -f "$_l1i" ] && [ ! -L "$_l1i" ] || continue   # not a rename shim (harbor#961)
    _l1_code "$_l1i" | grep -vE '^[[:space:]]*(echo|printf)[[:space:]]' \
      | grep -qF -e "/bin/sh \$DIR/bin/$_l1h" -e "/bin/sh \\\"\$DIR/bin/$_l1h" -e "/bin/sh \"\$DIR/bin/$_l1h" && return 0
    # The table form (harbor#766): <event>;<matcher>;<argv>;... rows in a `cat <<'ROWS'` heredoc, where
    # a bare argv word is a file in bin/. A comment row, or a row outside the table, is not a wiring.
    awk -F';' -v b="$_l1h" '/\(\) *\{ *cat <<.?ROWS.?$/ { t = 1; next } t && /^ROWS$/ { t = 0; next }
      t && $1 ~ /^[A-Z][A-Za-z]+$/ && NF >= 3 { m = split($3, a, " "); for (i = 1; i <= m; i++) if (a[i] == b) h = 1 }
      END { exit !h }' "$_l1i" && return 0
  done
  find "$ROOT/context-rules" -type f 2>/dev/null | while IFS= read -r _l1q; do
    _l1_code "$_l1q" | grep -qF -e "sh \"bin/$_l1h\"" -e "sh bin/$_l1h" && { echo y; break; }
  done | grep -q y && return 0
  _l1_code "$ROOT/$1" | grep -qE '\{[[:space:]]*\\?"?(hookSpecificOutput|systemMessage|additionalContext)\\?"?[[:space:]]*:'
}
_l1_consumer='Claude Code (statusLine|subagentStatusLine|(SessionStart|UserPromptSubmit|PreToolUse|PostToolUse|PostToolUseFailure|Stop|SubagentStart|SubagentStop|PreCompact|Notification|SessionEnd) hook)'
for _l1f in "$ROOT"/bin/* $(_engines); do
  [ -f "$_l1f" ] || continue
  [ -L "$_l1f" ] && continue   # a rename shim (renames.tsv remove_by) is an old name of a file judged under its own (harbor#961)
  case "${_l1f##*/}" in
    *.sh) ;;
    *.*) continue ;;  # .awk .mjs .py cannot source a sh library
    *) case "$(head -1 "$_l1f")" in '#!'*/sh|'#!'*' sh'|'#!'*/bash|'#!'*' bash'|'#!'*/zsh|'#!'*' zsh') ;; *) continue ;; esac ;;
  esac
  _l1p="${_l1f#"$ROOT"/}"   # the real path: a hook engine lives in hooks/<e>/ (D-88), and its log-exempt row says so
  case " $_l1_named " in *" $_l1p "*) printf '%s\tnamed\n' "$_l1p" ;; *)
    if _l1_floor "$_l1f"; then printf '%s\tfloor\n' "$_l1p"
    elif awk -F'\t' -v p="$_l1p" '$1 == p && $2 == "protocol" { f = 1 } END { exit !f }' "$_l1t/rows"; then printf '%s\tprotocol\n' "$_l1p"
    elif _l1_uses "$_l1f"; then printf '%s\tuser\n' "$_l1p"
    else printf '%s\tout\n' "$_l1p"; fi ;;
  esac
done > "$_l1t/class"

# (a) the first literal a printf or echo prints (or the argument a leading %s stands for), and a
# check mark anywhere after one. Alternation, not a bracket: a byte-wise awk reads [✓✗] as bytes.
_l1_markers() { # <file> <rel>
  _l1_code "$1" | awk -v rel="$2" '
    function judge(s) {
      if (s ~ /^[[:space:]]*(•|!!)/) return "a • or !! status mark"
      if (s ~ /^[[:space:]]*([A-Za-z0-9._-]+:[[:space:]]+)?(ERROR:|REFUSING|FAILED:)/) return "an ERROR:/REFUSING/FAILED: status prefix"
      # The words D-29 retired from a log line (contracts/logging.md, "Retired tags"), as a tag: the word, then a colon.
      # PASSWORD: and SKIPPED_COUNT= are not tags, and neither is a padded report label (`WARNING      :`) or a
      # the SKIP column of a suite listing, so the colon must follow the word directly.
      if (match(s, /^[[:space:]]*(PASS|PASSED|OK|SKIP|SKIPPED|UNCHECKED|WARNING|ERR|FATAL):/)) {
        t = substr(s, RSTART, RLENGTH); gsub(/[[:space:]:]/, "", t)
        u = (t ~ /^(PASS|PASSED|OK)$/) ? "ok" : (t ~ /^SKIP(PED)?$/) ? "skip" : (t == "UNCHECKED") ? "FAIL, its fix, exit 3" : (t == "WARNING") ? "WARN" : "FAIL"
        return "the retired tag " t ": (use " u ")"
      }
      if (s ~ /^[[:space:]]*(ok|FAIL|WARN|note|skip|fix):/) return "a TAG line"
      if (s ~ /^──/) return "a header line"
      return ""
    }
    function lit(r,   q, s, i) {
      q = substr(r, 1, 1)
      if (q == "\"" || q == "\047") { s = substr(r, 2); i = index(s, q); return i ? substr(s, 1, i - 1) : s }
      s = r; sub(/[;&|>].*$/, "", s); return s
    }
    { l = $0
      while (match(l, /(^|[^A-Za-z0-9_])(printf|echo)[[:space:]]+/)) {
        r = substr(l, RSTART + RLENGTH); l = r
        sub(/^(-[A-Za-z-]*[[:space:]]+)*/, "", r)
        why = (r ~ /(✓|✗)/) ? "a ✓/✗ status mark" : judge(lit(r))
        if (why == "" && lit(r) ~ /^[[:space:]]*%s/) { a = substr(r, length(lit(r)) + 3); sub(/^[[:space:]]+/, "", a); why = judge(lit(a)) }
        if (why != "") { printf "%s:%d: prints %s itself, around log-lib (contracts/logging.md)\n", rel, NR, why; break }
      } }'
}

# (b) after a log_fail the next log-lib call on its straight-line path is log_fix or log_nofix. A path
# that leaves first (exit, return, else, elif, a case arm, a function end) cannot print one.
_l1_fixes() { # <file> <rel>
  _l1_code "$1" | awk -v rel="$2" '
    function miss(why) { if (pend) printf "%s:%d: a FAIL with no fix line on its path — %s (log_fix <command>, or log_nofix <issue>)\n", rel, pl, why; pend = 0 }
    { l = $0; gsub(/\\./, "", l); gsub(/"[^"]*"/, "\"\"", l); gsub(/\047[^\047]*\047/, "\047\047", l)
      if (l ~ /^}/) miss("the function ends on line " NR)
      gsub(/;;/, " L1ARM ", l)
      n = split(l, T, /[[:space:];&|()]+/)
      for (i = 1; i <= n; i++) { t = T[i]
        if (t == "log_fix" || t == "log_nofix") { pend = 0; continue }
        if (t ~ /^log_(fail|ok|warn|note|skip|head|end)$/) { miss("the next log line is " t " on line " NR); if (t == "log_fail") { pend = 1; pl = NR }; continue }
        if (t == "exit" || t == "return" || t == "else" || t == "elif") miss("the path leaves at " t " on line " NR)
        if (t == "L1ARM") miss("the case arm ends on line " NR)
      } }
    END { miss("the file ends first") }'
}

# (d) a touched protocol file's stderr keeps the line shape: the first literal a printf or echo sends
# to >&2 is a header, a TAG line or the guard channel. A %s- or $var-led one cannot be judged.
_l1_stderr() { # <file> <rel>
  _l1_code "$1" | awk -v rel="$2" '
    function lit(r,   q, s, i) {
      q = substr(r, 1, 1)
      if (q == "\"" || q == "\047") { s = substr(r, 2); i = index(s, q); return i ? substr(s, 1, i - 1) : s }
      s = r; sub(/[;&|>].*$/, "", s); return s
    }
    />&2/ && match($0, /(^|[^A-Za-z0-9_])(printf|echo)[[:space:]]+/) {
      r = substr($0, RSTART + RLENGTH); sub(/^(-[A-Za-z-]*[[:space:]]+)*/, "", r); s = lit(r)
      if (r ~ /(✓|✗)/ || (s !~ /^(── |  (ok|FAIL|WARN|note|skip|fix): |HELM FLOOR \[)/ && s !~ /^[%$]/ && s != ""))
        printf "%s:%d: a stderr diagnostic outside the line shape, in a touched protocol file (contracts/logging.md)\n", rel, NR
    }'
}

# A lib sourced by a sibling that calls log_end has its summary line there (harbor#1060: ci-runners-*-lib.sh); derived from
# the source lines, never listed, so a lib nothing sources, or whose caller never ends the log, still fails.
_l1_sourced_by_ender() { # <file>
  _l1sb="${1##*/}"
  for _l1c in "$ROOT"/bin/*.sh $(_engines); do
    [ "$_l1c" != "$1" ] || continue
    _l1_code "$_l1c" | grep -qE "(^|[;&|[:space:]])\\.[[:space:]]+[^;]*/$_l1sb\"?([[:space:];]|\$)" || continue
    _l1_code "$_l1c" | grep -qE '(^|[^A-Za-z0-9_])log_end([^A-Za-z0-9_]|$)' && return 0
  done
  return 1
}

while IFS='	' read -r _l1p _l1k; do
  _l1f="$ROOT/$_l1p"
  case "$_l1k" in
    protocol)  # its stdout is the harness's, so only a log on stderr is allowed, and it keeps FAIL-then-fix
      if _l1_uses "$_l1f"; then
        _l1_code "$_l1f" | grep -q 'LOG_FD=2' || printf '%s is harness protocol output and sources library-log.sh without LOG_FD=2 — its log would land in the protocol\n' "$_l1p" >> "$_l1t/msgs"
        _l1_fixes "$_l1f" "$_l1p" >> "$_l1t/msgs"
      fi ;;
    floor)
      _l1_uses "$_l1f" && printf '%s is a floor file (channel 2) and sources library-log.sh — its stdout and stderr are the harness'"'"'s\n' "$_l1p" >> "$_l1t/msgs"
      _l1_markers "$_l1f" "$_l1p" >> "$_l1t/msgs" ;;
    user)
      _l1_markers "$_l1f" "$_l1p" >> "$_l1t/msgs"
      _l1_fixes "$_l1f" "$_l1p" >> "$_l1t/msgs"
      if _l1_code "$_l1f" | grep -qE '(^|[^A-Za-z0-9_])log_(ok|fail|warn|note|skip|head)([^A-Za-z0-9_]|$)' \
         && ! _l1_code "$_l1f" | grep -qE '(^|[^A-Za-z0-9_])log_end([^A-Za-z0-9_]|$)' \
         && ! _l1_sourced_by_ender "$_l1f"; then
        printf '%s prints log lines and never calls log_end — no summary line, and no exit code agreeing with one\n' "$_l1p" >> "$_l1t/msgs"
      fi ;;
  esac
done < "$_l1t/class"

# (c) the ratchet: a row may only name an unconverted shell program unchanged since the base, which is
# suite-select's (HARBOR_CI_BASE, default origin/main, from the merge-base), compared by content.
if [ ! -f "$_l1_tsv" ]; then
  printf 'contracts/log-exempt.tsv is missing — every bin/ file outside the standard is unaccounted for\n' >> "$_l1t/msgs"
else
  _l1_mb=""
  if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
    _l1_base="${HARBOR_CI_BASE:-origin/main}"
    git -C "$ROOT" rev-parse --verify -q "$_l1_base^{commit}" >/dev/null 2>&1 \
      && _l1_mb="$(git -C "$ROOT" merge-base "$_l1_base" HEAD 2>/dev/null || true)"
  fi
  if [ -n "$_l1_mb" ]; then
    git -C "$ROOT" ls-tree -r "$_l1_mb" -- bin/ 2>/dev/null | awk -F'\t' '{ split($1, a, " "); print $2 "\t" a[3] }' > "$_l1t/base"
  else
    _advn lint.log-contract no-base; _advp '  ADVISORY [lint.log-contract] no base (%s) to compare against — NO exempt file was checked for change\n' "${HARBOR_CI_BASE:-origin/main}" >&2
  fi
  cut -f1 "$_l1t/rows" | sort | uniq -d | sed 's#^#contracts/log-exempt.tsv lists it twice: #' >> "$_l1t/msgs"
  while IFS='	' read -r _l1p _l1k _l1w; do
    [ -n "$_l1p" ] || continue
    case "$_l1k" in wave-B|ratchet|protocol) ;; *) printf 'contracts/log-exempt.tsv: %s has kind "%s" — wave-B, ratchet or protocol\n' "$_l1p" "$_l1k" >> "$_l1t/msgs"; continue ;; esac
    [ -n "${_l1w:-}" ] || printf 'contracts/log-exempt.tsv: %s has an empty why\n' "$_l1p" >> "$_l1t/msgs"
    if [ ! -e "$ROOT/$_l1p" ]; then  # it can exempt nothing: a file re-created here is new since the base
      _advn lint.log-contract "gone:$_l1p"; _advp '  ADVISORY [lint.log-contract] contracts/log-exempt.tsv lists %s, which is gone — drop the row\n' "$_l1p" >&2; continue
    fi
    if [ "$_l1k" = protocol ]; then
      printf '%s\n' "${_l1w:-}" | grep -qE "$_l1_consumer" \
        || printf 'contracts/log-exempt.tsv: %s is a protocol row that names no consumer — say "Claude Code statusLine", or "Claude Code <Event> hook"\n' "$_l1p" >> "$_l1t/msgs"
      _l1_harness "$_l1p" \
        || printf 'contracts/log-exempt.tsv: %s is a protocol row, but nothing shows the harness reads its output — no installer runs it as a harness command, no rule pack runs it, and it builds no hook JSON\n' "$_l1p" >> "$_l1t/msgs"
    fi
    _l1c="$(awk -F'\t' -v p="$_l1p" '$1 == p { print $2 }' "$_l1t/class")"
    case "$_l1c" in
      out|protocol) ;;
      '') printf 'contracts/log-exempt.tsv lists %s, which is not a shell program in bin/ — LOG1 cannot read it\n' "$_l1p" >> "$_l1t/msgs"; continue ;;
      *) printf 'contracts/log-exempt.tsv lists %s, which already conforms (%s) — drop the row\n' "$_l1p" "$_l1c" >> "$_l1t/msgs"; continue ;;
    esac
    [ -n "$_l1_mb" ] || continue
    _l1b="$(awk -F'\t' -v p="$_l1p" '$1 == p { print $2 }' "$_l1t/base")"
    if [ "$_l1k" = protocol ]; then  # permanent: touching it never trips the ratchet, but its stderr is judged
      [ -n "$_l1b" ] && [ "$_l1b" = "$(git -C "$ROOT" hash-object -- "$_l1p" 2>/dev/null)" ] \
        || _l1_stderr "$ROOT/$_l1p" "$_l1p" >> "$_l1t/msgs"
    elif [ -z "$_l1b" ]; then
      printf '%s is new since the base, so it cannot be exempt — source bin/library-log.sh and drop its row\n' "$_l1p" >> "$_l1t/msgs"
    elif [ "$_l1b" != "$(git -C "$ROOT" hash-object -- "$_l1p" 2>/dev/null)" ]; then
      printf '%s changed since the base and is exempt — convert it onto bin/library-log.sh, then drop its row\n' "$_l1p" >> "$_l1t/msgs"
    fi
  done < "$_l1t/rows"
fi
awk -F'\t' 'FILENAME == ARGV[1] { row[$1] = 1; next } $2 == "out" && !($1 in row) { print $1 }' "$_l1t/rows" "$_l1t/class" \
  | sed 's#$# logs outside the standard and has no row in contracts/log-exempt.tsv — source bin/library-log.sh#' >> "$_l1t/msgs"
while IFS= read -r _l1m; do bad lint.log-contract "$_l1m"; done < "$_l1t/msgs"
say "  $(grep -c '	user$' "$_l1t/class") on log-lib, $(grep -c '	floor$' "$_l1t/class") on the guard channel, $(grep -c '	protocol$' "$_l1t/class") harness protocol, $(grep -c . "$_l1t/rows") row(s)."
rm -rf "$_l1t"
}

# ── FL1 · a finding lane is declared by a person, in one table, and joins (harbor#590) ──
# contracts/finding.md § Lanes is the only declaration: a run-time "safe to auto-fix" is the forbidden
# promotion. One block, known lane, key that joins to its rule, and a HEAL repair naming a real script.
rule_FL1() {
rule "audit.finding-lanes finding lanes are declared once, in contracts/finding.md, and every row joins (harbor#590)"
_fl1c="$ROOT/contracts/finding.md"
if [ ! -f "$_fl1c" ]; then
  [ ! -f "$ROOT/bin/lint-findings.sh" ] || bad audit.finding-lanes "bin/lint-findings.sh exists and contracts/finding.md does not — the lanes it reads are gone"
  return 0
fi
_fl1n="$(grep -c '^<!-- lanes:begin -->$' "$_fl1c" 2>/dev/null | tr -d ' ')"
[ "${_fl1n:-0}" = 1 ] || { bad audit.finding-lanes "contracts/finding.md has ${_fl1n:-0} lanes blocks — exactly one <!-- lanes:begin --> … <!-- lanes:end -->"; return 0; }
for _fl1o in "$ROOT"/contracts/*.md "$ROOT"/bin/*.sh $(_engines); do
  [ -f "$_fl1o" ] && [ "$_fl1o" != "$_fl1c" ] && [ "$_fl1o" != "$ROOT/bin/lint-conventions.sh" ] || continue
  grep -q '^<!-- lanes:begin -->$' "$_fl1o" 2>/dev/null && bad audit.finding-lanes "${_fl1o#$ROOT/} declares lanes — contracts/finding.md is the only place a lane is written"
done
_fl1ids=" $(_rule_map | cut -f2 | tr '\n' ' ') "
_fl1regf="$(mktemp "${TMPDIR:-/tmp}/fl1-register.XXXXXX")" || return 0
_registry > "$_fl1regf" 2>/dev/null || { bad audit.finding-lanes "the private layer's checks.md does not compose into the register (sh bin/check-registry-generate.sh names the line)"; cat "$ROOT/docs/reference/checks.md" > "$_fl1regf" 2>/dev/null; }
_fl1chk=" $(sed -n 's/^| `\([a-z0-9.-]*\)` |.*/\1/p' "$_fl1regf" 2>/dev/null | tr '\n' ' ') "
rm -f "$_fl1regf"
_fl1rows="$(awk '/^<!-- lanes:begin -->$/ { t = 1; next } /^<!-- lanes:end -->$/ { t = 0 } t && /^\|/' "$_fl1c" \
  | awk -F'|' '{ for (i = 2; i < NF; i++) { f = $i; gsub(/`/, "", f); gsub(/^[[:space:]]+|[[:space:]]+$/, "", f); $i = f }
                 if ($2 == "lane" || $2 ~ /^-+$/) next
                 printf "%s\t%s\t%s\t%s\t%s\t%d\n", $2, $3, $4, $5, $6, NF }')"
_fl1keys=""; _fl1heal=0
while IFS='	' read -r _fl1l _fl1k _fl1s _fl1r _fl1t _fl1nf; do
  [ -n "$_fl1l$_fl1k" ] || continue
  [ "$_fl1nf" = 7 ] || { bad audit.finding-lanes "lanes row for '$_fl1k' has $((_fl1nf - 2)) columns — lane | key | subject | repair | ticket"; continue; }
  case "$_fl1l" in HEAL|PROPOSE|DECIDE) ;; *) bad audit.finding-lanes "lanes row '$_fl1k' has lane '$_fl1l' — HEAL, PROPOSE or DECIDE"; continue ;; esac
  printf '%s\n' "$_fl1k" | grep -qE '^[a-z]+/[A-Za-z0-9._:-]+$' || { bad audit.finding-lanes "lanes key '$_fl1k' is malformed — <tier>/<rule>"; continue; }
  case "$_fl1keys" in *" $_fl1k "*) bad audit.finding-lanes "lanes key '$_fl1k' is declared twice"; continue ;; esac
  _fl1keys="$_fl1keys $_fl1k "
  case "$_fl1k" in
    lint/*)  case "$_fl1ids" in *" ${_fl1k#lint/} "*) ;; *)
               _fl1s2="$(_rule_map | awk -F'\t' -v l="${_fl1k#lint/}" '$3 == l { print $2 }')"
               if [ -n "$_fl1s2" ]; then bad audit.finding-lanes "lanes key '$_fl1k' names a deprecated id — its successor is lint/$_fl1s2 (D-19)"
               else bad audit.finding-lanes "lanes key '$_fl1k' names no lint rule — see sh bin/lint-conventions.sh --list"; fi ;; esac ;;
    check/*) case "$_fl1chk" in *" ${_fl1k#check/} "*) ;; *) bad audit.finding-lanes "lanes key '$_fl1k' names no docs/reference/checks.md row" ;; esac ;;
    *)       bad audit.finding-lanes "lanes key '$_fl1k' is in a tier FL1 cannot join yet — lint/ and check/ only" ;;
  esac
  printf '%s\n' "$_fl1t" | grep -qE '^#[0-9]+$' || bad audit.finding-lanes "lanes row '$_fl1k' cites no ticket (#<n>) — '$_fl1t'"
  [ -n "$_fl1s" ] || bad audit.finding-lanes "lanes row '$_fl1k' has an empty subject — a subject, or * for every subject"
  if [ "$_fl1l" = HEAL ]; then
    _fl1heal=$((_fl1heal + 1))
    case "$_fl1r" in ''|-) bad audit.finding-lanes "HEAL row '$_fl1k' names no repair — a HEAL row is a deterministic command"; continue ;; esac
    for _fl1w in $_fl1r; do
      case "$_fl1w" in bin/*) [ -f "$ROOT/$_fl1w" ] || bad audit.finding-lanes "HEAL row '$_fl1k' repairs with $_fl1w, which does not exist" ;; esac
    done
  fi
done <<FL1ROWS
$_fl1rows
FL1ROWS
say "  $(printf '%s' "$_fl1keys" | wc -w | tr -d ' ') declared key(s), $_fl1heal in HEAL; every other key is PROPOSE."
}

# ── FL2 · every ADVISORY line carries its finding subject (harbor#590) ────────
# A line without `_adv` prints but the ledger never sees it. Same line, same ID.
rule_FL2() {
rule "lint.advisory-recorded every ADVISORY line in bin/lint-conventions.sh records its subject with _adv (harbor#590)"
_fl2f="$ROOT/bin/lint-conventions.sh"
[ -f "$_fl2f" ] || { say "  no bin/lint-conventions.sh under $ROOT — nothing to pair"; return 0; }
_fl2m="$(awk '/^[[:space:]]*#/ { next }
     { i = index($0, "ADVISORY [")
       if (i == 0) next
       pre = substr($0, 1, i - 1)
       if (pre !~ /(printf|echo|_advp|_advm)[[:space:]]+["\047][[:space:]]*$/) next
       id = substr($0, i + 10); id = substr(id, 1, index(id, "]") - 1)
       if (index(pre, "_adv " id " ") == 0 && index(pre, "_advn " id " ") == 0) printf "bin/lint-conventions.sh:%d prints ADVISORY [%s] with no `_adv %s <subject>` (or `_advn`) before it on the line\n", NR, id, id
     }' "$_fl2f")"
while IFS= read -r _fl2l; do [ -z "$_fl2l" ] || bad lint.advisory-recorded "$_fl2l"; done <<FL2MSGS
$_fl2m
FL2MSGS
}

# ── lint.sibling-literals · core names no more sibling repos by path than the baseline (harbor#966) ─
# Core reaches a sibling through `scope-roots.sh --repo <id>` (the registry), not a literal path. The count
# is derived by bin/lint-siblings.sh and may only fall; a rise is red, a fall asks for the baseline.
rule_lint_sibling_literals() {
rule "lint.sibling-literals occurrences of another repo's path in core only go down (contracts/lint-siblings-baseline.txt, harbor#966)"
if [ -f "$ROOT/bin/lint-siblings.sh" ] && [ -f "$ROOT/contracts/lint-siblings-baseline.txt" ]; then
  _sl_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-siblings.sh" --check 2>&1)" \
    || bad lint.sibling-literals "$(printf '%s' "$_sl_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.domain · core files name no more workload tools than the baseline (harbor#1274) ─
# Core holds only harbor's own logic (harbor#1149). bin/lint-domain.sh counts (core file, term) pairs over
# contracts/domain-terms.tsv minus contracts/domain-allow.tsv; the count may only fall.
rule_lint_platform_calls() {
rule "lint.platform-calls a bin/ script calls no bare macOS-only tool: ported, declared or in a helper (harbor#618)"
# The derive is bin/lint-platform.sh; tests/lint/platform/calls.test.sh is its red-proof. Approved by the operator 2026-10-20.
if [ -f "$ROOT/bin/lint-platform.sh" ]; then
  _pc_out="$(sh "$ROOT/bin/lint-platform.sh" "$ROOT/bin" 2>/dev/null)" || :
  while IFS= read -r _pcl; do
    [ -n "$_pcl" ] || continue
    bad lint.platform-calls "bin/$_pcl is a bare macOS-only call: port it beside its Linux counterpart, go through bin/library-alert.sh for a notification, or declare \`# platform: macOS-only — <reason>\` in its first 40 lines" "bin/${_pcl%%:*}"
  done <<PLATFORM
$_pc_out
PLATFORM
fi
}

rule_lint_domain() {
rule "lint.domain core files naming a workload tool only go down (contracts/lint-domain-baseline.txt, harbor#1274)"
if [ -f "$ROOT/bin/lint-domain.sh" ] && [ -f "$ROOT/contracts/lint-domain-baseline.txt" ]; then
  _dm_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-domain.sh" --check 2>&1)" \
    || bad lint.domain "$(printf '%s' "$_dm_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
# Workload repo names too (harbor#1273), from the private registry: their own baseline, judged only where it exists.
if [ -f "$ROOT/bin/lint-domain.sh" ] && [ -f "$ROOT/contracts/lint-domain-repos-baseline.txt" ]; then
  _dr_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-domain.sh" --repos --check 2>&1)" \
    || bad lint.domain "$(printf '%s' "$_dr_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── doc.constitution-abstract · the constitution states rules, never their cases (harbor#1273) ─
# No date, ticket, absolute home path or workload repo name outside a fence; the cases are docs/explanation/case-law.md.
rule_doc_constitution_abstract() {
rule "doc.constitution-abstract policy/constitution.md names no date, ticket, absolute path or workload repo (harbor#1273)"
if [ -f "$ROOT/bin/lint-constitution.sh" ] && [ -f "$ROOT/policy/constitution.md" ]; then
  # Green needs the summary line too: a script that died early must not read as a clean constitution.
  if ! _ca_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-constitution.sh" --check 2>&1)" \
     || ! printf '%s\n' "$_ca_out" | grep -q '^lint-constitution: [0-9]* ok, 0 failed'; then
    bad doc.constitution-abstract "$(printf '%s' "$_ca_out" | grep -E 'FAIL:|error|unexpected' | sed 's/^ *//' | tr '\n' ' ')"
  fi
fi
}

# ── skill.no-plugin-agents · a skill names no plugin's agent (harbor#1497) ─
# A skill that needs pr-review-toolkit:* breaks where the plugin is not installed; lens briefs live in the skill.
rule_skill_no_plugin_agents() {
rule "skill.no-plugin-agents no file under skills/ names a pr-review-toolkit: agent (harbor#1497)"
if [ -d "$ROOT/skills" ]; then
  _npa_all="$(grep -rnF 'pr-review-toolkit:' "$ROOT/skills" 2>/dev/null || true)"
  [ -z "$_npa_all" ] || while IFS= read -r _npa; do
    bad skill.no-plugin-agents "${_npa#"$ROOT"/} — a skill must not depend on a plugin's agent; put the brief in the skill"
  done <<NPA_EOF
$_npa_all
NPA_EOF
fi
}

# ── skill.agent-architecture · a skill that spawns agents names a written architecture (harbor#1278) ─
# `architecture: <id>...` (or `all`) joins contracts/agent-architectures.tsv to agents.tsv. Red: no or unknown name,
# malformed row, unknown role, self-verification, or a method skill that does not name it back.
rule_skill_agent_architecture() {
rule "skill.agent-architecture every skill that spawns agents names an architecture of contracts/agent-architectures.tsv; the register is well formed and no agent verifies its own claims (harbor#1278)"
_aa_reg="$ROOT/contracts/agent-architectures.tsv"; _aa_ag="$ROOT/contracts/agents.tsv"
_aa_ids=''
_aa_out="${TMPDIR:-/tmp}/aa.$$"
if [ -f "$_aa_reg" ] && [ -f "$_aa_ag" ]; then
  awk -F'\t' '
    FILENAME == ARGV[1] { if (FNR > 1) ROLE[$1] = 1; next }
    FNR == 1 { if ($0 != "id\tcase\troles\treceives\treturns\tverified_by\tstop_rule\tmethod") print "P header is not the eight columns: id case roles receives returns verified_by stop_rule method"; next }
    { id = $1
      if (NF != 8) { print "P " id ": " NF " fields, not 8"; next }
      if (id !~ /^[a-z]+(-[a-z]+)*$/) print "P " id ": the id is not lower-case words joined by -"
      if (id in SEEN) print "P " id ": the id appears twice"
      SEEN[id] = 1
      for (i = 1; i <= 8; i++) if ($i == "") print "P " id ": column " i " is empty"
      for (k in IN) delete IN[k]
      for (k in USED) delete USED[k]
      n = split($3, r, " ")
      for (k = 1; k <= n; k++) {
        t = r[k]; role = t; sub(/[*@].*/, "", role)
        if (t !~ /^[a-z-]+\*([0-9]+(-[0-9]+)?|N)(@(haiku|sonnet|opus)\/(low|medium|high))?$/) print "P " id ": roles token " t " is not role*count[@model/effort]"
        if (!(role in ROLE)) print "P " id ": role " role " is not a role of contracts/agents.tsv"
        IN[role] = 1 }
      m = split($6, v, " ")
      if (m == 0) print "P " id ": verified_by is empty — every architecture says who verifies whom"
      for (k = 1; k <= m; k++) {
        if (split(v[k], pq, ">") != 2) { print "P " id ": verified_by " v[k] " is not producer>verifier"; continue }
        if (pq[1] == pq[2]) print "P " id ": " v[k] " — an agent verifying its own claims"
        for (j = 1; j <= 2; j++) { if (pq[j] != "parent" && !(pq[j] in IN)) print "P " id ": " pq[j] " in verified_by is not in roles"; USED[pq[j]] = 1 } }
      for (k in IN) if (!(k in USED)) print "P " id ": role " k " neither produces nor verifies anything in verified_by"
      if ($8 != "-") print "M " id "\t" $8 }
    END { }' "$_aa_ag" "$_aa_reg" > "$_aa_out"
  while IFS= read -r _aa_l; do
    case "$_aa_l" in
      'P '*) bad skill.agent-architecture "contracts/agent-architectures.tsv ${_aa_l#P }" contracts/agent-architectures.tsv ;;
      'M '*) _aa_l="${_aa_l#M }"; _aa_id="${_aa_l%%"$(printf '\t')"*}"; _aa_m="${_aa_l#*"$(printf '\t')"}"
             if [ ! -f "$ROOT/$_aa_m" ]; then bad skill.agent-architecture "contracts/agent-architectures.tsv $_aa_id: method $_aa_m does not exist" contracts/agent-architectures.tsv
             elif ! awk '/^---$/ { n++; next } n == 1 && /^architecture:/ { print }' "$ROOT/$_aa_m" | grep -qE "(:|[[:space:]])($_aa_id|all)([[:space:]]|\$)"; then
               bad skill.agent-architecture "contracts/agent-architectures.tsv $_aa_id: method $_aa_m does not name $_aa_id in its architecture:" "$_aa_m"
             fi ;;
    esac
  done < "$_aa_out"
  _aa_ids="$(awk -F'\t' 'NR > 1 { print $1 }' "$_aa_reg")"
fi
rm -f "$_aa_out"
for _aa_s in "$ROOT"/skills/*/SKILL.md; do
  [ -f "$_aa_s" ] || continue
  _aa_rel="${_aa_s#"$ROOT"/}"
  grep -q '^<!-- generated-by:' "$_aa_s" && continue   # a generated index lists skills, it spawns nothing
  awk '/^---$/ { n++; next } n >= 2' "$_aa_s" | grep -qiE 'subagent|agent call|spawn' || continue
  _aa_names="$(awk '/^---$/ { n++; next } n == 1 && /^architecture:/ { sub(/^architecture:[[:space:]]*/, ""); gsub(/["'"'"',]/, ""); print; exit }' "$_aa_s")"
  if [ -z "$_aa_names" ]; then
    bad skill.agent-architecture "$_aa_rel spawns agents and names no architecture — add architecture: <id> to its front matter (ids: contracts/agent-architectures.tsv)" "$_aa_rel"
    continue
  fi
  for _aa_n in $_aa_names; do
    [ "$_aa_n" = all ] && continue
    printf '%s\n' "$_aa_ids" | grep -qx -- "$_aa_n" || bad skill.agent-architecture "$_aa_rel names architecture $_aa_n, which contracts/agent-architectures.tsv does not hold" "$_aa_rel"
  done
done
}

# ── policy.clause-anchored · policy/clauses.tsv and the constitution's clauses are one list (harbor#1026) ──────────────────
# Every bold-led clause of policy/constitution.md has a row and every row a clause; policy-check.sh --census judges it and
# prints each finding. A missing tool or register is a note, never a pass.
rule_policy_clause_anchored() {
rule "policy.clause-anchored every bold-led clause of policy/constitution.md has a row in policy/clauses.tsv and every row a clause (harbor#1026)"
if [ -f "$ROOT/bin/policy-check.sh" ] && [ -f "$ROOT/policy/clauses.tsv" ]; then
  _pc_out="$(sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --census 2>&1)" \
    || bad policy.clause-anchored "$(printf '%s' "$_pc_out" | grep -E 'WARN:|unchecked|missing' | sed 's/^ *//' | tr '\n' ' ')" policy/clauses.tsv
fi
}

# ── policy.clause-traced · each clause is enforced by a control or declares judgment (harbor#1026) ────────────────────────
rule_policy_clause_traced() {
rule "policy.clause-traced every clause row holds known values, and names an existing control or judgment (harbor#1026)"
if [ -f "$ROOT/bin/policy-check.sh" ] && [ -f "$ROOT/policy/clauses.tsv" ]; then
  _pt_out="$(sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --shape 2>&1; sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --trace 2>&1)" || :
  if printf '%s' "$_pt_out" | grep -q 'WARN:'; then
    bad policy.clause-traced "$(printf '%s' "$_pt_out" | grep 'WARN:' | sed 's/^ *//' | tr '\n' ' ')" policy/clauses.tsv
  fi
fi
}

# ── policy.control-traced · a control the branch adds names the clause it serves, or says why none (harbor#1848) ───────────
# Only what the branch adds: most of the older controls are lints that serve no clause. No base is said, never silence.
rule_policy_control_traced() {
rule "policy.control-traced every control new since the base is named by a clause or has a reason in policy/unclaused.tsv (harbor#1848)"
if [ -f "$ROOT/bin/policy-check.sh" ] && [ -f "$ROOT/policy/clauses.tsv" ]; then
  if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then say "  skip: not a git tree, so there is no branch to ask what it added"; return 0; fi
  _pn_rc=0; _pn_out="$(sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --trace-up --added 2>&1)" || _pn_rc=$?
  case "$_pn_rc" in
    0) ;;
    1) bad policy.control-traced "$(printf '%s' "$_pn_out" | grep 'WARN:' | sed 's/^ *//' | tr '\n' ' ')" policy/clauses.tsv ;;
    *) _pn_r="${LINT_REDLOG:-}"; LINT_REDLOG=""   # "could not look" is not the rule going red
       _advn policy.control-traced bin/policy-check.sh; _advp '  ADVISORY [policy.control-traced] unchecked: %s\n' "$(printf '%s' "$_pn_out" | grep -m1 'FAIL:' | sed 's/^ *FAIL: //')" >&2
       LINT_REDLOG="$_pn_r" ;;
  esac
fi
}

# ── policy.enforcement-covered · every clause binds at a named moment in a named mode (harbor#1028) ──────────────────────
rule_policy_enforcement_covered() {
rule "policy.enforcement-covered every clause has an enforcement pair, moments and modes are known, a pair binds at its earliest checkable moment, and a block pair earned it (harbor#1028)"
if [ -f "$ROOT/bin/policy-check.sh" ] && [ -f "$ROOT/policy/enforcement.tsv" ]; then
  _pe_out="$(sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --enforcement 2>&1)" || :
  if printf '%s' "$_pe_out" | grep -q 'WARN:'; then
    bad policy.enforcement-covered "$(printf '%s' "$_pe_out" | grep 'WARN:' | sed 's/^ *//' | head -5 | tr '\n' ' ')" policy/enforcement.tsv
  fi
fi
}

# ── policy.enforcement-current · the matrix is generated, never hand-edited (harbor#1028) ─────────────────────────────────
rule_policy_enforcement_current() {
rule "policy.enforcement-current docs/policy/enforcement.md is the matrix policy/enforcement.tsv generates (harbor#1028)"
if [ -f "$ROOT/bin/policy-check.sh" ] && [ -f "$ROOT/policy/enforcement.tsv" ]; then
  _pg_out="$(sh "$ROOT/bin/policy-check.sh" --root "$ROOT" --gen enforcement --check 2>&1)" \
    || bad policy.enforcement-current "$(printf '%s' "$_pg_out" | sed 's/^ *//' | tr '\n' ' ')" docs/policy/enforcement.md
fi
}

# ── lint.dev-paths · core code names no more dev-layer paths than the baseline (harbor#1275) ─
# harbor-core has no dev layer, so a core script or test that reads or writes one fails or litters the export.
# bin/lint-dev-paths.sh counts (core code file, dev path) pairs from contracts/layers.tsv; the count may only fall.
rule_lint_dev_paths() {
rule "lint.dev-paths core code naming a dev-layer path only goes down (contracts/lint-dev-paths-baseline.txt, harbor#1275)"
if [ -f "$ROOT/bin/lint-dev-paths.sh" ] && [ -f "$ROOT/contracts/lint-dev-paths-baseline.txt" ]; then
  _dp_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-dev-paths.sh" --check 2>&1)" \
    || bad lint.dev-paths "$(printf '%s' "$_dp_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.core-writes · core scripts write no more paths into the checkout than the baseline (harbor#1275) ─
# The core tree is read-only at runtime: a run's output belongs in the state directory, and an untracked file at the root of
# a harbor-core clone is one `git add -A` from a PR. bin/lint-core-writes.sh counts (script, target) pairs; the count may only fall.
rule_lint_core_writes() {
rule "lint.core-writes core scripts writing into the checkout only goes down (contracts/lint-core-writes-baseline.txt, harbor#1275)"
if [ -f "$ROOT/bin/lint-core-writes.sh" ] && [ -f "$ROOT/contracts/lint-core-writes-baseline.txt" ]; then
  _cw_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-core-writes.sh" --check 2>&1)" \
    || bad lint.core-writes "$(printf '%s' "$_cw_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.share · every file of a known kind lives in a share its kind allows (block, harbor#1274) ─
# D-83: a file's share comes from where it lives and must be in its kind's set in kinds.tsv. bin/lint-share.sh judges it;
# each finding is a violation since the tree reached zero. CI has no private layer, so only the checkout is judged there.
rule_lint_share() {
rule "lint.share every file of a known kind lives in a share its kind allows (harbor#1274)"
if [ -f "$ROOT/bin/lint-share.sh" ]; then
  _sh_o="${TMPDIR:-/tmp}/lsh.$$"; _sh_rc=0
  HARBOR_SCOPE_ROOT="$ROOT" HARBOR_SCOPE_PRIVATE="${TMPDIR:-/tmp}/lint-share-no-private" sh "$ROOT/bin/lint-share.sh" --check > "$_sh_o" 2>&1 || _sh_rc=$?
  if [ "$_sh_rc" -ne 0 ]; then
    bad lint.share "bin/lint-share.sh exited $_sh_rc and judged nothing: $(grep -m1 'FAIL:\|lint-share:' "$_sh_o" | sed 's/^ *//')"
  else
    _sh_n=0
    while IFS= read -r _sh_l; do
      case "$_sh_l" in
        '  WARN: [lint.share] '*) _sh_n=$((_sh_n + 1)); bad lint.share "${_sh_l#*] }" ;;
      esac
    done < "$_sh_o"
    [ "$_sh_n" -gt 0 ] || say "  $(grep -m1 ' ok: ' "$_sh_o" | sed -E 's/^ *ok: //')"
  fi
  rm -f "$_sh_o"
fi
}

# ── lint.layout-map · every tracked top-level entry has a kind and a layer in the map (harbor#1272) ─
# bin/lint-layout-map.sh is red on an entry with no row in contracts/layout-map.tsv and on a row naming no entry.
rule_lint_layout_map() {
rule "lint.layout-map every tracked top-level entry is in contracts/layout-map.tsv with a kind and a layer (harbor#1272)"
if [ -f "$ROOT/bin/lint-layout-map.sh" ] && [ -f "$ROOT/contracts/layout-map.tsv" ]; then
  _lm_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-layout-map.sh" --check 2>&1)" \
    || bad lint.layout-map "$(printf '%s' "$_lm_out" | grep -E 'FAIL:|fix:' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.frozen-names · a name a stranger types never vanishes without an alias (harbor#1276) ─
# bin/standard-frozen-generate.sh is red on a name not yet in standards/naming/frozen.tsv and on a frozen one gone from its source
# with no renames.tsv row carrying its alias.
rule_lint_frozen_names() {
rule "lint.frozen-names every CLI family, toml key, env root, core skill and guard rule id is frozen, and a rename keeps an alias (harbor#1276)"
if [ -f "$ROOT/bin/standard-frozen-generate.sh" ] && [ -f "$ROOT/standards/naming/frozen.tsv" ]; then
  _fz_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/standard-frozen-generate.sh" --check 2>&1)" \
    || bad lint.frozen-names "$(printf '%s' "$_fz_out" | grep -E 'FAIL:|fix:' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.leaks · the tree names no more clients, companies or accounts than the baseline (harbor#1149) ─
# bin/lint-leaks.sh counts the generic patterns of contracts/leak-patterns.tsv. CI has no private layer, so
# only the core count is judged here (HARBOR_SCOPE_PRIVATE is emptied); the private count is a local --check.
rule_lint_leaks() {
rule "lint.leaks occurrences of a leak-gate core pattern in the tree only go down (contracts/lint-leaks-baseline.txt, harbor#1149)"
if [ -f "$ROOT/bin/lint-leaks.sh" ] && [ -f "$ROOT/contracts/lint-leaks-baseline.txt" ]; then
  _lk_out="$(HARBOR_SCOPE_ROOT="$ROOT" HARBOR_SCOPE_PRIVATE="${TMPDIR:-/tmp}/lint-leaks-no-private" sh "$ROOT/bin/lint-leaks.sh" --check 2>&1)" \
    || bad lint.leaks "$(printf '%s' "$_lk_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.name-ratchet · the naming findings only shrink (harbor#967) ─
# Red on a finding the baseline lacks and on a baselined one that no longer occurs: this is what blocks a NEW bad name.
rule_lint_name_ratchet() {
rule "lint.name-ratchet a naming finding the baseline lacks is red, and a baselined one that no longer occurs is red until its line is deleted (contracts/lint-name-baseline.txt, harbor#967)"
if [ -f "$ROOT/bin/lint-name-ratchet.sh" ] && [ -f "$ROOT/contracts/lint-name-baseline.txt" ] && [ -f "$ROOT/bin/lint-name.sh" ]; then
  _nr_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-name-ratchet.sh" --check 2>&1)" \
    || bad lint.name-ratchet "$(printf '%s' "$_nr_out" | grep -E 'FAIL:|fix:' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.credential-reads · no more credential reads outside bin/secret than the baseline (harbor#1205) ─
# A credential reaches code through bin/secret and a register entry (contracts/access-register.md). The count is
# derived by bin/lint-secrets.sh (a literal value, a direct keychain call, an env token read) and may only fall.
rule_lint_credential_reads() {
rule "lint.credential-reads credential reads outside bin/secret only go down (contracts/lint-secrets-baseline.txt, harbor#1205)"
if [ -f "$ROOT/bin/lint-secrets.sh" ] && [ -f "$ROOT/contracts/lint-secrets-baseline.txt" ]; then
  _cr_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/lint-secrets.sh" --check 2>&1)" \
    || bad lint.credential-reads "$(printf '%s' "$_cr_out" | grep -E 'FAIL:|fix:|changed and' | sed 's/^ *//' | tr '\n' ' ')"
fi
}

# ── lint.locale-ranges · no sh case pattern holds a range that follows the locale (harbor#1149) ─
# `[a-z]` in a `case` follows collation: bash on a UTF-8 Mac lets capitals through, dash on CI does not.
# A bracket with a letter range and its other-case twin is clean; awk, grep, sed, tr and jq are not judged.
rule_lint_locale_ranges() {
rule "lint.locale-ranges no sh case pattern holds a single-case letter range or a punctuation range (harbor#1149)"
if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  _advn lint.locale-ranges not-a-checkout; _advp '  ADVISORY [lint.locale-ranges] %s is not a git checkout — NO file was inspected\n' "$ROOT" >&2
elif [ ! -f "$ROOT/bin/lint-locale-ranges.awk" ]; then
  bad lint.locale-ranges "bin/lint-locale-ranges.awk is missing, so no case pattern was inspected"
else
  _lr_list="${TMPDIR:-/tmp}/harbor-lr.$$"
  # sh candidates: *.sh, or a name with no extension (the awk keeps those whose shebang is a sh); to files, not pipes (bad in a subshell is lost)
  git -C "$ROOT" ls-files | while IFS= read -r _lr_f; do
    case "${_lr_f##*/}" in *.sh) printf '%s\n' "$_lr_f" ;; *.*) ;; *) printf '%s\n' "$_lr_f" ;; esac
  done > "$_lr_list.files"
  ( cd "$ROOT" && tr '\n' '\0' < "$_lr_list.files" | xargs -0 env LC_ALL=C awk -f bin/lint-locale-ranges.awk ) > "$_lr_list" 2>/dev/null \
    || bad lint.locale-ranges "the scan exited non-zero — NO file was fully inspected, and this is not a pass"
  _lr_prev=
  while IFS="$(printf '\t')" read -r _lr_f _lr_n _lr_i _lr_j _lr_b; do
    [ "$_lr_f:$_lr_n" != "$_lr_prev" ] || continue
    _lr_prev="$_lr_f:$_lr_n"
    bad lint.locale-ranges "$_lr_f:$_lr_n case pattern $_lr_b ranges follow the locale, not ASCII (en_NZ: [!a-z] passes capitals) — fix: spell the letters out ([!abcdefghijklmnopqrstuvwxyz0-9]), or use LC_ALL=C tr -d for a punctuation range" "$_lr_f"
  done < "$_lr_list"
  rm -f "$_lr_list" "$_lr_list.files"
fi
}

# ── lint.comment-commands · no destructive command in backticks in a shell comment ─
# A script rewritten in place under a running shell can resume mid-comment and run the backtick span.
# Quote examples with ' instead.
rule_lint_comment_commands() {
rule "lint.comment-commands no shell comment quotes a destructive command in backticks"
if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  _advn lint.comment-commands not-a-checkout; _advp '  ADVISORY [lint.comment-commands] %s is not a git checkout — NO file was inspected\n' "$ROOT" >&2
elif [ ! -f "$ROOT/bin/lint-comment-commands.awk" ]; then
  bad lint.comment-commands "bin/lint-comment-commands.awk is missing, so no comment was inspected"
else
  _cc_list="${TMPDIR:-/tmp}/harbor-cc.$$"
  git -C "$ROOT" ls-files | while IFS= read -r _cc_f; do
    case "${_cc_f##*/}" in *.sh) printf '%s\n' "$_cc_f" ;; *.*) ;; *) printf '%s\n' "$_cc_f" ;; esac
  done > "$_cc_list.files"
  ( cd "$ROOT" && tr '\n' '\0' < "$_cc_list.files" | xargs -0 env LC_ALL=C awk -f bin/lint-comment-commands.awk ) > "$_cc_list" 2>/dev/null \
    || bad lint.comment-commands "the scan exited non-zero — NO file was fully inspected, and this is not a pass"
  while IFS="$(printf '\t')" read -r _cc_f _cc_n _cc_s; do
    bad lint.comment-commands "$_cc_f:$_cc_n comment quotes $_cc_s in backticks, which a shell resuming mid-line runs — fix: quote it with ' instead (with \" inside a single-quoted program, such as an awk body)" "$_cc_f"
  done < "$_cc_list"
  rm -f "$_cc_list" "$_cc_list.files"
fi
}

# ── standard.decision-dangling / standard.decision-orphan · the decision citations (harbor#1029, #1429) ─
# D-<n> (or <system>/D-<n>, D-20) over tracked text, vendor/ excluded; records own alias lines and docs/index.html do
# not cite. contracts/decision-orphans.tsv allows orphans. Output: path TAB line TAB id TAB bare|qualified.
_decision_cites() {
  git -C "$ROOT" grep -InE '(^|[^A-Za-z0-9_-])([a-z][a-z0-9-]*/)?D-[0-9]+([^0-9A-Za-z]|$)' -- . ':(exclude,glob)**/vendor/**' ':(exclude)contracts/decision-orphans.tsv' ':(exclude)docs/index.html' 2>/dev/null \
    | LC_ALL=C awk -v own="$(_decision_system "$ROOT")" -v known=" harbor yard fleet $(_decision_system "$ROOT") " '{
        p = $0; i = index(p, ":"); path = substr(p, 1, i - 1); rest = substr(p, i + 1)
        j = index(rest, ":"); ln = substr(rest, 1, j - 1); txt = substr(rest, j + 1)
        while (match(txt, /(^|[^A-Za-z0-9_-])([a-z][a-z0-9-]*\/)?D-[0-9]+([^0-9A-Za-z]|$)/)) {
          s = substr(txt, RSTART, RLENGTH); txt = substr(txt, RSTART + RLENGTH)
          if (!match(s, /D-[0-9]+/)) continue
          id = substr(s, RSTART, RLENGTH); pre = substr(s, 1, RSTART - 1); sys = ""; form = "bare"
          if (match(pre, /[a-z][a-z0-9-]*\/$/)) { sys = substr(pre, RSTART, RLENGTH - 1)
            if (index(known, " " sys " ")) form = "qualified"; else sys = "" }
          if (form == "qualified" && sys != own) id = sys "/" id
          printf "%s\t%s\t%s\t%s\n", path, ln, id, form } }'
}
# `alias TAB path` for each record: the first `alias: D-<n>` line of a docs/decisions/NNNN-*.md.
_decision_records() {
  for _dr_f in "$ROOT"/docs/decisions/[0-9][0-9][0-9][0-9]-*.md; do
    [ -f "$_dr_f" ] || continue
    _dr_a="$(awk 'NR > 12 { exit } /^alias: *D-[0-9]+ *$/ { sub(/^alias: */, ""); sub(/ *$/, ""); print; exit }' "$_dr_f")"
    printf '%s\t%s\n' "$_dr_a" "${_dr_f#"$ROOT"/}"
  done
}
# The system a checkout is (harbor#1429): its .agents/config.yaml `repo-kind:` row of repo-kinds.tsv names a platform system
# (harbor, yard, fleet) in its note; any other repo is its own system, named by its directory.
_decision_system() { # <root> → system name
  _ds_k="$(sed -n 's/^repo-kind: *\([a-z-]*\).*/\1/p' "$1/.agents/config.yaml" 2>/dev/null | head -n 1)"
  _ds_n=""
  [ -z "$_ds_k" ] || _ds_n="$(awk -F'\t' -v k="$_ds_k" '!/^#/ && $1 == k && $NF ~ /^(harbor|yard|fleet)$/ { print $NF; exit }' "$_DS_HOME/standards/naming/repo-kinds.tsv" 2>/dev/null)"
  printf '%s' "${_ds_n:-${1##*/}}"
}
_DS_HOME="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"   # the tree this lint runs from: it owns repo-kinds.tsv and scope-roots.sh
# `<system>` → the checkout of that system, from the registry (scope-roots.sh --get for a platform role, --repo for a workload);
# exit 1 and nothing when the box has no such checkout. HARBOR_SCOPE_REPO, _SCAFFOLDER and _FLEET_CONTROLLER override it.
_decision_root_of() {
  case "$1" in
    harbor) _dr_v=HARBOR_SCOPE_REPO ;; yard) _dr_v=HARBOR_SCOPE_SCAFFOLDER ;; fleet) _dr_v=HARBOR_SCOPE_FLEET_CONTROLLER ;; *) _dr_v="" ;;
  esac
  if [ -n "$_dr_v" ]; then _dr_p="$(env -u HARBOR_SCOPE_ROOT sh "$_DS_HOME/bin/scope-roots.sh" --get "$_dr_v" 2>/dev/null)" || return 1
  else _dr_p="$(env -u HARBOR_SCOPE_ROOT sh "$_DS_HOME/bin/scope-roots.sh" --repo "$1" 2>/dev/null)" || return 1; fi
  [ -d "$_dr_p/docs/decisions" ] || return 1
  printf '%s' "$_dr_p"
}
# The front matter of every record under <root>, one row each: path kind status alias date supersedes superseded_by revised_by,
# TAB-separated; a field the record lacks reads `<absent>`, and a file that does not open with `---` lacks all of them.
_decision_rows() { # <root>
  for _dw_f in "$1"/docs/decisions/[0-9][0-9][0-9][0-9]-*.md; do
    [ -f "$_dw_f" ] || continue
    LC_ALL=C awk -v p="docs/decisions/${_dw_f##*/}" '
      BEGIN { split("kind status alias date supersedes superseded_by revised_by", K, " "); for (i = 1; i <= 7; i++) v[K[i]] = "<absent>" }
      NR == 1 { if ($0 != "---") exit; next }
      $0 == "---" { exit }
      { i = index($0, ":"); if (i < 2) next; k = substr($0, 1, i - 1); if (!(k in v) || v[k] != "<absent>") next
        s = substr($0, i + 1); sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); v[k] = s }
      END { printf "%s", p; for (i = 1; i <= 7; i++) printf "\t%s", v[K[i]]; printf "\n" }' "$_dw_f"
  done
}

rule_standard_decision_dangling() {
rule "standard.decision-dangling every D-n cited in the tree resolves to a decision record, <system>/D-n to a record of that system, and a bare D-n stays out of the surfaces read outside the repo (harbor#1029, #1429)"
if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  bad standard.decision-dangling "$ROOT is not a git checkout, so no citation was judged"; return 0
fi
_dd="${TMPDIR:-/tmp}/dd.$$"
_decision_records > "$_dd.recs"; _decision_cites > "$_dd.cites"
# this repo's own ids: a bare or own-qualified D-n must be a record here
LC_ALL=C awk -F'\t' 'NR == FNR { known[$1] = 1; next }
  $3 !~ /\// && !($3 in known) { printf "%s\t%s\n", $1, $3 }' "$_dd.recs" "$_dd.cites" > "$_dd.out"
while IFS="$(printf '\t')" read -r _ddp _ddi; do
  [ -n "$_ddp" ] || continue
  bad standard.decision-dangling "$_ddp cites $_ddi, which no record in docs/decisions/ defines" "$_ddp"
done < "$_dd.out"
# another system's ids: judged against that system's checkout, and unchecked, never red, when the box has none
LC_ALL=C awk -F'\t' '$3 ~ /\// { split($3, a, "/"); print a[1] }' "$_dd.cites" | LC_ALL=C sort -u > "$_dd.sys"
while IFS= read -r _dds; do
  [ -n "$_dds" ] || continue
  if _ddr="$(_decision_root_of "$_dds")"; then
    _decision_rows "$_ddr" | LC_ALL=C awk -F'\t' '{ print $4 }' > "$_dd.far"
    LC_ALL=C awk -F'\t' -v s="$_dds" 'NR == FNR { known[s "/" $1] = 1; next }
      index($3, s "/") == 1 && !($3 in known) { printf "%s\t%s\n", $1, $3 }' "$_dd.far" "$_dd.cites" > "$_dd.out"
    while IFS="$(printf '\t')" read -r _ddp _ddi; do
      [ -n "$_ddp" ] || continue
      bad standard.decision-dangling "$_ddp cites $_ddi, which no record in $_dds defines" "$_ddp"
    done < "$_dd.out"
  else
    _advn standard.decision-dangling "$_dds"; _advp '  ADVISORY [standard.decision-dangling] unchecked: no checkout of %s is registered on this box, so its ids were not judged\n' "$_dds" >&2
  fi
done < "$_dd.sys"
# a bare D-n in a surface read outside the repo means a different decision to each reader
if [ -f "$ROOT/contracts/decision-reach.tsv" ]; then
  awk -F'\t' '!/^#/ && NF { print $1 }' "$ROOT/contracts/decision-reach.tsv" > "$_dd.reach"
  LC_ALL=C awk -F'\t' 'NR == FNR { r[++n] = $1; next }
    $4 == "bare" { for (i = 1; i <= n; i++) if ($1 == r[i] || (substr(r[i], length(r[i])) == "/" && index($1, r[i]) == 1)) { printf "%s\t%s\t%s\n", $1, $2, $3; break } }' "$_dd.reach" "$_dd.cites" > "$_dd.out"
  _dds="$(_decision_system "$ROOT")"
  while IFS="$(printf '\t')" read -r _ddp _ddl _ddi; do
    [ -n "$_ddp" ] || continue
    bad standard.decision-dangling "$_ddp:$_ddl cites $_ddi bare, in a surface contracts/decision-reach.tsv lists as read outside this repo — write $_dds/$_ddi" "$_ddp"
  done < "$_dd.out"
fi
rm -f "$_dd.recs" "$_dd.cites" "$_dd.out" "$_dd.sys" "$_dd.far" "$_dd.reach"
}

rule_standard_decision_orphan() {
rule "standard.decision-orphan every decision record is cited outside docs/decisions/, or allow-listed in contracts/decision-orphans.tsv (harbor#1029)"
if ! git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
  bad standard.decision-orphan "$ROOT is not a git checkout, so no record was judged"; return 0
fi
_do="${TMPDIR:-/tmp}/do.$$"
_decision_records > "$_do.recs"; _decision_cites > "$_do.cites"
LC_ALL=C awk -F'\t' '$1 !~ /^docs\/decisions\// { print $3 }' "$_do.cites" | LC_ALL=C sort -u > "$_do.cited"
if [ -f "$ROOT/contracts/decision-orphans.tsv" ]; then
  awk -F'\t' '!/^#/ && NF { print $1 }' "$ROOT/contracts/decision-orphans.tsv" | LC_ALL=C sort -u > "$_do.allow"
  _do_al="contracts/decision-orphans.tsv"
else
  : > "$_do.allow"; _do_al="contracts/decision-orphans.tsv (absent)"
fi
LC_ALL=C awk -F'\t' -v al="$_do_al" '
  FILENAME == ARGV[1] { cited[$1] = 1; next }
  FILENAME == ARGV[2] { allow[$1] = 1; next }
  { rec[$1] = $2 }
  END {
    for (a in rec) {
      if (!(a in cited) && !(a in allow)) printf "%s\t%s\tuncited: %s is cited nowhere outside docs/decisions/, and %s does not allow it\n", rec[a], a, a, al
      if ((a in cited) && (a in allow)) printf "%s\t%s\tstale allow-list row: %s is cited, so %s should not list it\n", al, a, a, al
    }
    for (a in allow) if (!(a in rec)) printf "%s\t%s\tallow-list row for %s, which no record defines\n", al, a, a
  }' "$_do.cited" "$_do.allow" "$_do.recs" | LC_ALL=C sort > "$_do.out"
while IFS="$(printf '\t')" read -r _dop _doi _dom; do
  [ -n "$_dop" ] || continue
  bad standard.decision-orphan "$_dop: $_dom" "$_dop"
done < "$_do.out"
rm -f "$_do.recs" "$_do.cites" "$_do.cited" "$_do.allow" "$_do.out"
}

# ── standard.decision-fields / standard.decision-supersession · one record shape, supersession both ways (harbor#1429) ─
# docs/decisions front matter; an empty field reads `-`; a `superseded` record and its successor name each other.
# A cross-repo far side with no checkout is unchecked, never red. Mode is the control row (D-62).

rule_standard_decision_fields() {
rule "standard.decision-fields every decision record opens with the shared front matter: kind, status, alias, date, supersedes, superseded_by (harbor#1429)"
_df="${TMPDIR:-/tmp}/df.$$"
_decision_rows "$ROOT" > "$_df.rows"
LC_ALL=C awk -F'\t' '
  function ref(x) { return x ~ /^([a-z][a-z0-9-]*\/)?D-[0-9]+$/ }
  function refs(x,  n, a, i) { if (x == "-") return 1; n = split(x, a, /, */); for (i = 1; i <= n; i++) if (!ref(a[i])) return 0; return 1 }
  { miss = ""; badf = ""
    if ($2 == "<absent>") miss = miss " kind"; else if ($2 != "decision-record") badf = badf " kind=" $2
    if ($3 == "<absent>") miss = miss " status"; else if ($3 !~ /^(proposed|accepted|rejected|superseded)$/) badf = badf " status=" $3
    if ($4 == "<absent>") miss = miss " alias"; else if ($4 !~ /^D-[0-9]+$/) badf = badf " alias=" $4
    if ($5 == "<absent>") miss = miss " date"; else if ($5 !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ && $5 != "not recorded in source") badf = badf " date=" $5
    if ($6 == "<absent>") miss = miss " supersedes"; else if (!refs($6)) badf = badf " supersedes=" $6
    if ($7 == "<absent>") miss = miss " superseded_by"; else if (!refs($7)) badf = badf " superseded_by=" $7
    if ($8 != "<absent>" && ($8 == "-" || !refs($8))) badf = badf " revised_by=" $8
    if ($4 ~ /^D-[0-9]+$/) { if ($4 in seen) badf = badf " alias " $4 " is also " seen[$4]; else seen[$4] = $1 }
    if (miss != "" || badf != "") printf "%s\t%s%s\n", $1, (miss != "" ? "lacks" miss : ""), (badf != "" ? (miss != "" ? "; " : "") "invalid" badf : "") }' "$_df.rows" > "$_df.out"
while IFS="$(printf '\t')" read -r _dfp _dfm; do
  [ -n "$_dfp" ] || continue
  bad standard.decision-fields "$_dfp $_dfm" "$_dfp"
done < "$_df.out"
rm -f "$_df.rows" "$_df.out"
}

rule_standard_decision_supersession() {
rule "standard.decision-supersession supersedes and superseded_by name each other, and a record that names a successor is superseded (harbor#1429)"
_dn="${TMPDIR:-/tmp}/dn.$$"; _dns="$(_decision_system "$ROOT")"
_decision_rows "$ROOT" > "$_dn.rows"
# edges: <record path> <side: sup|by> <this system/alias> <target as system/D-n>
LC_ALL=C awk -F'\t' -v s="$_dns" '
  function q(x, sys) { return x ~ /\// ? x : sys "/" x }
  function emit(side, list,  n, a, i) { if (list == "-" || list == "<absent>") return; n = split(list, a, /, */)
    for (i = 1; i <= n; i++) printf "%s\t%s\t%s\t%s\n", $1, side, s "/" $4, q(a[i], s) }
  { emit("sup", $6); emit("by", $7) }' "$_dn.rows" > "$_dn.edges"
# status against superseded_by, inside this repo
LC_ALL=C awk -F'\t' '
  $7 != "<absent>" && $7 != "-" && $3 != "superseded" { printf "%s\t%s names a successor (%s) but its status is %s, not superseded\n", $1, $4, $7, $3 }
  $7 == "-" && $3 == "superseded" { printf "%s\t%s is superseded but superseded_by names no successor\n", $1, $4 }' "$_dn.rows" > "$_dn.out"
# edges against the far record: the target exists, and names this record back on the opposite side
LC_ALL=C awk -F'\t' '{ print $4 }' "$_dn.edges" | LC_ALL=C sort -u > "$_dn.targets"
: > "$_dn.far"
while IFS= read -r _dnt; do
  [ -n "$_dnt" ] || continue
  _dny="${_dnt%%/*}"; _dnr=""
  if [ "$_dny" = "$_dns" ]; then _dnr="$ROOT"; else _dnr="$(_decision_root_of "$_dny")" || _dnr=""; fi
  if [ -z "$_dnr" ]; then
    printf '%s\t-\t-\t-\tunchecked\n' "$_dnt" >> "$_dn.far"; continue
  fi
  _decision_rows "$_dnr" | LC_ALL=C awk -F'\t' -v t="$_dnt" -v s="$_dny" '
    function q(x) { return x ~ /\// ? x : s "/" x }
    s "/" $4 == t { print t "\t" $6 "\t" $7 "\t" $1 "\tfound"; hit = 1; exit }
    END { if (!hit) print t "\t-\t-\t-\tmissing" }' >> "$_dn.far"
done < "$_dn.targets"
LC_ALL=C awk -F'\t' -v s="$_dns" '
  function has(list, want, far,  n, a, i) { if (list == "-" || list == "<absent>") return 0; n = split(list, a, /, */)
    for (i = 1; i <= n; i++) if ((a[i] ~ /\// ? a[i] : far "/" a[i]) == want) return 1; return 0 }
  NR == FNR { split($0, x, "\t"); fs[$1] = x[2]; fb[$1] = x[3]; fst[$1] = x[5]; next }
  { t = $4; me = $3
    if (t == me) { printf "%s\t%s names itself as its own %s\n", $1, me, ($2 == "sup" ? "predecessor" : "successor"); next }
    if (fst[t] == "missing") { printf "%s\t%s names %s, which no record defines\n", $1, me, t; next }
    if (fst[t] == "unchecked") { printf "UNCHECKED\t%s\t%s\n", t, $1; next }
    split(t, ty, "/"); far = ty[1]
    if ($2 == "by" && !has(fs[t], me, far)) printf "%s\t%s is superseded by %s, whose supersedes does not name it back\n", $1, me, t
    if ($2 == "sup" && !has(fb[t], me, far)) printf "%s\t%s supersedes %s, whose superseded_by does not name it back\n", $1, me, t }' "$_dn.far" "$_dn.edges" >> "$_dn.out"
while IFS="$(printf '\t')" read -r _dnp _dnm _dnx; do
  [ -n "$_dnp" ] || continue
  if [ "$_dnp" = UNCHECKED ]; then
    _advn standard.decision-supersession "$_dnx"; _advp '  ADVISORY [standard.decision-supersession] unchecked: no checkout of %s is registered on this box, so %s was not judged against it\n' "${_dnm%%/*}" "$_dnx" >&2
  else
    bad standard.decision-supersession "$_dnp: $_dnm" "$_dnp"
  fi
done < "$_dn.out"
rm -f "$_dn.rows" "$_dn.edges" "$_dn.out" "$_dn.targets" "$_dn.far"
}

# ── event.kind-registered · contracts/event-kinds.tsv is the one register of event kinds (harbor#1367) ──
# Held to the code both ways, so no listener waits on a kind nobody emits.
rule_event_kind_registered() {
rule "event.kind-registered every event kind is a row of contracts/event-kinds.tsv, its emitter names it, and no preset waits on a kind nothing emits (harbor#1367)"
_ekf="$ROOT/contracts/event-kinds.tsv"
[ -f "$_ekf" ] || { bad event.kind-registered "contracts/event-kinds.tsv is missing: the register of event kinds"; return 0; }
_ek="${TMPDIR:-/tmp}/ek.$$"
awk -F'\t' '!/^#/ && NF && $1 != "kind" { print $1 "\t" $4 }' "$_ekf" > "$_ek.reg"
cut -f1 "$_ek.reg" | LC_ALL=C sort -u > "$_ek.kinds"
# The row names a file that emits it, and that file names the kind: a register row with no producer is the defect.
while IFS="$(printf '\t')" read -r _ekk _eke; do
  [ -n "$_ekk" ] && [ "$_eke" != - ] || continue
  for _ekp in $_eke; do
    if [ ! -f "$ROOT/$_ekp" ]; then bad event.kind-registered "$_ekk: its emitter $_ekp does not exist" "contracts/event-kinds.tsv"
    elif ! grep -Fq -- "$_ekk" "$ROOT/$_ekp"; then bad event.kind-registered "$_ekk: its emitter $_ekp never names it" "$_ekp"; fi
  done
done < "$_ek.reg"
# Every kind the code emits by name is registered.
{ find "$ROOT/bin" "$ROOT/hooks" -type f \( -name '*.sh' -o ! -name '*.*' \) 2>/dev/null || :; } | while IFS= read -r _ekf2; do
  # A word of its own: harbor_emit (audit-stream-lib.sh) writes a telemetry stream, not a bus event.
  grep -oE '(^|[^A-Za-z0-9_])(emit|emit_event|hook_event) "?[a-z][a-z0-9_-]*(\.[a-z0-9_-]+)+' "$_ekf2" 2>/dev/null \
    | sed -E 's/^[^a-z]*//; s/^[a-z_]+ "?//' | while IFS= read -r _ekk; do
        grep -Fxq -- "$_ekk" "$_ek.kinds" || printf '%s\t%s\n' "${_ekf2#"$ROOT"/}" "$_ekk"
      done
done | LC_ALL=C sort -u > "$_ek.emitted"
while IFS="$(printf '\t')" read -r _ekp _ekk; do
  [ -n "$_ekk" ] && bad event.kind-registered "$_ekp emits $_ekk, which contracts/event-kinds.tsv does not register" "$_ekp"
done < "$_ek.emitted"
# Every kind a preset or an obligation names is registered, and a preset never listens for a kind nothing emits.
_ek_kinds_of() { # <pattern> → one kind per line: `"kind":"(a\.b|c\.d)"` or `a\.b|c\.d`
  printf '%s\n' "$1" | sed -e 's/.*"kind":"//' -e 's/".*//' -e 's/[()]//g' -e 's/\\//g' | tr '|' '\n' | grep -E '^[a-z][a-z0-9_.-]*$' || :
}
# The pipes below run in subshells, so findings go to a file and bad() runs in this shell.
for _ekt in event-rules obligation-kinds; do
  [ -f "$ROOT/contracts/$_ekt.tsv" ] || continue
  awk -F'\t' -v t="$_ekt" '!/^#/ && NF && $1 != "kind" { if (t == "event-rules") print $1 "\t" $2; else { print $1 "\t" $2; print $1 "\t" $3 } }' \
    "$ROOT/contracts/$_ekt.tsv" | while IFS="$(printf '\t')" read -r _ekid _ekpat; do
      [ "$_ekpat" != - ] || continue
      _ek_kinds_of "$_ekpat" | while IFS= read -r _ekk; do
        if ! grep -Fxq -- "$_ekk" "$_ek.kinds"; then
          printf 'contracts/%s.tsv\tcontracts/%s.tsv %s names %s, which contracts/event-kinds.tsv does not register\n' "$_ekt" "$_ekt" "$_ekid" "$_ekk"
        elif [ "$_ekt" = event-rules ] && [ "$(awk -F'\t' -v k="$_ekk" '$1 == k { print $2; exit }' "$_ek.reg")" = - ]; then
          printf 'contracts/event-rules.tsv\tcontracts/event-rules.tsv %s listens for %s, which nothing on this box emits\n' "$_ekid" "$_ekk"
        fi
      done
    done
done | LC_ALL=C sort -u > "$_ek.refs"
while IFS="$(printf '\t')" read -r _ekp _ekm; do
  [ -n "$_ekm" ] && bad event.kind-registered "$_ekm" "$_ekp"
done < "$_ek.refs"
rm -f "$_ek.reg" "$_ek.kinds" "$_ek.emitted" "$_ek.refs"
}

# ── skill.description-shape · an authored skill description has one shape (harbor#1010, block) ──
# `USE WHEN` then `NOT FOR` (the catalog renders both), and ONE visibility key: a repeated key goes to
# whichever parser reads last. Vendored skills keep their upstream shape.
rule_skill_description_shape() {
rule "skill.description-shape an authored skill's description carries USE WHEN then NOT FOR, and its frontmatter has at most one visibility key (harbor#1010)"
for _ds_d in "$ROOT"/skills/*/; do
  [ -f "$_ds_d/SKILL.md" ] || continue
  _ds_n="$(basename "$_ds_d")"
  _ds_fm="$(awk 'NR==1 && $0 !~ /^---[[:space:]]*$/ { exit } NR>1 && $0 ~ /^---[[:space:]]*$/ { exit } NR>1' "$_ds_d/SKILL.md")"
  _ds_desc="$(printf '%s\n' "$_ds_fm" | awk '/^description:[[:space:]]*/ { sub(/^description:[[:space:]]*/, ""); print; exit }')"
  case "$_ds_desc" in
    '') bad skill.description-shape "skills/$_ds_n has no one-line description (a folded block or none)" "skills/$_ds_n" ;;
    *"USE WHEN"*"NOT FOR"*) : ;;
    *"NOT FOR"*"USE WHEN"*) bad skill.description-shape "skills/$_ds_n puts NOT FOR before USE WHEN" "skills/$_ds_n" ;;
    *) bad skill.description-shape "skills/$_ds_n description lacks a USE WHEN or a NOT FOR clause" "skills/$_ds_n" ;;
  esac
  _ds_v="$(printf '%s\n' "$_ds_fm" | grep -cE '^(disable-model-invocation|user-invocable):' || :)"
  if [ "${_ds_v:-0}" -gt 1 ]; then
    bad skill.description-shape "skills/$_ds_n declares $_ds_v visibility keys; keep one (disable-model-invocation)" "skills/$_ds_n"
  fi
done
}

# ── skill.moment-declared · every skill names the moment it applies, or says it has none (harbor#1591, block) ──
# An owns- key or `reach: reasoning`, frontmatter only: a hidden skill with no moment often goes unread.
rule_skill_moment_declared() {
rule "skill.moment-declared every tracked skill declares an owns- key or reach: reasoning; a gate has an owner, a content regex compiles (harbor#1591)"
for _md_h in $SKILL_HOMES; do
  for _md_d in "$_md_h"/*/; do
    [ -f "$_md_d/SKILL.md" ] || continue
    _md_fm="$(awk 'NR==1 && $0 !~ /^---[[:space:]]*$/ { exit } NR>1 && $0 ~ /^---[[:space:]]*$/ { exit } NR>1' "$_md_d/SKILL.md")"
    _md_p="${_md_d#"$ROOT"/}"; _md_p="${_md_p%/}"
    # The engine indexes only a skill with an owns- key, so a gate on any other skill never fires (harbor#1592 review).
    _md_own=0; printf '%s\n' "$_md_fm" | grep -qE '^owns-(commands|tools|content):[[:space:]]*[^[:space:]]' && _md_own=1
    if [ "$_md_own" = 0 ] && printf '%s\n' "$_md_fm" | grep -qE '^gate-commands:[[:space:]]*[^[:space:]]'; then
      bad skill.moment-declared "$_md_p declares gate-commands but no owns- key — the gate holds only calls the skill owns, so it never fires" "$_md_p"
    fi
    # A regex jq cannot compile matches nothing in the engine, silently, so it is caught here (harbor#1592 review).
    _md_re="$(printf '%s\n' "$_md_fm" | sed -n 's/^owns-content:[[:space:]]*//p' | sed 's/^["'\'']//; s/["'\'']$//')"
    if [ -n "$_md_re" ]; then
      if ! command -v jq >/dev/null 2>&1; then
        bad skill.moment-declared "$_md_p owns-content cannot be checked: jq is not installed" "$_md_p"
      elif ! jq -n --arg r "$_md_re" '"" | test($r)' >/dev/null 2>&1; then
        bad skill.moment-declared "$_md_p owns-content is not a regex jq can compile, so it matches nothing: $_md_re" "$_md_p"
      fi
    fi
    [ "$_md_own" = 1 ] && continue
    printf '%s\n' "$_md_fm" | grep -qE '^reach:[[:space:]]*reasoning[[:space:]]*$' && continue
    bad skill.moment-declared "$_md_p declares no owns-commands, owns-tools or owns-content, and no reach: reasoning — nothing can name it at the moment it applies" "$_md_p"
  done
done
}

# ── skill.frontmatter-parses · every skill's frontmatter is YAML a real parser accepts (warn) ──
# The harness drops a block that does not parse ("\." in double quotes), so trigger text and hidden flag are lost unseen by awk.
# The parser is Bun's. No bun, or fewer files judged than given: unchecked. Off: mode shadow on its controls.tsv row.
rule_skill_frontmatter_parses() {
rule "skill.frontmatter-parses every tracked skill's frontmatter is YAML a real parser accepts, with a text name and description"
set --
for _fy_h in $SKILL_HOMES; do
  for _fy_f in "$_fy_h"/*/SKILL.md; do [ ! -f "$_fy_f" ] || set -- "$@" "$_fy_f"; done
done
[ "$#" -gt 0 ] || return 0
_fy_o=''
! command -v bun >/dev/null 2>&1 || _fy_o="$(bun -e '
  const tab = "\t"; let n = 0;
  for (const f of process.argv.slice(1).filter((a) => a.endsWith("/SKILL.md"))) {
    const t = await Bun.file(f).text(); let why = "";
    const m = t.match(/^---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(\r?\n|$)/);
    if (!m) why = "has no frontmatter block closed by ---";
    else if (typeof Bun.YAML?.parse !== "function") break;
    else try {
      const d = Bun.YAML.parse(m[1]);
      if (!d || typeof d !== "object" || Array.isArray(d)) why = "frontmatter is not a map of keys";
      else {
        const b = ["name", "description"].filter((k) => k in d && typeof d[k] !== "string");
        const c = Object.keys(d).filter((k) => typeof d[k] === "string" && /[\x00-\x08\x0b\x0c\x0e-\x1f]/.test(d[k]));
        if (b.length) why = "frontmatter parses " + b.join(" and ") + " as something other than text: quote the value";
        else if (c.length) why = "frontmatter " + c.join(" and ") + " decodes to a control character (a backslash inside double quotes): use single quotes";
      }
    } catch (e) { why = "frontmatter is not YAML (" + String(e.message).split("\n")[0] + "): single-quote a value that holds a backslash, a [ or a colon"; }
    n++; if (why) console.log("BAD" + tab + f + tab + why);
  }
  console.log("JUDGED" + tab + n);' "$@" 2>/dev/null || :)"
if [ "$(printf '%s\n' "$_fy_o" | sed -n 's/^JUDGED	//p')" != "$#" ]; then
  _advn skill.frontmatter-parses bun; _advp '  ADVISORY [skill.frontmatter-parses] unchecked: bun is absent or could not judge all %s SKILL.md files, so this rule verified NOTHING (install bun)\n' "$#" >&2
  return 0
fi
while IFS='	' read -r _fy_k _fy_p _fy_w; do
  [ "$_fy_k" = BAD ] || continue
  bad skill.frontmatter-parses "${_fy_p#"$ROOT"/} $_fy_w" "${_fy_p#"$ROOT"/}"
done <<FYAML
$_fy_o
FYAML
}

# ── skill.cited-path-exists · a repo path a description cites resolves (harbor#1010, block) ──
# Only a plain backticked repo-relative path under skills/; ~, absolute, globs, URLs and placeholders are not judged.
rule_skill_cited_path_exists() {
rule "skill.cited-path-exists a backticked repo path in an authored skill's description exists in the tree (harbor#1010)"
for _cp_d in "$ROOT"/skills/*/; do
  [ -f "$_cp_d/SKILL.md" ] || continue
  _cp_n="$(basename "$_cp_d")"
  _cp_list="$(awk 'NR==1 && $0 !~ /^---[[:space:]]*$/ { exit } NR>1 && $0 ~ /^---[[:space:]]*$/ { exit } NR>1' "$_cp_d/SKILL.md" \
    | awk '/^description:[[:space:]]*/ { print; exit }' | grep -oE '`[^`[:space:]]+/[^`[:space:]]*`' | tr -d '`' || :)"
  while IFS= read -r _cp_t; do
    [ -n "$_cp_t" ] || continue
    case "$_cp_t" in '~'*|/*|*'*'*|*'<'*|*'$'*|*://*|*'{'*) continue ;; esac
    [ -e "$ROOT/${_cp_t%/}" ] && continue
    bad skill.cited-path-exists "skills/$_cp_n cites $_cp_t, which is not in the tree" "skills/$_cp_n"
  done <<CPEOF
$_cp_list
CPEOF
done
}

# ── drift.skill-manifest · every installed skill has a manifest row (harbor#1010, warn) ──
# skill-catalog.sh install --manifest answers it; where it cannot judge (exit 3, CI) the rule is silent.
rule_drift_skill_manifest() {
rule "drift.skill-manifest every skill installed in the config dir has a row in .harbor-manifest or a pack's manifest, and every skill row an installed skill (harbor#1010)"
_sm_cfg="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
if [ -f "$ROOT/bin/skill-catalog.sh" ] && [ -d "$_sm_cfg/skills" ] && [ -f "$_sm_cfg/.harbor-manifest" ]; then
  if [ "$(CDPATH='' cd -P -- "$_sm_cfg" 2>/dev/null && pwd -P)" = "$(CDPATH='' cd -P -- "$HOME/.claude" 2>/dev/null && pwd -P)" ]; then _sm_sp="--live"; else _sm_sp="--dir $_sm_cfg"; fi
  # shellcheck disable=SC2086  # the target spelling is two words or one
  _sm_out="$(HARBOR_SCOPE_ROOT="$ROOT" sh "$ROOT/bin/skill-catalog.sh" install --manifest $_sm_sp 2>&1)"; _sm_rc=$?
  case "$_sm_rc" in
    0|3) ;;
    *) printf '%s\n' "$_sm_out" | sed -n 's/^ *FAIL: //p' | while IFS= read -r _sm_l; do
         _adv drift.skill-manifest "$_sm_l"; _advp '  ADVISORY [drift.skill-manifest] %s\n' "$_sm_l" >&2
       done ;;
  esac
fi
}


# ── ci.action-sha-pinned · every workflow `uses:` is a full commit SHA with its version comment (harbor#1426) ──
# A tag can be repointed, a SHA cannot. Local actions and docker refs are exempt; runs on any repo via
# HARBOR_SCOPE_ROOT. Warn until promoted in controls.tsv.
rule_ci_action_sha_pinned() {
rule "ci.action-sha-pinned every workflow uses: is a full 40-hex commit SHA followed by a # version comment, never a mutable tag (harbor#1426)"
_ap="${TMPDIR:-/tmp}/ap.$$"; : > "$_ap.out"
for _apf in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml; do
  [ -f "$_apf" ] || continue
  LC_ALL=C awk -v f="${_apf#"$ROOT"/}" '
    /^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]/ {
      line = $0; sub(/^[[:space:]]*(-[[:space:]]+)?uses:[[:space:]]*/, "", line)
      ref = line; sub(/[[:space:]]+#.*$/, "", ref); gsub(/["\047]/, "", ref); sub(/[[:space:]]+$/, "", ref)
      if (ref ~ /^\.\// || ref ~ /^docker:\/\//) next
      cm = (line ~ /[[:space:]]#[[:space:]]*v?[0-9]/)
      pos = index(ref, "@"); sha = (pos > 0 && substr(ref, pos + 1) ~ /^[0-9a-f]{40}$/)
      if (!sha) printf "%s\t%d\t%s is a mutable tag: pin it to the commit SHA of the release\n", f, NR, ref
      else if (!cm) printf "%s\t%d\t%s carries no # version comment\n", f, NR, ref
    }' "$_apf" >> "$_ap.out"
done
while IFS="$(printf '\t')" read -r _apn _apl _apm; do
  [ -n "$_apn" ] || continue
  case "$(_decision_mode ci.action-sha-pinned)" in
    block) bad ci.action-sha-pinned "$_apn:$_apl $_apm" "$_apn" ;;
    shadow) _adv ci.action-sha-pinned "$_apn" ;;
    *) _adv ci.action-sha-pinned "$_apn"; printf '  ADVISORY [ci.action-sha-pinned] %s:%s %s\n' "$_apn" "$_apl" "$_apm" >&2 ;;
  esac
done < "$_ap.out"
rm -f "$_ap.out"
}

# ── lint.mode-matches-engine · what an engine does and what its row says agree (harbor#1422) ──────────────────────────────
# A rule with only _hard failures under warn/shadow ignores its row; one that only notes under block can never fail.
# No title carries a tier word; a pack that can deny is a block row and back. HARBOR_LINT_SOURCE/_CONTROLS for suites.
rule_lint_mode_matches_engine() {
rule "lint.mode-matches-engine each rule's behaviour agrees with its controls.tsv mode, and no rule title carries a tier word (harbor#1422)"
_mm_src="${HARBOR_LINT_SOURCE:-$0}"
[ -f "$_mm_src" ] && [ -f "$_CTL" ] || { _advn lint.mode-matches-engine no-register; _advp '  ADVISORY [lint.mode-matches-engine] the linter source or controls.tsv is missing — NO rule was compared\n'; return 0; }
_mm_o="${TMPDIR:-/tmp}/mm.$$"
awk -F'\t' 'FILENAME == ARGV[1] { if ($0 !~ /^#/ && $3 == "lint") M[$1] = $2; next }
  /^rule_[A-Za-z0-9_]+\(\) \{$/ { pend = 1; id = ""; next }
  pend && /^rule "/ { split($0, w, " "); id = substr(w[2], 2); sub(/"$/, "", id); pend = 0
    t = $0; if (t ~ /\(([^)]*[ ,(])?(block|warn|shadow|advisory)([ ,)][^)]*)?\)/) print id "\ttitle\tthe title names a tier; the mode is in the row, so a title is a copy that drifts"
    next }
  /^[[:space:]]*#/ { next }
  id != "" {
    l = $0
    if (l ~ ("(^|[^_a-zA-Z])bad " id " ") || l ~ ("_adv " id " ") || l ~ ("_vtally " id " ")) MD[id]++
    if (l ~ ("_hard " id " ")) HD[id]++
    if (l ~ ("_advn " id " ")) NT[id]++ }
  END { for (i in HD) if (MD[i] == 0 && (i in M) && M[i] != "block") print i "\tdrift\tevery failure it raises is _hard, so it blocks whatever its row says; the row says " M[i]
        for (i in NT) if (MD[i] == 0 && HD[i] == 0 && (i in M) && M[i] == "block") print i "\tdrift\tit only ever notes, so it can never fail; the row says block" }' "$_CTL" "$_mm_src" > "$_mm_o"
while IFS="$(printf '\t')" read -r _mmi _mmk _mmm; do
  [ -n "$_mmi" ] && bad lint.mode-matches-engine "$_mmi: $_mmm" "$_mmi"
done < "$_mm_o"
# injection packs: a run: script that can deny is a block row, and a block row names a pack that can
awk -F'\t' '$3 == "injection" { print $12 "\t" $2 }' "$_CTL" > "$_mm_o.inj"
for _mmf in "$ROOT"/context-rules/*/*.md; do
  [ -f "$_mmf" ] || continue
  _mmd="${_mmf%/*}"; _mmn="${_mmf##*/}"; _mmn="${_mmn%.md}"
  _mmfm="$(awk 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } NR > 1' "$_mmf")"
  _mmid="$(printf '%s\n' "$_mmfm" | sed -n 's/^id:[[:space:]]*//p' | head -1)"; [ -n "$_mmid" ] || _mmid="$_mmn"
  _mmrun="$(printf '%s\n' "$_mmfm" | sed -n 's/^run:[[:space:]]*//p' | head -1)"
  _mmev="$(printf '%s\n' "$_mmfm" | sed -n 's/^event:[[:space:]]*//p' | head -1)"
  # a deny rides PreToolUse only; a script that EMITS the sentinel (printf/echo) or hands over to govern-hook.sh can issue one
  _mmcan=no
  [ "$_mmev" = PreToolUse ] && [ -n "$_mmrun" ] && [ -f "$_mmd/$_mmrun" ] \
    && awk '/(printf|echo).*HARBOR-DECISION deny|govern-hook\.sh/ { f = 1 } END { exit !f }' "$_mmd/$_mmrun" && _mmcan=yes
  _mmrow="$(awk -F'\t' -v i="$_mmid" '$1 == i { print $2; exit }' "$_mm_o.inj")"
  [ -n "$_mmrow" ] || continue
  if [ "$_mmcan" = yes ] && [ "$_mmrow" != block ]; then bad lint.mode-matches-engine "pack $_mmid can deny (its run: script emits HARBOR-DECISION deny) and its row says $_mmrow: the engine downgrades a deny that is not a block row" "${_mmf#$ROOT/}"
  elif [ "$_mmcan" = no ] && [ "$_mmrow" = block ]; then bad lint.mode-matches-engine "pack $_mmid cannot deny and its row says block: block means a deny is honoured" "${_mmf#$ROOT/}"; fi
done
rm -f "$_mm_o" "$_mm_o.inj"
}

# ── lint.route-covers-surfaces · every surface has a route row (harbor#1397) ─────────────────────────────────────────────
# surfaces.tsv and default-way-route.tsv match both ways; a row with tools `-` answers "no default path".
rule_lint_route_covers_surfaces() {
rule "lint.route-covers-surfaces every surfaces.tsv id has a row in default-way-route.tsv's surface cell, and every id a row names is a surface (harbor#1397)"
_rs_s="$ROOT/standards/naming/surfaces.tsv"; _rs_r="$ROOT/context-rules/user/default-way-route.tsv"
[ -f "$_rs_s" ] && [ -f "$_rs_r" ] || { _advn lint.route-covers-surfaces no-register; _advp '  ADVISORY [lint.route-covers-surfaces] surfaces.tsv or default-way-route.tsv is missing — NO surface was compared\n'; return 0; }
_rs_o="${TMPDIR:-/tmp}/rs.$$"
awk -F'\t' 'FILENAME == ARGV[1] { if ($0 !~ /^#/ && $1 != "id" && $1 != "") S[$1] = 1; next }
  /^#/ || $1 == "kind" || $1 == "" { next }
  { if (NF < 9 || $9 == "") { print $1 "\thas no surface cell (use - for none)"; next }
    n = split($9, a, ",")
    for (i = 1; i <= n; i++) { if (a[i] == "-") continue; seen[a[i]] = 1; if (!(a[i] in S)) print $1 "\tnames the surface " a[i] ", which surfaces.tsv does not have" } }
  END { for (s in S) if (!(s in seen)) print s "\tthe surface has no row in default-way-route.tsv: add it to a kind that builds it, or to a row with tools - saying why no session builds it by default" }' "$_rs_s" "$_rs_r" | LC_ALL=C sort > "$_rs_o"
while IFS="$(printf '\t')" read -r _rsi _rsm; do
  [ -n "$_rsi" ] && bad lint.route-covers-surfaces "$_rsi: $_rsm" "$_rsi"
done < "$_rs_o"
rm -f "$_rs_o"
}

# ── lint.suggest-table · every suggestion-table row passes the table check (harbor#1485) ─────────────────────────────────────────
# A row reaches a person, so the check runs on the fixture table. The check is its own tool
# so a table can be held before it ships: sh bin/lint-suggest-table.sh <table>.
rule_lint_suggest_table() {
rule "lint.suggest-table every row of the suggestion fixture table has a distinctive trigger, an anchored Bash recogniser, no safe mod and a plain person's line (harbor#1485)"
_stt=''
for _st_f in "$ROOT/context-rules/user/suggest-rows.tsv" "$ROOT/fixtures/suggest/rows.tsv"; do [ ! -f "$_st_f" ] || _stt="$_stt$_st_f$_NL"; done
[ -n "$_stt" ] || { _advn lint.suggest-table no-table; _advp '  ADVISORY [lint.suggest-table] no suggestion table in this tree: NO row was checked\n'; return 0; }
_st_o="${TMPDIR:-/tmp}/st.$$"
printf '%s' "$_stt" | while IFS= read -r _st_f; do sh "$(dirname -- "$0")/lint-suggest-table.sh" "$_st_f"; done > "$_st_o" 2>&1
while IFS= read -r _st_l; do
  case "$_st_l" in '  FAIL: '*) _st_l="${_st_l#  FAIL: }"; bad lint.suggest-table "${_st_l#"$ROOT"/}" fixtures/suggest/rows.tsv ;; esac
done < "$_st_o"
rm -f "$_st_o"
}

# ── lint.review-config-shape · the review: block of .agents/config.yaml holds the shape (harbor#1497) ──────────────────────
# The check is bin/audit-review-config.sh, which the reviewer's reader shares, so the lint and the reader cannot disagree. It refuses
# verify off and zero lenses: no tier is single-agent. An absent file or block is valid (the defaults apply).
rule_lint_review_config_shape() {
rule "lint.review-config-shape the review: block of .agents/config.yaml has known keys, bounded values, explicit logins and sound globs; verify cannot be off and no tier has zero lenses (harbor#1497)"
[ -f "$ROOT/.agents/config.yaml" ] || return 0
_rc_o="${TMPDIR:-/tmp}/rc.$$"
sh "$(dirname -- "$0")/audit-review-config.sh" check "$ROOT/.agents/config.yaml" > "$_rc_o" 2>&1
while IFS= read -r _rc_l; do
  case "$_rc_l" in '  FAIL: '*) _rc_l="${_rc_l#  FAIL: }"; bad lint.review-config-shape "${_rc_l#"$ROOT"/}" .agents/config.yaml ;; esac
done < "$_rc_o"
rm -f "$_rc_o"
}

# ── drift.check-register · docs/reference/checks.md and the check rows of controls.tsv are one register (harbor#1422) ──────
# Holds the shared cells to each other: id (`emitted` if set), falsifier suite vs red_proof, scheduled vs moment.
# The disable command stays prose in the schedule cell. HARBOR_LINT_CONTROLS points a suite at a fixture.
rule_drift_check_register() {
rule "drift.check-register docs/reference/checks.md and the check rows of controls.tsv agree: ids, falsifier suite, scheduled or not (harbor#1422)"
_cr_md="$ROOT/docs/reference/checks.md"
[ -f "$_cr_md" ] && [ -f "$_CTL" ] || { _advn drift.check-register no-register; _advp '  ADVISORY [drift.check-register] docs/reference/checks.md or controls.tsv is missing — NO check row was compared\n'; return 0; }
_cr_o="${TMPDIR:-/tmp}/cr.$$"
awk -F'\t' 'FILENAME == ARGV[1] { if ($0 !~ /^#/ && $3 == "check") { k = ($12 != "-" && $12 != "") ? $12 : $1; ROW[k] = $1; MOM[k] = $6; RED[k] = $11 } next }
  /^## Register/ { on = 1; next } on && /^## / { on = 0 }
  on && /^\| `/ {
    n = split($0, c, "|"); id = c[2]; gsub(/[ `]/, "", id); sc = c[4]; seen[id] = 1
    f = ""; if (match(sc, /(tests|hooks)\/[A-Za-z0-9_.\/-]+\.test\.sh/)) f = substr(sc, RSTART, RLENGTH)  # a hook keeps its suite beside it
    if (!(id in ROW)) { print id "\tchecks.md has the check and controls.tsv has no row for it"; next }
    r = (RED[id] == "" ? "-" : RED[id])
    if (f != "" && r != f) print ROW[id] "\tthe schedule cell names the falsifier " f " and red_proof is " r
    if (f == "" && r != "-") print ROW[id] "\tred_proof is " r " and the schedule cell names no falsifier suite"
    low = tolower(sc)
    if (low ~ /not scheduled/ && MOM[id] == "schedule") print ROW[id] "\tthe schedule cell says not scheduled and the moment is schedule"
    if (low !~ /not scheduled/ && MOM[id] == "manual") print ROW[id] "\tthe moment is manual and the schedule cell does not say not scheduled" }
  END { for (k in ROW) if (!(k in seen)) print ROW[k] "\tcontrols.tsv has the check row and checks.md has no row for it" }' "$_CTL" "$_cr_md" | LC_ALL=C sort > "$_cr_o"
while IFS="$(printf '\t')" read -r _cri _crm; do
  [ -n "$_cri" ] && bad drift.check-register "$_cri: $_crm" "$_cri"
done < "$_cr_o"
rm -f "$_cr_o"
}

# ── skill.catalog-covers-tools · every agent-facing verb and tool is in the catalog (harbor#1010, warn) ──
# `--coverage` is red for a verb or Agent-facing mark with no agent-tools.tsv row, and the reverse; exit 3 is silent.
rule_skill_catalog_covers_tools() {
rule "skill.catalog-covers-tools every harbor verb and every bin tool contracts/cli.md marks Agent-facing has a row in contracts/agent-tools.tsv, and every row a verb or script (harbor#1010)"
if [ -f "$ROOT/bin/skill-catalog.sh" ] && [ -f "$ROOT/contracts/agent-tools.tsv" ]; then
  _ct_out="$(sh "$ROOT/bin/skill-catalog.sh" --coverage 2>&1)"; _ct_rc=$?
  if [ "$_ct_rc" -eq 1 ]; then
    printf '%s\n' "$_ct_out" | sed -n 's/^ *FAIL: //p' | while IFS= read -r _ct_l; do
      _adv skill.catalog-covers-tools "$_ct_l"; printf '  ADVISORY [skill.catalog-covers-tools] %s\n' "$_ct_l" >&2
    done
  fi
  # the moment index's owners (drift.index-owners): a NO row is a command the index sends a session to that does not resolve here
  if [ -f "$ROOT/contracts/skill-book-router.tsv" ]; then
    _ct_ow="$(sh "$ROOT/bin/skill-catalog.sh" --owners 2>&1)"; _ct_orc=$?
    if [ "$_ct_orc" -eq 1 ]; then
      printf '%s\n' "$_ct_ow" | grep '^NO' | while IFS= read -r _ct_l; do
        _adv drift.index-owners "$_ct_l"; printf '  ADVISORY [drift.index-owners] %s\n' "$_ct_l" >&2
      done
    fi
  fi
fi
}

# ── context.repo-sources-agree · the four places a repo is known name the same repos (harbor#1430) ──
# scope-repo-sources.sh compares them; exit 3 (no registry) is silent, never a pass. Warn.
rule_context_repo_sources_agree() {
rule "context.repo-sources-agree repos.tsv, projects.tsv, yard markers and fleet discovery name the same repos (harbor#1430)"
_rs_tool="$ROOT/bin/scope-repo-sources.sh"
if [ -f "$_rs_tool" ] && [ -f "$ROOT/bin/scope-roots.sh" ]; then
  _rs_out="$(env -u HARBOR_SCOPE_ROOT sh "$_rs_tool" 2>/dev/null)"; _rs_rc=$?
  case "$_rs_rc" in
    1) printf '%s\n' "$_rs_out" | while IFS="$(printf '\t')" read -r _rs_r _rs_p _rs_m; do
         [ -n "$_rs_r" ] || continue
         _adv context.repo-sources-agree "$_rs_r"; printf '  ADVISORY [context.repo-sources-agree] %s %s, %s\n' "$_rs_r" "$_rs_p" "$_rs_m" >&2
       done ;;
    *) : ;;
  esac
fi
}

# ── standard.kit-complete · every register and control family has a kit row, and every kit row resolves (harbor#1436) ──
rule_standard_kit_complete() {
rule "standard.kit-complete every register and control family has a row in standards/naming/kit.tsv and every row names something that exists (harbor#1436)"
if [ -f "$ROOT/bin/standard-kit.sh" ] && [ -f "$ROOT/standards/naming/kit.tsv" ]; then
  _kc_out="$(sh "$ROOT/bin/standard-kit.sh" --check --root "$ROOT" 2>&1)"; _kc_rc=$?
  if [ "$_kc_rc" -eq 1 ]; then
    printf '%s\n' "$_kc_out" | sed -n 's/^  kit: //p' | while IFS= read -r _kc_l; do
      case "$(_decision_mode standard.kit-complete)" in
        block) bad standard.kit-complete "$_kc_l" standards/naming/kit.tsv ;;
        shadow) _adv standard.kit-complete standards/naming/kit.tsv ;;
        *) _adv standard.kit-complete standards/naming/kit.tsv; printf '  ADVISORY [standard.kit-complete] %s\n' "$_kc_l" >&2 ;;
      esac
    done
  fi
fi
}

# ── scope.system-register · the systems `harbor <system> <verb>` dispatches resolve and shadow no frozen verb (harbor#1436) ──
rule_scope_system_register() {
rule "scope.system-register every row of contracts/systems.tsv names a script or a root that exists, is unique, and shadows no harbor verb (harbor#1436)"
if [ -f "$ROOT/bin/scope-system.sh" ] && [ -f "$ROOT/contracts/systems.tsv" ]; then
  _sy_out="$(HARBOR_SCOPE_SYSTEMS_TABLE="$ROOT/contracts/systems.tsv" sh "$ROOT/bin/scope-system.sh" --check 2>&1)"; _sy_rc=$?
  if [ "$_sy_rc" -eq 1 ]; then
    printf '%s\n' "$_sy_out" | grep -v -e 'FAIL:' -e 'fix:' -e 'scope-system:' | sed 's/^  //' | while IFS= read -r _sy_l; do
      [ -n "$_sy_l" ] || continue
      case "$(_decision_mode scope.system-register)" in
        block) bad scope.system-register "$_sy_l" contracts/systems.tsv ;;
        shadow) _adv scope.system-register contracts/systems.tsv ;;
        *) _adv scope.system-register contracts/systems.tsv; printf '  ADVISORY [scope.system-register] %s\n' "$_sy_l" >&2 ;;
      esac
    done
  fi
fi
}

# ── status.ui-gates-copied · tools/ui's gate configs are yard's templates (harbor#737) ──
# A yard upgrade does not reach tools/ui's COPIES of yard's templates. Each copy less its `# harbor:` block must hash to the sha256
# tools/ui/gates-provenance.md records (a local edit is red); with a yard checkout, that sha256 must equal the template today.
rule_status_ui_gates_copied() {
rule "status.ui-gates-copied tools/ui's TypeScript gate configs are yard's templates, less harbor's marked blocks (harbor#737)"
[ -d "$ROOT/tools/ui" ] || return 0
_yg="$ROOT/tools/ui/gates-provenance.md"
[ -f "$_yg" ] || { bad status.ui-gates-copied "tools/ui/gates-provenance.md is missing: the record of the yard templates tools/ui copies" tools/ui/gates-provenance.md; return 0; }
_ygh() { if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -c1-64; else shasum -a 256 | cut -c1-64; fi; }
_ygsrc="${PROJECT_INIT_SRC:-$(env -u HARBOR_SCOPE_ROOT sh "$(dirname -- "$0")/scope-roots.sh" --get HARBOR_SCOPE_SCAFFOLDER 2>/dev/null || :)}"
_ygn=0
# the table rows: | `file` | `template` | `sha256` |
for _ygrow in $(sed -n 's/^| `\([^`]*\)` | `\([^`]*\)` | `\([0-9a-f]\{64\}\)` |$/\1:\2:\3/p' "$_yg"); do
  _ygf="${_ygrow%%:*}"; _ygr="${_ygrow#*:}"; _ygt="${_ygr%%:*}"; _ygs="${_ygr#*:}"; _ygn=$((_ygn + 1))
  if [ ! -f "$ROOT/tools/ui/$_ygf" ]; then bad status.ui-gates-copied "tools/ui/$_ygf is in gates-provenance.md and not in tools/ui" "tools/ui/$_ygf"; continue; fi
  _ygc="$(sed '/^# harbor: begin/,/^# harbor: end/d' "$ROOT/tools/ui/$_ygf" | _ygh)"
  [ "$_ygc" = "$_ygs" ] || bad status.ui-gates-copied "tools/ui/$_ygf differs from yard's $_ygt outside a harbor block: copy the template again or move the change into a marked block" "tools/ui/$_ygf"
  if [ -n "$_ygsrc" ] && [ -f "$_ygsrc/$_ygt" ]; then
    _ygy="$(sed -e 's/{{#if node}}//' -e '/^{{\/if node}}$/d' "$_ygsrc/$_ygt" | _ygh)"
    [ "$_ygy" = "$_ygs" ] || bad status.ui-gates-copied "yard's $_ygt has changed since tools/ui/$_ygf was copied: copy it again and record its sha256 in tools/ui/gates-provenance.md" "tools/ui/$_ygf"
  elif [ -n "$_ygsrc" ] && [ -d "$_ygsrc/templates" ]; then
    bad status.ui-gates-copied "yard at $_ygsrc has no $_ygt, which tools/ui/$_ygf was copied from: copy its successor and record it in tools/ui/gates-provenance.md" "tools/ui/$_ygf"
  else
    _advn status.ui-gates-copied "tools/ui/$_ygf"; _advp '  ADVISORY [status.ui-gates-copied] unchecked against yard: no yard checkout on this box, so tools/ui/%s was judged only against its recorded sha256\n' "$_ygf"
  fi
done
_ygrows="$(grep -c '^| `' "$_yg" || :)"
[ "$_ygrows" -eq "$_ygn" ] || bad status.ui-gates-copied "tools/ui/gates-provenance.md has $_ygrows table rows and $_ygn readable ones: each is | \`file\` | \`template\` | \`<64 hex sha256>\` |" tools/ui/gates-provenance.md
[ "$_ygn" -gt 0 ] || bad status.ui-gates-copied "tools/ui/gates-provenance.md lists no copied template: its table rows are | \`file\` | \`template\` | \`sha256\` |" tools/ui/gates-provenance.md
}

# ── the dispatcher ───────────────────────────────────────────────────────────
# THE ORDER IS DERIVED from $0, never a typed list that can silently drop a rule (harbor#537).
# `--only` takes the id or deprecated letter (harbor#957); an argument two rules answer to is refused.
_rule_fns="$(_rule_map | awk -F'\t' '{ print $1 ":" $2 }')"
if [ -n "$ONLY" ]; then
  _only_fn="$(_rule_map | awk -F'\t' -v o="$ONLY" '$2 == o || $3 == o { print $1 }')"
  case "$_only_fn" in
    '') printf 'lint-conventions: no such rule: %s (see --list, --ids)\n' "$ONLY" >&2; exit 2 ;;
    *'
'*) printf 'lint-conventions: %s names more than one rule: %s\n' "$ONLY" "$(printf '%s' "$_only_fn" | tr '\n' ' ')" >&2; exit 2 ;;
  esac
fi
for _rp in $_rule_fns; do
  _rfn="${_rp%%:*}"; _rid="${_rp#*:}"
  if [ -n "$ONLY" ] && [ "$_only_fn" != "$_rfn" ]; then continue; fi
  _rf0=$FAIL
  "rule_$_rfn"
  # A rule that counts its own failures without bad() (T2, D5, H1, N2) still went red: the red log
  # reads the FAIL count, not only the bad() calls (harbor#577). It records the id, never the letter.
  [ -z "${LINT_REDLOG:-}" ] || [ "$FAIL" -eq "$_rf0" ] || printf '%s\n' "$_rid" >> "$LINT_REDLOG" 2>/dev/null || :
done

say ""
say "════════════════════════════════════════"
if [ "$FAIL" -eq 0 ]; then
  printf 'lint-conventions: %d rules, 0 violations\n' "$RULES"
  exit 0
fi
printf 'lint-conventions: %d rules, %d violation(s)\n' "$RULES" "$FAIL"
exit 1
