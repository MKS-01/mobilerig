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

Testing a mobile app usually means a phone on a cable, emulators eating your Mac's memory, and a paid cloud when that
is not enough. MobileRig puts the devices you already own in one app.

| Feature | What it does |
| --- | --- |
| **[Your phones](docs/GUIDE.md#pair-your-phone)** | See and control your Android phone or iPhone in a window, over Wi-Fi |
| **[Emulators and simulators](docs/GUIDE.md#emulators-and-simulators)** | Boot, open, make and delete the ones on this Mac |
| **[droidsim](docs/GUIDE.md#android-apps-without-an-emulator)** | Open an `.apk` in about a second, without an emulator. No Google Play services |
| **[Ports](docs/GUIDE.md#ports)** | See which project holds a port, such as Metro on 8081, and stop it |
| **[Storage](docs/GUIDE.md#storage)** | See what Gradle, Xcode and other build caches take, and clear them |
| **[AI agents](docs/GUIDE.md#let-an-ai-agent-use-your-devices)** | Let Claude Code see, tap and type on your devices. Off until you turn it on |

MobileRig is **early**: the [guide](docs/GUIDE.md#what-is-checked-so-far) says what has been checked on real devices.

## Get started

You need an Apple silicon Mac on macOS 26 or later, and Xcode 26 or later to build the app.

```bash
git clone https://github.com/MKS-01/mobilerig && cd mobilerig
make app                            # builds apps/mac/dist/MobileRig.app
```

1. Move the app to Applications and open it. It lives in the menu bar, with no Dock icon.
2. Choose **I only have this one**. Your emulators and simulators are listed already.
3. Press **Pair Android** or **Pair iPhone** to add a phone.

Some devices need a little more:

| For | You also need |
| --- | --- |
| An Android phone | Android 11 or later, and `adb`: from Android Studio, or `brew install android-platform-tools` |
| An iPhone | iOS 27, and Xcode 27 on the Mac |
| Emulators, simulators | Android Studio, Xcode |
| droidsim | Google's [Android CLI](https://developer.android.com/tools/agents/android-cli), and a 280 MB download |

## Add a spare Mac

Optional. A second Apple silicon Mac, joined by a Thunderbolt 4 or newer cable, can run the emulators and simulators so yours keeps its memory.
It also [builds your project](docs/GUIDE.md#build-on-the-spare-mac), and you watch the output on yours.

Open the app on both Macs, type the 6 digits yours shows on the spare one, and confirm. The rest installs by itself.
[Every step](docs/GUIDE.md#add-a-spare-mac)

## How it works

The app reaches an Android phone with `adb`, an iPhone with Apple's CoreDevice, and a spare Mac, called **the rig**, through our own server
there. This Mac's emulators and simulators use the same server, reachable only from this Mac. It is all Swift with no
outside packages, except a small Kotlin program that `adb` starts on an Android phone.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the MobileRig app, where every device opens in its own window. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi, with no spare Mac needed. Over one Thunderbolt cable your Mac also reaches the rig, your spare Mac, which runs Android emulators, phones on USB, iOS simulators and builds of your project as a separate user.">
</p>

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md). For a security flaw, see [SECURITY.md](SECURITY.md).

## License

[Apache License 2.0](LICENSE)
