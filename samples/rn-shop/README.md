# Cartload

A heavy shop for testing devices on a rig: long lists, large pictures, and prices that change while you scroll.

It is a test fixture, not part of MobileRig. It uses React Native 0.89 from the Community CLI, with Swift packages in place of CocoaPods.

## Run it

1. In MobileRig, add this folder under **Builds**.
2. Press **Build**, then **Install**.

The app carries its JavaScript, so it opens without a dev server. The build needs Bun only.

### Edit it live

This needs Node on your Mac: Metro starts under Bun, but does not answer.

1. Run `bun install`, then `bun run start` in this folder.
2. In MobileRig, turn on Metro's port under **Ports**.
3. Open the app again.

## Where products come from

| Shop | Products | Use it for |
| --- | --- | --- |
| **Online** | [DummyJSON](https://dummyjson.com), a free, open-source shop API: real photos, pages and search. No key needed | How the app behaves on a network |
| **Drawn** | Made inside the app, with pictures from `tools/art.swift` | Runs you compare from one day to the next |

The online shop has 194 products. A longer list starts again after the last one.

## Set the load

The **Load** tab has these settings. They stay on while you use the catalogue by hand.

| Setting | Choices |
| --- | --- |
| Products | Online or drawn |
| Slow server | Up to 3 seconds before each online page |
| How many | 100, 1,000 or 10,000 in one list |
| List | FlashList or FlatList |
| Live prices | Up to 200 changes a second |
| Busy script | Up to 16 ms of JavaScript work in every frame |
| Memory | Up to 500 MB held, to see how many devices fit |
| Run | Scrolls for 5, 10 or 30 seconds |

## Measure

**Scroll and measure** scrolls the catalogue at a steady speed, then shows:

- frames a second and late frames, for the screen and for JavaScript
- how long pictures took to come
- how long the list waited for its next page, if it did

Stop Metro first. With it running the app uses the development JavaScript, which is several times slower.

**Stream check** is for the picture that reaches your Mac, which the figures above say nothing about:

- Every frame has a number, as digits and as black and white squares, so a recording shows which ones were lost.
- The bar should glide without a jump.
- The pad turns white the moment the app sees a touch.

## Run it from a script

Open a link on the device:

```
cartload://run?source=drawn&products=10000&list=flat&prices=200&busy=4&memory=300&seconds=10
cartload://run?source=online&products=1000&delay=1000
cartload://check
```

- `source` is `online` or `drawn`, and `list` is `flash` or `flat`.
- `delay` is in milliseconds: `0`, `1000` or `3000`.
- The other numbers are the ones the Load tab offers.
- The settings are for that run only. One left out is as in the Load tab.

**Android**

```bash
adb shell "am start -a android.intent.action.VIEW -d 'cartload://run?source=drawn&seconds=10'"
adb logcat -d | grep CARTLOAD
```

**iOS** asks before it opens a link, so give it to the app at launch:

```bash
xcrun simctl launch --terminate-running-process booted dev.mobilerig.cartload -link 'cartload://run?source=drawn&seconds=10'
xcrun simctl spawn booted log show --last 1m --info --predicate 'eventMessage CONTAINS "CARTLOAD "'
```

### The result

A run starts once the first products are there and the memory is held. It ends with one line in the device's log, `CARTLOAD` and then JSON:

| Field | What it says |
| --- | --- |
| `dev` | `true` if Metro's development JavaScript was used: don't compare that run with others |
| `load` | The settings of the run |
| `screen`, `script` | `fps`, `late` (percent of frames) and `worst` (the longest gap in ms), for the screen and for JavaScript |
| `pictures` | `count`, `failed`, `median` and `slowest` (in ms) |
| `waited` | Milliseconds spent waiting for the next page |
| `error` | In place of the figures, if the online shop did not answer |
