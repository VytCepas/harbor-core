// data.ts (harbor#1661) — the Data tab: SQLite, CSV and Excel files the operator registered, read only, one page at a time.
// The page never names a file: a source is a register row, and a table, column or sort key is matched against what the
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
}
/** A matrix read from a CSV or a sheet: the first row is the header. */
export type Matrix = readonly (readonly unknown[])[];

export const PAGE_ROWS = 100;
const KINDS: readonly Kind[] = ["sqlite", "csv", "xlsx"];
const MAX_CELL = 300;
const MAX_FILTER = 200;
const MAX_PAGE = 1_000_000;
/** CSV and Excel are read whole; past this the operator is told to load the file into SQLite. */
export const MAX_FILE_BYTES = 64 * 1024 * 1024;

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
/** RFC 4180 CSV: quoted fields, doubled quotes, CRLF; the delimiter is whichever of `,` `;` TAB the header line has most of. */
export function parseCsv(input: string): string[][] {
  const text = withoutBom(input);
  const delim = delimiterOf(text);
  const rows: string[][] = [];
  let row: string[] = [];
  let cell = "";
  for (let i = 0; i < text.length; i++) {
    const c = text.charAt(i);
    if (c === '"' && cell === "") { const [value, next] = quotedField(text, i); cell = value; i = next - 1; } // a quote opens a field only at its start
    else if (c === delim) { row.push(cell); cell = ""; }
    else if (c === "\n") { row.push(cell.replace(/\r$/, "")); rows.push(row); row = []; cell = ""; }
    else cell += c;
  }
  if (cell !== "" || row.length > 0) { row.push(cell.replace(/\r$/, "")); rows.push(row); }
  return rows;
}

const pagesOf = (total: number) => Math.max(1, Math.ceil(total / PAGE_ROWS));
const compare = (a: string, b: string) => a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" });

/** A page of a matrix (CSV or sheet): filter on any cell, sort on a column the header names, then slice. */
export function matrixPage(m: Matrix, q: Query): TablePage {
  const [head = [], ...body] = m;
  const columns = head.map((h, i) => cellText(h) || `column ${String(i + 1)}`);
  const width = Math.max(columns.length, ...body.map((r) => r.length));
  while (columns.length < width) columns.push(`column ${String(columns.length + 1)}`);
  let rows = body.map((r) => columns.map((_, i) => cellText(r[i])));
  const needle = q.filter.toLowerCase();
  if (needle) rows = rows.filter((r) => r.some((c) => c.toLowerCase().includes(needle)));
  const col = columns.indexOf(q.sort);
  const query = col >= 0 ? q : { ...q, sort: "" };
  if (col >= 0) rows.sort((a, b) => (q.desc ? -1 : 1) * compare(a[col] ?? "", b[col] ?? ""));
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

/** A page of one SQLite table. The table must be one sqliteTables listed; the sort must be one of its columns. */
export function sqlitePage(db: Database, table: string, q: Query): TablePage | null {
  if (!sqliteTables(db).includes(table)) return null; // guard:data-table
  // table_xinfo lists generated columns too (table_info does not); the select names them, so cells line up with headers
  const columns = db.query(`PRAGMA table_xinfo(${qi(table)})`).values().filter((r) => r[6] !== 1).map((r) => cellText(r[1]));
  const sort = columns.includes(q.sort) ? q.sort : ""; // guard:data-sort
  const like = q.filter ? `%${q.filter.replace(/[\\%_]/g, (c) => `\\${c}`)}%` : "";
  const where = like ? `WHERE ${columns.map((c) => `CAST(${qi(c)} AS TEXT) LIKE ?1 ESCAPE '\\'`).join(" OR ")}` : "";
  const params = like ? [like] : [];
  const countRow = db.query(`SELECT count(*) FROM ${qi(table)} ${where}`).values(...params)[0];
  const total = Number(countRow?.[0] ?? 0);
  const pages = pagesOf(total);
  const page = Math.min(q.page, pages - 1);
  const order = sort ? `ORDER BY ${qi(sort)} ${q.desc ? "DESC" : "ASC"}` : "";
  const rows = db.query(`SELECT ${columns.map(qi).join(", ")} FROM ${qi(table)} ${where} ${order} LIMIT ${String(PAGE_ROWS)} OFFSET ${String(page * PAGE_ROWS)}`)
    .values(...params).map((r) => r.map(cellText));
  return { columns, rows, total, page, pages, query: { ...q, sort, page } };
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
    return { tables: await sheets.names(s.path) };
  } catch (e) { return { error: `could not read ${s.path}: ${String(e).slice(0, 160)}` }; }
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
    const m = s.kind === "csv" ? parseCsv(await Bun.file(s.path).text()) : await sheets.read(s.path, table);
    return { page: matrixPage(m, q) };
  } catch (e) { return { error: `could not read ${table} in ${s.path}: ${String(e).slice(0, 160)}` }; }
}
