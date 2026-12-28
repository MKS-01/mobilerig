import {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {categories, fetchPage, type Place} from './online';
import {type Product, products} from './products';
import {type Load, useStore} from './store';

type Asked = {kind?: number; search?: string; load?: Load};
type Pages = {items: Product[]; total: number; state: 'loading' | 'ready' | 'failed'};

const none: Pages = {items: [], total: 0, state: 'loading'};

/** The products to show: all at once when drawn, a page at a time from the online shop. */
export const useCatalogue = ({kind, search = '', load}: Asked) => {
  const mine = useStore(s => s.load);
  const {source, products: count, delay} = load ?? mine;
  const isOnline = source === 'online';
  // Only the whole shop is cut to a number. A category or a search has as many as it has.
  const most = kind === undefined && !search ? count : Infinity;
  const wait = useRef(delay);
  wait.current = delay;
  const [pages, setPages] = useState(none);
  const next = useRef<{place: Place; isBusy: boolean; abort: AbortController}>(undefined);

  const more = useCallback(async () => {
    const mine = next.current;
    if (!mine || mine.isBusy) return;
    mine.isBusy = true;
    setPages(had => ({...had, state: 'loading'}));
    try {
      const {place, abort} = mine;
      const {items, total} = await fetchPage(place, wait.current, abort.signal);
      if (next.current !== mine) return;
      const isLast = !items.length || place.skip + items.length >= total;
      const isAll = !place.category && !place.search;
      setPages(had => ({items: [...had.items, ...items].slice(0, most), total: isAll ? most : total, state: 'ready'}));
      mine.place = isLast ? {...place, skip: 0, round: place.round + 1} : {...place, skip: place.skip + items.length};
      // A category or a search ends with its last product. The whole shop goes round until there are enough.
      const loaded = place.round * total + place.skip + items.length;
      mine.isBusy = isAll ? loaded >= most : isLast;
    } catch {
      if (next.current !== mine) return;
      mine.isBusy = false;
      setPages(had => ({...had, state: 'failed'}));
    }
  }, [most]);

  useEffect(() => {
    if (!isOnline) return;
    const abort = new AbortController();
    const category = kind === undefined ? undefined : categories[kind].slug;
    next.current = {place: {category, search, skip: 0, round: 0}, isBusy: false, abort};
    setPages(none);
    more();
    return () => {
      next.current = undefined;
      abort.abort();
    };
  }, [isOnline, kind, search, more]);

  const drawn = useMemo((): Pages => {
    if (isOnline) return none;
    const words = search.toLowerCase();
    const all = products(count);
    const items = kind === undefined && !words ? all : all.filter(p => (kind === undefined || p.kind === kind) && p.name.toLowerCase().includes(words));
    return {items, total: items.length, state: 'ready'};
  }, [isOnline, count, kind, search]);

  // After a failure the list would ask again with every scroll: only the button does.
  const {state} = pages;
  const onEnd = useCallback(() => {
    if (state === 'ready') more();
  }, [state, more]);

  return {...(isOnline ? pages : drawn), isOnline, onEnd, retry: more};
};
