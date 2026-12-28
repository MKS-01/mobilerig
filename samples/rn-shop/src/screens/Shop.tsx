import {useIsFocused, useNavigation} from '@react-navigation/native';
import {memo, useCallback, useState} from 'react';
import {
  FlatList,
  Image,
  type ImageStyle,
  Platform,
  ScrollView,
  StyleSheet,
  useWindowDimensions,
  View,
  type ViewStyle,
} from 'react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {pictures} from '../assets/pictures';
import {categories} from '../online';
import {Card, Dots, edge, gap, Photo, Press, Section, Shown, Waiting, Words} from '../parts';
import {kindNames, type Product} from '../products';
import {useStore} from '../store';
import {useTheme} from '../theme';
import {useCatalogue} from '../useCatalogue';

const system = `${Platform.OS === 'ios' ? 'iOS' : 'Android'} ${
  Platform.OS === 'android' ? Platform.constants.Release : Platform.Version
}`;
const banners = [
  {kind: 0, line: 'New this week'},
  {kind: 2, line: 'Picked for you'},
  {kind: 6, line: 'Back in stock'},
];
const onShelf = 40;

/** Nothing is fetched until the shop is seen, so a run started from a link has the network to itself. */
export const Shop = () => {
  const isSeen = useIsFocused();
  const [wasSeen, setSeen] = useState(isSeen);
  if (isSeen && !wasSeen) setSeen(true);
  return (
    wasSeen && (
      <Shown.Provider value={isSeen}>
        <Shelves />
      </Shown.Provider>
    )
  );
};

/** Many rows of cards on one page, each a list and a request of its own: the heaviest page to open. */
const Shelves = () => {
  const theme = useTheme();
  const {navigate} = useNavigation();
  const {width} = useWindowDimensions();
  const {top, bottom} = useSafeAreaInsets();
  const {source, products} = useStore(s => s.load);
  const isOnline = source === 'online';
  const wide = Math.min(width - edge * 2, 520);
  const [banner, setBanner] = useState(0);
  // Always the same eight, so the hooks inside keep their order.
  const shelves = kindNames.map((drawn, kind) => ({name: isOnline ? categories[kind].name : drawn, kind, ...useCatalogue({kind})}));
  const failed = shelves.filter(s => s.state === 'failed');
  const cover = ({kind, items}: (typeof shelves)[number], isLarge?: boolean) => {
    if (!isOnline) return pictures[kind][kind % 6];
    const first = items[0];
    return first && {uri: (isLarge && first.photos?.[0]) || first.photo!};
  };
  return (
    <ScrollView contentInsetAdjustmentBehavior="never" contentContainerStyle={{paddingTop: top + 8, paddingBottom: bottom + 100}}>
      <View style={styles.head}>
        <Words bold size={34}>
          Cartload
        </Words>
        <View style={[styles.device, {backgroundColor: theme.fill}]}>
          <View style={[styles.sign, {backgroundColor: failed.length ? theme.orange : theme.green}]} />
          <Words size={13}>{system}</Words>
        </View>
      </View>
      <Press label="Search" onPress={() => navigate('Catalogue')} style={[styles.search, {backgroundColor: theme.fill}]}>
        <Image source={require('../assets/icons/search.png')} style={[styles.glass, {tintColor: theme.soft}]} />
        <Words soft size={16}>
          Search {products.toLocaleString('en')} products
        </Words>
      </Press>
      <ScrollView
        horizontal
        decelerationRate="fast"
        snapToInterval={wide + gap}
        showsHorizontalScrollIndicator={false}
        onScroll={e => setBanner(Math.round(e.nativeEvent.contentOffset.x / (wide + gap)))}
        contentContainerStyle={styles.row}>
        {banners.map(({kind, line}) => (
          <Press
            key={kind}
            label={shelves[kind].name}
            onPress={() => navigate('Catalogue', {kind})}
            style={[styles.banner, {width: wide, height: Math.min(wide * 1.08, 440), backgroundColor: theme.photo}]}>
            <Cover source={cover(shelves[kind], true)} style={styles.bannerPicture} />
            <View style={styles.bannerWords}>
              <Words size={15} style={styles.onPhoto}>
                {line}
              </Words>
              <Words bold size={34} style={styles.onPhoto}>
                {shelves[kind].name}
              </Words>
            </View>
          </Press>
        ))}
      </ScrollView>
      <Dots count={banners.length} at={banner} />
      <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={[styles.row, styles.kinds]}>
        {shelves.map(shelf => (
          <Press key={shelf.kind} label={shelf.name} onPress={() => navigate('Catalogue', {kind: shelf.kind})} style={styles.kind}>
            <Cover source={cover(shelf)} style={styles.kindPicture} />
            <Words size={13}>{shelf.name}</Words>
          </Press>
        ))}
      </ScrollView>
      {failed.length > 0 && <Waiting state="failed" isEmpty retry={() => failed.forEach(s => s.retry())} />}
      {shelves.map(
        ({name, kind, items, state}) => state !== 'failed' && <Shelf key={kind} name={name} kind={kind} items={items} width={kind % 3 ? 156 : 220} />,
      )}
    </ScrollView>
  );
};

const Cover = ({source, style}: {source?: number | {uri: string}; style: ImageStyle}) => {
  const theme = useTheme();
  return source ? <Photo source={source} style={style} /> : <View style={[style as ViewStyle, {backgroundColor: theme.photo}]} />;
};

const Shelf = memo(({name, kind, items, width}: {name: string; kind: number; items: Product[]; width: number}) => {
  const theme = useTheme();
  const {navigate} = useNavigation();
  const open = useCallback((p: Product) => navigate('Product', {id: p.id}), [navigate]);
  return (
    <Section title={name} more={() => navigate('Catalogue', {kind})}>
      <FlatList
        horizontal
        data={items.slice(0, onShelf)}
        keyExtractor={p => String(p.id)}
        renderItem={({item}) => <Card product={item} width={width} onPress={open} />}
        ListEmptyComponent={<View style={{height: width * 1.1 + 49}}><View style={{width, height: width * 1.1, borderRadius: 22, backgroundColor: theme.photo}} /></View>}
        showsHorizontalScrollIndicator={false}
        contentContainerStyle={styles.row}
      />
    </Section>
  );
});

const styles = StyleSheet.create({
  head: {flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', paddingHorizontal: edge},
  device: {flexDirection: 'row', alignItems: 'center', gap: 7, height: 30, borderRadius: 15, paddingHorizontal: 12},
  sign: {width: 7, height: 7, borderRadius: 4},
  search: {flexDirection: 'row', alignItems: 'center', gap: 8, height: 48, borderRadius: 24, paddingHorizontal: 16, marginHorizontal: edge, marginTop: 14, marginBottom: 18},
  glass: {width: 20, height: 20},
  row: {paddingHorizontal: edge, gap},
  banner: {borderRadius: 30, borderCurve: 'continuous', overflow: 'hidden'},
  bannerPicture: {position: 'absolute', left: 0, right: 0, bottom: 0, top: 70},
  bannerWords: {padding: 24, gap: 2},
  // The photo behind stays light at night, so these stay dark.
  onPhoto: {color: '#1c1c1e'},
  kinds: {marginTop: 26, gap: 14},
  kind: {alignItems: 'center', gap: 8},
  kindPicture: {width: 76, height: 76, borderRadius: 26},
});
