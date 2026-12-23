import { existsSync } from "node:fs";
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
  // Checked first: the error from starting a missing file carries its full path to the Mac.
  if (!existsSync(helper)) {
    throw new Error("The rig has no mml-helper. Press Check every step again on the rig.");
  }
  const proc = Bun.spawn([helper, "encode", "--box", String(box)], {
    stdin: "pipe",
    stdout: "pipe",
    stderr: "inherit",
  });
  let closed = false;
  let failed: Error | undefined;
  void (async () => {
    const head = new DataView(new ArrayBuffer(8));
    try {
      for await (const { width, height, rgb } of pictures) {
        if (closed) break; // nobody is watching: stop pulling pictures
        // The helper reads exactly this many bytes; any other length would shift all that follows.
        if (rgb.byteLength !== width * height * 3) continue;
        head.setUint32(0, width);
        head.setUint32(4, height);
        proc.stdin.write(new Uint8Array(head.buffer));
        proc.stdin.write(rgb);
        await proc.stdin.flush();
      }
    } catch (e) {
      // Kept for the reader below: closing stdin alone would end the stream as if all were well.
      failed = e as Error;
    } finally {
      try {
        await proc.stdin.end();
      } catch {}
    }
  })();
  const parser = new ScrcpyVideo();
  try {
    for await (const chunk of proc.stdout) yield* parser.push(chunk);
    if (failed) throw failed;
    const code = await proc.exited;
    if (code !== 0) throw new Error(`mml-helper exited with ${code}`);
  } finally {
    closed = true;
    proc.kill();
  }
}
