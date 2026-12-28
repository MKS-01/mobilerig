import {keep, type Product} from './products';

// DummyJSON: a free, open-source shop API with real photos. Nothing about you is sent, only which page is wanted.
const host = 'https://dummyjson.com/products';
const fields = 'title,description,price,rating,stock,thumbnail,images,reviews';
const firstId = 1_000_000;

export const categories = [
  {slug: 'smartphones', name: 'Phones'},
  {slug: 'laptops', name: 'Laptops'},
  {slug: 'mens-watches', name: 'Watches'},
  {slug: 'womens-bags', name: 'Bags'},
  {slug: 'mens-shoes', name: 'Shoes'},
  {slug: 'furniture', name: 'Furniture'},
  {slug: 'sunglasses', name: 'Sunglasses'},
  {slug: 'kitchen-accessories', name: 'Kitchen'},
];

type Sent = {
  total: number;
  products: {
    id: number;
    title: string;
    description: string;
    price: number;
    rating: number;
    stock: number;
    thumbnail: string;
    images: string[];
    reviews: {rating: number; comment: string; reviewerName: string}[];
  }[];
};

export type Place = {
  category?: string;
  search?: string;
  skip: number;
  /** The shop has 194 products. Past the last one it starts again, as copies with numbers of their own. */
  round: number;
};

export const pageSize = 30;

/** One page of the shop. `delay` has the server wait that many milliseconds before it answers. */
export const fetchPage = async ({category, search, skip, round}: Place, delay: number, signal: AbortSignal) => {
  const path = search ? `/search?q=${encodeURIComponent(search)}&` : category ? `/category/${category}?` : '?';
  const answer = await fetch(`${host}${path}limit=${pageSize}&skip=${skip}&select=${fields}${delay ? `&delay=${delay}` : ''}`, {signal});
  if (!answer.ok) throw new Error(`The shop answered ${answer.status}`);
  const sent = (await answer.json()) as Sent;
  const items = sent.products.map(
    (p): Product =>
      keep({
        id: firstId + round * 1000 + p.id,
        kind: 0,
        hue: 0,
        name: p.title,
        price: p.price,
        stars: p.rating,
        ratings: p.stock,
        photo: p.thumbnail,
        photos: p.images,
        about: p.description,
        reviews: p.reviews.map(r => ({who: r.reviewerName, stars: r.rating, words: r.comment})),
      }),
  );
  return {items, total: sent.total};
};
