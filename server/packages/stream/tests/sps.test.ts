import { expect, test } from "bun:test";
import { escapeRbsp, unescapeRbsp, withLowLatencyVui } from "../src/sps.ts";

const hex = (s: string) => new Uint8Array(Buffer.from(s, "hex"));

// A real SPS from macOS VideoToolbox (baseline, 720x1600): no VUI, so decoders delay output.
const VIDEOTOOLBOX_SPS = hex("27420020ab405a064c80");
// The same SPS after the rewrite; ffmpeg's trace_headers reads max_num_reorder_frames = 0.
const REWRITTEN = hex("27420020ab405a064d00da08846a");

test("adds a no-reordering VUI to VideoToolbox's SPS, and leaves any other alone", () => {
  expect(withLowLatencyVui(VIDEOTOOLBOX_SPS)).toEqual(REWRITTEN);
  // One that has a VUI, one that can't be parsed, and High profile, whose fields are not read.
  for (const other of [REWRITTEN, hex("6742e01faa"), hex("6764001fac")]) {
    expect(withLowLatencyVui(other)).toEqual(other);
  }
});

test("emulation prevention round-trips bytes that would look like a start code", () => {
  const rbsp = hex("0000010000020000030000ff");
  const escaped = escapeRbsp(rbsp);
  expect(escaped).toEqual(hex("0000030100000302000003030000ff"));
  expect(unescapeRbsp(escaped)).toEqual(rbsp);
});
