import {Platform, useColorScheme} from 'react-native';

// Apple's system colours, light and dark.
const light = {
  isDark: false,
  back: '#ffffff',
  card: '#ffffff',
  text: '#1c1c1e',
  soft: '#6c6c70',
  line: '#e5e5ea',
  fill: '#f2f2f7',
  photo: '#f2f2f7',
  /** The chosen part of a switch. */
  thumb: '#ffffff',
  blue: '#007aff',
  green: '#248a3d',
  red: '#d70015',
  orange: '#c93400',
};
const dark: typeof light = {
  isDark: true,
  back: '#161618',
  card: '#202023',
  text: '#e6e6ea',
  soft: '#98989f',
  line: '#343438',
  fill: '#2c2c2f',
  photo: '#c7c7cc',
  thumb: '#48484a',
  blue: '#0a84ff',
  green: '#30d158',
  red: '#ff453a',
  orange: '#ff9f0a',
};

export type Theme = typeof light;
export const useTheme = (): Theme => (useColorScheme() === 'light' ? light : dark);

export const mono = Platform.select({ios: 'Menlo', default: 'monospace'});
