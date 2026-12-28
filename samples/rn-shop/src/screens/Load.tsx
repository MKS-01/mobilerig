import {useNavigation} from '@react-navigation/native';
import {ScrollView, StyleSheet, View} from 'react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {Button, Choice, edge, gap, Section, Words} from '../parts';
import {choices, type Load as Settings, useStore} from '../store';
import {useTheme} from '../theme';
import {Figures} from './Catalogue';

type Row = {key: keyof Settings; title: string; line: string; word: (value: never) => string};
const groups: {title: string; rows: Row[]}[] = [
  {
    title: 'Shop',
    rows: [
      {key: 'source', title: 'Products', line: 'Come from', word: (s: string) => (s === 'online' ? 'Online' : 'Drawn')},
      {key: 'delay', title: 'Slow server', line: 'Each page', word: (n: number) => (n ? `${n / 1000} s` : 'Off')},
      {key: 'products', title: 'How many', line: 'In one list', word: (n: number) => n.toLocaleString('en')},
      {key: 'list', title: 'List', line: 'Drawn by', word: (l: string) => (l === 'flash' ? 'FlashList' : 'FlatList')},
    ],
  },
  {
    title: 'Pressure',
    rows: [
      {key: 'prices', title: 'Live prices', line: 'A second', word: (n: number) => (n ? String(n) : 'Off')},
      {key: 'busy', title: 'Busy script', line: 'ms a frame', word: (n: number) => (n ? String(n) : 'Off')},
      {key: 'memory', title: 'Memory', line: 'MB held', word: (n: number) => (n ? String(n) : 'Off')},
      {key: 'seconds', title: 'Run', line: 'Scrolls for', word: (n: number) => `${n} s`},
    ],
  },
];

const inWords = (load: Settings) =>
  [
    load.source === 'online' ? 'Online' : 'Drawn',
    load.source === 'online' && load.delay && `${load.delay / 1000} s slower`,
    `${load.products.toLocaleString('en')} in ${load.list === 'flash' ? 'FlashList' : 'FlatList'}`,
    load.prices && `${load.prices} prices/s`,
    load.busy && `${load.busy} ms busy`,
    load.memory && `${load.memory} MB`,
  ]
    .filter(Boolean)
    .join(' · ');

export const Load = () => {
  const theme = useTheme();
  const {navigate} = useNavigation();
  const {top, bottom} = useSafeAreaInsets();
  const {load, setLoad, results} = useStore();
  return (
    <ScrollView contentInsetAdjustmentBehavior="never" contentContainerStyle={{paddingTop: top + 8, paddingBottom: bottom + 100}}>
      <Words bold size={34} style={styles.head}>
        Load
      </Words>
      {groups.map(({title, rows}) => (
        <Section key={title} title={title}>
          <View style={styles.rows}>
            {rows.map(({key, title: name, line, word}) => (
              <View key={key} style={styles.row}>
                <View style={styles.title}>
                  <Words>{name}</Words>
                  <Words soft size={12}>
                    {line}
                  </Words>
                </View>
                <View style={styles.choice}>
                  <Choice
                    words={choices[key].map(value => word(value as never))}
                    chosen={(choices[key] as unknown[]).indexOf(load[key])}
                    onChoose={n => setLoad({[key]: choices[key][n]})}
                  />
                </View>
              </View>
            ))}
          </View>
        </Section>
      ))}
      <View style={styles.buttons}>
        <Button main title="Scroll and measure" onPress={() => navigate('Run', {})} />
        <Button title="Stream check" onPress={() => navigate('Check')} />
      </View>
      <Section title="Results">
        <View style={styles.rows}>
          {!results.length && <Words soft>None yet. A run lands here and in the device's log.</Words>}
          {results.map((result, n) => (
            <View key={results.length - n} style={[styles.result, {borderColor: theme.line}, n === 0 && styles.first]}>
              <Words size={14}>{inWords(result.load)}{result.dev && ' · with Metro, so slower'}</Words>
              <Figures result={result} />
            </View>
          ))}
        </View>
      </Section>
    </ScrollView>
  );
};

const styles = StyleSheet.create({
  head: {paddingHorizontal: edge, marginBottom: -12},
  rows: {paddingHorizontal: edge, gap: 14},
  row: {flexDirection: 'row', alignItems: 'center', gap},
  title: {width: 92},
  choice: {flex: 1, maxWidth: 420},
  buttons: {paddingHorizontal: edge, paddingTop: 28, gap: 10},
  result: {gap: 8, paddingTop: 14, borderTopWidth: StyleSheet.hairlineWidth},
  first: {paddingTop: 0, borderTopWidth: 0},
});
