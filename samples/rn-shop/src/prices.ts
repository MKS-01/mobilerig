import {useEffect, useReducer} from 'react';
import {type Product, product} from './products';

// Prices that change while you look. Only the cards on screen listen, each to its own product.
const changed = new Map<number, {price: number; by: number}>();
const listeners = new Map<number, Set<() => void>>();

export const priceOf = (id: number) => changed.get(id)?.price ?? product(id).price;

const tell = (id: number) => listeners.get(id)?.forEach(redraw => redraw());

/** Gives `count` of these products a new price. */
export const changePrices = (count: number, among: Product[]) => {
  // About half of them on screen, or nobody would see the work.
  const seen = [...listeners.keys()];
  for (let n = 0; n < count && among.length; n++) {
    const isSeen = seen.length > 0 && Math.random() < 0.5;
    const id = isSeen ? seen[Math.floor(Math.random() * seen.length)] : among[Math.floor(Math.random() * among.length)].id;
    const price = Math.round(product(id).price * (0.85 + Math.random() * 0.3) * 100) / 100;
    const change = {price, by: price - priceOf(id)};
    changed.set(id, change);
    if (!listeners.has(id)) continue;
    tell(id);
    setTimeout(() => {
      if (changed.get(id) !== change) return;
      changed.set(id, {price, by: 0});
      tell(id);
    }, 600);
  }
};

/**
 * The price now, and by how much it changed in the last moment. Not useSyncExternalStore: that draws at once, every
 * time, and under full load React took FlashList's own updates on top of it for an endless loop.
 */
export const usePrice = (id: number, isShown = true) => {
  usePrices([id], isShown);
  return {price: priceOf(id), by: changed.get(id)?.by ?? 0};
};

/** Draws again when one of these prices changes. */
export const usePrices = (ids: number[], isShown = true) => {
  const [, redraw] = useReducer((n: number) => n + 1, 0);
  const key = ids.join();
  useEffect(() => {
    if (!isShown || !key) return;
    const all = key.split(',').map(Number);
    for (const id of all) listeners.set(id, (listeners.get(id) ?? new Set()).add(redraw));
    return () => {
      for (const id of all) {
        const mine = listeners.get(id);
        mine?.delete(redraw);
        if (!mine?.size) listeners.delete(id);
      }
    };
  }, [key, isShown]);
};

export const money = (value: number) => `$${value.toFixed(2)}`;
