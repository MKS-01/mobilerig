<p align="center">
  <img src="docs/media/icon.png" alt="MobileRig" width="96" height="96">
</p>

<h1 align="center">MobileRig</h1>

<p align="center"><b>Your phones, emulators and simulators, in your Mac's menu bar.</b></p>

<p align="center">One Mac is enough. Add a spare one and it runs the emulators, simulators and builds for you. No cloud, no account.</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS_26-Apple_silicon-0a0a0a?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-0a0a0a?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-0a0a0a?style=flat-square" alt="Apache-2.0 License"></a>
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="docs/GUIDE.md">Guide</a>
</p>

<p align="center">
  <img src="docs/media/poster.png" width="792" alt="A drawing of two Macs joined by a cable. The main Mac shows the app's menu bar panel, with a switch between This Mac and Spare Mac, and tabs for Devices, Ports and Storage. Devices is open: an app running in droidsim, a running emulator, two phones and a simulator that is off. The spare Mac, which is optional, shows its own panel, with the linked Mac, Wireless, Pause, 21 of 48 GB of memory in use, what is running and Kill all devices.">
</p>

## What it does

Testing a mobile app usually means a phone on a cable, emulators eating your Mac's memory (a single iOS
simulator can hold 8 to 12 GB), and a paid cloud when that is not enough. MobileRig puts the
devices you already own in one app.

- **One place for every device.** Your real phones, emulators and simulators in one list in the menu bar, each
  opening in its own window.
- **No USB cable for your phones.** Scan a QR code for Android. Pair an iPhone once in Apple's Device Hub.
- **One Mac is enough.** Run this Mac's emulators and simulators, open an `.apk` without an emulator, free a stuck port and clear build caches (early).
- **A second Mac keeps yours free.** Emulators, simulators and builds run there, over one Thunderbolt cable, in place of a rented device cloud.
- **Ready for AI agents.** Switch it on and your agent can see, tap and type on your devices (early).

## Your own phones

No spare Mac needed. The phone connects straight to the Mac you work on.

- **Pair once.** An Android 11+ phone on the same Wi-Fi scans a QR code in the app. An iPhone pairs in
  Apple's Device Hub.
- **Use the real device.** Each phone opens in its own window. Tap, swipe and type from your Mac, and
  drop an app on the window to install it.
- **Its buttons are at the top of the window**, when you point there: Home, Recent apps and Screenshot,
  and on Android also Back and Rotate. Screenshots go to your Downloads folder. **More** (…) has the rest, such as
  installing an app and an Android phone's logs.

Early: works on the two phones tried, a Galaxy S22 and an iPhone 13 mini. The [guide](docs/GUIDE.md#what-is-checked-so-far) says what is not
checked yet.

## One Mac is enough

The whole app works on the Mac you already have, except builds, which need a spare one. Along with your phones you get these, all early:

- **This Mac's own emulators and simulators** boot, open and stop from the same panel, beside your phones. Make new ones or
  delete them there too. [How](docs/GUIDE.md#emulators-and-simulators)
- **An Android app without an emulator.** Choose an `.apk` and Google's droidsim opens it in about a second, in a phone's body with touch,
  typing, Back, rotation, screenshots and logs. The two apps measured held about 315 and 480 MB of memory, with about
  100 MB more for Google's launcher. Run it again and it picks up your
  new build. It is Android 17 without Google Play services, permission questions or a camera, so your emulators stay for
  those. [How](docs/GUIDE.md#android-apps-without-an-emulator)
- **Ports** shows which project holds which port, such as Metro on 8081, with how long it has run and the memory it holds.
  One click stops it. [How](docs/GUIDE.md#ports)
- **Storage** shows what Gradle, Xcode, Android Studio, CocoaPods, Bun, npm and each of your projects' builds take. Clear one at a time: it
  says how much that frees and what the next build has to do again, and refuses while a tool is using it. [How](docs/GUIDE.md#storage)

## The spare Mac

The app calls it **the rig**. The same app runs on it, sets it up and keeps watch over it.

- **Emulators and simulators** open on your Mac, in the real device's body where Xcode or the Android
  SDK has it, and Android foldables and the iPhone Duo fold. Each has a log window you can search. Early:
  of the simulators, only the iPhone 17e, iPhone Air and iPhone Duo have been tried.
- **Make and delete devices** from either Mac: pick a model and an Android or iOS version. An Android version that is
  missing is downloaded for you. Early: making one is not tried on a real rig yet. [How](docs/GUIDE.md#add-and-delete-devices)
- **Without the cable** (early): turn on **Wireless** on the spare Mac, and your Mac moves to Wi-Fi when you unplug and back when you
  plug in. Off until you turn it on, and only your paired Macs get in. Screens can stutter; the cable stays the fast way. [How](docs/GUIDE.md#use-it-without-the-cable)
- **Builds** run there too, as a separate user ([below](#builds-and-ai-agents)).
- **It looks after itself.** The panel under its menu bar icon shows memory and what is running. Early, not tried on a
  real rig: it warns when memory gets tight and refuses a device that won't fit, idle devices shut down after
  30 minutes (you choose), and you can pause it or stop every device at once.

## Get started

| For | You need |
| --- | --- |
| Your Android phone | One Apple silicon Mac on macOS 26 or later, with `adb` from Android Studio or `brew install android-platform-tools` |
| Your iPhone (early) | One Apple silicon Mac on macOS 26 or later with Xcode 27, and iOS 27 on the iPhone |
| This Mac's emulators and simulators (early) | One Apple silicon Mac on macOS 26 or later, with Android Studio or Xcode |
| Android apps in droidsim (early) | One Apple silicon Mac on macOS 26 or later, with Google's [Android CLI](https://developer.android.com/tools/agents/android-cli). The app downloads the rest, about 280 MB |
| Ports and Storage (early) | One Apple silicon Mac on macOS 26 or later |
| Emulators, simulators and builds on a spare Mac | A second Apple silicon Mac on macOS 26 or later and a Thunderbolt 4 (or newer) cable. For iOS simulators, Xcode on it |

**1. Build the app** on the Mac you work on, then move it to Applications. This needs Xcode 26 or
later, and nothing else.

```bash
git clone https://github.com/MKS-01/mobilerig && cd mobilerig
make app                            # builds apps/mac/dist/MobileRig.app
```

**2. Open it and choose "I only have this one".** The app is a panel under its menu bar icon, with no Dock icon and no main window. There is
nothing more to set up.

**3. Use it on this one Mac:**

| To | Do this |
| --- | --- |
| Use your Android phone | Press **Pair Android** and scan the QR code from the phone's Wireless debugging. [Every step](docs/GUIDE.md#pair-your-phone) |
| Use your iPhone | Press **Pair iPhone** and pair once in Device Hub. [Every step](docs/GUIDE.md#pair-your-phone) |
| Run an emulator or simulator | In **Devices**, press the power symbol on its row. It opens in its own window. [More](docs/GUIDE.md#emulators-and-simulators) |
| Try an `.apk` without an emulator | On the **droidsim** row press **Get** the first time, then **Choose APK…** [More](docs/GUIDE.md#android-apps-without-an-emulator) |
| Free a port, such as Metro's 8081 | In **Ports**, press the square on its row. [More](docs/GUIDE.md#ports) |
| Get disk space back | In **Storage**, press the bin on a row. [More](docs/GUIDE.md#storage) |

**4. Add a spare Mac, if you have one**, now or later. Open the app on both Macs, type the 6 digits yours shows on the spare one, and
confirm. The rest installs by itself. [Every step](docs/GUIDE.md#add-a-spare-mac)

## Builds and AI agents

- **Build on the spare Mac** (early). Choose your project's folder. If it has no `mobilerig.toml`, one click hands the job of
  writing it to Claude Code, or you copy the prompt for another agent. You read the commands, then press **Build** and watch
  the output. Android and iOS simulator debug builds only, and installing one on a device is not tried yet. [How to build](docs/GUIDE.md#build-on-the-spare-mac)
- **Let an AI agent use your devices** (early). Switch it on in Settings and add the app to Claude Code. It connects and
  lists devices; no action on a device has been tried yet. [How to set it up](docs/GUIDE.md#let-an-ai-agent-use-your-devices)

## How it works

The app on your Mac reaches an Android phone with `adb`, an iPhone with Apple's own `devicectl` and
CoreDevice, and a spare Mac, called **the rig**, through its
server there, over Thunderbolt, or Wi-Fi if you allow it. For this Mac's own emulators and simulators it runs that same server here,
reachable only from this Mac. Screens come back as video, and your taps and keys go the other way.

All of it is Swift: the SwiftUI app and the rig's server, `mobilerigd`, with no outside packages. The one
exception is a small Kotlin program of our own, with the parts of Kotlin's own library it needs, that `adb` starts on an Android phone, with nothing installed there.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the MobileRig app, where every device opens in its own window. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi, with no spare Mac needed. Over one Thunderbolt cable your Mac also reaches the rig, your spare Mac, which runs Android emulators, phones on USB, iOS simulators and builds of your project as a separate user.">
</p>

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). For a security flaw, see [SECURITY.md](SECURITY.md).

## License

[Apache License 2.0](LICENSE)
