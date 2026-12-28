import {type RouteProp, useIsFocused, useRoute} from '@react-navigation/native';
import {useMemo, useState} from 'react';
import {FlatList, StatusBar, StyleSheet, useWindowDimensions, View} from 'react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {pictures} from '../assets/pictures';
import type {Pages} from '../navigation';
import {Button, Choice, Dots, edge, gap, Photo, Price, Stepper, Words} from '../parts';
import {callsigns, hash, kindNames, product, type Review} from '../products';
import {useStore} from '../store';
import {useTheme} from '../theme';

const sizes = ['S', 'M', 'L', 'XL'];
const words = ['Works as described', 'Arrived quickly', 'Colour is a little darker than the picture', 'Would buy again', 'Better than my last one'];

const made = (chance: number): Review => ({
  who: callsigns[Math.floor(chance * callsigns.length)],
  stars: 3 + (Math.floor(chance * 1000) % 3),
  words: `${words[Math.floor(chance * 10_000) % words.length]}.`,
});

export const ProductPage = () => {
  const theme = useTheme();
  const isShown = useIsFocused();
  const {id} = useRoute<RouteProp<Pages, 'Product'>>().params;
  const {width} = useWindowDimensions();
  const {top, bottom} = useSafeAreaInsets();
  const item = product(id);
  const count = useStore(s => s.cart[item.id] ?? 0);
  const put = useStore(s => s.put);
  const [size, setSize] = useState(1);
  const side = Math.min(width, 560);
  const reviews = useMemo(() => item.reviews ?? Array.from({length: 200}, (_, n) => made(hash(item.id * 1000 + n))), [item]);
  const shots: (number | {uri: string})[] = item.photos?.map(uri => ({uri})) ?? pictures[item.kind].map((_, n) => pictures[item.kind][(item.hue + n) % 6]);
  const about =
    item.about ??
    `${kindNames[item.kind]} made for testing: large pictures, a few sizes and two hundred reviews below.`;

  const [shot, setShot] = useState(0);

  return (
    <View style={styles.page}>
      {/* Over the picture, which is light at night too. */}
      {isShown && <StatusBar barStyle="dark-content" />}
      <FlatList
        data={reviews}
        keyExtractor={(_, n) => String(n)}
        contentInsetAdjustmentBehavior="never"
        contentContainerStyle={{paddingBottom: bottom + 100}}
        ListHeaderComponent={
          <View>
            <FlatList
              horizontal
              pagingEnabled
              data={shots}
              keyExtractor={(_, n) => String(n)}
              showsHorizontalScrollIndicator={false}
              onScroll={e => setShot(Math.round(e.nativeEvent.contentOffset.x / width))}
              style={{backgroundColor: theme.photo}}
              renderItem={({item: source}) => (
                <View style={{width, alignItems: 'center', paddingTop: item.photo ? top : 0}}>
                  <Photo source={source} style={{width: side, height: item.photo ? side : side + top}} />
                </View>
              )}
            />
            {shots.length > 1 && <Dots count={shots.length} at={shot} />}
            <View style={styles.words}>
              <Words bold size={28}>
                {item.name}
              </Words>
              <View style={styles.facts}>
                <Price id={item.id} size={22} />
                <Words soft>
                  ★ {item.stars.toFixed(1)} · {item.ratings} {item.photo ? 'in stock' : 'ratings'}
                </Words>
              </View>
              <Words soft size={16} style={styles.about}>
                {about}
              </Words>
              <Choice words={sizes} chosen={size} onChoose={setSize} />
              <Words bold size={22} style={styles.reviews}>
                Reviews
              </Words>
            </View>
          </View>
        }
        renderItem={({item: review}) => (
          <View style={styles.review}>
            <View style={[styles.face, {backgroundColor: theme.fill}]}>
              <Words bold size={14}>
                {review.who[0]}
              </Words>
            </View>
            <View style={styles.said}>
              <Words bold size={15}>
                {review.who}
              </Words>
              <Words size={15}>{review.words}</Words>
            </View>
            <Words soft size={13}>
              ★ {review.stars}
            </Words>
          </View>
        )}
      />
      <View style={[styles.foot, {backgroundColor: theme.back, borderColor: theme.line, paddingBottom: Math.max(bottom, 16)}]}>
        {count > 0 && <Stepper id={item.id} count={count} />}
        <View style={styles.add}>
          <Button main title={count ? 'Add one more' : 'Add to cart'} onPress={() => put(item.id, 1)} />
        </View>
      </View>
    </View>
  );
};

const styles = StyleSheet.create({
  page: {flex: 1},
  words: {padding: edge, gap: 10},
  facts: {flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between'},
  about: {lineHeight: 23, marginBottom: 8},
  reviews: {marginTop: 20},
  review: {flexDirection: 'row', gap, paddingHorizontal: edge, paddingVertical: 10},
  face: {width: 38, height: 38, borderRadius: 19, alignItems: 'center', justifyContent: 'center'},
  said: {flex: 1, gap: 2},
  foot: {
    position: 'absolute',
    left: 0,
    right: 0,
    bottom: 0,
    flexDirection: 'row',
    alignItems: 'center',
    gap,
    paddingHorizontal: edge,
    paddingTop: 12,
    borderTopWidth: StyleSheet.hairlineWidth,
  },
  add: {flex: 1},
});
