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
ui_copy() { _c="$T_TMP/gate-$1/tools/ui"; rm -rf "$T_TMP/gate-$1"; mkdir -p "$_c"; find "$UI" -maxdepth 1 -type f -exec cp {} "$_c/" \;; ln -s "$UI/node_modules" "$_c/node_modules"; ln -s "$T_ROOT/tests" "$T_TMP/gate-$1/tests"; }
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
goodrow%data.ts%s,if (line.trim() === "" || line.startsWith("#")) return;,,%a good row is a source; comments and blanks are skipped
bombcap%sheets.ts%s#if (total > max) return { entries, total, over: true };#// gone;#%a workbook is sized from its zip directory before it is inflated
notzip%sheets.ts%s#if (u === null) throw new Error("it is not an .xlsx (no zip directory)");#// gone#%a file with no zip directory is not a workbook
regmissing%data.ts%s#problems: \[`\${file} is not a file (HARBOR_STATUS_CONSOLE_DATA names it)`\]#problems: []#%a register path that is missing or a directory says so
readonly%data.ts%s#new Database(path, { readonly: true })#new Database(path, { readwrite: true })#%a SQLite source refuses a write: it is opened read only
sizecap%data.ts%s#f.size > max)#false)#%a CSV or sheet past the size cap is refused, a SQLite file never
magic%data.ts%s#if (new TextDecoder("latin1").decode(head.subarray(0, 16)) === SQLITE_MAGIC) return "sqlite";#// gone#%its first bytes say what it is, whatever its name
textext%data.ts%s#\["csv", "tsv", "txt"\].includes(ext)#ext === "csv"#%a text file is read by its name: csv, tsv and txt
refusals%data.ts%s#if (ext === "xls") return .*#// gone#%an old .xls, a .db that is not SQLite and an unknown file are refused, each saying why
relpath%data.ts%s#if (!path.startsWith("/")) return `\${path}: the path must be absolute`;#// gone#%a relative path is refused
idclash%data.ts%s#for (let n = 2; taken.includes(id); n++)#for (let n = 2; false; n++)#%its id is its name, made an id, and never takes a register's id
session%data.ts%s#sources: \[...reg.sources, ...extra\]#sources: [...reg.sources]#%it is listed after the register's own sources
jsparse%render.ts%s#^const tab=id=>#const tab=id=>"x" "y";const tab2=id=>#%the page's script parses: one syntax error kills tabs, live updates and tile links
tiletitle%tile.svelte%s# title="{v.title}: {v.value}"##%a tile carries its whole headline as its title, so a cut one can still be read
tilehint%render.ts%s#st.result.status === "ok" ? "" :#"" ? "" :#%a tile says when it ran, and only an unhealthy one says how it ended
emptymsg%data-page.svelte%s#{\#if b.rows.length === 0}#{\#if false}#%an empty filtered table says no rows match
clearlink%data-view.ts%s#clear: q.filter ? tableHref#clear: false ? tableHref#%a filter can be cleared by a link that keeps the sort
hiddensort%data-page.svelte%s#{\#if b.sort}<input type="hidden" name="sort"#{\#if true}<input type="hidden" name="sort"#%the form sends a sort only when one is set
footpager%data-page.svelte%s#{\#if b.prev || b.next}<p class="pager bottom">#{\#if false}<p class="pager bottom">#%a page with more pages has a pager at its foot too
csvtail%data.ts%s#if (row.length > 0) { row.push(""); rows.push(row); }#// gone#%a delimiter at the very end leaves one empty cell
countcap%data.ts%s#const total = where ? Math.min(counted, COUNT_CAP) : counted;#const total = counted;#%a filtered SQLite count stops at the cap and says there are more
tablecache%data.ts%s#if (hit?.key === key) return hit.table; // a table cache hit#// gone#%a CSV or sheet is read once until its file changes
namecache%data.ts%s#if (hit?.key === key) return hit.names; // a names cache hit#// gone#%a workbook's sheet names are listed once until it changes
uncapped%data.ts%s#const total = where ? Math.min(counted, COUNT_CAP) : counted;#const total = Math.min(counted, COUNT_CAP);#%an unfiltered SQLite table keeps its full count: every row can be paged to
rebuild%sheets.ts%s#return storedZip(u.entries); // the reader#return buf; // the reader#%the reader is given only the entries the directory lists, never one hidden beside them
damaged%sheets.ts%s#throw new Error("its zip directory is damaged")#return null#%a damaged directory says so, not that there is none
stored%sheets.ts%s#if (method === 0) return data.length > room ? null : data;#if (method === 0) throw new Error("stored");#%a stored (uncompressed) entry counts at its own length
method%sheets.ts%s#if (method !== 8) throw new Error(.*#if (method !== 8) return 0;#%an entry in a compression method Excel does not use is refused
pastfile%sheets.ts%s#if (local + 30 > buf.length || dv.getUint32(local, true) !== LFH) throw new Error("a zip entry points past its file");##%an entry that points past the end of its file is refused by name
sortcopy%data.ts%s#rows = \[...rows\].sort#rows.sort#%sorting a cached sheet leaves it as read
tablekey%data.ts%s#const key = \[s.path, table, String(Bun.hash(bytes))\]#const key = [s.path, String(Bun.hash(bytes))]#%each sheet of a workbook is its own table in the cache
capvalue%data.ts%s#MAX_FILE_BYTES = 16 \* 1024 \* 1024#MAX_FILE_BYTES = 64 * 1024 * 1024#%CSV and sheets are capped at 16 MB
widthloop%data.ts%s#  for (const r of body) width = Math.max(width, r.length);.*#  width = Math.max(columns.length, ...body.map((r) => r.length));#%a million-row sheet is measured without overflowing the stack
collbase%data.ts%s#sensitivity: "base" })#sensitivity: "variant" })#%a sort ignores case: A and a tie and keep their order
trustdir%sheets.ts%s#try { return inflateRawSync(data, { maxOutputLength: room + 1 }); }#try { return new Uint8Array(dv.getUint32(p + 24, true)); }#%a zip whose directory understates an entry is measured by inflating it
bom%data.ts%s#input.startsWith("\\uFEFF") ? input.slice(1) : input#input#%Excel's byte-order mark is not part of the first header
quotemid%data.ts%s#if (c === delim || c === "\\n") break;#if (c === delim || c === "\\n" || c === '"') break;#%a quote inside an unquoted field is a character, not an opening
pagestrict%data.ts%s#/^\\d{1,12}\$/.test(raw)#raw !== ""#%a page given as 1e9 or with junk is page 0, not its digit prefix
generated%data.ts%s#PRAGMA table_xinfo#PRAGMA table_info#%a generated column has its header, and every cell sits under its own
tilde%data.ts%s#rawPath.startsWith("~/") ? #false ? #%~/ is the home directory
idok%data.ts%s#64 && /^#64 || /^#%an id with capitals or a slash is refused
kind%data.ts%s#if (!isKind(kind)) return#if (false) return#%an unknown kind is refused
abs%data.ts%s#if (!path.startsWith("/")) return#if (false) return#%a relative path is refused
dup%data.ts%s#if (taken.some((s) => s.id === id)) return#if (false) return#%an id named twice keeps the first
pageclamp%data.ts%s#/^\\d{1,12}\$/.test(raw)#/^-?\\d/.test(raw)#%a negative page is page 0
filtercap%data.ts%s#.slice(0, MAX_FILTER)##%the filter is cut at 200 characters
cellcap%data.ts%s#s.length > MAX_CELL ?#false ?#%a long cell is cut with an ellipsis
blob%data.ts%s#if (v instanceof Uint8Array) return .*#// gone#%null is empty, a blob says its size
csvquote%data.ts%s#text.charAt(i + 1) === '"'#false#%a doubled quote inside quotes is one quote
csvdelim%data.ts%s#\[",", ";", "\\t"]#[","]#%a semicolon file splits on semicolons
csvcr%data.ts%s#row.push(cell.replace(/\\r\$/, "")); rows.push(row)#row.push(cell); rows.push(row)#%CRLF lines lose the CR, and a quoted newline stays in its cell
mfilter%data.ts%s#if (needle) rows#if (false) rows#%the filter keeps only matching rows
mdesc%data.ts%s#(q.desc ? -1 : 1)#(1)#%sorting is numeric-aware, and desc reverses it
msort%data.ts%s#if (col >= 0) rows = \[...rows\].sort#if (false) rows = [...rows].sort#%a sort on a column the header does not name is ignored
mpage%data.ts%s#rows: rows.slice(page \* PAGE_ROWS, (page + 1) \* PAGE_ROWS)#rows: rows#%a page holds at most 100 rows
mclamp%data.ts%s#Math.min(q.page, pages - 1)#q.page#%past the last page is the last page
noname%data.ts%s#cellText(h) || `column \${String(i + 1)}`#cellText(h)#%a header cell left empty gets a name
sqlitemaster%data.ts%s# AND name NOT LIKE [^O]*ORDER# ORDER#%its own sqlite_ tables are left out
sqltable%data.ts%s#if (!sqliteTables(db).includes(table)) return null;##%a table it does not list is refused, whatever its name says
sqlsort%data.ts%s#columns.includes(q.sort) ? q.sort : ""#q.sort#%a sort that is not a column is dropped
sqlfilter%data.ts%s#(c) => `\\\\\${c}`#(c) => c#%a % in the filter is literal, not a wildcard
sqlorder%data.ts%s#q.desc ? "DESC" : "ASC"#"ASC"#%desc sorts descending
sqlpage%data.ts%s#OFFSET \${String(page \* PAGE_ROWS)}#OFFSET 0#%page 2 starts at row 201
sqlitefile%data.ts%s#return { tables: sqliteTables(db) }#return { tables: [] }#%a SQLite file lists its tables and pages one, opened read only
csvtable%data.ts%s#return { tables: \[csvTable(s)] }#return { tables: [] }#%a CSV is one table named after its file
pagetable%data.ts%s#if (!listing.tables.includes(table)) return#if (false) return#%a table the source does not list is missing, not read
gone%data.ts%s#if (!(await f.exists())) return .*#// gone#%a file that is gone says so
sheets%data.ts%s#return { tables: await sheetNames(s, sheets) }#return { tables: [] }#%an xlsx lists its sheets through the reader it is given
enc%data-view.ts%s#const enc = encodeURIComponent;#const enc = (x: string) => x;#%a table name with a slash or ? is encoded in its link
hrefpage%data-view.ts%s#if (q.page > 0) p.set#if (true) p.set#%defaults stay out of the URL
toggle%data-view.ts%s#desc: sorted === "asc" })#desc: false })#%the sorted column's header reverses it, and the last page has no next
shown%data-view.ts%s#p.total === 0 ? 0 : ##%an empty table shows 0–0 of 0
cellhtml%data-page.svelte%s#<td>{cell}</td>#<td>{@html cell}</td>#%a hostile cell is text, not markup
noscript%data-view.ts%s#</style></head><body>#</style><script>0</script></head><body>#%the data page carries no script
emptyhelp%data-page.svelte%s|{#if b.sources.length === 0}|{#if false}|%with no sources the page says where to add one
problems%data-page.svelte%s|{#each b.problems as p (p)}<p class="status" data-tone="warn" role="alert">{p}</p>{/each}||%a register problem is shown
errorpage%data-page.svelte%s|<p class="status" data-tone="warn">{b.message}</p>|<p class="status"></p>|%a missing table's page says so
srclist%data-page.svelte%s|<a href={s.href}>{s.id}</a>|{s.id}|%the sources are listed with their kind and file
tablelist%data-page.svelte%s|<li><a href={t.href}>{t.name}</a></li>|<li>{t.name}</li>|%a source's tables are links, and a listing error is shown instead
notables%data-page.svelte%s|<p class="status">{b.id} has no tables.</p>||%a source with no tables says so
crumbs%data-page.svelte%s|{#if i < v.crumbs.length - 1}<a href={c.href}>{c.label}</a>{:else}|{#if false}{:else}|%the breadcrumb links every part but the last
realsheets%sheets.ts%s|.map((s) => s.sheet)|.map(() => "x")|%a real workbook's sheets are named and read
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
  _m="$T_TMP/mut-$_n/tools/ui"; rm -rf "$T_TMP/mut-$_n"; mkdir -p "$_m"; ln -s "$T_ROOT/tests" "$T_TMP/mut-$_n/tests"
  find "$UI" -maxdepth 1 -type f -exec cp {} "$_m/" \;
  ln -s "$UI/node_modules" "$_m/node_modules"
  sed "$_sed" "$UI/$_f" > "$_m/$_f"
  t_eq "the $_n mutant changes $_f" changed "$(cmp -s "$UI/$_f" "$_m/$_f" && echo same || echo changed)"
  ui_run "$_m" "$UI_BUN" test > /dev/null
  t_has "under the $_n mutant, the test it guards fails" "$(grep '^(fail)' "$T_TMP/run.out")" "$_test"
done < "$MUTANTS"
t_done
