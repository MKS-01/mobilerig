/** Yields each NAL unit (without its start code) in an Annex-B buffer. */
export function* nalUnits(annexb: Uint8Array): Generator<Uint8Array> {
  let start = -1;
  let i = 0;
  while (i + 2 < annexb.byteLength) {
    if (annexb[i] === 0 && annexb[i + 1] === 0 && annexb[i + 2] === 1) {
      if (start >= 0) yield trimZeros(annexb.subarray(start, i));
      i += 3;
      start = i;
    } else {
      i++;
    }
  }
  if (start >= 0 && start < annexb.byteLength) yield annexb.subarray(start);
}

// A 4-byte start code leaves a trailing 0x00 on the previous NAL.
function trimZeros(nal: Uint8Array): Uint8Array {
  let end = nal.byteLength;
  while (end > 0 && nal[end - 1] === 0) end--;
  return nal.subarray(0, end);
}
