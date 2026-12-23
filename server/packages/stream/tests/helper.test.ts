import { expect, test } from "bun:test";
import { existsSync, statSync } from "node:fs";
import { join } from "node:path";
import type { EncodedFrame } from "../src/flv.ts";
import { helperFrames, type SizedFrame } from "../src/helper.ts";

const built = join(import.meta.dir, "../../../../native/mml-helper/.build");
// The newest build: a stale one would test yesterday's code.
const helper = ["release", "debug"]
  .map((c) => join(built, c, "mml-helper"))
  .filter(existsSync)
  .sort((a, b) => statSync(b).mtimeMs - statSync(a).mtimeMs)[0];

// Needs `make helper`, and a Mac's video encoder.
test.skipIf(!helper)("each picture comes out before the next goes in, at any size", async () => {
  const got: EncodedFrame[] = [];
  let arrived = () => {};
  async function* pictures(): AsyncGenerator<SizedFrame> {
    for (const [width, height] of [
      [720, 1600],
      [720, 1600],
      [1600, 720], // turned
      [1600, 720],
    ] as const) {
      const before = got.length;
      const next = new Promise<void>((r) => {
        arrived = r;
      });
      yield { width, height, rgb: new Uint8Array(width * height * 3).fill(before * 60) };
      // An encoder that held it back would leave this waiting for ever.
      await next;
    }
  }
  for await (const f of helperFrames(helper as string, pictures(), 1600)) {
    got.push(f);
    arrived();
  }
  expect(got.map((f) => f.key)).toEqual([true, false, true, false]);
  // Baseline, as docs/PROTOCOL.md promises: profile_idc 66 in the SPS after the start code.
  expect([...(got[0]?.annexb.subarray(0, 6) ?? [])]).toEqual([0, 0, 0, 1, 0x27, 66]);
});

test.skipIf(!helper)(
  "closing stops the pictures being pulled, and a failing source is heard",
  async () => {
    const picture = { width: 64, height: 64, rgb: new Uint8Array(64 * 64 * 3) };
    let pulled = 0;
    async function* forever() {
      for (;;) {
        pulled++;
        yield picture;
        await Bun.sleep(5);
      }
    }
    for await (const _ of helperFrames(helper as string, forever(), 1600)) break;
    await Bun.sleep(50);
    const after = pulled;
    await Bun.sleep(100);
    expect(pulled).toBe(after);

    async function* failing() {
      yield picture;
      throw new Error("the screen went away");
    }
    const read = async () => {
      for await (const _ of helperFrames(helper as string, failing(), 1600)) {
      }
    };
    await expect(read()).rejects.toThrow("the screen went away");
  },
);
