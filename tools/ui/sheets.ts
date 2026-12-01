// sheets.ts (harbor#1661) — the Data tab's .xlsx reader: read-excel-file (MIT, pinned in package.json), each sheet by its name.
// npm's `xlsx` is not used: its registry release is 0.18.5, inside two high-severity advisories, and its fixes ship off-registry.
// read-excel-file inflates the whole workbook and has no size limit, so the zip's own directory is read first (a 30 MB sheet took 11 s).
import readExcelFile, { readSheet } from "read-excel-file/node";
import type { Matrix, Sheets } from "./data.ts";

/** Past this many bytes unpacked, a workbook is refused before it is inflated. */
export const MAX_INFLATED = 16 * 1024 * 1024;

/** The sum of a zip's uncompressed entry sizes, read from its central directory without inflating; null when it is not a zip. */
export function inflatedSize(buf: Uint8Array): number | null {
  const dv = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  for (let i = buf.length - 22; i >= Math.max(0, buf.length - 65_557); i--) {
    if (dv.getUint32(i, true) !== 0x06054b50) continue; // the end-of-central-directory record
    let p = dv.getUint32(i + 16, true);
    let total = 0;
    for (let n = dv.getUint16(i + 10, true); n > 0; n--) {
      if (p + 46 > buf.length || dv.getUint32(p, true) !== 0x02014b50) return null;
      total += dv.getUint32(p + 24, true);
      p += 46 + dv.getUint16(p + 28, true) + dv.getUint16(p + 30, true) + dv.getUint16(p + 32, true);
    }
    return total;
  }
  return null;
}
/** Why a workbook will not be inflated, or null. */
export function workbookProblem(buf: Uint8Array, max = MAX_INFLATED): string | null {
  const size = inflatedSize(buf);
  if (size === null) return "it is not an .xlsx (no zip directory)";
  return size > max ? `it unpacks to ${String(Math.round(size / 1024 / 1024))} MB, over ${String(Math.round(max / 1024 / 1024))} MB; load it into SQLite to browse it` : null;
}
async function workbook(path: string): Promise<Buffer> {
  const buf = Buffer.from(await Bun.file(path).arrayBuffer());
  const why = workbookProblem(buf);
  if (why) throw new Error(why);
  return buf;
}

/** The sheet names and the sheets of an .xlsx file, as data.ts reads them. */
export const SHEETS: Sheets = {
  async names(path: string): Promise<string[]> { return (await readExcelFile(await workbook(path))).map((s) => s.sheet); },
  async read(path: string, sheet: string): Promise<Matrix> { return await readSheet(await workbook(path), sheet); },
};
