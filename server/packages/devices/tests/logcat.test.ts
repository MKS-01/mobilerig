import { expect, test } from "bun:test";
import { parseLogcat } from "../src/android/logcat.ts";

test("reads an epoch line, cuts it to the wire's limit, and skips headers", () => {
  expect(
    parseLogcat("  1734412345.123  1234  1256 E MovieShelf  : TypeError: x is not a function"),
  ).toEqual({
    t: 1734412345123,
    level: "E",
    tag: "MovieShelf",
    pid: 1234,
    msg: "TypeError: x is not a function",
  });
  expect(parseLogcat(`1.000 1 1 D T: ${"a".repeat(5000)}`)?.msg.length).toBe(1000);
  expect(parseLogcat("--------- beginning of main")).toBeNull();
});
