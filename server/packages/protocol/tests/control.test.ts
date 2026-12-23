import { expect, test } from "bun:test";
import {
  decodeVideoFrame,
  encodeVideoFrame,
  Hello,
  LIMITS,
  parseControl,
  VIDEO_FRAME,
} from "../src/index.ts";

const ok = (m: object) => parseControl(JSON.stringify(m)).ok;

test("refuses a message that is unknown, padded, oversized, binary or not JSON", () => {
  expect(ok({ type: "ping", id: 1 })).toBe(true);
  expect(ok({ type: "shell", cmd: "rm -rf /" })).toBe(false);
  expect(ok({ type: "ping", id: 1, cmd: "x" })).toBe(false);
  const big = JSON.stringify({ type: "ping", id: 1, pad: "x".repeat(LIMITS.controlMessageBytes) });
  expect(parseControl(big)).toEqual({ ok: false, reason: "message too large" });
  expect(parseControl(new Uint8Array([1, 2])).ok).toBe(false);
  expect(parseControl("{nope").ok).toBe(false);
});

test("names the rig by callsign only", () => {
  const hello = { protocol: 1, daemon: "mmld", version: "0.0.0", rig: "rig-alpha" };
  expect(Hello.safeParse(hello).success).toBe(true);
  expect(Hello.safeParse({ ...hello, rig: "Someones-MacBook-Pro.local" }).success).toBe(false);
});

test("a video frame survives the round trip, and a bad one is refused", () => {
  const data = new Uint8Array([0, 0, 0, 1, 0x65, 0x88]);
  const enc = encodeVideoFrame({ key: true, captureUs: 1_797_000_000_123_456, data });
  expect(decodeVideoFrame(enc)).toEqual({
    ok: true,
    value: { key: true, captureUs: 1_797_000_000_123_456, data },
  });
  const badKind = enc.slice();
  badKind[0] = 9;
  const badFlags = enc.slice();
  badFlags[1] = 0b10;
  const empty = new Uint8Array(VIDEO_FRAME.headerBytes);
  const oversized = new Uint8Array(LIMITS.videoFrameBytes + 1);
  for (const bad of [badKind, badFlags, empty, oversized]) {
    expect(decodeVideoFrame(bad).ok).toBe(false);
  }
});

test("refuses a touch off the screen, a bad finger id or a bad key", () => {
  const touch = { type: "touch", id: 0, x: 0.5, y: 0.25, down: true };
  expect(ok(touch)).toBe(true);
  for (const bad of [{ x: 1.5 }, { id: 10 }, { cmd: "rm" }]) {
    expect(ok({ ...touch, ...bad })).toBe(false);
  }
  for (const key of ["", "a".repeat(25), "\u0000"]) expect(ok({ type: "key", key })).toBe(false);
});

test("refuses a log batch with an unknown level, too much text or too many lines", () => {
  const line = { t: 1, level: "I", tag: "MovieShelf", pid: 42, msg: "hello" };
  const log = (lines: object[]) => ok({ type: "log", lines });
  expect(log([line, line])).toBe(true);
  for (const bad of [{ level: "X" }, { msg: "a".repeat(1001) }, { extra: 1 }]) {
    expect(log([{ ...line, ...bad }])).toBe(false);
  }
  expect(log(Array.from({ length: 201 }, () => line))).toBe(false);
});

test("refuses a URL that could break out of the device shell, a bad package or action", () => {
  expect(ok({ type: "openUrl", url: "movieshelf://film/nosferatu?a=b&c=d#x" })).toBe(true);
  for (const url of [
    "https://x.y/'; reboot; '",
    'https://x.y/"a"',
    "https://x.y/`id`",
    "https://x.y/a b",
    "https://x.y/a\\nb",
    "no-scheme-here",
    `https://x.y/${"a".repeat(2001)}`,
  ]) {
    expect(ok({ type: "openUrl", url })).toBe(false);
  }
  const app = { type: "app", action: "launch", package: "dev.mml.movieshelf" };
  expect(ok(app)).toBe(true);
  for (const bad of [{ package: "a; rm -rf /" }, { package: "nodots" }, { action: "install" }]) {
    expect(ok({ ...app, ...bad })).toBe(false);
  }
  expect(ok({ type: "rotate", to: "upside-down" })).toBe(false);
});
