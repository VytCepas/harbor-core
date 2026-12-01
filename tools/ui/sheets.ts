// sheets.ts (harbor#1661) — the Data tab's .xlsx reader: read-excel-file (MIT, pinned in package.json), each sheet by its name.
// npm's `xlsx` is not used: its registry release is 0.18.5, inside two high-severity advisories, and its fixes ship off-registry.
// read-excel-file inflates every entry it finds with no size limit (a 30 MB sheet took 11 s), listed or not, so each listed entry is
// inflated here under a cap and the reader is given a zip rebuilt from those entries alone.
import { inflateRawSync } from "node:zlib";
import readExcelFile, { readSheet } from "read-excel-file/node";
import type { Matrix, Sheets } from "./data.ts";

/** Past this many bytes unpacked, a workbook is refused before read-excel-file sees it. */
export const MAX_INFLATED = 16 * 1024 * 1024;

const EOCD = 0x06054b50; // end of central directory
const CDH = 0x02014b50; // a central directory header
const LFH = 0x04034b50; // a local file header
function eocdOffset(dv: DataView): number {
  for (let i = dv.byteLength - 22; i >= Math.max(0, dv.byteLength - 65_557); i--) if (dv.getUint32(i, true) === EOCD) return i;
  return -1;
}
interface Entry { readonly name: Uint8Array; readonly data: Uint8Array }
// One entry, inflated for real with at most `room` bytes of output (the directory's size fields are not trusted); null when over it.
function entryData(buf: Uint8Array, dv: DataView, p: number, room: number): Uint8Array | null {
  const method = dv.getUint16(p + 10, true);
  const packed = dv.getUint32(p + 20, true);
  const local = dv.getUint32(p + 42, true);
  if (local + 30 > buf.length || dv.getUint32(local, true) !== LFH) throw new Error("a zip entry points past its file");
  const start = local + 30 + dv.getUint16(local + 26, true) + dv.getUint16(local + 28, true);
  const data = buf.subarray(start, start + packed);
  if (method === 0) return data.length > room ? null : data;
  if (method !== 8) throw new Error(`a zip entry uses compression method ${String(method)}`);
  try { return inflateRawSync(data, { maxOutputLength: room + 1 }); } catch (e) {
    if ((e as { code?: unknown }).code === "ERR_BUFFER_TOO_LARGE") return null; // stopped by the cap; any other error is the file's
    throw e;
  }
}
// The entries the central directory lists, each inflated under what is left of `max`; `over` once past it; null with no directory.
function unpack(buf: Uint8Array, max: number): { entries: Entry[]; total: number; over: boolean } | null {
  const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  const end = eocdOffset(dv);
  if (end < 0) return null;
  let p = dv.getUint32(end + 16, true);
  const entries: Entry[] = [];
  let total = 0;
  for (let n = dv.getUint16(end + 10, true); n > 0; n--) {
    if (p + 46 > buf.length || dv.getUint32(p, true) !== CDH) throw new Error("its zip directory is damaged");
    const data = entryData(buf, dv, p, max - total);
    if (data === null) return { entries, total: max + 1, over: true };
    entries.push({ name: buf.subarray(p + 46, p + 46 + dv.getUint16(p + 28, true)), data });
    total += data.length;
    if (total > max) return { entries, total, over: true }; // the inflate allows room + 1 bytes, so one past the cap lands here
    p += 46 + dv.getUint16(p + 28, true) + dv.getUint16(p + 30, true) + dv.getUint16(p + 32, true);
  }
  return { entries, total, over: false };
}
// A plain zip of these entries, stored: what the reader is given, so it reads only what was measured.
function storedZip(entries: readonly Entry[]): Uint8Array {
  const parts: Uint8Array[] = [];
  const dir: Uint8Array[] = [];
  let at = 0;
  for (const { name, data } of entries) {
    const crc = Bun.hash.crc32(data);
    const local = Buffer.alloc(30);
    local.writeUInt32LE(LFH, 0); local.writeUInt16LE(20, 4); local.writeUInt32LE(crc, 14);
    local.writeUInt32LE(data.length, 18); local.writeUInt32LE(data.length, 22); local.writeUInt16LE(name.length, 26);
    const head = Buffer.alloc(46);
    head.writeUInt32LE(CDH, 0); head.writeUInt16LE(20, 4); head.writeUInt16LE(20, 6); head.writeUInt32LE(crc, 16);
    head.writeUInt32LE(data.length, 20); head.writeUInt32LE(data.length, 24); head.writeUInt16LE(name.length, 28); head.writeUInt32LE(at, 42);
    parts.push(local, name, data);
    dir.push(head, name);
    at += 30 + name.length + data.length;
  }
  const size = dir.reduce((n, d) => n + d.length, 0);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(EOCD, 0); end.writeUInt16LE(entries.length, 8); end.writeUInt16LE(entries.length, 10);
  end.writeUInt32LE(size, 12); end.writeUInt32LE(at, 16);
  return Buffer.concat([...parts, ...dir, end]);
}
/** The bytes a zip unpacks to, counted by inflating each entry and stopping once past `max`; null when it is not a zip. */
export function inflatedSize(buf: Uint8Array, max = MAX_INFLATED): number | null {
  return unpack(buf, max)?.total ?? null;
}
/** Why a workbook will not be handed to the reader, or null. */
export function workbookProblem(buf: Uint8Array, max = MAX_INFLATED): string | null {
  try { cleanWorkbook(buf, max); return null; } catch (e) { return e instanceof Error ? e.message : String(e); }
}
/** The workbook rebuilt from the entries its directory lists, measured under `max`; it throws why when it will not be read. */
export function cleanWorkbook(buf: Uint8Array, max = MAX_INFLATED): Uint8Array {
  let u: ReturnType<typeof unpack>;
  try { u = unpack(buf, max); } catch (e) { throw new Error(`it is not a readable .xlsx: ${String(e).slice(0, 120)}`); }
  if (u === null) throw new Error("it is not an .xlsx (no zip directory)");
  if (u.over) throw new Error(`it unpacks to over ${String(Math.round(max / 1024 / 1024))} MB; load it into SQLite to browse it`);
  return storedZip(u.entries); // the reader walks the file's own entries, listed or not: it gets only these
}
async function workbook(path: string): Promise<Buffer> {
  return Buffer.from(cleanWorkbook(await Bun.file(path).bytes()));
}

/** The sheet names and the sheets of an .xlsx file, as data.ts reads them. */
export const SHEETS: Sheets = {
  async names(path: string): Promise<string[]> { return (await readExcelFile(await workbook(path))).map((s) => s.sheet); },
  async read(path: string, sheet: string): Promise<Matrix> { return await readSheet(await workbook(path), sheet); },
};
