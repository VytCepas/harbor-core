#!/usr/bin/env sh
# harbor ui's unit tests and gates (harbor#737): tools/ui under yard's TypeScript profile. tsc, svelte-check and eslint pass, `bun test`
# passes over its per-file coverage floor (bunfig.toml), and every unit test goes red when the code it guards is broken: each mutant
# below is applied to a copy of tools/ui and the test that names it must then fail. Skips where bun or tools/ui/node_modules is absent;
# HARBOR_TEST_REQUIRE_BUN=1 (CI) makes either a failure.
REAL_HOME="$HOME"; UI_BUN="${HARBOR_STATUS_CONSOLE_BUN:-}"; REQ_BUN="${HARBOR_TEST_REQUIRE_BUN:-0}"  # before t_init clears them
. "$(dirname "$0")/../../lib/core.sh"; t_init
[ -n "$UI_BUN" ] || UI_BUN="$(command -v bun 2>/dev/null || true)"
[ -n "$UI_BUN" ] || { [ ! -x "$REAL_HOME/.bun/bin/bun" ] || UI_BUN="$REAL_HOME/.bun/bin/bun"; }
UI="$T_ROOT/tools/ui"
if [ -z "$UI_BUN" ] || [ ! -d "$UI/node_modules/svelte" ]; then
  echo "  SKIP the ui unit tests: no bun, or no tools/ui/node_modules (cd tools/ui && bun install --frozen-lockfile)"
  t_section "bun or the ui packages are absent: only an image that does not promise them may skip"
  t_eq "HARBOR_TEST_REQUIRE_BUN is off where they are absent" 0 "$REQ_BUN"
  t_done
fi
BUNDIR="$(dirname "$UI_BUN")"
ui_run() { (cd "$1" && shift && PATH="$BUNDIR:$PATH" "$@") > "$T_TMP/run.out" 2>&1; echo $?; }  # <dir> <cmd…> → exit code; output in run.out

t_section "the gates: yard's TypeScript profile over tools/ui"
t_eq "tsc --noEmit (strict, noUncheckedIndexedAccess, exactOptionalPropertyTypes) is clean" 0 "$(ui_run "$UI" "$UI_BUN" x tsc -p .)"
t_eq "svelte-check is clean" 0 "$(ui_run "$UI" "$UI_BUN" x svelte-check --tsconfig ./tsconfig.json --threshold error)"
t_eq "eslint (strictTypeChecked, security at error, svelte/no-at-html-tags) has no error" 0 "$(ui_run "$UI" "$UI_BUN" x eslint . --quiet)"
t_eq "bun test passes, every file over bunfig's coverage floor" 0 "$(ui_run "$UI" "$UI_BUN" test)"
t_has "...and the coverage table was printed, so the floor was applied" "$(cat "$T_TMP/run.out")" "All files"

t_section "each gate goes red on what it exists to refuse"
ui_copy() { _c="$T_TMP/gate-$1"; rm -rf "$_c"; mkdir -p "$_c"; find "$UI" -maxdepth 1 -type f -exec cp {} "$_c/" \;; ln -s "$UI/node_modules" "$_c/node_modules"; }
red() { [ "$1" -ne 0 ] && echo red || echo green; }
ui_copy tsc; printf 'export const planted: number = "a string";\n' >> "$_c/json.ts"
t_eq "tsc refuses a type error" red "$(red "$(ui_run "$_c" "$UI_BUN" x tsc -p .)")"
ui_copy svelte; printf '{v.planted}\n' >> "$_c/tile.svelte"
t_eq "svelte-check refuses a component reading a field its view does not have" red "$(red "$(ui_run "$_c" "$UI_BUN" x svelte-check --tsconfig ./tsconfig.json --threshold error)")"
ui_copy eslint; printf '{@html v.headline}\n' >> "$_c/tile.svelte"
t_eq "eslint refuses {@html}" red "$(red "$(ui_run "$_c" "$UI_BUN" x eslint . --quiet)")"
ui_copy cover; { printf '/** planted, never called */\nexport function planted(n: number): number {\n  let s = 0;\n'; _i=0; while [ "$_i" -lt 80 ]; do printf '  s += n * %s;\n' "$_i"; _i=$((_i + 1)); done; printf '  return s;\n}\n'; } >> "$_c/json.ts"
t_eq "bun test refuses a file under the coverage floor" red "$(red "$(ui_run "$_c" "$UI_BUN" test)")"
t_eq "...with every test still passing, so the floor alone refused it" "" "$(grep '^(fail)' "$T_TMP/run.out")"

# <name>%<file>%<sed>%<the test that must fail> — one mutant a line, `%` because the patterns hold `|`; a test names its mutant in `// mutant: <name>`
MUTANTS="$T_TMP/mutants"
cat > "$MUTANTS" <<'EOF'
attrunesc%render.ts%s#[.]replace(MARKERS, "");#.replace(MARKERS, "").replaceAll("\&quot;", String.fromCharCode(34));#%an attribute value cannot break out of its quotes
isobj%json.ts%s/typeof v === "object" \&\& v !== null \&\& !Array.isArray(v)/typeof v === "object"/%a plain object is one
rows-nonarray%json.ts%s/ : \[\];$/ : [{}];/%not an array is no rows
rowsof%json.ts%s/(isObj(v) ? v : {})/(v as Obj)/%an element that is not an object reads as an empty row
at-walk%json.ts%s/cur = Object.getOwnPropertyDescriptor(cur, k)?.value;/cur = undefined;/%a path of keys reaches a nested value
at-missing%json.ts%s/return undefined;/return null;/%a step that is not an object, or lacks the key
hasown%json.ts%s/!isObj(cur) || !Object.hasOwn(cur, k)/!isObj(cur)/;s/Object.getOwnPropertyDescriptor(cur, k)?.value/(cur as Record<string, unknown>)[k]/%an inherited key is never read
str%json.ts%s/return typeof x === "string" ? x : undefined;/return x as string;/%str takes only a string
num%json.ts%s/typeof x === "number" \&\& Number.isFinite(x) ? x : undefined/x as number/%num takes only a finite number
cell%json.ts%s/if (typeof v === "string") return v;/if (typeof v === "string") return v; if (typeof v === "object") return String(v);/%a cell prints strings
link-href%obligations.ts%s/try { return new URL(link).href; }/try { return link.toUpperCase(); }/%an https link comes back re-serialised
https-only%obligations.ts%s/ || !link.startsWith("https:\/\/")//%javascript:, http: and a non-string come back empty
age%obligations.ts%s/if (s < 90)/if (s < 60)/%seconds, minutes, hours and days
approve-cmd%obligations.ts%s/ --approve \&\& gh pr merge \${pr} --merge --auto/ --approve/%an approval of a GitHub PR gets its review and merge commands
pr-link%obligations.ts%s/{0,8})\$\//{0,8})\//%a link with a shell tail
shape%obligations.ts%s/if (!isObj(json\["sources"\])) return "output has no sources map";//%each part of the frozen shape that is missing is named
yours%obligations.ts%s/(r\["kind"\] === "intent" || r\["kind"\] === "approval")/true/%yours counts the operator's intents and approvals only
down%obligations.ts%s/^  const down = .*$/  const down = 0;/%dead sources are never all clear
new%obligations.ts%s/isNew: base !== null \&\& !base.has(idOf(r))/isNew: false/%a row not listed at the previous view is new
baseline%obligations.ts%s/if (shapeProblem(json)) return;/if (false) return;/%an answer that is not the frozen shape leaves the baseline alone
group-order%obligations.ts%s/^  live.sort(.*$//%a grouping puts the group holding something overdue first
other%obligations.ts%s/other: all.length - live.length - done.length/other: 0/%closed rows are folded out of the open list
clip%obligations.ts%s/const MAX_STR = 200;/const MAX_STR = 100000;/%a long field is clipped
src-order%obligations.ts%s/Number(okOf(a\[1\])) - Number(okOf(b\[1\]))/0/%sources that did not answer are listed first
at-html%panel.svelte%s/>{l\.text}</>{@html l.text}</%hostile text in a text panel arrives as text
cell-html%panel.svelte%s/<td>{c}<\/td>/<td>{@html c}<\/td>/%a hostile table cell is text too
markers%render.ts%s/\.replace(MARKERS, "")//%hydration markers are dropped
nonce%render.ts%s/<script nonce="\${nonce}">/<script>/%the style and the script carry the nonce
tab-pressed%page-main.svelte%s/aria-pressed={i === 0 ? "true" : "false"}/aria-pressed="false"/%every panel and every tab is there
when-space%obligations-body.svelte%s/{s\.when ? " " : ""}//g%a source's time follows its status after one space
yours-cmd%obligations-body.svelte%s/<code>{x\.cmd}<\/code>/<code><\/code>/%Your turn carries the approval's command
seam%obligations-body.svelte%s/<!-- seam:proposal-actions[^>]*-->/<button data-apply>apply<\/button>/%a proposal is listed with no control of any kind
hidden%obligations-body.svelte%s/hidden={i !== 0}/hidden={false}/%a grouped view is hidden until chosen
running%render.ts%s/!r ? "running…"/!r ? "idle"/%a panel not yet run says running
unavailable%render.ts%s/r\.status === "unavailable" ? `unavailable: ${r\.reason}` : null/null/%an unavailable panel names why
quiet%render.ts%s/const loud = quiet ? all.filter((l) => !quiet.test(l)) : all;/const loud = all;/%a quiet text panel folds its healthy lines away
ran-space%render.ts%s/ · \${String(r\.ms)} ms/${String(r.ms)} ms/%when it ran reads ms, then the exit
exit-headline%render.ts%s/`exit \${String(r\.exit)}`/"failed"/%a headline falls back to how the command exited
label-com%sources.ts%s/com === "com" \&\&/com === "org" \&\&/%com.<system>.<part>… passes
label-parts%sources.ts%s/parts.length > 0 \&\& //%a missing part, an empty part
kickable%sources.ts%s/r\["loaded"\] === true \&\& //%Run now only for an installed, loaded job
claude-dir%sources.ts%s/CLAUDE_DIR.test(d) ? d : undefined/d/%Open Claude only in an absolute path of plain characters
switch%sources.ts%s/actions\.runNow ? { kick: kickable } : {}/{ kick: kickable }/;s/actions\.openClaude ? { claude: claudeDir } : {}/{ claude: claudeDir }/%an action switched off takes its buttons away
display%sources.ts%s/"~" + a.slice(home.length)/a/%a command is shown with the checkout and home shortened
columns%sources.ts%s/^const dash = .*$/const dash = cell;/%each table panel reads its row's fields
headlines%sources.ts%s/return +failed > 0 ?/return false ?/%each panel's headline reads its own output
fleet-default%sources.ts%s/? name : fleetCliDefault;/? name : "nope";/;s/^    return fleetCliDefault;$/    return "nope";/%with no roots.tsv row the fleet CLI is the shipped name
problem%sources.ts%s/status: code === 0 ? "ok" : "problem"/status: "ok"/%an answer exit is ok or problem
okexits%sources.ts%s/if (!p.okExits.includes(code))/if (false)/%any other exit is unavailable
missing%sources.ts%s/!(await Bun.file(script).exists())/false/%a missing script is unavailable before anything starts
timeout%sources.ts%s/await Promise.race(\[done, deadline\])/await done/%a command past its timeout is unavailable
notjson%sources.ts%s/return unavailable("output is not JSON", t0, code);/return { json: undefined };/%a table that did not print JSON is unavailable
ob-shape%sources.ts%s/if (bad) return unavailable(bad, t0, code);//%the Obligations tab refuses JSON that is not its frozen shape
joined%sources.ts%s/^  const both = .*$/  const both = out;/%stdout and stderr are one text
EOF

t_section "every unit test names a mutant, and goes red under it"
# A test with no mutant is an assertion nobody watched fail; a row no test names is a red proof of nothing.
_tests="$(grep -ho '^ *test("' "$UI"/*.test.ts | wc -l | tr -d ' ')"
_named="$(grep -ho '// mutant: [a-z-]*' "$UI"/*.test.ts | sed 's#// mutant: ##' | sort -u)"
t_eq "every test names a mutant" "$_tests" "$(printf '%s\n' "$_named" | grep -c .)"
t_eq "the tests name exactly the mutants this table runs" "$(cut -d% -f1 "$MUTANTS" | sort -u)" "$_named"
while IFS='%' read -r _n _f _sed _test; do
  _m="$T_TMP/mut-$_n"; rm -rf "$_m"; mkdir -p "$_m"
  find "$UI" -maxdepth 1 -type f -exec cp {} "$_m/" \;
  ln -s "$UI/node_modules" "$_m/node_modules"
  sed "$_sed" "$UI/$_f" > "$_m/$_f"
  t_eq "the $_n mutant changes $_f" changed "$(cmp -s "$UI/$_f" "$_m/$_f" && echo same || echo changed)"
  ui_run "$_m" "$UI_BUN" test > /dev/null
  t_has "under the $_n mutant, the test it guards fails" "$(grep '^(fail)' "$T_TMP/run.out")" "$_test"
done < "$MUTANTS"
t_done
