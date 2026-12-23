import type { EncodedFrame } from "./flv.ts";
import { ScrcpyVideo } from "./scrcpy.ts";

/** A raw RGB picture of known size: what a screen-capture source yields. */
export interface SizedFrame {
  width: number;
  height: number;
  rgb: Uint8Array;
}

/**
 * Encodes pictures with `mml-helper encode`, on the rig's media engine. The size may change between
 * pictures (the device rotated): the helper starts a new encoder, which opens with a key frame.
 */
export async function* helperFrames(
  helper: string,
  pictures: AsyncIterable<SizedFrame>,
  box: number,
): AsyncGenerator<EncodedFrame> {
  const proc = Bun.spawn([helper, "encode", "--box", String(box)], {
    stdin: "pipe",
    stdout: "pipe",
    stderr: "inherit",
  });
  void (async () => {
    const head = new DataView(new ArrayBuffer(8));
    try {
      for await (const { width, height, rgb } of pictures) {
        // The helper reads exactly this many bytes; any other length would shift all that follows.
        if (rgb.byteLength !== width * height * 3) continue;
        head.setUint32(0, width);
        head.setUint32(4, height);
        proc.stdin.write(new Uint8Array(head.buffer));
        proc.stdin.write(rgb);
        await proc.stdin.flush();
      }
    } catch (e) {
      // Say why, or the stream just stops: closing stdin makes the helper exit cleanly.
      console.error(`encoder input failed: ${(e as Error).message}`);
    } finally {
      try {
        await proc.stdin.end();
      } catch {}
    }
  })();
  const parser = new ScrcpyVideo();
  try {
    for await (const chunk of proc.stdout) yield* parser.push(chunk);
    const code = await proc.exited;
    if (code !== 0) throw new Error(`mml-helper exited with ${code}`);
  } finally {
    proc.kill();
  }
}
