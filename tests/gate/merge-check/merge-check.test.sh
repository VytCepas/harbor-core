#!/usr/bin/env sh
# gate-merge-check.sh fails permissively if it fails at all: a refusal that becomes a pass is invisible
# (CI-3, harbor#150). `gh` is a stub that logs every call, so cases check what the tool DID.
. "$(dirname "$0")/../../lib/core.sh"; t_init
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
                    branches/*) cat "$PROT"; exit "\$(cat "$PROT_RC")" ;;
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

t_section "the verdict"
rows "$GREEN"
t_eq "an all-green PR passes (a gate that blocks ordinary work gets switched off)" 0 "$(rc 156)"
rows "$REDROW"
t_eq "a failing required check is refused" 1 "$(rc 156)"
t_has "the refusal says it refused" "$(mc 156)" 'REFUSED'
t_has "the refusal names the failed check's run URL" "$(mc 156)" 'https://x/run/2'
t_has "the refusal names which check failed" "$(mc 156)" 'security-floor suite'
rows "$PENDROW"
t_eq "a pending required check is not a pass" 1 "$(rc 156)"

t_section "a job GitHub never dispatched is a refusal labelled as a re-run (harbor#675)"
rows "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
manifest shard 1${TAB}cancel${TAB}0${TAB}https://github.com/VytCepas/harbor/actions/runs/7/job/9"
printf 'The job was not acquired by Runner of type self-hosted even after multiple attempts\n' > "$ANNOT"
t_eq "a lost job has no green verdict to merge on" 1 "$(rc 156)"
t_has "a lost job is labelled LOST IN DISPATCH" "$(mc 156)" 'LOST IN DISPATCH'
t_has "…with its re-run command" "$(mc 156)" 'gh run rerun --job 9 --repo VytCepas/harbor'
printf 'Process completed with exit code 1.\n' > "$ANNOT"
t_hasnt "a job that ran and failed is not labelled lost" "$(mc 156)" 'LOST IN DISPATCH'
rm -f "$ANNOT"

t_section "a check refused for billing is a refusal labelled as such (harbor#1060)"
rows "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}fail${TAB}0${TAB}https://github.com/VytCepas/harbor/actions/runs/7/job/9"
printf 'The job was not started because recent account payments have failed or your spending limit needs to be increased\n' > "$ANNOT"
t_eq "a billing-refused check has no green verdict to merge on" 1 "$(rc 156)"
t_has "it is labelled REFUSED FOR BILLING" "$(mc 156)" 'REFUSED FOR BILLING'
t_has "...with the action" "$(mc 156)" 'do not raise the spending limit'
t_hasnt "...and not as lost in dispatch" "$(mc 156)" 'LOST IN DISPATCH'
printf 'Process completed with exit code 1.\n' > "$ANNOT"
t_hasnt "a job that ran and failed is not labelled billing" "$(mc 156)" 'REFUSED FOR BILLING'
rm -f "$ANNOT"

t_section "no rows is the dangerous one"
rows ""
t_eq "no checks reported at all is refused" 1 "$(rc 156)"
t_has "the empty case explains itself" "$(mc 156)" 'no required checks have reported'

t_section "--merge does not merge on a refusal"
rows "$GREEN";  mc --merge 156 >/dev/null; t_eq "--merge merges a PR whose checks pass" 1 "$(merges)"
rows "$REDROW"; mc --merge 156 >/dev/null; t_eq "--merge does not merge a failing required check" 0 "$(merges)"
# D-96: the gate's merge is a producer of pr.merged (rule event.merge-cleanup); a refused merge emits nothing.
BUS="$HOME/.local/state/harbor/events"
merged_ev() { cat "$BUS"/*.jsonl 2>/dev/null | jq -r 'select(.kind == "pr.merged") | .subject + " " + .src' | tr '\n' ' ' | sed 's/ $//'; }
rm -rf "$BUS"; rows "$REDROW"; mc --merge 156 >/dev/null
t_eq "...and a refused merge puts no pr.merged on the bus" "" "$(merged_ev)"
rows "$GREEN"; mc --merge 156 >/dev/null
t_eq "a merge puts pr.merged <repo>#<n> on the bus, from the gate" "VytCepas/harbor#156 gate-merge-check" "$(merged_ev)"
rm -rf "$BUS"; : > "$T_TMP/merge.fail"; _mrc="$(rc --merge 156)"
t_eq "a merge GitHub refuses puts no pr.merged on the bus" "" "$(merged_ev)"
t_eq "...and the gate exits with gh's failure" 1 "$_mrc"
rm -f "$T_TMP/merge.fail"; rm -rf "$BUS"
rows "";        mc --merge 156 >/dev/null; t_eq "--merge does not merge a PR with no verdict" 0 "$(merges)"
rows "$REDROW"
t_has "the refusal names the override flag" "$(mc --merge 156)" '--force'

t_section "--force is recorded in the merge commit, not just printed"
rows "$REDROW"; mc --merge 156 --force >/dev/null
t_eq "--force merges" 1 "$(merges)"
t_has "the override is recorded in the merge commit" "$(glog)" 'Merged over a merge-check refusal'
t_has "the record names what was overridden" "$(glog)" 'security-floor suite'
rows "$GREEN"; mc --merge 156 --force >/dev/null
t_hasnt "no override note on a merge that needed none" "$(glog)" 'Merged over a merge-check refusal'

t_section "a red check that does not block (the 2026-08-06 defect)"
REQ_ONLY="conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}pass${TAB}2m56s${TAB}https://x/run/2"
rows2 "$REQ_ONLY
recover red-green${TAB}fail${TAB}24s${TAB}https://x/run/9" "$REQ_ONLY"
t_eq "a failing non-required check is refused" 1 "$(rc 156)"
t_has "the refusal names the non-required red check" "$(mc 156)" 'recover red-green'
mc --merge 156 >/dev/null; t_eq "--merge does not merge over a red non-required check" 0 "$(merges)"
t_eq "--required-only answers only what blocks" 0 "$(rc 156 --required-only)"
rows2 "conventions linter${TAB}fail${TAB}55s${TAB}https://x/run/1" "conventions linter${TAB}fail${TAB}55s${TAB}https://x/run/1"
t_has "a failing required check is labelled [required]" "$(mc 156)" '[required]'
rows2 "$REQ_ONLY
optional thing${TAB}skipping${TAB}0${TAB}https://x/run/8" "$REQ_ONLY"
t_eq "a skipped job is not a failure" 0 "$(rc 156)"

t_section "checks report, none of them required"
rows2 "some other job${TAB}pass${TAB}10s${TAB}https://x/run/7" ""
t_eq "required checks not yet reported is refused" 1 "$(rc 156)"
t_has "…and says what it is waiting on" "$(mc 156)" 'waiting on'
prot '{"required_status_checks":null}' 0
t_has "an unprotected branch is told apart from a pending one" "$(mc 156)" 'nothing gates this merge'
prot "$PROTECTED" 0

# harbor#1060: on a free plan the protection read answers 403 and GitHub requires nothing, so the
# tracked file is the gate. `pr checks --required` reports nothing then, which rows2 "" models.
t_section "local gate: GitHub protection unavailable (harbor#1060)"
P403='gh: Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)'
GATE_L='gate: local (contracts/required-checks.tsv'
decl() { printf 'VytCepas/harbor\t%s\n' "$@" > "$RCF"; }
decl "conventions linter" "security-floor suite"
prot "$P403" 1
rows2 "$GREEN" ""
t_eq "403 + listed checks all passing: the local gate passes" 0 "$(rc 156)"
t_has "the gate line says local" "$(mc 156)" 'gate: local'
t_has "…with the file and the reason" "$(mc 156)" "$GATE_L — GitHub protection unavailable: "
t_has "…and the reason names the plan lapse" "$(mc 156)" 'free plan'
# harbor#1153: a GitHub App token is refused by design; that is not a plan lapse. Same gate, true reason.
PAPP='gh: Resource not accessible by integration (HTTP 403)'
prot "$PAPP" 1
t_eq "App 403 + listed checks passing: the local gate still passes" 0 "$(rc 156)"
t_has "…and the reason names the identity" "$(mc 156)" 'unreadable by this identity (a GitHub App token)'
t_hasnt "…and never the free plan" "$(mc 156)" 'free plan'
rows2 "$REDROW" ""
t_eq "App 403 + a listed check failing: still refused" 1 "$(rc 156)"
prot "$P403" 1
rows2 "$GREEN" ""
t_has "the ok line counts the listed checks as required" "$(mc 156)" '2 of them required'
rows2 "$REDROW" ""
t_eq "a listed check failing is refused" 1 "$(rc 156)"
t_has "…and named, with its run" "$(mc 156)" 'security-floor suite'
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}cancel${TAB}24s${TAB}https://x/run/2" ""
t_eq "a listed check cancelled is failing" 1 "$(rc 156)"
rows2 "$PENDROW" ""
t_eq "a listed check pending is not a pass" 1 "$(rc 156)"
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
some other job${TAB}pass${TAB}10s${TAB}https://x/run/7" ""
t_eq "a listed check that never reported is refused" 1 "$(rc 156)"
t_has "…and says which one never reported" "$(mc 156)" 'never reported'
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}skipping${TAB}0${TAB}https://x/run/2" ""
t_eq "a listed check skipped is not a pass" 1 "$(rc 156)"
rows2 "$GREEN
recover red-green${TAB}fail${TAB}24s${TAB}https://x/run/9" ""
t_eq "every check still counts: an unlisted red check is refused" 1 "$(rc 156)"
t_eq "--required-only answers only the listed ones" 0 "$(rc 156 --required-only)"
rows2 "$GREEN" ""; mc --merge 156 >/dev/null
t_eq "--merge merges when the local gate passes" 1 "$(merges)"
rows2 "$REDROW" ""; mc --merge 156 >/dev/null
t_eq "--merge does not merge on a local refusal" 0 "$(merges)"
mc --merge 156 --force >/dev/null
t_eq "--force still merges over a local refusal" 1 "$(merges)"
t_has "…and records the override" "$(glog)" 'Merged over a merge-check refusal'

t_section "local gate: protection readable but requiring nothing"
prot '{"required_status_checks":null}' 0
rows2 "$GREEN" ""
t_eq "unprotected-in-effect + a declaration: the local gate passes" 0 "$(rc 156)"
t_has "…and the reason says protection requires nothing" "$(mc 156)" 'requires no status checks'

t_section "local gate: branch carries no protection rule (404, the Flow forks)"
prot 'gh: Branch not protected (HTTP 404)' 1
rows2 "$GREEN" ""
t_eq "not protected + a declaration: the local gate passes" 0 "$(rc 156)"
t_has "…and the reason says the branch is not protected" "$(mc 156)" 'branch is not protected'
rows2 "$REDROW" ""
t_eq "…and a listed check failing is still refused" 1 "$(rc 156)"
prot 'gh: Not Found (HTTP 404)' 1
rows2 "$GREEN" ""
t_hasnt "any other 404 is not read as unprotected" "$(mc 156)" 'gate: local'

t_section "GitHub protection, when readable and requiring checks, stays the gate"
prot "$PROTECTED" 0
rows "$GREEN"
t_has "the gate line says GitHub branch protection" "$(mc 156)" 'gate: GitHub branch protection'
t_hasnt "…and not local" "$(mc 156)" 'gate: local'
t_hasnt "a file agreeing with GitHub draws no warning" "$(mc 156)" 'disagrees'
prot '{"required_status_checks":{"contexts":["Check PR title, branch, and linked issue","CI gate"]}}' 0
printf 'VytCepas/harbor\tCheck PR title, branch, and linked issue\nVytCepas/harbor\tCI gate\n' > "$RCF"
t_hasnt "a context containing commas is compared whole, not split" "$(mc 156)" 'disagrees'
prot "$PROTECTED" 0
decl "conventions linter"
t_has "a file that disagrees with GitHub warns" "$(mc 156)" 'disagrees with branch protection'
t_eq "…and GitHub's verdict still decides (green)" 0 "$(rc 156)"
rows "$REDROW"
t_eq "…and (red)" 1 "$(rc 156)"
rows2 "$GREEN" ""; decl "security-floor suite"
t_eq "listed checks passing never overrides a refusal GitHub's rule gives" 1 "$(rc 156)"

t_section "a required context that never reported is refused (harbor#1073)"
prot "$PROTECTED" 0
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1" "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1"
t_eq "GitHub gate: one required context absent, the rest green, is refused" 1 "$(rc 156)"
t_has "...and names the one that never reported" "$(mc 156)" 'security-floor suite'
t_has "...as never reported" "$(mc 156)" 'never reported'
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1
security-floor suite${TAB}skipping${TAB}0${TAB}https://x/run/2" "$GREEN"
t_eq "GitHub gate: a skipped required context still passes, as GitHub scores it" 0 "$(rc 156)"
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1" "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1"
t_eq "--required-only does not hide the absent context" 1 "$(rc 156 --required-only)"

t_section "neither gate: today's refusal"
prot "$P403" 1
rm -f "$RCF"
rows2 "$GREEN" ""
t_eq "403 and no file: refused as before" 1 "$(rc 156)"
t_has "…with today's reason" "$(mc 156)" 'nothing gates this merge'
t_hasnt "…and no local gate line" "$(mc 156)" 'gate: local'
printf 'VytCepas/other\tCI gate\n' > "$RCF"
t_eq "403 and a file with rows only for other repos: refused" 1 "$(rc 156)"
printf '# a comment\n\nVytCepas/other\tCI gate\n' > "$RCF"
t_eq "comments and blanks in the file are ignored" 1 "$(rc 156)"
rm -f "$RCF"; prot "$PROTECTED" 0

t_section "--protection: is the gate still there"
prot '{"required_status_checks":{"contexts":["conventions linter"],"strict":true}}' 0
t_eq "a branch with required contexts is fine" 0 "$(rc --protection)"
t_has "it names the required contexts" "$(mc --protection)" 'conventions linter'
prot '{"required_status_checks":null}' 0
t_eq "protected but requiring nothing is a problem" 1 "$(rc --protection)"
prot 'HTTP 403: Upgrade to GitHub Pro or make this repository public' 1
t_eq "a 403 means the gate is gone" 1 "$(rc --protection)"
t_has "the lapse says PROTECTION GONE" "$(mc --protection)" 'PROTECTION GONE'
prot 'gh: Resource not accessible by integration (HTTP 403)' 1
t_eq "an App 403 is still not a pass" 1 "$(rc --protection)"
t_has "…but says unreadable by this identity" "$(mc --protection)" 'unreadable by this identity (a GitHub App token)'
t_hasnt "…and not PROTECTION GONE" "$(mc --protection)" 'PROTECTION GONE'
prot 'HTTP 404: Branch not protected' 1
t_eq "an unprotected branch is a problem" 1 "$(rc --protection)"
t_has "the 404 says PROTECTION ABSENT" "$(mc --protection)" 'PROTECTION ABSENT'
prot 'dial tcp: lookup api.github.com: no such host' 1
t_eq "an unreadable endpoint is not protected" 1 "$(rc --protection)"
t_has "the unreadable case says PROTECTION UNKNOWN" "$(mc --protection)" 'PROTECTION UNKNOWN'

t_section "passthrough to gh pr merge"
rows "$GREEN"; prot "$PROTECTED" 0
mc --merge 156 --subject "Merge harbor#156: CI-4 — session worktrees (#150)" --delete-branch >/dev/null
t_has "--subject reaches gh" "$(glog)" '--subject Merge harbor#156'
t_has "--delete-branch reaches gh" "$(glog)" '--delete-branch'
SHA40=0123456789abcdef0123456789abcdef01234567
mc --merge 156 --match-head-commit $SHA40 >/dev/null
t_has "--match-head-commit reaches gh with its sha (harbor#1060)" "$(glog)" "--match-head-commit $SHA40"
mc --merge 156 >/dev/null
t_hasnt "without it, gh is not given one" "$(glog)" 'match-head-commit'

t_section "the strategy is a choice (harbor#267)"
mc --merge 156 >/dev/null;                t_has "the default is a merge commit" "$(glog)" '--merge'
mc --merge 156 --squash >/dev/null;       t_has "--squash reaches gh" "$(glog)" '--squash'
t_hasnt "--squash replaces --merge; gh rejects two" "$(glog)" '--merge '
mc --merge 156 --rebase >/dev/null;       t_has "--rebase reaches gh" "$(glog)" '--rebase'
mc --merge 156 --merge-commit >/dev/null; t_has "--merge-commit selects a merge commit" "$(glog)" '--merge'
t_eq "two conflicting strategies are refused" 2 "$(rc --merge 156 --squash --rebase)"
mc --merge 156 --squash --squash >/dev/null; t_has "the same strategy twice is accepted" "$(glog)" '--squash'

t_section "an override that cannot be recorded is refused (PR #270)"
rows "$REDROW"
t_eq "--force --rebase is refused" 2 "$(rc --merge 156 --force --rebase)"
t_hasnt "gh is not invoked for a forced rebase" "$(glog)" '--rebase'
mc --merge 156 --force --squash >/dev/null
t_has "a forced squash keeps the override note" "$(glog)" '--body'
t_has "a forced squash uses the squash strategy" "$(glog)" '--squash'
rows "$GREEN"; mc --merge 156 --rebase >/dev/null
t_has "an unforced green rebase goes through" "$(glog)" '--rebase'
t_eq "--subject with no value is a usage error" 2 "$(rc --merge 156 --subject)"
t_eq "--match-head-commit with no value is a usage error" 2 "$(rc --merge 156 --match-head-commit)"
t_eq "an empty --match-head-commit is a usage error, never a dropped pin" 2 "$(rc --merge 156 --match-head-commit '')"
t_eq "a short sha is refused" 2 "$(rc --merge 156 --match-head-commit abc123def)"
t_eq "a non-hex 40 is refused" 2 "$(rc --merge 156 --match-head-commit zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz)"
t_eq "an upper-case sha is refused (gh reports lower case)" 2 "$(rc --merge 156 --match-head-commit 0123456789ABCDEF0123456789ABCDEF01234567)"

t_section "usage"
t_eq "no arguments prints usage" 0 "$(rc)"
t_eq "an unknown flag" 2 "$(rc --nonesuch)"
t_eq "a non-numeric PR" 2 "$(rc not-a-number)"
t_eq "--help ends on the header's last usage line, not mid-sentence (#1705 review)" "harbor#267). The chosen one is printed." "$(mc --help | tail -1 | sed 's/^ *//')"

t_section "HARBOR_SCOPE_REPO is owner/name here, a PATH in renew-check"
mcenv() { _v="$1"; shift; : > "$LOG"; PATH="$STUB:$PATH" HARBOR_SCOPE_REPO="$_v" sh "$MC" "$@" 2>&1; }
OUT="$(mcenv "$HOME/port/harbor" --protection)"
t_has "a path is named as the wrong kind of value" "$OUT" 'not owner/name'
t_hasnt "a path never reads PROTECTION ABSENT" "$OUT" 'PROTECTION ABSENT'
t_eq "it refuses before querying the API" 0 "$(grep -c '^api repos' "$LOG")"
t_eq "a path exits 2" 2 "$(mcenv "$HOME/port/harbor" --protection >/dev/null; echo $?)"
t_has "a slashless value is refused" "$(mcenv harbor --protection)" 'not owner/name'
t_has "a three-segment value is refused" "$(mcenv a/b/c --protection)" 'not owner/name'
t_has "the documented owner/name still works" "$(mcenv VytCepas/harbor --protection)" 'protected'
t_eq "the documented value exits 0" 0 "$(mcenv VytCepas/harbor --protection >/dev/null; echo $?)"
t_section "local gate: the private layer's rows join core's when run from a checkout (harbor#1149)"
# A checkout-shaped tree, the composer beside merge-check, whose core list names harbor only; the layer lists another repo.
CK="$T_TMP/ck"; PV="$T_TMP/pv"; mkdir -p "$CK/bin" "$CK/contracts" "$PV"
cp "$T_ROOT/bin/gate-merge-check.sh" "$T_ROOT/bin/library-log.sh" "$T_ROOT/bin/gate-required-generate.sh" "$CK/bin/"
printf 'acme/harbor\tconventions linter\n' > "$CK/contracts/required-checks.tsv"
mcck() { _r="$1"; shift; : > "$LOG"; PATH="$STUB:$PATH" HARBOR_SCOPE_REPO="$_r" HARBOR_SCOPE_PRIVATE="$PV" sh "$CK/bin/gate-merge-check.sh" "$@" 2>&1; }
rcck() { mcck "$@" >/dev/null; echo $?; }
prot "$P403" 1
rows2 "$GREEN" ""
printf 'acme/other\tconventions linter\nacme/other\tsecurity-floor suite\n' > "$PV/required-checks.tsv"
t_eq "a repo only the layer lists, its checks passing: the local gate passes" 0 "$(rcck acme/other 156)"
t_has "...on the local gate, counting both listed checks" "$(mcck acme/other 156)" '2 of them required'
rows2 "$REDROW" ""
t_eq "...a listed check failing: refused" 1 "$(rcck acme/other 156)"
rows2 "conventions linter${TAB}pass${TAB}55s${TAB}https://x/run/1" ""
t_eq "...a layer row that never reported: refused" 1 "$(rcck acme/other 156)"
rows2 "$GREEN" ""
t_eq "core's own repo is unchanged by the layer" 0 "$(rcck acme/harbor 156)"
rm -f "$PV/required-checks.tsv"
t_eq "no layer: the repo has no row, so no local gate, so refused" 1 "$(rcck acme/other 156)"
t_has "...saying nothing gates it" "$(mcck acme/other 156)" 'nothing gates this merge'
printf 'acme/other conventions linter\n' > "$PV/required-checks.tsv"
t_eq "a layer that does not compose: the repo it names is refused, not waved through" 1 "$(rcck acme/other 156)"
t_has "...and the warning names the layer" "$(mcck acme/other 156)" "required-checks.tsv does not compose"
t_eq "...while core's own repo still passes on core's rows" 0 "$(rcck acme/harbor 156)"
rm -f "$PV/required-checks.tsv"; mkdir -p "$PV/required-checks.tsv"
t_eq "a layer file that exists and is not a file: the repo it would name is refused, not waved through" 1 "$(rcck acme/other 156)"
t_has "...and the warning names the layer" "$(mcck acme/other 156)" "required-checks.tsv does not compose"
rmdir "$PV/required-checks.tsv"

t_section "the amendment gate: a constitutional clause changes only with amendment:approved (harbor#1026)"
rows "$GREEN"; prot "$PROTECTED" 0
amend() { # <fixture> <labels-json> : a PR whose base and head trees are the fixture's
  rm -rf "$TREE"; mkdir -p "$TREE/base" "$TREE/head"
  cp -R "$T_ROOT/fixtures/policy/$1/base/policy" "$TREE/base/"; cp -R "$T_ROOT/fixtures/policy/$1/head/policy" "$TREE/head/"
  printf 'bin/x.sh\npolicy/constitution.md\n' > "$PRFILES"
  printf '{"baseRefOid":"base","headRefOid":"head","labels":%s}' "$2" > "$PRMETA"; }
amend red-amendment '[]'
t_eq "a constitutional edit with no label is refused though every check is green" 1 "$(rc 156)"
t_has "...saying which label is missing" "$(mc 156)" "amendment:approved"
t_eq "--force does not lift it" 1 "$(rc --merge 156 --force)"; t_eq "...and nothing was merged" 0 "$(merges)"
amend red-amendment '[{"name":"bug"}]'; t_eq "other labels do not count" 1 "$(rc 156)"
amend red-amendment '[{"name":"amendment:approved"}]'; t_eq "the label lets a green PR through" 0 "$(rc 156)"
amend pass-amendment-plain '[]'
t_eq "a plain-rule edit needs no label (a guard that blocks ordinary work gets switched off)" 0 "$(rc 156)"
NP="$T_TMP/nopc"; mkdir -p "$NP"; cp "$T_ROOT"/bin/*.sh "$NP/"; rm -f "$NP/policy-check.sh"; amend pass-amendment-plain '[{"name":"amendment:approved"}]'; _o="$(MC="$NP/gate-merge-check.sh"; mc 156)"; t_eq "a missing amendment check refuses, label or not" 1 $?
printf 'exit 1\n' > "$NP/policy-check.sh"; t_has "...and a crash that exits 1 names no clause, so it did not run either" "$(MC="$NP/gate-merge-check.sh"; mc 156)" "did not run"
t_has "...as a check that did not run" "$_o" "did not run"; t_hasnt "...never as an amendment (#1802)" "$_o" "amends a constitutional clause"
amend red-amendment '[]'; rm -rf "$TREE/head"
t_eq "an unreadable head is refused, not waved through" 1 "$(rc 156)"
printf 'bin/x.sh\n' > "$PRFILES"
t_eq "a PR that touches no policy file is not asked" 0 "$(rc 156)"
# A diff over 300 files is refused by GitHub (HTTP 406); the files API still names them (harbor-core#88).
: > "$T_TMP/diff.406"
amend red-amendment '[]'
t_eq "a too-large diff still reaches the amendment gate: no label, refused" 1 "$(rc 156)"
t_has "...for the missing label, not an unreadable list" "$(mc 156)" "amendment:approved label"
amend red-amendment '[{"name":"amendment:approved"}]'
t_eq "...and the label lets it through" 0 "$(rc 156)"
: > "$T_TMP/files.fail"
t_eq "a too-large diff whose file list is unreadable too is refused" 1 "$(rc 156)"
t_has "...as unknown" "$(mc 156)" "could not be read"
rm -f "$T_TMP/files.fail"; seq 1 3000 | sed 's#^#f/#' > "$PRFILES"
t_eq "a list at the files API's 3000 cap may be cut short: refused" 1 "$(rc 156)"
rm -f "$T_TMP/diff.406"
# A first publish: the base has no policy/ (404), so every clause is new and the label is asked; a missing head is still refused.
amend red-amendment '[]'; rm -rf "$TREE/base"
t_eq "a base without the constitution is a first publish: no label, refused" 1 "$(rc 156)"
t_has "...for the missing label" "$(mc 156)" "amendment:approved label"
amend red-amendment '[{"name":"amendment:approved"}]'; rm -rf "$TREE/base"
t_eq "...and the label lets it through" 0 "$(rc 156)"
amend red-amendment '[{"name":"amendment:approved"}]'; rm -rf "$TREE/head"
t_eq "a head without the constitution is unreadable, not empty: refused even with the label" 1 "$(rc 156)"
t_has "...as unknown" "$(mc 156)" "could not be read"
: > "$PRFILES"; rm -f "$PRMETA"

# Proven by hand: the BLOCKED-and-no-approval test replaced by `false` sent 10 of these red; the retry cap cut to 1, 2.
t_section "the review gate: a ruleset review rule GitHub would refuse on is refused first (harbor#1701)"
rows "$GREEN"; prot "$PROTECTED" 0; printf 'bin/x.sh\n' > "$PRFILES"
CODEOWNER='[{"type":"pull_request","parameters":{"required_approving_review_count":0,"require_code_owner_review":true}},{"type":"deletion"}]'
state() { # <mergeStateStatus> <reviews-json> : the PR as gh pr view reports it, head h1
  printf '{"mergeStateStatus":"%s","headRefOid":"h1","reviews":%s}' "$1" "$2" > "$PRMETA"; }
printf '%s' "$CODEOWNER" > "$RULES"
state BLOCKED '[]'
t_eq "green checks, a code-owner rule, BLOCKED and no review: refused (#1698 passed here)" 1 "$(rc 156)"
t_has "...naming the rule" "$(mc 156)" "requires a code-owner review"
t_has "...and the one-time fix, never a per-PR approve command to paste" "$(mc 156)" "add the harbor-claude App as a bypass actor"
t_eq "...no approve command (the line above is the control: the output is captured)" 0 "$(mc 156 | grep -c 'gh pr review')"
t_eq "--force does not lift it" 1 "$(rc --merge 156 --force)"
t_eq "...and nothing was merged" 0 "$(merges)"
state BLOCKED '[{"state":"APPROVED","commit":{"oid":"h1"}}]'
t_eq "an approval on the head lets it through" 0 "$(rc 156)"
state BLOCKED '[{"state":"APPROVED","commit":{"oid":"h0"}}]'
t_eq "an approval of an older head does not count (the rule dismisses stale reviews)" 1 "$(rc 156)"
state BLOCKED '[{"state":"COMMENTED","commit":{"oid":"h1"}}]'
t_eq "a comment is no approval" 1 "$(rc 156)"
state CLEAN '[]'
t_eq "GitHub not blocking (no code-owned file touched) passes: a gate that blocks ordinary work gets switched off" 0 "$(rc 156)"
printf '%s' '[{"type":"pull_request","parameters":{"required_approving_review_count":2,"require_code_owner_review":false}}]' > "$RULES"
state BLOCKED '[]'
t_has "a count rule is named with its count" "$(mc 156)" "requires 2 approving review(s)"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "1 approval of 2 needed, BLOCKED: refused (harbor#1704 F2: only 0 was)" 1 "$(rc 156)"
t_has "...saying how many it has" "$(mc 156)" "has 1 approval(s) on its head"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "one person approving twice is one approver: refused" 1 "$(rc 156)"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"APPROVED","author":{"login":"b"},"commit":{"oid":"h1"}}]'
t_eq "2 of 2: passes" 0 "$(rc 156)"
printf '%s' '[{"type":"pull_request","parameters":{"required_approving_review_count":1,"require_code_owner_review":false}}]' > "$RULES"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"CHANGES_REQUESTED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "an approval its author later replaced with a change request does not count (#1705 review)" 1 "$(rc 156)"
state BLOCKED '[{"state":"CHANGES_REQUESTED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "...the other way round it does" 0 "$(rc 156)"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"COMMENTED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "...and a later comment leaves the approval standing" 0 "$(rc 156)"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}},{"state":"DISMISSED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "...a dismissed one does not" 1 "$(rc 156)"
printf '%s' '[{"type":"pull_request","parameters":{"required_approving_review_count":2,"require_code_owner_review":true}}]' > "$RULES"
state BLOCKED '[]'
t_has "a code-owner rule and a count rule are named together (F12)" "$(mc 156)" "requires 2 approving review(s) and a code-owner review and #156"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
t_eq "...and the count still binds: 1 of 2 refused" 1 "$(rc 156)"
printf '%s' '[{"type":"deletion"},{"type":"non_fast_forward"}]' > "$RULES"
mc 156 >/dev/null
t_eq "no review rule: passes" 0 "$(rc 156)"
t_hasnt "...without reading the PR's state" "$(glog)" "mergeStateStatus"
t_hasnt "...and with no skip note" "$(mc 156)" "review gate skipped"
rm -f "$RULES"
t_eq "an unreadable rules endpoint refuses nothing" 0 "$(rc 156)"
t_has "...but says the gate was skipped (F3: it was silent)" "$(mc 156)" "review gate skipped: VytCepas/harbor's rules on main could not be read"
printf '%s' '{"message":"x"}' > "$RULES"
t_eq "a rules body that is not a list (HTTP 200 from a proxy) refuses nothing" 0 "$(rc 156)"
t_has "...but says the gate was skipped (#1705 review: it was silent)" "$(mc 156)" "rules on main were not a JSON list"
printf 'not json' > "$RULES"
t_has "...not JSON at all: the same" "$(mc 156)" "rules on main were not a JSON list"
rm -f "$RULES"
printf '%s' "$CODEOWNER" > "$RULES"
state BLOCKED '[]'; printf '{"mergeStateStatus":"UNKNOWN","headRefOid":"h1","reviews":[]}' > "$PRMETA.first"
t_eq "a first read of UNKNOWN is read again: BLOCKED, refused" 1 "$(rc 156)"
state UNKNOWN '[]'; mc 156 >/dev/null
t_eq "a state that stays UNKNOWN refuses nothing" 0 "$(rc 156)"
t_has "...but says the gate was skipped (F4: it was silent)" "$(mc 156)" "merge state for #156 was still UNKNOWN after 3 read(s)"
t_eq "...after three reads, not one" 3 "$(grep -c 'mergeStateStatus' "$LOG")"
printf '{"headRefOid":"h1","reviews":[]}' > "$PRMETA"
t_eq "a merge state GitHub does not report refuses nothing" 0 "$(rc 156)"
t_has "...but says the gate was skipped (#1705 review: untested)" "$(mc 156)" "merge state for #156 was still unreadable"
rows "$REDROW"; state BLOCKED '[]'
t_has "a red check and the review rule are both reported" "$(mc 156)" "security-floor suite"
t_has "...the review refusal too" "$(mc 156)" "requires a code-owner review"
rm -f "$RULES" "$PRMETA"; : > "$PRFILES"

t_section "the review gate: a rule the merging identity may bypass is no refusal; it merges with --admin, head pinned"
rows "$GREEN"; prot "$PROTECTED" 0; printf 'bin/x.sh\n' > "$PRFILES"
printf '%s' '[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1,"require_code_owner_review":false}}]' > "$RULES"
H40=1111111111111111111111111111111111111111
state BLOCKED '[]'
printf 'always' > "$T_TMP/ruleset.7"
t_eq "bypass always, BLOCKED, no review: passes" 0 "$(rc 156)"
t_has "...saying the review was bypassed, and by which ruleset" "$(mc 156)" "review rule bypassed"
t_has "...naming the ruleset and mode" "$(mc 156)" "7(always)"
mc --merge 156 --match-head-commit "$H40" >/dev/null
t_eq "--merge with the head pinned merges" 1 "$(merges)"
t_has "...with --admin, as gh needs on BLOCKED" "$(glog)" "--admin"
t_has "...and the pin passed through" "$(glog)" "--match-head-commit $H40"
t_eq "--merge with no pin refuses" 1 "$(rc --merge 156)"
t_eq "...and merges nothing" 0 "$(merges)"
state CLEAN '[]'; mc --merge 156 --match-head-commit "$H40" >/dev/null
t_hasnt "not BLOCKED: no --admin, even when bypass is allowed" "$(glog)" "--admin"
state BLOCKED '[]'
printf 'pull_requests_only' > "$T_TMP/ruleset.7"
t_eq "bypass pull_requests_only (a PR merge): passes" 0 "$(rc 156)"
printf 'never' > "$T_TMP/ruleset.7"
t_eq "bypass never: refused" 1 "$(rc 156)"
t_has "...naming the ruleset it cannot bypass" "$(mc 156)" "cannot bypass ruleset 7 'main-rules' (bypass: never)"
mc --merge 156 --match-head-commit "$H40" >/dev/null
t_eq "...and nothing merged" 0 "$(merges)"
rm -f "$T_TMP/ruleset.7"
t_eq "a ruleset that cannot be read: refused (unread is not a bypass)" 1 "$(rc 156)"
printf 'always' > "$T_TMP/ruleset.7"; printf 'never' > "$T_TMP/ruleset.8"
printf '%s' '[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1}},{"type":"pull_request","ruleset_id":8,"parameters":{"require_code_owner_review":true}}]' > "$RULES"
t_eq "two rulesets, one bypassable and one not: refused" 1 "$(rc 156)"
printf '%s' '[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1}},{"type":"pull_request","ruleset_id":8,"parameters":{"required_approving_review_count":0,"require_code_owner_review":false}}]' > "$RULES"
t_eq "a ruleset that asks no review is not consulted: passes" 0 "$(rc 156)"
printf '%s' '[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1}},{"type":"pull_request","parameters":{"required_approving_review_count":1}}]' > "$RULES"
t_eq "a review rule with no ruleset id is unread, not bypassed, beside a bypassable one: refused" 1 "$(rc 156)"
printf '%s' '[{"type":"pull_request","parameters":{"required_approving_review_count":1}}]' > "$RULES"
t_eq "...and alone: refused" 1 "$(rc 156)"
printf '%s' '[{"type":"pull_request","ruleset_id":7,"parameters":{"required_approving_review_count":1}}]' > "$RULES"
state BLOCKED '[{"state":"APPROVED","author":{"login":"a"},"commit":{"oid":"h1"}}]'
mc --merge 156 --match-head-commit "$H40" >/dev/null
t_eq "approvals met but BLOCKED by something else: still merges attempted" 1 "$(merges)"
t_hasnt "...and without --admin: the review is not what blocks" "$(glog)" "--admin"
rm -f "$RULES" "$PRMETA" "$T_TMP/ruleset.7" "$T_TMP/ruleset.8"; : > "$PRFILES"

t_section "through the PATH link, a PR number is never looked up in Harbor because the cwd has no GitHub repo"
FR="$T_TMP/plain"; mkdir -p "$FR" "$T_TMP/nogh"; ln -s "$MC" "$FR/gate-merge-check"
printf '#!/bin/sh\nprintf "%%s|%%s\\n" "$PWD" "$*" >> "%s"\ncase "$1 $2" in "repo view") [ "$PWD" = "%s" ] && exit 1; echo VytCepas/harbor ;; esac\n' "$LOG" "$(cd "$FR" && pwd -P)" > "$T_TMP/nogh/gh"; chmod +x "$T_TMP/nogh/gh"
lk() { : > "$LOG"; (unset HARBOR_SCOPE_REPO; cd "$(cd "$FR" && pwd -P)" && PATH="$T_TMP/nogh:$PATH" sh "$@" 156 >/dev/null 2>&1); }
lk "$MC" || :; t_has "(control) run by its path, it does fall back to its own checkout" "$(glog)" "pr checks 156 --repo VytCepas/harbor"
lk ./gate-merge-check || :
t_eq "through the link, no read names Harbor" 0 "$(grep -c 'VytCepas/harbor' "$LOG")"

t_done
