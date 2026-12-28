<p align="center">
  <img src="docs/media/icon.png" alt="MobileRig" width="96" height="96">
</p>

<h1 align="center">MobileRig</h1>

<p align="center"><b>See and control your phones, emulators and simulators from your Mac.</b></p>

<p align="center">Works on one Mac. Add a spare one to use its memory for devices and builds.</p>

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
  <img src="docs/media/poster.png" width="792" alt="A drawing of two Macs joined by a cable. The main Mac shows the app's menu bar panel, with a switch between This Mac and Spare Mac, and tabs for Devices, Ports and Storage. Devices is open: a running emulator, an app running in droidsim and two phones, then what is ready to boot, with four more devices folded. At the foot are memory, CPU, GPU and chip temperature. The spare Mac, which is optional, shows its own panel: running with one Mac linked, 21 of 48 GB of memory in use, CPU, GPU and chip temperature, what is running now, its devices, Pause and Kill all devices.">
</p>

## What it does

Testing a mobile app usually means a phone on a cable, emulators eating your Mac's memory (a single iOS simulator can
hold 8 to 12 GB), and a paid cloud when that is not enough. MobileRig puts the devices you already own in one list in the
menu bar, with no cloud and no account.

It is **early**: the [guide](docs/GUIDE.md#what-is-checked-so-far) says what has been checked on real devices.

### Your phones

- **No USB cable.** An Android phone scans a QR code once. An iPhone pairs once in Apple's Device Hub. [How](docs/GUIDE.md#pair-your-phone)
- **Each opens in its own window.** Tap, swipe and type from your Mac, take screenshots, and drop an app on the window to
  install it.
- **Its buttons are at the top of the window** when you point there: Home, Recent apps and Screenshot, and on Android also Back
  and Rotate.

### On the Mac you work on

- **Emulators and simulators** from Android Studio and Xcode boot, open and stop from the same list. Make new ones or delete
  them there too. [How](docs/GUIDE.md#emulators-and-simulators)
- **An Android app without an emulator.** Choose an `.apk` and Google's droidsim opens it in about a second. Run it again
  and it picks up your new build. It has no Google Play
  services, permission questions or camera, so use an emulator for those. [How](docs/GUIDE.md#android-apps-without-an-emulator)
- **Ports** shows which project holds which port, such as Metro on 8081, for how long and with how much memory. One click stops it. [How](docs/GUIDE.md#ports)
- **Your dev server on your emulators** (early). One switch in Ports lets a debug app load from it as `localhost`, on the spare Mac too.
  [How](docs/GUIDE.md#let-devices-use-a-dev-server)
- **Storage** shows what Gradle, Xcode, CocoaPods, npm and your projects' builds take. Clear one at a time, and it says
  first what the next build has to do again. [How](docs/GUIDE.md#storage)

### On a spare Mac, if you have one

- **Your Mac keeps its memory.** Emulators and simulators run there and open in windows on yours, over a Thunderbolt cable, or
  [Wi-Fi](docs/GUIDE.md#use-it-without-the-cable) when the cable is out.
- **It builds your project too**, as a separate user, while you watch the output on yours. Debug builds for Android and iOS
  simulators. [How](docs/GUIDE.md#build-on-the-spare-mac)
- **Android foldables and the iPhone Duo fold** in their windows, and each device has a log you can search.
- **You stay in control of it.** Its panel shows memory and what is running. Idle devices shut down after 30 minutes, or a time you
  choose. Pause it, or stop every device at once.

### AI agents

Turn it on in Settings, and an agent such as Claude Code can see, tap and type on your devices. It can't delete a device or run a
command, and Settings lists what it did. [How](docs/GUIDE.md#let-an-ai-agent-use-your-devices)

## Get started

You need an Apple silicon Mac on macOS 26 or later, and Xcode 26 or later to build the app.

```bash
git clone https://github.com/MKS-01/mobilerig && cd mobilerig
make app                            # builds apps/mac/dist/MobileRig.app
```

1. Move the app to Applications and open it. It lives in the menu bar, with no Dock icon.
2. Choose **I only have this one**. Your emulators and simulators are listed already.
3. Press the power symbol on one. It opens in its own window.

Then add what you have. The [guide](docs/GUIDE.md) has every step:

| Setup | In short |
| --- | --- |
| [One Mac](docs/GUIDE.md#set-up-one-mac) | The three steps above |
| [A phone](docs/GUIDE.md#pair-your-phone) | Press **+**, choose **Pair a phone**, then scan the code, or pair in Device Hub for an iPhone |
| [A spare Mac](docs/GUIDE.md#add-a-spare-mac) | Connect a Thunderbolt 4 or newer cable, open the app on both, and type the 6 digits yours shows on the spare one. The rest installs by itself |

What each one needs:

| For | You also need |
| --- | --- |
| An Android phone | Android 11 or later, and `adb`: from Android Studio, or `brew install android-platform-tools` |
| An iPhone | iOS 27, and Xcode 27 on the Mac |
| Emulators, simulators | Android Studio, Xcode |
| A spare Mac | Apple silicon and macOS 26 or later, and Xcode for iOS simulators |
| droidsim | Google's [Android CLI](https://developer.android.com/tools/agents/android-cli), and a 280 MB download |

## How it works

Every device sends its screen to the app as live pictures, and your taps and keys go back the other way. How the app reaches it depends on
the device:

- **Android phone:** over Wi-Fi with `adb`, which starts a small program of ours on the phone. Nothing is installed there.
- **iPhone:** over Wi-Fi with CoreDevice, Apple's own link between Xcode and an iPhone.
- **This Mac's emulators and simulators:** through our server, `mobilerigd`, which the app runs here. Only this Mac can reach it.
- **droidsim:** the Android app runs as a program on your Mac, in a sandbox that keeps it from your files.
- **Spare Mac**, which the app calls **the rig**: through the same server there, over Thunderbolt. The connection is encrypted, and only
  Macs you paired get in.

It is all Swift with no outside packages, except the program on the Android phone, which is Kotlin.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the MobileRig app, where every device opens in its own window. It runs its own Android emulators and iOS simulators, and Android apps in droidsim. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi. A spare Mac, called the rig, is optional: over a Thunderbolt cable, or Wi-Fi when the cable is out, it runs Android emulators, phones on USB, iOS simulators and builds of your project with its own memory.">
</p>

## License

[Apache License 2.0](LICENSE)
