export type Pictures = {
  count: number;
  failed: number;
  /** Milliseconds from asking for a picture to having it. */
  median: number;
  slowest: number;
};

let times: number[] | undefined;
let failed = 0;

export const pictureCame = (ms: number) => times?.push(ms);
export const pictureFailed = () => failed++;

/** Times every picture that comes until called. */
export const watchPictures = () => {
  const mine: number[] = [];
  times = mine;
  failed = 0;
  return (): Pictures => {
    times = undefined;
    const sorted = mine.sort((a, b) => a - b).map(Math.round);
    return {count: sorted.length, failed, median: sorted[sorted.length >> 1] ?? 0, slowest: sorted.at(-1) ?? 0};
  };
};
