# Shared setup of the merge-check suite (harbor#1809): the gh stub, its fixtures and the mc/rc/rows helpers.
# Sourced by merge-check.test.sh after t_init; it holds no assertion.
MC="$T_ROOT/bin/gate-merge-check.sh"; STUB="$T_TMP/stub"; mkdir -p "$STUB"
LOG="$T_TMP/gh.log"; CHECKS="$T_TMP/checks.tsv"; REQF="$T_TMP/required.tsv"
PROT="$T_TMP/protection.json"; PROT_RC="$T_TMP/protection.rc"; ANNOT="$T_TMP/annot.txt"
PRFILES="$T_TMP/prfiles.txt"; PRMETA="$T_TMP/prmeta.json"; TREE="$T_TMP/tree"  # the PR's changed files, its refs and labels, and a file per ref
RCF="$T_TMP/required-checks.tsv"  # the local gate's declaration; absent unless a case writes it
RULES="$T_TMP/rules.json"  # the branch's ruleset rules; absent answers 404, as an unreadable endpoint does
# `pr checks` rows are TAB separated, as real gh emits and the tool cuts on. --required returns
# its own set: main requires 2 of ~13 jobs. A malformed repo id 404s, as real gh does.
cat > "$STUB/gh" <<STUB
#!/bin/sh
printf '%s\n' "\$*" >> "$LOG"
case "\$1 \$2" in
  "repo view")  echo "VytCepas/harbor"; exit 0 ;;
  "pr checks")
                case " \$* " in *" --required "*) _f="$REQF" ;; *) _f="$CHECKS" ;; esac
                cat "\$_f"; [ -s "\$_f" ] || exit 1
                grep -qv 'pass' "\$_f" && exit 1
                exit 0 ;;
  "api repos"*)
                _p="\${2#repos/}"
                _o="\${_p%%/*}"; _rest="\${_p#*/}"
                _n="\${_rest%%/*}"; _tail="\${_rest#*/}"
                if [ -n "\$_o" ] && [ -n "\$_n" ]; then
                  case "\$_tail" in
                    rules/branches/*) cat "$RULES" 2>/dev/null && exit 0; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
                    rulesets/*) _id="\${_tail#rulesets/}"; [ -f "$T_TMP/ruleset.\$_id" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
                                _m="\$(cat "$T_TMP/ruleset.\$_id")"; printf '%s main-rules\n' "\$_m"; exit 0 ;;
                    branches/*/protection) cat "$PROT"; exit "\$(cat "$PROT_RC")" ;;
                    branches/*) [ "\$4" = .protection.enabled ] && cat "$T_TMP/classic" 2>/dev/null && exit 0; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
                    check-runs/*/annotations) cat "$ANNOT" 2>/dev/null; exit 0 ;;
                    pulls/*/files) [ -f "$T_TMP/files.fail" ] && { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }
                                   cat "$PRFILES" 2>/dev/null; exit 0 ;;
                    contents/*) _c="\${_tail#contents/}"; _ref="\${_c#*\?ref=}"; _pp="\${_c%%\?*}"
                                cat "$TREE/\$_ref/\$_pp" 2>/dev/null && exit 0; echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
                  esac
                fi
                echo "gh: Not Found (HTTP 404)" >&2; exit 1 ;;
  "pr diff")    [ -f "$T_TMP/diff.406" ] && { echo "HTTP 406: the diff exceeded the maximum number of files (300)" >&2; exit 1; }
                cat "$PRFILES" 2>/dev/null; exit 0 ;;
  "pr view")    [ -f "$PRMETA.first" ] && { cat "$PRMETA.first"; rm -f "$PRMETA.first"; exit 0; }  # one read, then PRMETA
                cat "$PRMETA" 2>/dev/null; exit 0 ;;
  "pr merge")   [ -f "$T_TMP/merge.fail" ] && { echo "X Pull request is not mergeable" >&2; exit 1; }
                echo "merged"; exit 0 ;;
esac
case "\$1" in
  api) cat "$PROT"; exit "\$(cat "$PROT_RC")" ;;
esac
exit 0
STUB
chmod +x "$STUB/gh"

mc() { : > "$LOG"; PATH="$STUB:$PATH" HARBOR_SCOPE_REPO=VytCepas/harbor HARBOR_GATE_REQUIRED_CHECKS="$RCF" sh "$MC" "$@" 2>&1; }
rc() { mc "$@" >/dev/null; echo $?; }
merges() { grep -c '^pr merge' "$LOG"; }  # 1 when the last call ran gh pr merge
glog() { cat "$LOG"; }
rows() { printf '%s' "$1" > "$CHECKS"; printf '%s' "$1" > "$REQF"; }    # every row is required
rows2() { printf '%s' "$1" > "$CHECKS"; printf '%s' "$2" > "$REQF"; }  # <all> <required>
prot() { printf '%s' "$1" > "$PROT"; printf '%s' "$2" > "$PROT_RC"; }
TAB="$(printf '\t')"
GREEN="conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}pass${TAB}2m56s${TAB}https://x/run/2"
REDROW="conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}fail${TAB}24s${TAB}https://x/run/2"
PENDROW="conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}pending${TAB}0${TAB}https://x/run/2"
PROTECTED='{"required_status_checks":{"contexts":["conventions linter","security-floor suite"],"strict":true}}'
prot "$PROTECTED" 0
