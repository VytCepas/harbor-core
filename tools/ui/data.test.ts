// data.test.ts (harbor#1661) — data.ts and data-view.ts: the register, the readers and the pages. Each case names its mutant in
// tests/status/console/unit.test.sh. The fixtures are files committed under tests/status/console/fixtures/data; nothing here writes one.
import { Database } from "bun:sqlite";
import { deflateRawSync } from "node:zlib";
import { describe, expect, test } from "bun:test";
import { cellText, COUNT_CAP, loadRegister, sessionSource, withSession, MAX_FILE_BYTES, matrixPage, matrixTable, openReadOnly, pageOf, parseCsv, parseRegister, queryOf, sqlitePage, sqliteTables, tablesOf, unreadable, type Query, type Sheets, type Source } from "./data.ts";
import { crumbsOf, dataHtml, pagedView, sourcesView, tableHref, tablesView, tableView } from "./data-view.ts";
import { cleanWorkbook, inflatedSize, SHEETS, workbookProblem } from "./sheets.ts";

const FX = `${import.meta.dir}/../../tests/status/console/fixtures/data`;
const Q: Query = { page: 0, sort: "", desc: false, filter: "" };
const NO_SHEETS: Sheets = { names: () => Promise.resolve([]), read: () => Promise.resolve([]) };
const src = (kind: Source["kind"], file: string): Source => ({ id: "fx", kind, path: `${FX}/${file}`, note: "" });
const mem = () => { const db = new Database(":memory:"); db.run("CREATE TABLE t(n INTEGER, s TEXT)"); for (let i = 0; i < 250; i++) db.run("INSERT INTO t VALUES (?, ?)", [i, `row ${String(i)}`]); return db; };

// A one-entry zip, deflated; `claimed` is the uncompressed size its directory states, true or not.
function zipOf(name: string, body: string, claimed: number, method = 8): Uint8Array {
  const data = method === 8 ? deflateRawSync(Buffer.from(body)) : Buffer.from(body);
  const nm = Buffer.from(name);
  const local = Buffer.alloc(30); local.writeUInt32LE(0x04034b50, 0); local.writeUInt16LE(method, 8);
  local.writeUInt32LE(data.length, 18); local.writeUInt32LE(claimed, 22); local.writeUInt16LE(nm.length, 26);
  const cd = Buffer.alloc(46); cd.writeUInt32LE(0x02014b50, 0); cd.writeUInt16LE(method, 10);
  cd.writeUInt32LE(data.length, 20); cd.writeUInt32LE(claimed, 24); cd.writeUInt16LE(nm.length, 28); cd.writeUInt32LE(0, 42);
  const cdAt = 30 + nm.length + data.length;
  const end = Buffer.alloc(22); end.writeUInt32LE(0x06054b50, 0); end.writeUInt16LE(1, 8); end.writeUInt16LE(1, 10);
  end.writeUInt32LE(46 + nm.length, 12); end.writeUInt32LE(cdAt, 16);
  return Buffer.concat([local, nm, data, cd, nm, end]);
}

describe("the register", () => {
  const reg = (t: string) => parseRegister(t, "/r.tsv", "/h");
  test("a good row is a source; comments and blanks are skipped", () => { // mutant: goodrow
    const r = reg("# c\n\nsales\tsqlite\t/d/s.db\tthe ledger\n");
    expect([r.sources, r.problems]).toEqual([[{ id: "sales", kind: "sqlite", path: "/d/s.db", note: "the ledger" }], []]);
  });
  test("~/ is the home directory", () => { // mutant: tilde
    expect(reg("a\tcsv\t~/x.csv").sources[0]?.path).toBe("/h/x.csv");
  });
  test("an id with capitals or a slash is refused", () => { // mutant: idok
    const r = reg("Bad/id\tcsv\t/x.csv");
    expect(r.sources).toEqual([]);
    expect(r.problems[0]).toContain("line 1");
  });
  test("an unknown kind is refused", () => { // mutant: kind
    expect(reg("a\tparquet\t/x.p").problems[0]).toContain("sqlite, csv or xlsx");
  });
  test("a relative path is refused", () => { // mutant: abs
    expect(reg("a\tcsv\tx.csv").problems[0]).toContain("absolute");
  });
  test("an id named twice keeps the first", () => { // mutant: dup
    const r = reg("a\tcsv\t/1.csv\na\tcsv\t/2.csv");
    expect(r.sources.map((s) => s.path)).toEqual(["/1.csv"]);
    expect(r.problems[0]).toContain("named twice");
  });
});

describe("the query and the cells", () => {
  test("a negative page is page 0", () => { // mutant: pageclamp
    expect(queryOf(new URLSearchParams("page=-3")).page).toBe(0);
  });
  test("the filter is cut at 200 characters", () => { // mutant: filtercap
    expect(queryOf(new URLSearchParams(`q=${"x".repeat(500)}`)).filter.length).toBe(200);
  });
  test("a long cell is cut with an ellipsis", () => { // mutant: cellcap
    expect(cellText("y".repeat(400))).toHaveLength(301);
  });
  test("null is empty, a blob says its size", () => { // mutant: blob
    expect([cellText(null), cellText(new Uint8Array(3))]).toEqual(["", "<3 bytes>"]);
  });
});

describe("CSV", () => {
  test("a doubled quote inside quotes is one quote", () => { // mutant: csvquote
    expect(parseCsv('a\n"say ""hi"""\n')[1]).toEqual(['say "hi"']);
  });
  test("a semicolon file splits on semicolons", () => { // mutant: csvdelim
    expect(parseCsv("a;b\n1;2\n")).toEqual([["a", "b"], ["1", "2"]]);
  });
  test("CRLF lines lose the CR, and a quoted newline stays in its cell", () => { // mutant: csvcr
    expect(parseCsv('a,b\r\n"x\ny",2\r\n')).toEqual([["a", "b"], ["x\ny", "2"]]);
  });
});

describe("CSV from the wild", () => {
  test("Excel's byte-order mark is not part of the first header", () => { // mutant: bom
    expect(parseCsv("\uFEFFid,name\n1,a\n")[0]).toEqual(["id", "name"]);
  });
  test("a quote inside an unquoted field is a character, not an opening", () => { // mutant: quotemid
    expect(parseCsv('a"b,c\n1,2\n')).toEqual([['a"b', "c"], ["1", "2"]]);
  });
  test("a page given as 1e9 or with junk is page 0, not its digit prefix", () => { // mutant: pagestrict
    expect([queryOf(new URLSearchParams("page=1e9")).page, queryOf(new URLSearchParams("page=7")).page]).toEqual([0, 7]);
  });
});

describe("a file named on the command line", () => {
  const head = (s: string) => new TextEncoder().encode(s);
  const kindOf = (path: string, first: string) => { const s = sessionSource(path, head(first), []); return typeof s === "string" ? s : s.kind; };
  test("its first bytes say what it is, whatever its name", () => { // mutant: magic
    expect([kindOf("/d/x.csv", "SQLite format 3\u0000"), kindOf("/d/x.db", "PK\u0003\u0004")]).toEqual(["sqlite", "xlsx"]);
  });
  test("a text file is read by its name: csv, tsv and txt", () => { // mutant: textext
    expect(["/d/a.csv", "/d/b.TSV", "/d/c.txt"].map((p) => kindOf(p, "a,b"))).toEqual(["csv", "csv", "csv"]);
  });
  test("an old .xls, a .db that is not SQLite and an unknown file are refused, each saying why", () => { // mutant: refusals
    expect([kindOf("/d/a.xls", "\u00d0\u00cf"), kindOf("/d/a.db", "nope"), kindOf("/d/a.pdf", "%PDF")].map((x) => x.slice(x.indexOf(": ") + 2)))
      .toEqual(["an .xls is the old Excel format: save it as .xlsx", "it is named as SQLite but has no SQLite header", "it is not a CSV, TSV, .xlsx or SQLite file"]);
  });
  test("a relative path is refused", () => { // mutant: relpath
    expect(sessionSource("x.csv", head("a"), [])).toContain("must be absolute");
  });
  test("its id is its name, made an id, and never takes a register's id", () => { // mutant: idclash
    const s = sessionSource("/d/Q3 Sales (final).CSV", head("a"), ["q3-sales-final"]);
    expect(typeof s === "string" ? s : [s.id, s.kind]).toEqual(["q3-sales-final-2", "csv"]);
  });
  test("it is listed after the register's own sources", () => { // mutant: session
    const reg = withSession({ file: "/r", sources: [src("csv", "people.csv")], problems: [] }, [{ ...src("csv", "people.csv"), id: "extra" }]);
    expect(reg.sources.map((s) => s.id)).toEqual(["fx", "extra"]);
  });
});

describe("the table page's form and foot", () => {
  const view = (q: Partial<Query>) => { const qq = { ...Q, ...q }; const p = sqlitePage(mem(), "t", qq); if (!p) throw new Error("no t"); return tableView("m", "t", p); };
  const html = (q: Partial<Query>) => dataHtml({ host: "h", mode: "m", crumbs: [], body: view(q) }, "n");
  test("an empty filtered table says no rows match", () => { // mutant: emptymsg
    expect(html({ filter: "zzz" })).toContain("No rows match “zzz”.");
  });
  test("a filter can be cleared by a link that keeps the sort", () => { // mutant: clearlink
    const v = view({ filter: "row 1", sort: "n" });
    expect([v.kind === "table" ? v.clear : "", view({}).kind === "table" ? (view({}) as { clear: string }).clear : "x"]).toEqual(["/data/m/t?sort=n", ""]);
  });
  test("the form sends a sort only when one is set", () => { // mutant: hiddensort
    expect([html({}).includes('name="sort"'), html({ sort: "n" }).includes('name="sort"')]).toEqual([false, true]);
  });
  test("a page with more pages has a pager at its foot too", () => { // mutant: footpager
    expect(html({}).includes('class="pager bottom"')).toBe(true);
  });
});

describe("big and hostile files", () => {
  test("a delimiter at the very end leaves one empty cell", () => { // mutant: csvtail
    expect(parseCsv("a,b\n1,")).toEqual([["a", "b"], ["1", ""]]);
  });
  test("a filtered SQLite count stops at the cap and says there are more", () => { // mutant: countcap
    const db = new Database(":memory:");
    db.run("CREATE TABLE big (s TEXT)");
    db.run(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ${String(COUNT_CAP + 50)}) INSERT INTO big SELECT 'x' || i FROM n`);
    const p = sqlitePage(db, "big", { ...Q, filter: "x" });
    expect([p?.total, p?.more, (() => { const v = p ? tableView("fx", "big", p) : null; return v?.kind === "table" ? v.shown : ""; })()]).toEqual([COUNT_CAP, true, `1–100 of ${String(COUNT_CAP)}+ matching`]);
  });
  test("a CSV or sheet is read once until its file changes", async () => { // mutant: tablecache
    let reads = 0;
    const counting: Sheets = { names: () => Promise.resolve(["people", "notes"]), read: () => { reads++; return Promise.resolve([["a"], ["1"]]); } };
    const s = { ...src("xlsx", "book.xlsx"), id: "cache" };
    await pageOf(s, "people", Q, counting);
    await pageOf(s, "people", { ...Q, page: 1 }, counting);
    expect(reads).toBe(1);
  });
  test("a workbook's sheet names are listed once until it changes", async () => { // mutant: namecache
    let lists = 0;
    const counting: Sheets = { names: () => { lists++; return Promise.resolve(["only"]); }, read: () => Promise.resolve([]) };
    const s = { ...src("xlsx", "people.db"), id: "names", kind: "xlsx" as const }; // a different file from the test above, so its own entry
    await tablesOf(s, counting);
    await tablesOf(s, counting);
    expect(lists).toBe(1);
  });
  test("an unfiltered SQLite table keeps its full count: every row can be paged to", () => { // mutant: uncapped
    const db = new Database(":memory:");
    db.run("CREATE TABLE big (s TEXT)");
    db.run(`WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ${String(COUNT_CAP * 2)}) INSERT INTO big SELECT 'x' || i FROM n`);
    const p = sqlitePage(db, "big", { ...Q, page: 199 });
    expect([p?.total, p?.more, p?.rows.at(-1)?.[0]]).toEqual([COUNT_CAP * 2, false, `x${String(COUNT_CAP * 2)}`]);
  });
  test("the reader is given only the entries the directory lists, never one hidden beside them", () => { // mutant: rebuild
    const extra = Buffer.from(zipOf("xl/b.xml", "h".repeat(50_000), 50_000));
    const hidden = extra.subarray(0, 30 + 8 + extra.readUInt32LE(18)); // its local entry alone: header, name, data
    const both = Buffer.concat([hidden, Buffer.from(zipOf("xl/a.xml", "listed", 6))]); // ahead of a normal one-entry zip
    const shift = (at: number) => { both.writeUInt32LE(both.readUInt32LE(at) + hidden.length, at); };
    shift(both.length - 22 - 46 - "xl/a.xml".length + 42); // the listed entry's local offset
    shift(both.length - 22 + 16); // the directory's own offset
    const out = Buffer.from(cleanWorkbook(both));
    expect([out.includes(Buffer.from("xl/b.xml")), out.includes(Buffer.from("listed"))]).toEqual([false, true]);
  });
  test("a damaged directory says so, not that there is none", () => { // mutant: damaged
    const zip = Buffer.from(zipOf("xl/a.xml", "x", 1));
    zip.writeUInt32LE(0, zip.length - 22 - 46 - "xl/a.xml".length); // the directory header's own signature
    expect(workbookProblem(zip)).toContain("damaged");
  });
  test("a stored (uncompressed) entry counts at its own length", () => { // mutant: stored
    expect(inflatedSize(zipOf("xl/a.xml", "hello stored", 12, 0))).toBe(12);
  });
  test("an entry in a compression method Excel does not use is refused", () => { // mutant: method
    expect(workbookProblem(zipOf("xl/a.xml", "x", 1, 9))).toContain("compression method 9");
  });
  test("an entry that points past the end of its file is refused by name", () => { // mutant: pastfile
    const zip = Buffer.from(zipOf("xl/a.xml", "x", 1));
    zip.writeUInt32LE(0x7ffffff0, zip.length - 22 - 46 - "xl/a.xml".length + 42); // the directory's local-header offset
    expect(workbookProblem(zip)).toContain("points past its file");
  });
  // A two-sheet workbook from a stub reader; each test gets its own reader, so its own cache.
  const twoSheets = () => {
    const sheets: Sheets = { names: () => Promise.resolve(["s1", "s2"]), read: (_p, sheet) => Promise.resolve([["n"], [`${sheet} b`], [`${sheet} a`]]) };
    const s = { ...src("xlsx", "book.xlsx"), id: "two" };
    return async (table: string, q: Query) => { const r = await pageOf(s, table, q, sheets); return "page" in r ? r.page.rows.map((x) => x[0]) : r.error; };
  };
  test("sorting a cached sheet leaves it as read", async () => { // mutant: sortcopy
    const rows = twoSheets();
    expect([await rows("s1", { ...Q, sort: "n" }), await rows("s1", Q)]).toEqual([["s1 a", "s1 b"], ["s1 b", "s1 a"]]);
  });
  test("each sheet of a workbook is its own table in the cache", async () => { // mutant: tablekey
    const rows = twoSheets();
    expect([await rows("s1", Q), await rows("s2", Q)]).toEqual([["s1 b", "s1 a"], ["s2 b", "s2 a"]]);
  });
  test("CSV and sheets are capped at 16 MB", () => { // mutant: capvalue
    expect(MAX_FILE_BYTES).toBe(16 * 1024 * 1024);
  });
  test("a million-row sheet is measured without overflowing the stack", () => { // mutant: widthloop
    const m: string[][] = [["a"]];
    for (let i = 0; i < 1_000_000; i++) m.push(["1"]);
    expect(matrixTable(m).rows.length).toBe(1_000_000);
  });
  test("a sort ignores case: A and a tie and keep their order", () => { // mutant: collbase
    expect(matrixPage([["n"], ["A"], ["b"], ["a"]], { ...Q, sort: "n" }).rows.map((r) => r[0])).toEqual(["A", "a", "b"]);
  });
  test("a zip whose directory understates an entry is measured by inflating it", () => { // mutant: trustdir
    const zip = zipOf("xl/worksheets/sheet1.xml", " ".repeat(200_000), 10);
    expect([inflatedSize(zip, 1_000_000), workbookProblem(zip, 100_000)?.includes("unpacks to over")]).toEqual([200_000, true]);
  });
});

describe("a matrix page (CSV and sheets)", () => {
  const m = [["name", "n"], ...Array.from({ length: 150 }, (_, i) => [`p${String(i)}`, i])];
  test("the filter keeps only matching rows", () => { // mutant: mfilter
    expect(matrixPage(m, { ...Q, filter: "P14" }).total).toBe(11);
  });
  test("sorting is numeric-aware, and desc reverses it", () => { // mutant: mdesc
    expect(matrixPage(m, { ...Q, sort: "n", desc: true }).rows[0]).toEqual(["p149", "149"]);
  });
  test("a sort on a column the header does not name is ignored", () => { // mutant: msort
    const p = matrixPage([["a"], ["2"], ["1"]], { ...Q, sort: "a" });
    expect(p.rows).toEqual([["1"], ["2"]]);
    expect(matrixPage([["a"]], { ...Q, sort: "zz" }).query.sort).toBe("");
  });
  test("a page holds at most 100 rows", () => { // mutant: mpage
    expect(matrixPage(m, Q).rows).toHaveLength(100);
  });
  test("past the last page is the last page", () => { // mutant: mclamp
    const p = matrixPage(m, { ...Q, page: 9 });
    expect([p.page, p.rows.length]).toEqual([1, 50]);
  });
  test("a header cell left empty gets a name", () => { // mutant: noname
    expect(matrixPage([["", "b"], ["1", "2", "3"]], Q).columns).toEqual(["column 1", "b", "column 3"]);
  });
});

describe("SQLite", () => {
  test("its own sqlite_ tables are left out", () => { // mutant: sqlitemaster
    expect(sqliteTables(new Database(`${FX}/people.db`, { readonly: true }))).toEqual(['odd "name"/?', "people", "top"]);
  });
  test("a table it does not list is refused, whatever its name says", () => { // mutant: sqltable
    expect(sqlitePage(mem(), 't" WHERE 1=1; --', Q)).toBeNull();
  });
  test("a sort that is not a column is dropped", () => { // mutant: sqlsort
    expect(sqlitePage(mem(), "t", { ...Q, sort: "nope" })?.query.sort).toBe("");
  });
  test("a % in the filter is literal, not a wildcard", () => { // mutant: sqlfilter
    const db = new Database(`${FX}/people.db`, { readonly: true });
    expect(sqlitePage(db, "people", { ...Q, filter: "0%" })?.total).toBe(1);
  });
  test("a generated column has its header, and every cell sits under its own", () => { // mutant: generated
    const db = new Database(":memory:");
    db.run("CREATE TABLE g (id INTEGER, dbl INTEGER GENERATED ALWAYS AS (id * 2) VIRTUAL, name TEXT)");
    db.run("INSERT INTO g (id, name) VALUES (1, 'x')");
    const p = sqlitePage(db, "g", Q);
    expect([p?.columns, p?.rows[0]]).toEqual([["id", "dbl", "name"], ["1", "2", "x"]]);
  });
  test("desc sorts descending", () => { // mutant: sqlorder
    expect(sqlitePage(mem(), "t", { ...Q, sort: "n", desc: true })?.rows[0]?.[0]).toBe("249");
  });
  test("page 2 starts at row 201", () => { // mutant: sqlpage
    const p = sqlitePage(mem(), "t", { ...Q, page: 2 });
    expect([p?.rows[0]?.[0], p?.rows.length, p?.pages]).toEqual(["200", 50, 3]);
  });
});

describe("a source on disk", () => {
  test("a SQLite file lists its tables and pages one, opened read only", async () => { // mutant: sqlitefile
    expect(await tablesOf(src("sqlite", "people.db"), NO_SHEETS)).toEqual({ tables: ['odd "name"/?', "people", "top"] });
    const p = await pageOf(src("sqlite", "people.db"), "people", { ...Q, sort: "score", desc: true }, NO_SHEETS);
    expect("page" in p && p.page.rows[0]?.[1]).toBe("Ona");
  });
  test("a CSV is one table named after its file", async () => { // mutant: csvtable
    expect(await tablesOf(src("csv", "people.csv"), NO_SHEETS)).toEqual({ tables: ["people"] });
    const p = await pageOf(src("csv", "people.csv"), "people", Q, NO_SHEETS);
    expect("page" in p && p.page.rows[0]).toEqual(["Ona", "Vilnius", 'says "hi"']);
  });
  test("a table the source does not list is missing, not read", async () => { // mutant: pagetable
    expect(await pageOf(src("csv", "people.csv"), "../../etc/passwd", Q, NO_SHEETS)).toEqual({ error: "fx has no table ../../etc/passwd", missing: true });
  });
  test("a SQLite source refuses a write: it is opened read only", () => { // mutant: readonly
    const db = openReadOnly(`${FX}/people.db`);
    // a write inside a transaction that is always rolled back: read only it throws; under a read-write mutant the file is left as it was
    db.run("BEGIN");
    try { expect(() => db.run("CREATE TABLE probe (a)")).toThrow(/readonly/); } finally { db.run("ROLLBACK"); db.close(); }
  });
  test("a CSV or sheet past the size cap is refused, a SQLite file never", async () => { // mutant: sizecap
    expect(await unreadable(src("csv", "people.csv"), 10)).toContain("is over 0 MB");
    expect(await unreadable(src("sqlite", "people.db"), 10)).toBeNull();
  });
  test("a register path that is missing or a directory says so", async () => { // mutant: regmissing
    expect([(await loadRegister("/nonexistent/ui-data.tsv", "/h")).problems[0], (await loadRegister(FX, "/h")).problems[0]]
      .map((x) => x?.includes("is not a file"))).toEqual([true, true]); // a typo, and a directory
  });
  test("a file that is gone says so", async () => { // mutant: gone
    expect(await tablesOf(src("csv", "nope.csv"), NO_SHEETS)).toEqual({ error: `${FX}/nope.csv does not exist` });
  });
  test("an xlsx lists its sheets through the reader it is given", async () => { // mutant: sheets
    const sheets: Sheets = { names: () => Promise.resolve(["s1"]), read: () => Promise.resolve([["h"], ["v"]]) };
    expect(await tablesOf(src("xlsx", "book.xlsx"), sheets)).toEqual({ tables: ["s1"] });
    const p = await pageOf(src("xlsx", "book.xlsx"), "s1", Q, sheets);
    expect("page" in p && p.page.rows).toEqual([["v"]]);
  });
});

describe("the pages", () => {
  test("a table name with a slash or ? is encoded in its link", () => { // mutant: enc
    expect(tableHref("db", 'odd "name"/?', Q)).toBe("/data/db/odd%20%22name%22%2F%3F");
  });
  test("defaults stay out of the URL", () => { // mutant: hrefpage
    expect(tableHref("db", "t", Q)).toBe("/data/db/t");
  });
  test("the sorted column's header reverses it, and the last page has no next", () => { // mutant: toggle
    const v = tableView("db", "t", sqlitePage(mem(), "t", { ...Q, sort: "n", page: 2 }) ?? matrixPage([], Q));
    expect(v.kind === "table" && [v.columns[0]?.href, v.next, v.prev]).toEqual(["/data/db/t?sort=n&dir=desc", "", "/data/db/t?sort=n&page=1"]);
  });
  test("an empty table shows 0–0 of 0", () => { // mutant: shown
    const v = tableView("db", "t", matrixPage([["a"]], Q));
    expect(v.kind === "table" && v.shown).toBe("0–0 of 0");
  });
  const page = (body: Parameters<typeof dataHtml>[0]["body"]) => dataHtml({ host: "h", mode: "read-only", crumbs: [{ label: "Data", href: "/data" }], body }, "N");
  test("a hostile cell is text, not markup", () => { // mutant: cellhtml
    const html = page(tableView("db", "t", matrixPage([["a"], ["<img src=x onerror=alert(1)>"]], Q)));
    expect(html).toContain("&lt;img src=x");
    expect(html).not.toContain("<img");
  });
  test("the data page carries no script", () => { // mutant: noscript
    expect(page({ kind: "error", message: "m" })).not.toContain("<script");
  });
  test("with no sources the page says where to add one", () => { // mutant: emptyhelp
    expect(page(sourcesView({ file: "/f.tsv", sources: [], problems: [] }))).toContain("No data sources are registered");
  });
  test("a register problem is shown", () => { // mutant: problems
    expect(page(sourcesView({ file: "/f.tsv", sources: [], problems: ["line 3: bad"] }))).toContain("line 3: bad");
  });
  test("the sources are listed with their kind and file", () => { // mutant: srclist
    const html = page(sourcesView({ file: "/f.tsv", sources: [{ id: "db", kind: "sqlite", path: "/d/x.db", note: "ledger" }], problems: [] }));
    expect([html.includes('<a href="/data/db">db</a>'), html.includes("<code>/d/x.db</code>"), html.includes("</code><span class=\"muted\"> · ledger</span>")]).toEqual([true, true, true]);
  });
  test("a source's tables are links, and a listing error is shown instead", () => { // mutant: tablelist
    expect(page(tablesView(src("sqlite", "people.db"), { tables: ["a b"] }))).toContain('<a href="/data/fx/a%20b">a b</a>');
    expect(page(tablesView(src("sqlite", "people.db"), { error: "cannot open" }))).toContain("cannot open");
  });
  test("a source with no tables says so", () => { // mutant: notables
    expect(page(tablesView(src("sqlite", "people.db"), { tables: [] }))).toContain("fx has no tables.");
  });
  test("the breadcrumb links every part but the last", () => { // mutant: crumbs
    const html = dataHtml({ host: "h", mode: "m", crumbs: crumbsOf("db", "t"), body: { kind: "error", message: "x" } }, "N");
    expect([html.includes('<a href="/data/db">db</a>'), html.includes('<span aria-current="page">t</span>')]).toEqual([true, true]);
  });
  test("a workbook is sized from its zip directory before it is inflated", async () => { // mutant: bombcap
    const buf = await Bun.file(`${FX}/book.xlsx`).bytes();
    const size = inflatedSize(buf) ?? 0;
    expect([size > 0, workbookProblem(buf), workbookProblem(buf, size - 1)?.includes("unpacks to")]).toEqual([true, null, true]);
  });
  test("a file with no zip directory is not a workbook", () => { // mutant: notzip
    expect(workbookProblem(new TextEncoder().encode("name,score\nOna,1\n"))).toContain("not an .xlsx");
  });
  test("a real workbook's sheets are named and read", async () => { // mutant: realsheets
    expect(await SHEETS.names(`${FX}/book.xlsx`)).toEqual(["people", "notes"]);
    expect(await SHEETS.read(`${FX}/book.xlsx`, "notes")).toEqual([["note"], ["<b>not html</b>"]]);
  });
  test("a missing table's page says so", () => { // mutant: errorpage
    expect(page(pagedView("db", "t", { error: "db has no table t", missing: true }))).toContain("db has no table t");
  });
});
