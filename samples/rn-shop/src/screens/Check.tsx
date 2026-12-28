import {useState} from 'react';
import {StyleSheet, TextInput, useWindowDimensions, View} from 'react-native';
import Animated, {useAnimatedProps, useAnimatedStyle, useFrameCallback, useSharedValue} from 'react-native-reanimated';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {edge, Words} from '../parts';
import {mono, useTheme} from '../theme';

const bits = 12;
const Digits = Animated.createAnimatedComponent(TextInput);

/**
 * For judging the picture on the way from a rig. Every frame the device draws has the next number, as digits and as
 * a row of black and white squares, so a recording of the window shows which ones were lost. The pad below turns
 * white as soon as JavaScript has seen a touch, and nothing else keeps JavaScript busy on this page.
 */
export const Check = () => {
  const theme = useTheme();
  const {width} = useWindowDimensions();
  const {bottom} = useSafeAreaInsets();
  const frame = useSharedValue(0);
  const pressed = useSharedValue(false);
  const [touches, setTouches] = useState(0);
  useFrameCallback(() => {
    frame.value += 1;
  });
  const number = useAnimatedProps(() => ({text: String(frame.value).padStart(6, '0'), defaultValue: ''}));
  const bar = useAnimatedStyle(() => ({transform: [{translateX: (frame.value * 6) % width}]}));
  const pad = useAnimatedStyle(() => ({backgroundColor: pressed.value ? '#ffffff' : '#000000'}));

  return (
    <View style={[styles.page, {paddingBottom: bottom + edge}]}>
      <View style={styles.stamp}>
        {Array.from({length: bits}, (_, n) => (
          <Bit key={n} frame={frame} bit={bits - 1 - n} />
        ))}
      </View>
      <Digits editable={false} caretHidden animatedProps={number} style={[styles.number, {color: theme.text}]} />
      <View style={[styles.track, {backgroundColor: theme.fill}]}>
        <Animated.View style={[styles.bar, {backgroundColor: theme.text}, bar]} />
      </View>
      <Words soft size={14} style={styles.words}>
        The bar should glide without a jump. The number is the frame the device has drawn.
      </Words>
      <Animated.View
        accessibilityLabel="Touch pad"
        onStartShouldSetResponder={() => true}
        onTouchStart={() => {
          pressed.value = true;
          setTouches(n => n + 1);
        }}
        onTouchEnd={() => (pressed.value = false)}
        onTouchCancel={() => (pressed.value = false)}
        style={[styles.pad, {borderColor: theme.line}, pad]}>
        <Words style={styles.padWords}>{touches ? `${touches} touches` : 'Touch here: it turns white'}</Words>
      </Animated.View>
    </View>
  );
};

const Bit = ({frame, bit}: {frame: {value: number}; bit: number}) => {
  const style = useAnimatedStyle(() => ({backgroundColor: (frame.value >> bit) & 1 ? '#ffffff' : '#000000'}));
  return <Animated.View style={[styles.bit, style]} />;
};

const styles = StyleSheet.create({
  page: {flex: 1, gap: 12, paddingTop: 12},
  stamp: {flexDirection: 'row', marginHorizontal: edge, borderWidth: 2, borderColor: '#808080'},
  bit: {flex: 1, height: 28},
  number: {fontFamily: mono, fontSize: 44, textAlign: 'center', padding: 0},
  track: {height: 24, overflow: 'hidden'},
  bar: {width: 24, height: 24},
  words: {marginHorizontal: edge, textAlign: 'center'},
  pad: {flex: 1, margin: edge, marginBottom: 0, borderRadius: 16, borderWidth: StyleSheet.hairlineWidth, alignItems: 'center', justifyContent: 'center'},
  padWords: {color: '#808080'},
});
