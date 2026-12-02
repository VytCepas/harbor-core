// data.ts (harbor#1661) — the Data tab: SQLite, CSV and Excel files the operator registered or named on the command line for one run
// (`harbor ui data FILE`), read only, one page at a time. The page never names a file: a source is a register row or that argument, and a table, column or sort key is matched against what the
// source lists before it is used. SQL takes identifiers only from that list, quoted, and the filter only as a bound parameter.
import { Database } from "bun:sqlite";
import { basename } from "node:path";

/** What a source holds. */
export type Kind = "sqlite" | "csv" | "xlsx";
/** One register row: a name the URL may use, its kind and the file it reads. */
export interface Source { readonly id: string; readonly kind: Kind; readonly path: string; readonly note: string }
/** The register as read: its sources, and each row it could not use, said in words. */
export interface Register { readonly file: string; readonly sources: readonly Source[]; readonly problems: readonly string[] }
/** What a table page asks for. */
export interface Query { readonly page: number; readonly sort: string; readonly desc: boolean; readonly filter: string }
/** One page of a table. */
export interface TablePage {
  readonly columns: readonly string[]; readonly rows: readonly (readonly string[])[]; readonly total: number;
  readonly page: number; readonly pages: number; readonly query: Query;
  /** The count stopped at COUNT_CAP: there are more matching rows than `total`. */
  readonly more?: boolean;
}
/** A matrix read from a CSV or a sheet: the first row is the header. */
export type Matrix = readonly (readonly unknown[])[];

export const PAGE_ROWS = 100;
const KINDS: readonly Kind[] = ["sqlite", "csv", "xlsx"];
const MAX_CELL = 300;
const MAX_FILTER = 200;
const MAX_PAGE = 1_000_000;
/** CSV and Excel are read whole; past this the operator is told to load the file into SQLite. */
// CSV and sheets are parsed whole and held in memory: past 16 MB (a 60 MB CSV took 3 s a page) SQLite is the tool
export const MAX_FILE_BYTES = 16 * 1024 * 1024;
/** A filtered SQLite count stops here, so a filter on a big table scans no further than it must. */
export const COUNT_CAP = 10_000;

const isKind = (k: string): k is Kind => (KINDS as readonly string[]).includes(k);
const idOk = (id: string) => id.length > 0 && id.length <= 64 && /^[a-z0-9][a-z0-9-]*$/.test(id);

/** Why a register row cannot be a source, or null when it can. */
function rowProblem(id: string, kind: string, path: string, taken: readonly Source[]): string | null {
  if (!idOk(id)) return "the id must be lowercase letters, digits and dashes";
  if (!isKind(kind)) return `${id}'s kind must be sqlite, csv or xlsx`;
  if (!path.startsWith("/")) return `${id}'s path must be absolute or start with ~/`;
  if (taken.some((s) => s.id === id)) return `${id} is named twice`;
  return null;
}
const SQLITE_MAGIC = "SQLite format 3\u0000";
// What a file is, from its first bytes, then its name: a SQLite header or a zip (an .xlsx is one) decide; a name decides the rest.
function kindOf(path: string, head: Uint8Array): string {
  if (new TextDecoder("latin1").decode(head.subarray(0, 16)) === SQLITE_MAGIC) return "sqlite";
  if (head[0] === 0x50 && head[1] === 0x4b) return "xlsx"; // "PK": a zip
  const ext = (/\.([^./]+)$/.exec(path)?.[1] ?? "").toLowerCase();
  if (["csv", "tsv", "txt"].includes(ext)) return "csv";
  if (ext === "xls") return "an .xls is the old Excel format: save it as .xlsx";
  if (["db", "sqlite", "sqlite3", "db3"].includes(ext)) return "it is named as SQLite but has no SQLite header";
  return "it is not a CSV, TSV, .xlsx or SQLite file";
}
/** A file named on the command line (`harbor ui data FILE`), as a source for this run only; a string says why it cannot be one. */
export function sessionSource(path: string, head: Uint8Array, taken: readonly string[]): Source | string {
  if (!path.startsWith("/")) return `${path}: the path must be absolute`;
  const kind = kindOf(path, head);
  if (!isKind(kind)) return `${path}: ${kind}`;
  const stem = basename(path).replace(/\.[^.]*$/, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") || "file";
  let id = stem;
  for (let n = 2; taken.includes(id); n++) id = `${stem}-${String(n)}`; // a register id keeps its name; the file takes the next
  return { id, kind, path, note: "opened from the command line, this run only" };
}
/** The register with the run's command-line files after its own rows. */
export const withSession = (reg: Register, extra: readonly Source[]): Register => ({ ...reg, sources: [...reg.sources, ...extra] });

/** Reads the register text: `id <TAB> kind <TAB> path [<TAB> note]`, `#` comments; `~/` is the home directory. */
export function parseRegister(text: string, file: string, home: string): Register {
  const sources: Source[] = [];
  const problems: string[] = [];
  text.split("\n").forEach((raw, i) => {
    const line = raw.replace(/\r$/, "");
    if (line.trim() === "" || line.startsWith("#")) return;
    const [id = "", kind = "", rawPath = "", note = ""] = line.split("\t");
    const path = rawPath.startsWith("~/") ? `${home}/${rawPath.slice(2)}` : rawPath;
    const why = rowProblem(id, kind, path, sources);
    if (why !== null) problems.push(`line ${String(i + 1)}: ${why}`);
    else if (isKind(kind)) sources.push({ id, kind, path, note });
  });
  return { file, sources, problems };
}

/** The register on disk. A file that is missing or cannot be read is an empty register whose problem says which. */
export async function loadRegister(file: string, home: string): Promise<Register> {
  const f = Bun.file(file);
  if (!(await f.exists())) return { file, sources: [], problems: [`${file} is not a file (HARBOR_STATUS_CONSOLE_DATA names it)`] };
  try { return parseRegister(await f.text(), file, home); }
  catch (e) { return { file, sources: [], problems: [`could not read ${file}: ${String(e).slice(0, 160)}`] }; }
}

/** The page's query string, clamped: a page number, a sort column, a direction and a filter. */
export function queryOf(params: URLSearchParams): Query {
  const raw = params.get("page") ?? "";
  return {
    page: /^\d{1,12}$/.test(raw) ? Math.min(Number(raw), MAX_PAGE) : 0, // digits only: parseInt would read 1e9 as 1
    sort: (params.get("sort") ?? "").slice(0, 256),
    desc: params.get("dir") === "desc",
    filter: (params.get("q") ?? "").slice(0, MAX_FILTER),
  };
}

function rawText(v: unknown): string {
  if (v === null || v === undefined) return "";
  if (v instanceof Date) return Number.isNaN(v.getTime()) ? "" : v.toISOString();
  if (v instanceof Uint8Array) return `<${String(v.byteLength)} bytes>`;
  if (typeof v === "string") return v;
  if (typeof v === "number" || typeof v === "boolean" || typeof v === "bigint") return String(v);
  return JSON.stringify(v);
}
/** A cell as the page prints it: empty for null, ISO for a date, a size for a blob, and never longer than MAX_CELL. */
export function cellText(v: unknown): string {
  const s = rawText(v);
  return s.length > MAX_CELL ? `${s.slice(0, MAX_CELL)}…` : s;
}

// The delimiter is whichever of `,` `;` TAB the header line has most of.
function delimiterOf(text: string): string {
  const nl = text.indexOf("\n");
  const head = nl < 0 ? text : text.slice(0, nl);
  const count = (d: string) => head.split(d).length;
  return [",", ";", "\t"].reduce((best, d) => (count(d) > count(best) ? d : best), ",");
}
// Excel's "CSV UTF-8" starts with a byte-order mark.
const withoutBom = (input: string) => (input.startsWith("\uFEFF") ? input.slice(1) : input);
// The quoted field that opens at `start`: its value, doubled quotes as one, and the index just past its closing quote.
function quotedField(text: string, start: number): [string, number] {
  let value = "";
  let i = start + 1;
  while (i < text.length) {
    const c = text.charAt(i);
    if (c !== '"') { value += c; i++; }
    else if (text.charAt(i + 1) === '"') { value += '"'; i += 2; }
    else return [value, i + 1];
  }
  return [value, i];
}
// Where an unquoted field ends: the next delimiter or newline.
function fieldEnd(text: string, from: number, delim: string): number {
  let j = from;
  while (j < text.length) {
    const c = text.charAt(j);
    if (c === delim || c === "\n") break;
    j++;
  }
  return j;
}
/** RFC 4180 CSV: quoted fields, doubled quotes, CRLF; the delimiter is whichever of `,` `;` TAB the header line has most of. */
export function parseCsv(input: string): string[][] {
  const text = withoutBom(input);
  const delim = delimiterOf(text);
  const rows: string[][] = [];
  let row: string[] = [];
  let i = 0;
  while (i < text.length) {
    let cell = "";
    if (text.charAt(i) === '"') { const [value, next] = quotedField(text, i); cell = value; i = next; } // a quote opens a field only at its start
    const end = fieldEnd(text, i, delim);
    cell += text.slice(i, end);
    i = end + 1;
    if (text.charAt(end) === delim) { row.push(cell); continue; }
    row.push(cell.replace(/\r$/, "")); rows.push(row); row = [];
  }
  if (row.length > 0) { row.push(""); rows.push(row); } // a delimiter at the very end: one empty cell after it
  return rows;
}

const pagesOf = (total: number) => Math.max(1, Math.ceil(total / PAGE_ROWS));
const COLLATOR = new Intl.Collator(undefined, { numeric: true, sensitivity: "base" }); // built once: localeCompare with options builds one a call
const compare = COLLATOR.compare;

/** A CSV or a sheet as text: a header for every column, every row as wide as the widest. */
export interface Table { readonly columns: readonly string[]; readonly rows: readonly (readonly string[])[] }
/** A matrix as a Table: unnamed headers become `column N`, short rows are padded. */
export function matrixTable(m: Matrix): Table {
  const [head = [], ...body] = m;
  const columns = head.map((h, i) => cellText(h) || `column ${String(i + 1)}`);
  let width = columns.length;
  for (const r of body) width = Math.max(width, r.length); // a loop: a spread of a million rows overflows the stack
  while (columns.length < width) columns.push(`column ${String(columns.length + 1)}`);
  return { columns, rows: body.map((r) => columns.map((_, i) => cellText(r[i]))) };
}
/** A page of a matrix (CSV or sheet): filter on any cell, sort on a column the header names, then slice. */
export const matrixPage = (m: Matrix, q: Query): TablePage => tablePage(matrixTable(m), q);
/** A page of a table: filter on any cell, sort on a column it has, then slice. */
export function tablePage(t: Table, q: Query): TablePage {
  const { columns } = t;
  let rows = t.rows;
  const needle = q.filter.toLowerCase();
  if (needle) rows = rows.filter((r) => r.some((c) => c.toLowerCase().includes(needle)));
  const col = columns.indexOf(q.sort);
  const query = col >= 0 ? q : { ...q, sort: "" };
  if (col >= 0) rows = [...rows].sort((a, b) => (q.desc ? -1 : 1) * compare(a[col] ?? "", b[col] ?? "")); // a copy: the table is cached
  const pages = pagesOf(rows.length);
  const page = Math.min(q.page, pages - 1);
  return { columns, rows: rows.slice(page * PAGE_ROWS, (page + 1) * PAGE_ROWS), total: rows.length, page, pages, query: { ...query, page } };
}

const qi = (name: string) => `"${name.replaceAll('"', '""')}"`; // a SQLite identifier, quoted: only ever a name the database listed

/** The tables and views a SQLite database lists, its own sqlite_ tables left out. */
export function sqliteTables(db: Database): string[] {
  const rows = db.query("SELECT name FROM sqlite_master WHERE type IN ('table','view') AND name NOT LIKE 'sqlite\\_%' ESCAPE '\\' ORDER BY name").values();
  return rows.map((r) => cellText(r[0]));
}

// The filter as a WHERE over every column, the text bound as ?1: `%` and `_` in it are literal.
function filterOf(columns: readonly string[], filter: string): { where: string; params: string[] } {
  if (!filter) return { where: "", params: [] };
  const like = `%${filter.replace(/[\\%_]/g, (c) => `\\${c}`)}%`;
  return { where: `WHERE ${columns.map((c) => `CAST(${qi(c)} AS TEXT) LIKE ?1 ESCAPE '\\'`).join(" OR ")}`, params: [like] };
}
// The rows a page counts from; a filtered count stops one past COUNT_CAP.
function countOf(db: Database, table: string, where: string, params: string[]): number {
  const counting = where ? `SELECT count(*) FROM (SELECT 1 FROM ${qi(table)} ${where} LIMIT ${String(COUNT_CAP + 1)})` : `SELECT count(*) FROM ${qi(table)}`;
  return Number(db.query(counting).values(...params)[0]?.[0] ?? 0);
}
/** A page of one SQLite table. The table must be one sqliteTables listed; the sort must be one of its columns. */
export function sqlitePage(db: Database, table: string, q: Query): TablePage | null {
  if (!sqliteTables(db).includes(table)) return null; // guard:data-table
  // table_xinfo lists generated columns too (table_info does not); the select names them, so cells line up with headers
  const columns = db.query(`PRAGMA table_xinfo(${qi(table)})`).values().filter((r) => r[6] !== 1).map((r) => cellText(r[1]));
  const sort = columns.includes(q.sort) ? q.sort : ""; // guard:data-sort
  const { where, params } = filterOf(columns, q.filter);
  const counted = countOf(db, table, where, params);
  const total = where ? Math.min(counted, COUNT_CAP) : counted; // an unfiltered count is cheap and every row stays reachable
  const pages = pagesOf(total);
  const page = Math.min(q.page, pages - 1);
  const order = sort ? `ORDER BY ${qi(sort)} ${q.desc ? "DESC" : "ASC"}` : "";
  const rows = total === 0 ? [] : db.query(`SELECT ${columns.map(qi).join(", ")} FROM ${qi(table)} ${where} ${order} LIMIT ${String(PAGE_ROWS)} OFFSET ${String(page * PAGE_ROWS)}`)
    .values(...params).map((r) => r.map(cellText));
  return { columns, rows, total, page, pages, query: { ...q, sort, page }, more: total < counted };
}

/** The one table a CSV holds is named after its file. */
export const csvTable = (s: Source) => basename(s.path).replace(/\.[^.]*$/, "") || "rows";

/** A SQLite file, opened read only: a write through it is refused by SQLite itself. */
export const openReadOnly = (path: string) => new Database(path, { readonly: true });
/** Why a source cannot be read right now, or null; CSV and Excel are read whole, so past `max` bytes they are not. */
export async function unreadable(s: Source, max = MAX_FILE_BYTES): Promise<string | null> {
  const f = Bun.file(s.path);
  if (!(await f.exists())) return `${s.path} does not exist`;
  if (s.kind !== "sqlite" && f.size > max) return `${s.path} is over ${String(Math.round(max / 1024 / 1024))} MB; load it into SQLite to browse it`;
  return null;
}

/** What one source offers: its table names, or why it cannot be read. */
export type Listing = { readonly tables: readonly string[] } | { readonly error: string };
/** One table's page, or why there is none. */
export type Paged = { readonly page: TablePage } | { readonly error: string; readonly missing?: true };

/** Reads the sheet names and sheets of an .xlsx; given, so the tests and the server can each pass theirs. */
export interface Sheets { names(path: string): Promise<string[]>; read(path: string, sheet: string): Promise<Matrix> }

/** The tables of a source. */
export async function tablesOf(s: Source, sheets: Sheets): Promise<Listing> {
  const why = await unreadable(s);
  if (why) return { error: why };
  try {
    if (s.kind === "sqlite") { const db = openReadOnly(s.path); try { return { tables: sqliteTables(db) }; } finally { db.close(); } }
    if (s.kind === "csv") return { tables: [csvTable(s)] };
    return { tables: await sheetNames(s, sheets) };
  } catch (e) { return { error: `could not read ${s.path}: ${String(e).slice(0, 160)}` }; }
}

// The last CSV or sheet read, as a table, kept per reader: a page click parses nothing until the file's bytes change.
const lastTables = new WeakMap<Sheets, { readonly key: string; readonly table: Table }>();
async function fileTable(s: Source, table: string, sheets: Sheets): Promise<Table> {
  const bytes = await Bun.file(s.path).bytes();
  const key = [s.path, table, String(Bun.hash(bytes))].join("\0"); // the bytes, not size and mtime: a copy can keep both
  const hit = lastTables.get(sheets);
  if (hit?.key === key) return hit.table; // a table cache hit
  const m = s.kind === "csv" ? parseCsv(new TextDecoder().decode(bytes)) : await sheets.read(s.path, table);
  const fresh = { key, table: matrixTable(m) };
  lastTables.set(sheets, fresh);
  return fresh.table;
}
// A workbook's sheet names, kept the same way: listing them parses every sheet.
const lastNames = new WeakMap<Sheets, { readonly key: string; readonly names: string[] }>();
async function sheetNames(s: Source, sheets: Sheets): Promise<string[]> {
  const key = [s.path, String(Bun.hash(await Bun.file(s.path).bytes()))].join("\0");
  const hit = lastNames.get(sheets);
  if (hit?.key === key) return hit.names; // a names cache hit
  const fresh = { key, names: await sheets.names(s.path) };
  lastNames.set(sheets, fresh);
  return fresh.names;
}

/** A page of one table of a source; the table must be one the source lists. */
export async function pageOf(s: Source, table: string, q: Query, sheets: Sheets): Promise<Paged> {
  const listing = await tablesOf(s, sheets);
  if ("error" in listing) return listing;
  if (!listing.tables.includes(table)) return { error: `${s.id} has no table ${table}`, missing: true }; // guard:data-table
  try {
    if (s.kind === "sqlite") {
      const db = openReadOnly(s.path);
      try { const p = sqlitePage(db, table, q); return p ? { page: p } : { error: `${s.id} has no table ${table}`, missing: true }; } finally { db.close(); }
    }
    return { page: tablePage(await fileTable(s, table, sheets), q) };
  } catch (e) { return { error: `could not read ${table} in ${s.path}: ${String(e).slice(0, 160)}` }; }
}
