import type {NavigatorScreenParams} from '@react-navigation/native';

export type Tabs = {Shop: undefined; Cart: undefined; Load: undefined};
export type Pages = {
  Tabs: NavigatorScreenParams<Tabs>;
  Catalogue: {kind?: number} | undefined;
  /** The catalogue scrolling by itself, with the load a link names. */
  Run: Record<string, string> | undefined;
  Product: {id: number};
  Check: undefined;
};

declare global {
  namespace ReactNavigation {
    interface RootParamList extends Pages {}
  }
}
