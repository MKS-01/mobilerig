import {createContext, memo, type ReactNode, useContext, useRef, useState} from 'react';
import {
  ActivityIndicator,
  Image,
  type ImageStyle,
  Pressable,
  type StyleProp,
  StyleSheet,
  Text,
  type TextProps,
  View,
  type ViewStyle,
} from 'react-native';
import Animated, {cubicBezier, useReducedMotion} from 'react-native-reanimated';
import {pictureCame, pictureFailed} from './load/pictures';
import {money, usePrice} from './prices';
import {picture, type Product} from './products';
import {useStore} from './store';
import {mono, useTheme} from './theme';

export const Words = ({soft, size = 15, bold, numbers, style, ...rest}: TextProps & {
  soft?: boolean;
  size?: number;
  bold?: boolean;
  numbers?: boolean;
}) => {
  const theme = useTheme();
  return (
    <Text
      {...rest}
      style={[
        {color: soft ? theme.soft : theme.text, fontSize: size, fontWeight: bold ? (size >= 20 ? '700' : '600') : '400'},
        size >= 20 && {letterSpacing: -0.4},
        numbers && {fontFamily: mono},
        style,
      ]}
    />
  );
};

/** Something to press that gives a little under the finger. */
export const Press = ({onPress, label, style, children}: {
  onPress: () => void;
  label?: string;
  style?: StyleProp<ViewStyle>;
  children: ReactNode;
}) => {
  const [isDown, setDown] = useState(false);
  const isStill = useReducedMotion();
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={label}
      onPress={onPress}
      onPressIn={() => setDown(true)}
      onPressOut={() => setDown(false)}>
      <Animated.View style={[moves, style, isStill ? {opacity: isDown ? 0.6 : 1} : {transform: [{scale: isDown ? 0.97 : 1}]}]}>{children}</Animated.View>
    </Pressable>
  );
};

export const Button = ({title, onPress, main}: {title: string; onPress: () => void; main?: boolean}) => {
  const theme = useTheme();
  return (
    <Press onPress={onPress} style={[styles.button, main && styles.main, {backgroundColor: main ? theme.text : theme.fill}]}>
      <Words bold size={main ? 17 : 15} style={main && {color: theme.back}}>
        {title}
      </Words>
    </Press>
  );
};

/** One of a few choices, with a thumb that slides to the chosen one. */
export const Choice = ({words, chosen, onChoose}: {words: string[]; chosen: number; onChoose: (n: number) => void}) => {
  const theme = useTheme();
  const [width, setWidth] = useState(0);
  const each = (width - 4) / words.length;
  return (
    <View style={[styles.track, {backgroundColor: theme.fill}]} onLayout={e => setWidth(e.nativeEvent.layout.width)}>
      {width > 0 && (
        <Animated.View style={[styles.thumb, moves, {width: each, backgroundColor: theme.thumb, transform: [{translateX: each * chosen}]}]} />
      )}
      {words.map((word, n) => (
        <Pressable
          key={word}
          accessibilityRole="button"
          accessibilityState={{selected: n === chosen}}
          hitSlop={{top: 6, bottom: 6}}
          onPress={() => onChoose(n)}
          style={styles.option}>
          <Words size={13} bold={n === chosen} soft={n !== chosen} numberOfLines={1}>
            {word}
          </Words>
        </Pressable>
      ))}
    </View>
  );
};

export const Chip = ({title, on, onPress}: {title: string; on: boolean; onPress: () => void}) => {
  const theme = useTheme();
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{selected: on}}
      onPress={onPress}
      style={[styles.chip, {backgroundColor: on ? theme.text : theme.fill}]}>
      <Words size={14} style={{color: on ? theme.back : theme.text}}>
        {title}
      </Words>
    </Pressable>
  );
};

export const Stepper = ({id, count}: {id: number; count: number}) => {
  const theme = useTheme();
  const put = useStore(s => s.put);
  const side = (sign: string, by: number, label: string) => (
    <Pressable accessibilityRole="button" accessibilityLabel={label} hitSlop={6} onPress={() => put(id, by)} style={styles.step}>
      <Words size={20}>{sign}</Words>
    </Pressable>
  );
  return (
    <View style={[styles.stepper, {backgroundColor: theme.fill}]}>
      {side('−', -1, 'One less')}
      <Words bold numbers>
        {count}
      </Words>
      {side('+', 1, 'One more')}
    </View>
  );
};

/** Whether the page around is the one being looked at. Hidden pages stay mounted, and their prices should cost nothing. */
export const Shown = createContext(true);

/** The price now, green or red for a moment after it changes. */
export const Price = ({id, size = 16}: {id: number; size?: number}) => {
  const theme = useTheme();
  const {price, by} = usePrice(id, useContext(Shown));
  return (
    <Words bold size={size} style={by !== 0 && {color: by < 0 ? theme.green : theme.red}}>
      {money(price)}
    </Words>
  );
};

/** A product's picture, timed from asking for it to having it. */
export const Photo = ({source, style}: {source: number | {uri: string}; style: ImageStyle}) => {
  const theme = useTheme();
  const asked = useRef(0);
  return (
    <Image
      source={source}
      // The drawn ones have a ground of their own and fill the tile, the online ones are cut out.
      resizeMode={typeof source === 'number' ? 'cover' : 'contain'}
      onLoadStart={() => (asked.current = performance.now())}
      onLoad={() => pictureCame(performance.now() - asked.current)}
      onError={pictureFailed}
      // Many of the online photos are cut out and dark, so what is behind them stays light at night.
      style={[{backgroundColor: theme.photo, borderCurve: 'continuous'} as ImageStyle, style]}
    />
  );
};

/** What stands in a list's place while there is nothing in it, and at its end while more is coming. */
export const Waiting = ({state, isEmpty, retry}: {state: 'loading' | 'ready' | 'failed'; isEmpty: boolean; retry: () => void}) => {
  const theme = useTheme();
  if (state === 'ready' && !isEmpty) return null;
  return (
    <View style={styles.waiting}>
      {state === 'loading' && <ActivityIndicator color={theme.soft} />}
      {state === 'ready' && <Words soft>Nothing found.</Words>}
      {state === 'failed' && (
        <>
          <Words bold>Can't reach the online shop</Words>
          <Words soft style={styles.centred}>
            Check this device's internet, or choose drawn products in the Load tab.
          </Words>
          <Button title="Try again" onPress={retry} />
        </>
      )}
    </View>
  );
};

export const Card = memo(({product, width, onPress}: {
  product: Product;
  width: number;
  onPress: (product: Product) => void;
}) => {
  const theme = useTheme();
  const count = useStore(s => s.cart[product.id] ?? 0);
  const put = useStore(s => s.put);
  return (
    <View style={{width}}>
      <Press label={product.name} onPress={() => onPress(product)}>
        <Photo source={picture(product)} style={{width, height: width * 1.1, borderRadius: 22}} />
        <View style={styles.cardWords}>
          <Words numberOfLines={1} size={14}>
            {product.name}
          </Words>
          <View style={styles.cardFoot}>
            <Price id={product.id} />
            <Words soft size={12}>
              ★ {product.stars.toFixed(1)}
            </Words>
          </View>
        </View>
      </Press>
      {/* Beside the card's own press, not inside it: adding should not move the whole card. */}
      <View style={[styles.add, {top: width * 1.1 - 42}]}>
        <Press
          label={`Add ${product.name}`}
          onPress={() => put(product.id, 1)}
          style={[styles.addButton, {backgroundColor: count ? theme.text : theme.back}]}>
          <Words bold size={count ? 14 : 19} style={count > 0 && {color: theme.back}}>
            {count || '+'}
          </Words>
        </Press>
      </View>
    </View>
  );
});

export const Section = ({title, more, children}: {title: string; more?: () => void; children?: ReactNode}) => (
  <View style={styles.section}>
    <View style={styles.sectionTitle}>
      <Words bold size={22}>
        {title}
      </Words>
      {more && (
        <Pressable accessibilityRole="button" accessibilityLabel={`All ${title}`} hitSlop={12} onPress={more}>
          <Words soft>See all</Words>
        </Pressable>
      )}
    </View>
    {children}
  </View>
);

/** Which of a few pages is shown. */
export const Dots = ({count, at}: {count: number; at: number}) => {
  const theme = useTheme();
  return (
    <View style={styles.dots}>
      {Array.from({length: count}, (_, n) => (
        <View key={n} style={[styles.dot, {width: n === at ? 20 : 6, backgroundColor: n === at ? theme.text : theme.line}]} />
      ))}
    </View>
  );
};

export const gap = 12;
export const edge = 20;

const ease = {transitionDuration: 160, transitionTimingFunction: cubicBezier(0.23, 1, 0.32, 1)} as const;
const moves = {transitionProperty: 'transform', ...ease} as const;

const styles = StyleSheet.create({
  button: {minHeight: 44, borderRadius: 22, paddingHorizontal: 20, alignItems: 'center', justifyContent: 'center'},
  main: {minHeight: 54, borderRadius: 27},
  chip: {height: 36, borderRadius: 18, paddingHorizontal: 15, justifyContent: 'center'},
  track: {flexDirection: 'row', height: 36, borderRadius: 18, padding: 2},
  thumb: {position: 'absolute', top: 2, left: 2, height: 32, borderRadius: 16},
  option: {flex: 1, alignItems: 'center', justifyContent: 'center'},
  stepper: {flexDirection: 'row', alignItems: 'center', borderRadius: 18, height: 36},
  step: {width: 36, alignItems: 'center'},
  cardWords: {paddingTop: 10, paddingHorizontal: 4, gap: 2},
  cardFoot: {flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between'},
  add: {position: 'absolute', right: 8},
  addButton: {width: 34, height: 34, borderRadius: 17, alignItems: 'center', justifyContent: 'center'},
  waiting: {alignItems: 'center', gap: 10, padding: 24},
  centred: {textAlign: 'center'},
  section: {marginTop: 32, gap: 14},
  sectionTitle: {flexDirection: 'row', alignItems: 'baseline', justifyContent: 'space-between', paddingHorizontal: edge},
  dots: {flexDirection: 'row', justifyContent: 'center', gap: 6, marginTop: 14},
  dot: {height: 6, borderRadius: 3},
});
