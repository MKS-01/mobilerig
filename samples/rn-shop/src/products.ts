import {hues, kinds, pictures} from './assets/pictures';

export type Product = {
  id: number;
  kind: number;
  hue: number;
  name: string;
  price: number;
  stars: number;
  ratings: number;
  /** Only from the online shop: a small picture for lists, large ones for its page, and the words that came with it. */
  photo?: string;
  photos?: string[];
  about?: string;
  reviews?: Review[];
};

export type Review = {who: string; stars: number; words: string};

export const callsigns = [
  'Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf', 'Hotel', 'India', 'Juliett', 'Kilo', 'Lima', 'Mike',
  'November', 'Oscar', 'Papa', 'Quebec', 'Romeo', 'Sierra', 'Tango', 'Uniform', 'Victor', 'Whiskey', 'Xray', 'Yankee', 'Zulu',
];
export const kindNames = ['Trainers', 'Watches', 'Headphones', 'Lamps', 'Mugs', 'Chairs', 'Backpacks', 'Bottles'];
const base = [80, 240, 160, 60, 14, 180, 95, 22];

/** The same number for the same input on every device and run, so runs can be compared. */
export const hash = (n: number) => {
  let x = Math.imul(n ^ 0x9e3779b9, 0x85ebca6b);
  x = Math.imul(x ^ (x >>> 13), 0xc2b2ae35);
  return ((x ^ (x >>> 16)) >>> 0) / 2 ** 32;
};

export const largest = 10_000;

const make = (id: number): Product => {
  const kind = id % kinds.length;
  const hue = Math.floor(hash(id * 3) * hues.length);
  const word = kinds[kind];
  return {
    id,
    kind,
    hue,
    name: `${callsigns[Math.floor(hash(id) * callsigns.length)]} ${word} ${100 + (id % 900)}`,
    price: Math.round(base[kind] * (0.6 + hash(id * 7)) * 100) / 100,
    stars: Math.round((3 + hash(id * 11) * 2) * 10) / 10,
    ratings: Math.floor(hash(id * 13) * 4000),
  };
};

let made: Product[] = [];
export const products = (count: number) => {
  if (made.length < count) {
    made = Array.from({length: Math.min(count, largest)}, (_, id) => made[id] ?? make(id));
  }
  return made.length === count ? made : made.slice(0, count);
};

/** What the online shop has sent so far. Its numbers start far above the drawn ones. */
const online = new Map<number, Product>();
export const keep = (p: Product) => {
  online.set(p.id, p);
  return p;
};

export const product = (id: number): Product => {
  const drawn = Number.isInteger(id) && id >= 0 && id < largest ? id : 0;
  return online.get(id) ?? products(Math.max(made.length, drawn + 1))[drawn];
};

export const picture = (p: Product) => (p.photo ? {uri: p.photo} : pictures[p.kind][p.hue]);
