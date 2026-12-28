import {createNativeBottomTabNavigator} from '@react-navigation/bottom-tabs/unstable';
import {DarkTheme, DefaultTheme, type LinkingOptions, NavigationContainer} from '@react-navigation/native';
import {createNativeStackNavigator} from '@react-navigation/native-stack';
import {Linking, Platform, Settings, StatusBar} from 'react-native';
import {SafeAreaProvider} from 'react-native-safe-area-context';
import {useMemory} from './load/usePressure';
import type {Pages, Tabs} from './navigation';
import {Cart} from './screens/Cart';
import {Catalogue} from './screens/Catalogue';
import {Check} from './screens/Check';
import {Load} from './screens/Load';
import {ProductPage} from './screens/ProductPage';
import {Shop} from './screens/Shop';
import {useStore} from './store';
import {useTheme} from './theme';

const Tab = createNativeBottomTabNavigator<Tabs>();
const Stack = createNativeStackNavigator<Pages>();

// cartload://run?products=10000&list=flat&prices=200 starts a run, cartload://check opens the stream check.
const linking: LinkingOptions<Pages> = {
  prefixes: ['cartload://'],
  // iOS asks before it opens a link. One given as `-link` when the app is launched starts at once.
  getInitialURL: async () => (Platform.OS === 'ios' && (Settings.get('link') as string | undefined)) || Linking.getInitialURL(),
  config: {
    initialRouteName: 'Tabs',
    screens: {
      Tabs: {screens: {Shop: 'shop', Cart: 'cart', Load: 'load'}},
      Run: 'run',
      Check: 'check',
      Product: {path: 'product/:id', parse: {id: Number}},
    },
  },
};

const icons = {
  Shop: {symbol: 'bag', image: require('./assets/icons/shop.png')},
  Cart: {symbol: 'cart', image: require('./assets/icons/cart.png')},
  Load: {symbol: 'gauge.with.needle', image: require('./assets/icons/load.png')},
} as const;

/** The system's own bar: glass on iOS, Material on Android. */
const TabPages = () => {
  const theme = useTheme();
  const count = useStore(s => Object.values(s.cart).reduce((sum, n) => sum + n, 0));
  return (
    <Tab.Navigator
      screenOptions={({route}) => ({
        headerShown: false,
        tabBarMinimizeBehavior: 'onScrollDown',
        // The pages leave room for the status bar themselves, or it is counted twice.
        overrideScrollViewContentInsetAdjustmentBehavior: false,
        tabBarIcon:
          Platform.OS === 'ios' ? {type: 'sfSymbol', name: icons[route.name].symbol} : {type: 'image', source: icons[route.name].image},
        tabBarActiveTintColor: theme.text,
        tabBarActiveIndicatorColor: theme.fill,
      })}>
      <Tab.Screen name="Shop" component={Shop} />
      <Tab.Screen name="Cart" component={Cart} options={{tabBarBadge: count || undefined}} />
      <Tab.Screen name="Load" component={Load} />
    </Tab.Navigator>
  );
};

export default function App() {
  const theme = useTheme();
  useMemory();
  const from = theme.isDark ? DarkTheme : DefaultTheme;
  const colors = {...from.colors, primary: theme.blue, background: theme.back, card: theme.card, text: theme.text, border: theme.line};
  return (
    <SafeAreaProvider>
      <StatusBar barStyle={theme.isDark ? 'light-content' : 'dark-content'} />
      <NavigationContainer linking={linking} theme={{...from, colors}}>
        <Stack.Navigator screenOptions={{headerBackButtonDisplayMode: 'minimal', headerShadowVisible: false, headerStyle: {backgroundColor: theme.back}, headerTintColor: theme.text}}>
          <Stack.Screen name="Tabs" component={TabPages} options={{headerShown: false}} />
          <Stack.Screen name="Catalogue" component={Catalogue} />
          <Stack.Screen name="Run" component={Catalogue} />
          <Stack.Screen name="Product" component={ProductPage} options={{title: '', headerTransparent: true, headerStyle: {backgroundColor: 'transparent'}, headerTintColor: '#1c1c1e'}} />
          <Stack.Screen name="Check" component={Check} options={{title: 'Stream check'}} />
        </Stack.Navigator>
      </NavigationContainer>
    </SafeAreaProvider>
  );
}
