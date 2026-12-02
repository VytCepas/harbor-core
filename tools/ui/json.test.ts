// json.test.ts (harbor#737) — json.ts: untrusted command output read without casts. Each case names the mutant in tests/status/console/unit.test.sh that turns it red.
import { describe, expect, test } from "bun:test";
import { at, cell, isObj, num, rowsOf, str } from "./json.ts";

describe("isObj", () => {
  test("a plain object is one; an array, null and a string are not", () => { // mutant: isobj
    expect([isObj({}), isObj([]), isObj(null), isObj("x")]).toEqual([true, false, false, false]);
  });
});

describe("rowsOf", () => {
  test("not an array is no rows", () => { expect(rowsOf({ a: 1 })).toEqual([]); }); // mutant: rows-nonarray
  test("an element that is not an object reads as an empty row, so a table keeps its row count", () => { // mutant: rowsof
    expect(rowsOf([1, { a: 1 }, null])).toEqual([{}, { a: 1 }, {}]);
  });
});

describe("at", () => {
  test("a path of keys reaches a nested value", () => { expect(at({ s: { b: "main" } }, "s", "b")).toBe("main"); }); // mutant: at-walk
  test("a step that is not an object, or lacks the key, is undefined", () => { // mutant: at-missing
    expect([at({ s: 1 }, "s", "b"), at({}, "x"), at(null, "x")]).toEqual([undefined, undefined, undefined]);
  });
  test("an inherited key is never read: the JSON did not carry it", () => { // mutant: hasown
    expect(at({}, "constructor")).toBeUndefined();
  });
});

describe("str, num, cell", () => {
  test("str takes only a string", () => { expect([str({ a: "x" }, "a"), str({ a: 1 }, "a")]).toEqual(["x", undefined]); }); // mutant: str
  test("num takes only a finite number", () => { expect([num({ a: 2 }, "a"), num({ a: "2" }, "a")]).toEqual([2, undefined]); }); // mutant: num
  test("a cell prints strings, numbers and booleans, and nothing for an object", () => { // mutant: cell
    expect([cell("a"), cell(3), cell(false), cell({ a: 1 }), cell(null)]).toEqual(["a", "3", "false", "", ""]);
  });
});
