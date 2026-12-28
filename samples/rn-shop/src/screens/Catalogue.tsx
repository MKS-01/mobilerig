import {FlashList} from '@shopify/flash-list';
import {type RouteProp, useIsFocused, useNavigation, useRoute} from '@react-navigation/native';
import {useCallback, useEffect, useLayoutEffect, useMemo, useRef, useState} from 'react';
import {FlatList, ScrollView, StyleSheet, useWindowDimensions, View} from 'react-native';
import {type FrameInfo, scrollTo, useAnimatedRef, useFrameCallback, useSharedValue} from 'react-native-reanimated';
import type {SearchBarCommands} from 'react-native-screens';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {type Summary, summary, watchScript} from '../load/frames';
import {watchPictures, type Pictures} from '../load/pictures';
import {isMemoryHeld, usePressure} from '../load/usePressure';
import type {Pages} from '../navigation';
import {Card, Chip, edge, gap, Waiting, Words} from '../parts';
import {categories} from '../online';
import {kindNames, type Product} from '../products';
import {type Load, loadFrom, type Result, useStore} from '../store';
import {useTheme} from '../theme';
import {useCatalogue} from '../useCatalogue';

/** Points a second: a fast, steady flick. */
const speed = 3000;

export const Catalogue = () => {
  const theme = useTheme();
  const {navigate, setOptions} = useNavigation();
  const route = useRoute<RouteProp<Pages, 'Catalogue' | 'Run'>>();
  const {width} = useWindowDimensions();
  const {bottom, left, right} = useSafeAreaInsets();
  const mine = useStore(s => s.load);
  const isRun = route.name === 'Run';
  // A link's settings are for its own run: the shop behind it stays as it was.
  const load = useMemo(() => (isRun ? {...mine, ...loadFrom(route.params ?? {})} : mine), [isRun, mine, route.params]);
  const asked = route.name === 'Catalogue' ? (route.params as Pages['Catalogue'])?.kind : undefined;
  const [kind, setKind] = useState(asked);
  const [search, setSearch] = useState('');
  const bar = useRef<SearchBarCommands>(null);
  const choose = (chosen?: number) => {
    bar.current?.cancelSearch();
    setSearch('');
    setKind(chosen);
  };
  const {items, total, state, isOnline, onEnd, retry} = useCatalogue({kind, search, load});
  usePressure(useIsFocused(), items, load);

  const names = isOnline ? categories.map(c => c.name) : kindNames;
  const loaded = items.length.toLocaleString('en');
  const title = `${items.length < total ? `${loaded} of ${total.toLocaleString('en')}` : loaded} products`;
  useLayoutEffect(() => setOptions({title}), [title, setOptions]);
  useLayoutEffect(() => {
    if (route.name !== 'Catalogue') return;
    let typed: ReturnType<typeof setTimeout>;
    const onChangeText = ({nativeEvent: {text}}: {nativeEvent: {text: string}}) => {
      clearTimeout(typed);
      typed = setTimeout(() => {
        setSearch(text.trim());
        // The online shop searches everywhere, not in one category.
        if (text.trim()) setKind(undefined);
      }, 300);
    };
    setOptions({headerSearchBarOptions: {ref: bar, placeholder: 'Search', onChangeText, textColor: theme.text, headerIconColor: theme.text, hintTextColor: theme.soft}});
    return () => clearTimeout(typed);
  }, [route.name, setOptions, theme]);

  const {list, setHeight, result, isRunning} = useRun(load, isRun, items.length < total, state === 'failed' && !items.length);

  const room = width - left - right - edge * 2;
  const columns = Math.max(2, Math.floor((room + gap) / (170 + gap)));
  const wide = Math.floor((room - gap * (columns - 1)) / columns);
  const open = useCallback((p: Product) => navigate('Product', {id: p.id}), [navigate]);
  const shared = {
    // Both lists hand out the ref to the scroll view inside them.
    ref: list as never,
    data: items,
    numColumns: columns,
    keyExtractor: (p: Product) => String(p.id),
    onContentSizeChange: (_: number, height: number) => setHeight(height),
    onEndReached: onEnd,
    onEndReachedThreshold: 3,
    ListFooterComponent: <Waiting state={state} isEmpty={!items.length} retry={retry} />,
    contentContainerStyle: {paddingHorizontal: edge - gap / 2, paddingBottom: bottom + edge},
    renderItem: ({item}: {item: Product}) => (
      <View style={styles.cell}>
        <Card product={item} width={wide} onPress={open} />
      </View>
    ),
  };

  return (
    <View style={[styles.page, {paddingLeft: left, paddingRight: right}]}>
      {route.name === 'Run' ? (
        <View style={[styles.bar, styles.run]}>
          {isRunning || !result ? <Words>{items.length ? `Scrolling for ${load.seconds} seconds…` : 'Waiting for the first products…'}</Words> : <Figures result={result} />}
        </View>
      ) : (
        <View style={styles.bar}>
          <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={styles.chips}>
            <Chip title="All" on={kind === undefined} onPress={() => choose()} />
            {names.map((name, n) => (
              <Chip key={name} title={name} on={kind === n} onPress={() => choose(n)} />
            ))}
          </ScrollView>
        </View>
      )}
      {load.list === 'flash' ? (
        <FlashList key={`flash${columns}`} {...shared} />
      ) : (
        <FlatList key={`flat${columns}`} {...shared} />
      )}
    </View>
  );
};

/** Scrolls the list from the screen's own thread, so a slow JavaScript shows as empty cards and not as a slow scroll. */
const useRun = (load: Load, runs: boolean, hasMore: boolean, hasFailed: boolean) => {
  const list = useAnimatedRef<never>();
  const height = useSharedValue(0);
  const offset = useSharedValue(0);
  const direction = useSharedValue(1);
  const waited = useSharedValue(0);
  const canWait = useSharedValue(hasMore);
  const gaps = useSharedValue<number[]>([]);
  const [isRunning, setRunning] = useState(runs);
  const [result, setResult] = useState<Result>();
  const {setTrial, addResult} = useStore.getState();
  const {height: screen} = useWindowDimensions();

  useEffect(() => {
    canWait.value = hasMore;
  }, [canWait, hasMore]);
  useEffect(() => {
    // A script waiting for a result has to hear about this too.
    if (runs && hasFailed) console.log(`CARTLOAD ${JSON.stringify({dev: __DEV__, load, error: 'the online shop did not answer'})}`);
  }, [runs, hasFailed, load]);

  // The same function for the whole run: a new one starts again, and loses the frame in which a page arrives.
  const onFrame = useCallback(({timeSincePreviousFrame}: FrameInfo) => {
    'worklet';
    if (!timeSincePreviousFrame) return;
    gaps.value.push(timeSincePreviousFrame);
    const end = Math.max(0, height.value - screen);
    let next = offset.value + (direction.value * speed * timeSincePreviousFrame) / 1000;
    if (next >= end && canWait.value) {
      waited.value += timeSincePreviousFrame;
      next = end;
    } else if (next >= end || next <= 0) {
      direction.value = next <= 0 ? 1 : -1;
      next = Math.min(Math.max(next, 0), end);
    }
    offset.value = next;
    scrollTo(list, 0, next, false);
  }, [canWait, direction, gaps, height, list, offset, screen, waited]);
  const frames = useFrameCallback(onFrame, false);

  useEffect(() => {
    if (!runs) return;
    setTrial(load);
    setRunning(true);
    let stopScript: (() => Summary) | undefined;
    let stopPictures: () => Pictures;
    let end: ReturnType<typeof setTimeout>;
    let isSettled = false;
    // The first products have to be there, and the memory held, for a second before anything is counted.
    const start = setInterval(() => {
      const isThere = height.value > screen && isMemoryHeld(load.memory);
      if (!isThere || !isSettled) {
        isSettled = isThere;
        return;
      }
      clearInterval(start);
      gaps.value = [];
      offset.value = 0;
      direction.value = 1;
      waited.value = 0;
      stopScript = watchScript();
      stopPictures = watchPictures();
      frames.setActive(true);
      end = setTimeout(() => {
        frames.setActive(false);
        const done = {dev: __DEV__, load, screen: summary(gaps.value), script: stopScript!(), pictures: stopPictures(), waited: Math.round(waited.value)};
        stopScript = undefined;
        setResult(done);
        addResult(done);
        setRunning(false);
        // One line for the device's log, where a script or an agent finds it.
        console.log(`CARTLOAD ${JSON.stringify(done)}`);
      }, load.seconds * 1000);
    }, 1000);
    return () => {
      clearInterval(start);
      clearTimeout(end);
      frames.setActive(false);
      stopScript?.();
      setTrial();
    };
    // A second link brings a new load, and so a new run.
  }, [load, runs]);

  return {list, setHeight: (h: number) => (height.value = h), result, isRunning};
};

export const Figures = ({result: {screen, script, pictures, waited}}: {result: Result}) => {
  const theme = useTheme();
  const colour = (s: Summary) => (s.late < 2 ? theme.green : s.late < 10 ? theme.orange : theme.red);
  const figure = (name: string, value: number, unit: string, under: string, color?: string) => (
    <View style={styles.figure}>
      <Words size={12} soft>
        {name}
      </Words>
      <Words bold size={26} style={[styles.value, color ? {color} : undefined]}>
        {value.toFixed(0)}
        <Words soft size={13}>
          {' '}
          {unit}
        </Words>
      </Words>
      <Words size={12} soft>
        {under}
      </Words>
    </View>
  );
  return (
    <View style={styles.figures}>
      {figure('Screen', screen.fps, 'fps', `${screen.late}% late`, colour(screen))}
      {figure('JavaScript', script.fps, 'fps', `${script.late}% late`, colour(script))}
      {figure(
        'Pictures',
        pictures.median,
        'ms',
        waited ? `waited ${(waited / 1000).toFixed(1)} s` : pictures.failed ? `${pictures.failed} failed` : `${pictures.count} came`,
      )}
    </View>
  );
};

const styles = StyleSheet.create({
  page: {flex: 1},
  bar: {height: 56, justifyContent: 'center'},
  run: {height: 88, paddingHorizontal: edge},
  chips: {paddingHorizontal: edge, gap: 8, alignItems: 'center'},
  cell: {paddingHorizontal: gap / 2, paddingTop: 6, paddingBottom: 16},
  figures: {flexDirection: 'row'},
  figure: {flex: 1},
  value: {fontVariant: ['tabular-nums']},
});
