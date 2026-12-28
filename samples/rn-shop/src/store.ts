import {create} from 'zustand';
import type {Summary} from './load/frames';
import type {Pictures} from './load/pictures';

export type Load = {
  /** Drawn pictures inside the app, the same in every run, or an online shop with photos. */
  source: 'online' | 'drawn';
  /** How long the online shop waits before it answers, in milliseconds. */
  delay: number;
  /** How many products the catalogue holds. */
  products: number;
  list: 'flash' | 'flat';
  /** Price changes a second. */
  prices: number;
  /** Milliseconds of JavaScript work in every frame. */
  busy: number;
  /** Megabytes held on top of what the app needs. */
  memory: number;
  /** How long a run scrolls. */
  seconds: number;
};

export const choices: {[K in keyof Load]: Load[K][]} = {
  source: ['online', 'drawn'],
  delay: [0, 1000, 3000],
  products: [100, 1000, 10_000],
  list: ['flash', 'flat'],
  prices: [0, 20, 200],
  busy: [0, 4, 8, 16],
  memory: [0, 100, 300, 500],
  seconds: [5, 10, 30],
};

export type Result = {
  /** Metro's development JavaScript, several times slower: not to be compared with a run without Metro. */
  dev: boolean;
  load: Load;
  screen: Summary;
  script: Summary;
  pictures: Pictures;
  /** Milliseconds the scroll stood at the end, waiting for the next page. */
  waited: number;
};

type State = {
  load: Load;
  /** What a run started from a link uses in place of `load`, only while its page is open. */
  trial?: Load;
  results: Result[];
  cart: Record<number, number>;
  setLoad: (change: Partial<Load>) => void;
  setTrial: (trial?: Load) => void;
  addResult: (result: Result) => void;
  /** Adds to what is there; at zero the product leaves the cart. */
  put: (id: number, count: number) => void;
  empty: () => void;
};

export const useStore = create<State>()(set => ({
  load: {source: 'online', delay: 0, products: 1000, list: 'flash', prices: 0, busy: 0, memory: 0, seconds: 10},
  results: [],
  cart: {},
  setLoad: change => set(s => ({load: {...s.load, ...change}})),
  setTrial: trial => set({trial}),
  addResult: result => set(s => ({results: [result, ...s.results].slice(0, 20)})),
  put: (id, count) =>
    set(s => {
      const {[id]: had = 0, ...rest} = s.cart;
      return {cart: had + count > 0 ? {...rest, [id]: had + count} : rest};
    }),
  empty: () => set({cart: {}}),
}));

/** A link's words as load settings. Anything that is not one of the choices is left out. */
export const loadFrom = (words: Record<string, unknown>): Partial<Load> =>
  Object.fromEntries(
    Object.entries(choices).flatMap(([key, allowed]) => {
      const found = (allowed as (string | number)[]).find(choice => String(choice) === String(words[key]));
      return found === undefined ? [] : [[key, found]];
    }),
  );
