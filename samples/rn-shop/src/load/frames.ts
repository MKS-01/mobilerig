export type Summary = {
  /** Frames a second. */
  fps: number;
  /** Frames that came later than one and a half of the usual gap, in percent. */
  late: number;
  /** The longest gap between two frames, in milliseconds. */
  worst: number;
};

export const summary = (gaps: number[]): Summary => {
  if (!gaps.length) return {fps: 0, late: 0, worst: 0};
  const usual = [...gaps].sort((a, b) => a - b)[Math.floor(gaps.length / 2)];
  const total = gaps.reduce((sum, gap) => sum + gap, 0);
  return {
    fps: Math.round((gaps.length / total) * 10_000) / 10,
    late: Math.round((gaps.filter(gap => gap > usual * 1.5).length / gaps.length) * 1000) / 10,
    worst: Math.round(Math.max(...gaps)),
  };
};

/** Counts JavaScript's own frames until called. */
export const watchScript = () => {
  const gaps: number[] = [];
  let last = performance.now();
  let next = requestAnimationFrame(function frame() {
    const now = performance.now();
    gaps.push(now - last);
    last = now;
    next = requestAnimationFrame(frame);
  });
  return () => {
    cancelAnimationFrame(next);
    return summary(gaps);
  };
};
