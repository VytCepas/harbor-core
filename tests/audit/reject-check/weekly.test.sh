#!/usr/bin/env sh
# bin/audit-reject-check.sh (the weekly reject check): the log parser, the delta against the last run, the refusals and the
# install step, on fixtures with example hosts. No live walk: `bun`, `just` and `cu` are stubs on PATH that answer from files.
. "$(dirname "$0")/../../lib/core.sh"; t_init
S="$T_ROOT/bin/audit-reject-check.sh"
TAB="$(printf '\t')"
W="$T_TMP/walk"; mkdir -p "$W"

# ── fixtures: one site's walk logs ────────────────────────────────────────────────────────────────────────────────────────────
JOURNEY='{}'
site() { # <host> <state> — writes <host>.accept.json and <host>.reject.log as walktool prints them
  printf '%s' "$JOURNEY" > "$W/$1.accept.json"; printf 'journey written\nexit 0\n' > "$W/$1.accept.log"
  case "$2" in
    pass) printf 'leak check: nothing reached a vendor\nREJECT PASS: after "#reject" no third party beyond cookieless Google pings\nexit 0\n' ;;
    fail) printf 'REJECT FAIL: 4 after "#reject":\n  third party after reject: GET px.tracker.test/tag/abc (keys: ref)\n  third party after reject: POST px.tracker.test/collect\n  third party after reject: GET ads.example.test/p.js\n  vendor cookie after reject: _fbp on .shop.test\nexit 1\n' ;;
    norej) printf 'banner controls seen (2):\n  main: button "Konfigūruoti"\nREJECT: no banner answered with reject: nothing to judge\nexit 2\n' ;;
    err) printf 'error: page.goto: net::ERR_CONNECTION_RESET at https://down.test/\nBun v1.4\nexit 1\n' ;;
  esac > "$W/$1.reject.log"
}
site pass.test pass; site fail.test fail; site norej.test norej; site err.test err
site short.test pass; rm -f "$W/short.test.reject.log"
site nojourney.test pass; rm -f "$W/nojourney.test.accept.json"; printf 'error: navigation timed out\nexit 1\n' > "$W/nojourney.test.accept.log"
P4="https://x.test/a https://x.test/b https://x.test/c https://x.test/d"
{ printf 'brand\thost\turls\n'
  for h in pass fail norej err nojourney; do printf 'b\t%s.test\thttps://%s.test/ https://%s.test/a https://%s.test/b https://%s.test/c\n' $h $h $h $h $h; done
  printf 'b\tshort.test\thttps://short.test/ https://short.test/a  # only 1 inner links\n'; } > "$W/sites.tsv"

t_section "the parser reads each site's verdict from the walk tool's own log lines"
got="$(sh "$S" --parse "$W")"
row() { printf '%s\n' "$got" | awk -F'\t' -v h="$1" '$1 == h { print $2 "|" $3 }'; }
t_eq "a PASS" "PASS|" "$(row pass.test)"
t_eq "a FAIL names its tracking hosts and vendor cookies, once each, sorted, with no path" "FAIL|ads.example.test cookie:_fbp px.tracker.test" "$(row fail.test)"
t_eq "no reject control is NOREJECT" "NOREJECT|" "$(row norej.test)"
t_eq "an error with no verdict is NOLOOK and says what" "NOLOOK|page.goto: net::ERR_CONNECTION_RESET at https://down.test/" "$(row err.test)"
t_eq "an accept walk with no journey is NOLOOK" "NOLOOK|navigation timed out" "$(row nojourney.test)"
t_eq "fewer than four pages is NOTRUN" "NOTRUN|fewer than 4 pages" "$(row short.test)"
t_eq "the header row of the site list is not a site" "" "$(row host)"
t_eq "...so there is one row per site, six" 6 "$(printf '%s\n' "$got" | grep -c .)"
t_eq "the site list can be named as a second argument" "$got" "$(sh "$S" --parse "$W" "$W/sites.tsv")"
mkdir -p "$T_TMP/nolist"; out="$(sh "$S" --parse "$T_TMP/nolist" 2>&1)"; rc=$?
t_eq "--parse with no site list refuses (exit 2), never an empty verdict" 2 "$rc"
t_has "...and names the list it looked for" "$out" "no site list at $T_TMP/nolist/sites.tsv"
# a parser that read the older log shape (no 'third party after reject:' prefix) would see an empty FAIL
printf 'REJECT FAIL: 1 after "#r":\n  GET px.tracker.test/x\n' > "$W/err.test.reject.log"
t_eq "a FAIL whose lines it cannot read is still a FAIL, never a PASS" "FAIL|" "$(sh "$S" --parse "$W" | awk -F'\t' '$1 == "err.test" { print $2 "|" $3 }')"
site err.test err

t_section "the delta against the last run: new, worse, cleared, standing with ages, unread"
printf 'brand\thost\turls\n' > /dev/null
walk() { for kv in "$@"; do printf '%s\t%s\t%s\n' "${kv%%=*}" "$(printf '%s' "${kv#*=}" | cut -d: -f1)" "$(printf '%s' "${kv#*=}" | cut -s -d: -f2-)"; done; }
prior="$T_TMP/prior.tsv"
{ printf 'old.test\tFAIL\t2026-11-16\tpx.a.test\t0\n'
  printf 'grow.test\tFAIL\t2026-11-30\tpx.a.test\t0\n'
  printf 'fixed.test\tFAIL\t2026-11-23\tpx.a.test\t0\n'
  printf 'dark.test\tFAIL\t2026-11-23\tpx.a.test\t0\n'
  printf 'was.test\tPASS\t2026-11-16\t\t0\n'
  printf 'norej.test\tNOREJECT\t2026-11-30\t\t0\n'; } > "$prior"
walk 'old.test=FAIL:px.a.test' 'grow.test=FAIL:px.a.test px.b.test' 'fixed.test=PASS' 'dark.test=NOLOOK:net down' \
  'was.test=FAIL:px.c.test' 'brandnew.test=FAIL:px.d.test' 'norej.test=NOREJECT' 'quiet.test=PASS' 'broken.test=NOLOOK:never failed' > "$T_TMP/walk.tsv"
d="$(JUDGE_STATE_OUT="$T_TMP/state.tsv" sh "$S" --judge "$prior" "$T_TMP/walk.tsv" 2026-12-07)"
kind() { printf '%s\n' "$d" | awk -F'\t' -v k="$1" '$1 == k { print $2 }' | sort | tr '\n' ' '; }
t_eq "new: a site that did not fail before" "brandnew.test was.test " "$(kind NEW)"
t_eq "worse: still failing with a host it did not have" "grow.test " "$(kind WORSE)"
t_eq "cleared: failed, passes now" "fixed.test " "$(kind CLEARED)"
t_eq "standing: failing as before" "norej.test old.test " "$(kind STANDING)"
t_eq "unread: not looked at, the earlier failure kept" "dark.test " "$(kind UNREAD)"
t_eq "not judged: never failed and could not be looked at" "broken.test " "$(kind NOTJUDGED)"
t_eq "the age of a standing failure is days since it was first seen" "21" "$(printf '%s\n' "$d" | awk -F'\t' '$1 == "STANDING" && $2 == "old.test" { print $4 }')"
t_eq "the age of the worse site counts from its first failure" "7" "$(printf '%s\n' "$d" | awk -F'\t' '$1 == "WORSE" { print $4 }')"
t_eq "the state keeps the first-seen date of a standing failure" "FAIL	2026-11-16" "$(awk -F'\t' '$1 == "old.test" { print $2 "\t" $3 }' "$T_TMP/state.tsv")"
t_eq "an unread site is carried as its earlier failure, flagged" "FAIL	2026-11-23	px.a.test	1" "$(awk -F'\t' '$1 == "dark.test" { print $2 "\t" $3 "\t" $4 "\t" $5 }' "$T_TMP/state.tsv")"
t_eq "a cleared site starts a new clean period today" "PASS	2026-12-07" "$(awk -F'\t' '$1 == "fixed.test" { print $2 "\t" $3 }' "$T_TMP/state.tsv")"
t_eq "the counts are what was seen this week: the unread site is nolook, not fail" "pass=2 fail=4 norejectcontrol=1 nolook=2 notrun=0" \
  "$(printf '%s\n' "$d" | awk -F'\t' '$1 == "COUNTS" { print $3 }')"
{ printf 'turn.test\tNOREJECT\t2026-11-16\t\t0\n'; printf 'flip.test\tFAIL\t2026-11-16\tpx.a.test\t0\n'; } > "$T_TMP/prior-t.tsv"
walk 'turn.test=FAIL:px.e.test' 'flip.test=NOREJECT' > "$T_TMP/walk-t.tsv"
dt="$(JUDGE_STATE_OUT="$T_TMP/state-t.tsv" sh "$S" --judge "$T_TMP/prior-t.tsv" "$T_TMP/walk-t.tsv" 2026-12-07)"
t_eq "no reject control, then failing: a new failure, age 0" "NEW	turn.test	tracking after reject: px.e.test, changed from no reject control found	0" \
  "$(printf '%s\n' "$dt" | awk -F'\t' '$2 == "turn.test"')"
t_eq "...whose failing age starts today, not at its no-reject date" "FAIL	2026-12-07" "$(awk -F'\t' '$1 == "turn.test" { print $2 "\t" $3 }' "$T_TMP/state-t.tsv")"
t_eq "failing, then no reject control: reported as a change, not standing" "NEW	flip.test	no reject control found, changed from failing its reject (px.a.test)	0" \
  "$(printf '%s\n' "$dt" | awk -F'\t' '$2 == "flip.test"')"
t_eq "...and its state starts again today" "NOREJECT	2026-12-07" "$(awk -F'\t' '$1 == "flip.test" { print $2 "\t" $3 }' "$T_TMP/state-t.tsv")"
walk 'turn.test=FAIL:px.e.test' > "$T_TMP/walk-t2.tsv"
t_eq "a week later the turned site stands 7 days, counted from its first FAIL" "STANDING	turn.test	tracking after reject: px.e.test	7" \
  "$(JUDGE_STATE_OUT=/dev/null sh "$S" --judge "$T_TMP/state-t.tsv" "$T_TMP/walk-t2.tsv" 2026-12-14 | grep '^STANDING')"
# the next week the unread site is read and still fails: standing since the first sighting, not new
walk 'dark.test=FAIL:px.a.test' > "$T_TMP/walk2.tsv"
d2="$(JUDGE_STATE_OUT="$T_TMP/state2.tsv" sh "$S" --judge "$T_TMP/state.tsv" "$T_TMP/walk2.tsv" 2026-12-14)"
t_eq "a site read again after an unread week is standing, with its old age" "STANDING	dark.test	tracking after reject: px.a.test	21" "$(printf '%s\n' "$d2" | grep '^STANDING')"
d3="$(JUDGE_STATE_OUT=/dev/null sh "$S" --judge /nonexistent "$T_TMP/walk2.tsv" 2026-12-14)"
t_has "with no earlier run every failure is new" "$d3" "NEW${TAB}dark.test"

t_section "the fence: only a main checkout with the fence PR's fix and no edits is walked"
mkts() { # <dir>
  rm -rf "$1"; mkdir -p "$1/bin/journey" "$1/test" "$1/extension"
  printf 'export function isMeasurementShape() {}\n' > "$1/bin/fence.mjs"
  printf 'export function judgeReject() {}\n' > "$1/bin/journey/consent.mjs"
  printf '#!/bin/sh\necho /fake/chrome\n' > "$1/bin/cft.sh"; : > "$1/test/live.mjs"; : > "$1/justfile"; : > "$1/package.json"; : > "$1/bun.lock"
  git -C "$1" init -q -b main && git -C "$1" add . && git -C "$1" -c user.name=t -c user.email=t@t commit -qm x
}
TS="$T_TMP/walktool"; mkts "$TS"
t_exit "a clean main checkout with the fix is walkable" 0 sh "$S" --fence "$TS"
printf 'export function other() {}\n' > "$TS/bin/fence.mjs"; git -C "$TS" -c user.name=t -c user.email=t@t commit -qam nofix
out="$(sh "$S" --fence "$TS")"; rc=$?
t_eq "a checkout without the fence fix is refused (exit 2)" 2 "$rc"
t_has "...and the refusal names the missing function" "$out" "isMeasurementShape"
t_red check.audit.reject-check-weekly
mkts "$TS"; git -C "$TS" checkout -q -b topic
t_has "a checkout on another branch is refused" "$(sh "$S" --fence "$TS")" "not main"
mkts "$TS"; printf 'edited\n' > "$TS/bin/cft.sh"
t_has "an uncommitted edit to walked code is refused" "$(sh "$S" --fence "$TS")" "uncommitted edits"
mkts "$TS"; printf 'note\n' > "$TS/untracked.txt"
t_exit "an untracked file outside the walked code does not refuse" 0 sh "$S" --fence "$TS"
mkts "$TS"; printf 'import "x"\n' > "$TS/bin/extra.mjs"
out="$(sh "$S" --fence "$TS")"; rc=$?
t_eq "an untracked file inside the walked code is refused (exit 2): it would run too" 2 "$rc"
t_has "...naming it" "$out" "bin/extra.mjs"
mkts "$TS"; printf 'garbage' > "$TS/.git/index"
out="$(sh "$S" --fence "$TS")"; rc=$?
t_eq "git failing on the checkout (a corrupt index) is refused (exit 2), never read as clean" 2 "$rc"
t_has "...and says git failed" "$out" "git status failed"
mkts "$TS"; printf '// export function judgeReject() {}\nconst s = "export function judgeReject";\n' > "$TS/bin/journey/consent.mjs"
git -C "$TS" -c user.name=t -c user.email=t@t commit -qam commented
out="$(sh "$S" --fence "$TS")"; rc=$?
t_eq "a commented-out or quoted copy of the fence fix is refused (exit 2)" 2 "$rc"
t_has "...naming the declaration it needs" "$out" "judgeReject"
t_has "a directory that is not a checkout is refused" "$(sh "$S" --fence "$T_TMP/nowhere")" "not a git checkout"

t_section "install seeds the per-box config and refuses a list that would walk fonts and icons"
CFG="$T_TMP/cfgdir"; mkdir -p "$CFG"
{ printf 'brand\thost\turls\n'; printf 'b\tgood.test\thttps://good.test/ https://good.test/a https://good.test/b https://good.test/c\n'
  printf 'b\tshort.test\thttps://short.test/  # only 0 inner links\n'; } > "$T_TMP/seed.tsv"
out="$(sh "$S" --install --config-dir "$CFG" --seed "$T_TMP/seed.tsv" --ticket abc123 --walk-tool /x/walktool 2>&1)"; rc=$?
t_eq "a good seed installs" 0 "$rc"
t_has "it counts the sites and those with no reject walk" "$out" "2 sites (1 with fewer than 4 pages"
t_eq "the site list is written with its header" "brand	host	urls" "$(head -1 "$CFG/reject-check.d/sites.tsv")"
t_eq "the settings hold the ticket and the checkout" "walk_tool_dir	/x/walktool
ticket	abc123" "$(cat "$CFG/reject-check.d/settings.tsv")"
t_exit "a second install does not overwrite the list" 2 sh "$S" --install --config-dir "$CFG" --seed "$T_TMP/seed.tsv" --walk-tool /x/walktool
t_exit "--force does" 0 sh "$S" --install --config-dir "$CFG" --seed "$T_TMP/seed.tsv" --walk-tool /x/walktool --force
t_exit "an install without the walktool checkout is refused" 2 sh "$S" --install --config-dir "$CFG" --seed "$T_TMP/seed.tsv" --force
printf 'b\tbad.test\thttps://bad.test/ https://bad.test/manifest.json https://bad.test/a https://bad.test/b\n' >> "$T_TMP/seed.tsv"
mkdir -p "$T_TMP/cfg2"; out="$(sh "$S" --install --config-dir "$T_TMP/cfg2" --seed "$T_TMP/seed.tsv" --walk-tool /x/walktool 2>&1)"; rc=$?
t_eq "a manifest in the list is refused (the defect that failed 20 sites)" 2 "$rc"
t_has "...naming the row and the file" "$out" "manifest.json is a file, not a page"
t_eq "...and nothing was written" "no" "$([ -e "$T_TMP/cfg2/reject-check.d/sites.tsv" ] && echo yes || echo no)"
for f in site.webmanifest robots.txt app.js.map intro.mp4; do
  { printf 'brand\thost\turls\n'; printf 'b\tbad.test\thttps://bad.test/ https://bad.test/%s https://bad.test/a https://bad.test/b\n' "$f"; } > "$T_TMP/seed-f.tsv"
  out="$(sh "$S" --install --config-dir "$T_TMP/cfg2" --seed "$T_TMP/seed-f.tsv" --walk-tool /x/walktool 2>&1)"; rc=$?
  t_eq "a $f in the list is refused (exit 2)" 2 "$rc"
  t_has "...as a file, not a page" "$out" "$f is a file, not a page"
done
{ printf 'brand\thost\turls\n'; printf '\tnobrand.test\thttps://nobrand.test/ https://nobrand.test/a https://nobrand.test/b https://nobrand.test/c\n'; } > "$T_TMP/seed-b.tsv"
out="$(sh "$S" --install --config-dir "$T_TMP/cfg2" --seed "$T_TMP/seed-b.tsv" --walk-tool /x/walktool 2>&1)"; rc=$?
t_eq "a row with an empty brand is refused (exit 2): a tab-split read would shift its host" 2 "$rc"
t_has "...saying so" "$out" "row 2: no brand"
t_eq "...and nothing was written" "no" "$([ -e "$T_TMP/cfg2/reject-check.d/sites.tsv" ] && echo yes || echo no)"

t_section "the weekly run, end to end on stubs: refusals first, then the walk, the report and one comment"
RUN="$T_TMP/run"; rm -rf "$RUN"; mkdir -p "$RUN/cfg/reject-check.d" "$RUN/out" "$RUN/fix"
cp "$W/sites.tsv" "$RUN/cfg/reject-check.d/sites.tsv"
mkts "$RUN/ts"
printf 'walk_tool_dir\t%s\nticket\tTASK1\nout_root\t%s\nwalk_timeout\t60\ncontrol_timeout\t60\n' "$RUN/ts" "$RUN/out" > "$RUN/cfg/reject-check.d/settings.tsv"
# stubs: just control exits per control.rc; bun copies the site's fixture logs; cu records its argument and stdin
printf '#!/bin/sh\necho "just $*" >> "%s/calls"; exit "$(cat "%s/control.rc")"\n' "$RUN" "$RUN" > "$T_BIN/just"
cat > "$T_BIN/bun" <<EOF
#!/bin/sh
# bun test/live.mjs CFT url... [--reject] --journey=FILE
echo "bun \$* headless=\$HEADLESS" >> "$RUN/calls"
host="\$(printf '%s' "\$3" | sed 's|https://||; s|/.*||')"; mode=accept; j=""
for a in "\$@"; do case "\$a" in --reject) mode=reject ;; --journey=*) j="\${a#--journey=}" ;; esac; done
[ -f "$RUN/hang" ] && { echo \$\$ > "$RUN/hang.pid"; sleep 3071 & echo \$! > "$RUN/hang.child"; wait; }
[ "\$mode" = accept ] && [ "\$host" = nojourney.test ] && { echo "error: navigation timed out"; exit 1; }
[ -n "\$j" ] && echo '{}' > "\$j"
cat "$W/\$host.\$mode.log" 2>/dev/null | sed '/^exit /d'
exit 0
EOF
cat > "$T_BIN/cu" <<EOF
#!/bin/sh
echo "cu \$*" >> "$RUN/calls"; cat > "$RUN/comment"
EOF
chmod +x "$T_BIN/just" "$T_BIN/bun" "$T_BIN/cu"
echo 0 > "$RUN/control.rc"
sh "$S" --config-dir "$RUN/cfg" > "$RUN/stdout" 2>&1; rc=$?
t_eq "the first run has new failures, so it exits 1" 1 "$rc"
D="$(ls -d "$RUN"/out/*-reject-check | head -1)"
t_eq "the control ran before any walk" "just control" "$(head -1 "$RUN/calls")"
t_eq "a site with 4 pages is walked accept then reject" 2 "$(grep -c 'bun .*fail.test' "$RUN/calls")"
t_eq "a site with 2 pages is walked accept only" 1 "$(grep -c 'bun .*short.test' "$RUN/calls")"
t_eq "a site whose accept walk wrote no journey gets no reject walk" 1 "$(grep -c 'bun .*nojourney.test' "$RUN/calls")"
t_has "the walk is fenced headless by walktool itself: the browser comes from cft.sh" "$(cat "$RUN/calls")" "/fake/chrome"
t_eq "every walk is headless" 0 "$(grep '^bun' "$RUN/calls" | grep -vc 'headless=1')"
t_has "the reject walk is asked with --reject" "$(cat "$RUN/calls")" "--reject --journey="
t_has "the report names the new failure" "$(cat "$D/report.md")" "fail.test: tracking after reject: ads.example.test cookie:_fbp px.tracker.test"
t_has "the state is kept for the next run" "$(cat "$D/state.tsv")" "fail.test${TAB}FAIL"
t_eq "one comment was posted, on the settings' ticket, quietly" "cu say -q TASK1 -" "$(grep '^cu ' "$RUN/calls")"
t_has "the comment names the delta and the report" "$(cat "$RUN/comment")" "reject-check-weekly "
t_has "...with the new sites" "$(cat "$RUN/comment")" "2 new (fail.test, norej.test)"
t_has "the comment carries the check's registered id" "$(cat "$RUN/comment")" "[check:audit.reject-check-weekly]"
t_eq "...and so does the report's heading" "# [check:audit.reject-check-weekly] reject-check-weekly" "$(head -1 "$D/report.md" | cut -d' ' -f1-3)"
t_has "each new failure is a FAIL line naming the site, for the receipt" "$(cat "$RUN/stdout")" "FAIL: [check:audit.reject-check-weekly] fail.test: tracking after reject:"
t_eq "--parse on what a run leaves reads the same verdicts the run did" "$(cat "$D/walk.tsv")" "$(sh "$S" --parse "$D")"
# a second run the same day: same sites, nothing new
rm -f "$RUN/calls" "$RUN/comment"
sh "$S" --config-dir "$RUN/cfg" > "$RUN/stdout2" 2>&1; rc=$?
t_eq "a run with only standing failures exits 0" 0 "$rc"
t_has "the second comment says nothing is new and two stand" "$(cat "$RUN/comment")" "0 new, 0 worse, 0 cleared, 2 standing"
t_eq "the second run kept its own folder" 2 "$(ls -d "$RUN"/out/*-reject-check* | wc -l | tr -d ' ')"

t_section "a comment that cannot be posted is a warning in the report, never a changed exit"
cp "$RUN/cfg/reject-check.d/settings.tsv" "$T_TMP/settings.main"
NOCU="$T_TMP/nocu"; mkdir -p "$NOCU"   # this system's tools without its cu (macOS ships an unrelated /usr/bin/cu)
for f in /usr/bin/* /bin/*; do case "${f##*/}" in cu) ;; *) [ -e "$NOCU/${f##*/}" ] || [ -L "$NOCU/${f##*/}" ] || ln -s "$f" "$NOCU/${f##*/}" ;; esac; done
for c in noticket nocu cufails; do
  sed "s|^out_root.*|out_root\t$RUN/out-$c|" "$T_TMP/settings.main" > "$RUN/cfg/reject-check.d/settings.tsv"; mkdir -p "$RUN/out-$c"
  case "$c" in
    noticket) grep -v '^ticket' "$RUN/cfg/reject-check.d/settings.tsv" > "$T_TMP/s.tmp" && cp "$T_TMP/s.tmp" "$RUN/cfg/reject-check.d/settings.tsv"
              sh "$S" --config-dir "$RUN/cfg" > "$RUN/stdout-$c" 2>&1; rc=$? ;;
    nocu)     mv "$T_BIN/cu" "$T_TMP/cu.keep"; PATH="$T_BIN:$NOCU" sh "$S" --config-dir "$RUN/cfg" > "$RUN/stdout-$c" 2>&1; rc=$?; mv "$T_TMP/cu.keep" "$T_BIN/cu" ;;
    cufails)  cp "$T_BIN/cu" "$T_TMP/cu.keep"; printf '#!/bin/sh\necho "cu: 401 unauthorised" >&2; exit 1\n' > "$T_BIN/cu"
              sh "$S" --config-dir "$RUN/cfg" > "$RUN/stdout-$c" 2>&1; rc=$?; cp "$T_TMP/cu.keep" "$T_BIN/cu" ;;
  esac
  R="$(cat "$RUN"/out-$c/*-reject-check/report.md 2>/dev/null)"
  t_eq "$c: the exit is the delta's, as with a posted comment (1, the sites are new)" 1 "$rc"
  t_has "$c: the report says the comment was not posted" "$R" "Comment not posted:"
  t_has "$c: ...and the run warns" "$(cat "$RUN/stdout-$c")" "no comment posted"
done
t_has "noticket: the report names the missing ticket" "$(cat "$RUN"/out-noticket/*-reject-check/report.md)" "no ticket in settings.tsv"
t_has "nocu: the report names the missing cu" "$(cat "$RUN"/out-nocu/*-reject-check/report.md)" "cu is not on PATH"
t_has "cufails: the report points at cu's own output" "$(cat "$RUN"/out-cufails/*-reject-check/report.md)" "see comment.out"
t_has "cufails: ...which holds cu's error" "$(cat "$RUN"/out-cufails/*-reject-check/comment.out)" "401 unauthorised"
cp "$T_TMP/settings.main" "$RUN/cfg/reject-check.d/settings.tsv"

t_section "refusals: no walk, exit 2, and the reason"
rm -f "$RUN/calls"; echo 1 > "$RUN/control.rc"
out="$(sh "$S" --config-dir "$RUN/cfg" 2>&1)"; rc=$?
t_eq "a failing control refuses the run (exit 2)" 2 "$rc"
t_has "...and says so" "$out" "just control failed"
t_eq "...and no site was walked" 0 "$(grep -c '^bun' "$RUN/calls")"
t_red check.audit.reject-check-weekly
echo 0 > "$RUN/control.rc"; rm -f "$RUN/calls"
printf 'export function other() {}\n' > "$RUN/ts/bin/fence.mjs"; git -C "$RUN/ts" -c user.name=t -c user.email=t@t commit -qam nofix
out="$(sh "$S" --config-dir "$RUN/cfg" 2>&1)"; rc=$?
t_eq "a fence without the fence PR's fix refuses the run (exit 2)" 2 "$rc"
t_has "...naming it" "$out" "lacks the fence fix"
t_eq "...before the control or any walk" no "$([ -s "$RUN/calls" ] && echo yes || echo no)"
mkts "$RUN/ts"
cp "$RUN/cfg/reject-check.d/settings.tsv" "$T_TMP/settings.keep"; grep -v '^walk_tool_dir' "$T_TMP/settings.keep" > "$RUN/cfg/reject-check.d/settings.tsv"
t_has "no walk_tool_dir in the settings refuses" "$(sh "$S" --config-dir "$RUN/cfg" 2>&1)" "no walk_tool_dir"
cp "$T_TMP/settings.keep" "$RUN/cfg/reject-check.d/settings.tsv"
rm "$RUN/cfg/reject-check.d/sites.tsv"
t_has "no site list refuses and names the install step" "$(sh "$S" --config-dir "$RUN/cfg" 2>&1)" "--install"
t_exit "no site list exits 2" 2 sh "$S" --config-dir "$RUN/cfg"

t_section "a hung walk is killed at its limit, with its children, and the run goes on"
cp "$W/sites.tsv" "$RUN/cfg/reject-check.d/sites.tsv"; head -2 "$W/sites.tsv" > "$RUN/cfg/reject-check.d/sites.tsv"
sed -i.bak 's/walk_timeout.*/walk_timeout\t1/' "$RUN/cfg/reject-check.d/settings.tsv" 2>/dev/null; rm -f "$RUN/cfg/reject-check.d/settings.tsv.bak"
touch "$RUN/hang"; rm -f "$RUN/calls"
start="$(date +%s)"; out="$(sh "$S" --config-dir "$RUN/cfg" 2>&1)"; rc=$?; took=$(( $(date +%s) - start ))
t_eq "the hung walk did not hold the run for its sleep (under 30 s)" yes "$([ "$took" -lt 30 ] && echo yes || echo no)"
t_eq "nothing was judged, so the run says so (exit 2)" 2 "$rc"
alive=0; for f in hang.pid hang.child; do kill -0 "$(cat "$RUN/$f" 2>/dev/null || echo 99999999)" 2>/dev/null && alive=$((alive + 1)); done
t_eq "the hung walk and its child are both gone" 0 "$alive"
t_eq "...and both were started" yes "$([ -s "$RUN/hang.pid" ] && [ -s "$RUN/hang.child" ] && echo yes || echo no)"
rm -f "$RUN/hang"

t_section "the launchd job finds the ticket tool's cu, not the system's"
PL="$T_ROOT/launchd/com.harbor.audit.reject-check-weekly.plist"
pth="$(sed -n 's|.*<key>PATH</key><string>\([^<]*\)</string>.*|\1|p' "$PL")"
pos() { printf '%s\n' "$pth" | tr ':' '\n' | grep -nxF "$1" | head -1 | cut -d: -f1; }
t_eq "the plist's PATH names the local bin from the roots table" yes "$([ -n "$(pos @HARBOR_SCOPE_LOCAL_BIN@)" ] && echo yes || echo no)"
t_eq "...ahead of /usr/bin, where macOS ships an unrelated cu" yes \
  "$([ -n "$(pos @HARBOR_SCOPE_LOCAL_BIN@)" ] && [ -n "$(pos /usr/bin)" ] && [ "$(pos @HARBOR_SCOPE_LOCAL_BIN@)" -lt "$(pos /usr/bin)" ] && echo yes || echo no)"
t_has "the deploy installs it: it carries the marker deploy-launchd-sync.sh reads" "$(cat "$PL")" "harbor:deploy-installs"

t_done
