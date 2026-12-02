// json.ts (harbor#737) — reading the JSON a panel command printed. It is untrusted text from scripts and hooks, so it stays `unknown`
// and every field is read through these, never through a cast: a missing or wrong-typed field reads as undefined.

/** One JSON object: a row of a table panel, or a nested part of one. */
export type Obj = Readonly<Record<string, unknown>>;

/** True for a plain JSON object (not null, not an array). */
export function isObj(v: unknown): v is Obj {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

/** The rows of a table panel: a JSON array, each element an object (anything else reads as an empty row); not an array is no rows. */
export function rowsOf(json: unknown): Obj[] {
  return Array.isArray(json) ? json.map((v: unknown) => (isObj(v) ? v : {})) : [];
}

/** The value at a path of keys, or undefined where any step is not an object or lacks the key. */
export function at(v: unknown, ...path: readonly string[]): unknown {
  let cur = v;
  for (const k of path) {
    if (!isObj(cur) || !Object.hasOwn(cur, k)) return undefined;
    cur = Object.getOwnPropertyDescriptor(cur, k)?.value;
  }
  return cur;
}

/** The value at a path when it is a string, else undefined. */
export function str(v: unknown, ...path: readonly string[]): string | undefined {
  const x = at(v, ...path);
  return typeof x === "string" ? x : undefined;
}

/** The value at a path when it is a finite number, else undefined. */
export function num(v: unknown, ...path: readonly string[]): number | undefined {
  const x = at(v, ...path);
  return typeof x === "number" && Number.isFinite(x) ? x : undefined;
}

/** A cell's text: strings and finite numbers as they are, booleans as true/false, anything else (objects, null) as "". */
export function cell(v: unknown): string {
  if (typeof v === "string") return v;
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  return "";
}
