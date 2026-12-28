import {useNavigation} from '@react-navigation/native';
import {useState} from 'react';
import {FlatList, Image, StyleSheet, View} from 'react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {Button, edge, Photo, Price, Stepper, Words} from '../parts';
import {money, priceOf, usePrices} from '../prices';
import {picture, product} from '../products';
import {useStore} from '../store';
import {useTheme} from '../theme';

export const Cart = () => {
  const theme = useTheme();
  const {navigate} = useNavigation();
  const {top, bottom} = useSafeAreaInsets();
  const {cart, empty} = useStore();
  const [placed, setPlaced] = useState(false);
  usePrices(Object.keys(cart).map(Number));
  const lines = Object.entries(cart).map(([id, count]) => ({item: product(Number(id)), count}));
  if (placed && lines.length) setPlaced(false);

  if (!lines.length) {
    return (
      <View style={styles.none}>
        <Image source={require('../assets/icons/cart.png')} style={[styles.sign, {tintColor: theme.soft}]} />
        <Words bold size={20}>
          {placed ? 'Order placed' : 'Your cart is empty'}
        </Words>
        <Words soft>{placed ? 'Nothing was charged, and nothing will arrive.' : 'Press + on a product to add it.'}</Words>
        <View style={styles.open}>
          <Button title="Open the catalogue" onPress={() => navigate('Catalogue')} />
        </View>
      </View>
    );
  }
  return (
    <FlatList
      data={lines}
      keyExtractor={({item}) => String(item.id)}
      contentInsetAdjustmentBehavior="never"
      contentContainerStyle={{paddingTop: top + 8, paddingBottom: bottom + 100}}
      ListHeaderComponent={
        <Words bold size={34} style={styles.head}>
          Cart
        </Words>
      }
      renderItem={({item: {item, count}}) => (
        <View style={styles.line}>
          <Photo source={picture(item)} style={styles.picture} />
          <View style={styles.words}>
            <Words numberOfLines={2}>{item.name}</Words>
            <Price id={item.id} />
          </View>
          <Stepper id={item.id} count={count} />
        </View>
      )}
      ListFooterComponent={
        <View style={[styles.foot, {borderColor: theme.line}]}>
          <View style={styles.total}>
            <Words soft size={16}>
              Total
            </Words>
            <Words bold size={28}>
              {money(lines.reduce((sum, {item, count}) => sum + priceOf(item.id) * count, 0))}
            </Words>
          </View>
          <Button
            main
            title="Place order"
            onPress={() => {
              empty();
              setPlaced(true);
            }}
          />
        </View>
      }
    />
  );
};

const styles = StyleSheet.create({
  none: {flex: 1, alignItems: 'center', justifyContent: 'center', gap: 8, padding: edge},
  sign: {width: 48, height: 48, marginBottom: 8},
  open: {marginTop: 12},
  head: {paddingHorizontal: edge, marginBottom: 12},
  line: {flexDirection: 'row', alignItems: 'center', gap: 14, paddingHorizontal: edge, paddingVertical: 8},
  picture: {width: 84, height: 84, borderRadius: 20},
  words: {flex: 1, gap: 4},
  foot: {marginHorizontal: edge, marginTop: 16, paddingTop: 16, gap: 16, borderTopWidth: StyleSheet.hairlineWidth},
  total: {flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between'},
});
