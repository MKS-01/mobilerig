<p align="center">
  <img src="docs/media/icon.png" alt="mac-mobile-lab" width="96" height="96">
</p>

<h1 align="center">mac-mobile-lab</h1>

<h3 align="center">Every phone you test on, in one Mac app.</h3>

<p align="center">Your own Android phone and iPhone over Wi-Fi, with no USB cable. Emulators and simulators on a spare Mac, so yours keeps its memory. No cloud and no account.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS_26-Apple_silicon-0a0a0a?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-0a0a0a?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/TypeScript-0a0a0a?style=flat-square&logo=typescript&logoColor=white" alt="TypeScript">
  <img src="https://img.shields.io/badge/Bun-0a0a0a?style=flat-square&logo=bun&logoColor=white" alt="Bun">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-0a0a0a?style=flat-square" alt="Apache-2.0 License"></a>
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="docs/GUIDE.md">Guide</a>
</p>

<p align="center">
  <img src="docs/media/poster.png" alt="A drawing of two Macs joined by a cable. Your Mac: the menu bar with the app's panel open, the main window with its toolbar listing every device, and a real iPhone 13 mini in its own window over Wi-Fi. Your spare Mac: its own menu bar and panel, with the linked Mac, Pause, 21 of 48 GB of memory in use, what is running and Kill all devices. It runs the emulators, so your Mac keeps its memory.">
</p>

## What it does

Testing a mobile app usually means a phone on a cable, emulators eating your Mac's memory (a single iOS
simulator can hold 8 to 12 GB), and a paid cloud when that is not enough. mac-mobile-lab puts the
devices you already own in one app.

- **One place for every device.** Your real phones, emulators and simulators in one list, each in
  its own window.
- **No USB cable for your phones.** Scan a QR code for Android. Pair an iPhone once in Apple's Device Hub.
- **Your Mac keeps its memory.** Emulators, simulators and builds run on a second Mac, over one Thunderbolt cable.
- **Your own hardware.** A spare Mac instead of a rented device cloud, with nothing to sign up for.
- **Ready for AI agents.** Switch it on and your agent can see, tap and type on your devices (early).

## Your own phones

No spare Mac needed. The phone connects straight to the Mac you work on.

- **Pair once.** An Android 11+ phone on the same Wi-Fi scans a QR code in the app. An iPhone pairs in
  Apple's Device Hub.
- **Use the real device.** Each phone opens in its own window. Tap, swipe and type from your Mac, and
  drop an app on the window to install it.
- **Its buttons are at the top of the window**, when you point there: Home, Recent apps and Screenshot,
  and on Android also Back and Rotate. Screenshots go to your Downloads folder, and an Android phone's logs
  are in the Device menu.

Early: tried on one Galaxy S22 and one iPhone 13 mini. The [guide](docs/GUIDE.md#what-is-checked-so-far) says what is not
checked yet.

## The spare Mac

The app calls it **the rig**. The same app runs on it, sets it up and keeps watch over it.

- **Emulators and simulators** open on your Mac, in the real device's body where Xcode or the Android
  SDK has it, and Android foldables fold. Each has a log window you can search. Early: a simulator boots
  from the app, but its picture is not confirmed on the current setup.
- **Builds** run there too, as a separate user ([below](#builds-and-ai-agents)).
- **It looks after itself.** The menu bar shows memory and how many devices fit. Early, not tried on a
  real rig: it warns when memory gets tight and refuses a device that won't fit, idle devices shut down after
  30 minutes (you choose), and you can pause it or stop every device at once.

## Get started

| For | You need |
| --- | --- |
| Your Android phone | One Apple silicon Mac on macOS 26 or later, with `adb` from Android Studio or `brew install android-platform-tools` |
| Your iPhone (early) | One Apple silicon Mac on macOS 26 or later with Xcode 27, and iOS 27 on the iPhone |
| Emulators, simulators and builds | A second Apple silicon Mac on macOS 26 or later and a Thunderbolt 4 (or newer) cable. For iOS simulators, Xcode on it |

**1. Build the app** on the Mac you work on, then move it to Applications. This needs Xcode 26 or
later and [Bun](https://bun.sh).

```bash
git clone https://github.com/MKS-01/mac-mobile-lab && cd mac-mobile-lab
make setup && make app              # builds apps/mac/dist/mac-mobile-lab.app
```

**2. Pair your phone.** Press **Pair Android** and scan the QR code from the phone's Wireless debugging, or press
**Pair iPhone** and pair once in Device Hub. [Every step](docs/GUIDE.md#pair-your-phone)

**3. Add a spare Mac**, now or later. Open the app on both Macs, type the 6 digits yours shows on the spare one, and
confirm. The rest installs by itself. [Every step](docs/GUIDE.md#add-a-spare-mac)

## Builds and AI agents

- **Build on the spare Mac** (early). Add an `mml.toml` to your project, press Build, and install the APK on a
  device. Android debug builds only so far. [How to build](docs/GUIDE.md#build-on-the-spare-mac)
- **Let an AI agent use your devices** (early). Switch it on in Settings and add the app to Claude Code. It connects and
  lists devices; no action on a device has been tried yet. [How to set it up](docs/GUIDE.md#let-an-ai-agent-use-your-devices)

## How it works

The app on your Mac reaches an Android phone with `adb`, an iPhone with Apple's own `devicectl` and
CoreDevice, and a spare Mac, called **the rig**, through its
server there. Screens come back as video, and your taps and keys go the other way.

The app is Swift (SwiftUI). The rig's server, `mmld`, is TypeScript on Bun, with a small Swift helper
that encodes the screens and drives the simulators. For a phone, the app downloads
[scrcpy](https://github.com/Genymobile/scrcpy)'s server once and checks it before using it.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the mac-mobile-lab app, where every device opens in its own window. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi, with no spare Mac needed. Over one Thunderbolt cable your Mac also reaches the rig, your spare Mac, which runs Android emulators, phones on USB, iOS simulators and builds of your project as a separate user.">
</p>

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). For a security flaw, see [SECURITY.md](SECURITY.md).

## License

[Apache License 2.0](LICENSE)
