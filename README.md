<h1><img src="docs/media/icon.png" alt="" width="44" height="44" align="top"> MobileRig</h1>

**See and control your phones, emulators and simulators from your Mac's menu bar.**

One list for every device you own, each in its own window. No cloud, no account. If you have a spare Mac, its memory runs
the devices and builds instead of yours.

[Get started](#get-started) · [Guide](docs/GUIDE.md) · macOS 26 on Apple silicon · Swift · [Apache 2.0](LICENSE)

<img src="docs/media/poster.png" width="100%" alt="A drawing of two Macs joined by a cable. The main Mac shows the app's menu bar panel, with a switch between This Mac and Spare Mac, and tabs for Devices, Ports and Storage. Devices is open: a running emulator, an app running in droidsim and two phones, then what is ready to boot, with four more devices folded. At the foot are memory, CPU, GPU and chip temperature. The spare Mac, which is optional, shows its own panel: running with one Mac linked, 21 of 48 GB of memory in use, CPU, GPU and chip temperature, what is running now, its devices, Pause and Kill all devices.">

> [!NOTE]
> MobileRig is early. The guide lists [what has been checked on real devices](docs/GUIDE.md#what-is-checked-so-far) and what has not.

## Get started

You need an Apple silicon Mac on macOS 26 or later, and Xcode 26 or later to build the app.

```bash
git clone https://github.com/MKS-01/mobilerig && cd mobilerig
make app                            # builds apps/mac/dist/MobileRig.app
```

Move the app to Applications, open it from there, and click its icon in the menu bar. Then pick what you have:

<details open>
<summary><b>Just this Mac</b></summary>

You need Android Studio for emulators, and Xcode for simulators.

1. Choose **Use this Mac**. Your emulators and simulators are listed already.
2. Press the power symbol on one. It opens in its own window.

[All the steps](docs/GUIDE.md#set-up-one-mac)

</details>

<details>
<summary><b>An Android phone</b></summary>

You need Android 11 or later, and `adb`: from Android Studio, or `brew install android-platform-tools`.

1. In the panel press **+**, choose **Pair a phone**, then **Pair Android**.
2. On the phone, open **Wireless debugging** in Developer options and scan the QR code.

[All the steps](docs/GUIDE.md#android)

</details>

<details>
<summary><b>An iPhone</b></summary>

You need iOS 27, and Xcode 27 on the Mac.

1. In the panel press **+**, choose **Pair a phone**, then **Pair iPhone**. Apple's Device Hub opens.
2. Pair the iPhone there, and turn on **Developer Mode** on it.

[All the steps](docs/GUIDE.md#iphone)

</details>

<details>
<summary><b>A spare Mac</b></summary>

You need a second Apple silicon Mac on macOS 26 or later, and a Thunderbolt 4 or newer cable. For iOS simulators it also needs Xcode.

1. Connect the two Macs, open the app on both and choose **I have a spare Mac too**: then **This is the spare one** there, **This is the one I work on** on yours.
2. Type the 6 digits yours shows on the spare one, and confirm. The rest installs by itself.

[All the steps](docs/GUIDE.md#add-a-spare-mac)

</details>

## What you can do

| To | What it does |
| --- | --- |
| **Use a phone without its cable** | Tap, swipe and type from your Mac, take screenshots, and drop an app on the window to install it. [How](docs/GUIDE.md#use-a-devices-window) |
| **Run emulators and simulators** | Boot, open and stop the ones from Android Studio and Xcode in one list. Foldables and the iPhone Duo fold in their windows, and each has a log you can search. [Make or delete them](docs/GUIDE.md#add-and-delete-devices) there too. |
| **Open an `.apk` without an emulator** | Google's droidsim starts it in about a second, after a 280 MB download. It needs Google's [Android CLI](https://developer.android.com/tools/agents/android-cli), and has no Google Play services, permission questions or camera. [How](docs/GUIDE.md#android-apps-without-an-emulator) |
| **Free a port** | See which project holds 8081, for how long and with how much memory. One click stops it. [How](docs/GUIDE.md#ports) |
| **Reach your dev server** | One switch lets a debug app on an emulator load from your Mac as `localhost`. Early. [How](docs/GUIDE.md#let-devices-use-a-dev-server) |
| **Get disk space back** | See what Gradle, Xcode, CocoaPods, npm and your builds take, and clear one at a time. It says first what the next build has to do again. [How](docs/GUIDE.md#storage) |
| **Hand a device to an AI agent** | Claude Code and others can see, tap and type, once you allow it. They can't delete a device or run a command, and Settings lists what they did. [How](docs/GUIDE.md#let-an-ai-agent-use-your-devices) |

### With a spare Mac

A single iOS simulator can hold 8 to 12 GB of memory. On a spare Mac, that memory is not taken from yours.

| To | What it does |
| --- | --- |
| **Keep your memory** | Emulators and simulators run there and open in windows on yours, over Thunderbolt, or [Wi-Fi](docs/GUIDE.md#use-it-without-the-cable) when the cable is out. |
| **Build there too** | Debug builds for Android and iOS simulators, while you watch the output on yours. [How](docs/GUIDE.md#build-on-the-spare-mac) |
| **Stay in control of it** | Its panel shows memory and what is running. Idle devices shut down after 30 minutes, or a time you choose. Pause it, or stop everything at once. [How](docs/GUIDE.md#use-the-spare-mac) |

## How it works

<img src="docs/media/how-it-works.svg" alt="Your Mac runs the MobileRig app, where every device opens in its own window. It runs its own Android emulators and iOS simulators, and Android apps in droidsim. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi. A spare Mac, called the rig, is optional: over a Thunderbolt cable, or Wi-Fi when the cable is out, it runs Android emulators, phones on USB, iOS simulators and builds of your project with its own memory.">

Every device sends its screen to the app as live pictures, and your taps and keys go back the other way.

| Device | How the app reaches it |
| --- | --- |
| Android phone | Over Wi-Fi with `adb`, which starts a small program of ours. Nothing is installed on the phone |
| iPhone | Over Wi-Fi with CoreDevice, Apple's own link between Xcode and an iPhone |
| This Mac's emulators and simulators | Through our server, `mobilerigd`, which only this Mac can reach |
| droidsim | The Android app runs as a program on your Mac, in a sandbox that keeps it from your files |
| Spare Mac, called **the rig** in the app | Through the same server there. The link is encrypted, and only Macs you paired get in |

It is all Swift with no outside packages, except the program on the Android phone, which is Kotlin.

## License

[Apache License 2.0](LICENSE)
