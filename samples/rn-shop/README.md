# Cartload

A heavy shop for testing devices on a rig: thousands of products, large pictures and prices that change while you scroll. React Native 0.89 from its
Community CLI, with Swift packages in place of CocoaPods. A test fixture, not part of MobileRig.

It has two shops. **Online** loads real photos, pages and search results from [DummyJSON](https://dummyjson.com), a free, open-source shop API that needs no
key. **Drawn** is made inside the app (its pictures come from `tools/art.swift`) and needs no network, so its runs can be compared from one day to the next.

## Run it

In MobileRig, add this folder under **Builds**, press **Build**, then **Install**. The app carries its JavaScript, so it opens without a dev server.
To edit it live, run `bun install` and `bun run start` here, turn on Metro's port under **Ports**, and open the app again. That needs Node on
your Mac: Metro starts under Bun but does not answer. Builds need Bun only.

## Load it

The **Load** tab sets how hard the app works. The settings stay on while you use the catalogue by hand.

| Setting | What it tests |
| --- | --- |
| Products | from the online shop, or drawn |
| Slow server | up to 3 seconds before each online page |
| How many | 100 to 10,000 in one list. The online shop has 194, and starts again after the last |
| List | FlashList or FlatList |
| Live prices | up to 200 changes a second |
| Busy script | up to 16 ms of work in every frame |
| Memory | up to 500 MB more, to see how many devices fit |

**Scroll and measure** scrolls the catalogue at a steady speed and shows the frames a second of the screen and of JavaScript, how many frames were late, and the longest gap.
It also shows how long pictures took to come, and how long the list stood waiting for its next page. That is what the device drew. What reaches your Mac is a separate matter:

**Stream check** numbers every frame, as digits and as black and white squares, beside a bar that should glide. The pad turns white the moment the app sees a touch.

## From a script

Open a link on the device. The settings are for that run only; one left out is as in the Load tab. `source` is `online` or `drawn`, `list` is `flash` or `flat`, `delay` is in milliseconds, and the
numbers are the ones the Load tab offers.

```
cartload://run?source=drawn&products=10000&list=flat&prices=200&busy=4&memory=300&seconds=10
cartload://run?source=online&products=1000&delay=1000
cartload://check
```

```bash
adb shell "am start -a android.intent.action.VIEW -d 'cartload://run?source=drawn&seconds=10'"
adb logcat -d | grep CARTLOAD

# iOS asks before it opens a link, so give it to the app at launch
xcrun simctl launch --terminate-running-process booted dev.mobilerig.cartload -link 'cartload://run?source=drawn&seconds=10'
xcrun simctl spawn booted log show --last 1m --info --predicate 'eventMessage CONTAINS "CARTLOAD "'
```

A run starts once the first products are there and the memory is held, and ends with one line in the device's log:
`CARTLOAD {"dev":false,"load":{…},"screen":{"fps":60,"late":0,"worst":17},"script":{…},"pictures":{…},"waited":0}`.
Stop Metro before you measure: with it running the app uses the development JavaScript, which is several times slower, and `dev` is `true`. If the online shop does not
answer, the line has an `error` in place of the figures.
