import {useEffect, useRef} from 'react';
import {changePrices} from '../prices';
import type {Product} from '../products';
import {type Load, useStore} from '../store';

const megabyte = 1024 * 1024;
let held: Float64Array[] = [];

/** Puts the chosen load on the app for as long as the screen that uses this is there. */
export const usePressure = (on: boolean, items: Product[], {prices, busy}: Load) => {
  const among = useRef(items);
  among.current = items;

  useEffect(() => {
    if (!on || !prices) return;
    const each = Math.max(1, Math.round(prices / 20));
    const timer = setInterval(() => changePrices(each, among.current), (1000 * each) / prices);
    return () => clearInterval(timer);
  }, [on, prices]);

  useEffect(() => {
    if (!on || !busy) return;
    let next = requestAnimationFrame(function work() {
      const end = performance.now() + busy;
      while (performance.now() < end) {}
      next = requestAnimationFrame(work);
    });
    return () => cancelAnimationFrame(next);
  }, [on, busy]);
};

export const isMemoryHeld = (memory: number) => held.length * 4 >= memory;

/** Holds the chosen memory until less is chosen. Random numbers, since a system folds equal pages into almost nothing. */
export const useMemory = () => {
  const memory = useStore(s => (s.trial ?? s.load).memory);
  useEffect(() => {
    held = held.slice(0, memory / 4);
    const timer = setInterval(() => {
      if (held.length * 4 >= memory) return clearInterval(timer);
      const piece = new Float64Array((4 * megabyte) / 8);
      for (let n = 0; n < piece.length; n++) piece[n] = Math.random();
      held.push(piece);
    }, 30);
    return () => clearInterval(timer);
  }, [memory]);
};
