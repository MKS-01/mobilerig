<p align="center">
  <img src="docs/media/icon.png" alt="" width="96" height="96">
</p>

<h1 align="center">MobileRig</h1>

<h3 align="center">Your phones, emulators and simulators, in your Mac's menu bar.</h3>

<p align="center">See and control each in its own window · No cloud, no account</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS_26-Apple_silicon-0a0a0a?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-0a0a0a?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/Android_·_iOS-0a0a0a?style=flat-square" alt="Android and iOS">
  <a href="#ai-agents"><img src="https://img.shields.io/badge/MCP-server-0a0a0a?style=flat-square&logo=modelcontextprotocol&logoColor=white" alt="MCP server"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-0a0a0a?style=flat-square" alt="Apache 2.0 License"></a>
</p>

<p align="center">
  <a href="#get-started">Get started</a> ·
  <a href="#phones">Phones</a> ·
  <a href="#a-spare-mac">A spare Mac</a> ·
  <a href="#ai-agents">AI agents</a> ·
  <a href="docs/GUIDE.md">Guide</a>
</p>

<p align="center">
  <img src="docs/media/poster.png" width="600" alt="A drawing of two Macs joined by a cable. The main Mac shows the app's menu bar panel, with a switch between This Mac and Spare Mac, and tabs for Devices, Ports and Storage. Devices is open: a running emulator, an app running in droidsim and two phones, then what is ready to boot, with four more devices folded. At the foot are memory, CPU, GPU and chip temperature. The spare Mac, which is optional, shows its own panel: running with one Mac linked, 21 of 48 GB of memory in use, CPU, GPU and chip temperature, what is running now, its devices, Pause and Kill all devices.">
</p>

Testing a mobile app usually means a phone on a cable and emulators eating your Mac's memory. MobileRig puts the
devices you already have in one list in the menu bar. If you have a spare Mac, its memory can run them instead of yours.

- **Phones without the cable:** tap, swipe and type from your Mac, take screenshots, and drop an app on the window to install it.
- **Emulators and simulators:** boot, open and stop the ones from Android Studio and Xcode in one place, or make new ones.
- **An `.apk` without an emulator:** Google's droidsim opens it in about a second.
- **Ports and Storage:** see what holds port 8081 and stop it, and clear what Gradle, Xcode and old builds take.
- **A spare Mac, if you have one:** it runs the devices and the builds, and the windows open on yours.

> [!NOTE]
> **Early:** the guide says [what has been checked on real devices](docs/GUIDE.md#what-is-checked-so-far) and what has not.

## Get started

Needs an Apple silicon Mac on macOS 26 or later, and Xcode 26 or later to build the app. Emulators need Android Studio.

```bash
git clone https://github.com/MKS-01/mobilerig && cd mobilerig
make app                            # builds apps/mac/dist/MobileRig.app
```

1. Move the app to Applications, open it, and click its icon in the menu bar.
2. Choose **Use this Mac**. Your emulators and simulators are listed already.
3. Press the power symbol on one. It opens in its own window.

## Phones

Press **+** in the panel and choose **Pair a phone**. You do this once, then the phone connects over Wi-Fi.

| Phone | How to pair it | Needs |
|---|---|---|
| **Android** | Scan the QR code from **Wireless debugging** in Developer options | Android 11 or later, and `adb` from Android Studio or `brew install android-platform-tools` |
| **iPhone** | Pair it in Apple's Device Hub, which opens for you, and turn on **Developer Mode** | iOS 27, and Xcode 27 on the Mac |

Every step: [pair your phone](docs/GUIDE.md#pair-your-phone).

## On your Mac

- **droidsim** needs Google's [Android CLI](https://developer.android.com/tools/agents/android-cli) and a 280 MB download.
  It has no Google Play services, permission questions or camera, so use an emulator for those.
- **Ports** shows which project holds which port, for how long and with how much memory. One switch lets a debug app on an
  emulator load from your dev server as `localhost` (early).
- **Storage** clears one thing at a time, and says first what the next build has to do again.

More: [Ports](docs/GUIDE.md#ports), [Storage](docs/GUIDE.md#storage) and
[Android apps without an emulator](docs/GUIDE.md#android-apps-without-an-emulator).

## A spare Mac

A single iOS simulator can hold 8 to 12 GB of memory. On a spare Mac, that memory is not taken from yours.

Needs a second Apple silicon Mac on macOS 26 or later, and a Thunderbolt 4 or newer cable. iOS simulators need Xcode there too.

1. Connect the two Macs, open the app on both and choose **I have a spare Mac too**.
2. Pick **This is the spare one** there, and **This is the one I work on** on yours.
3. Type the 6 digits yours shows on the spare one, and confirm. The rest installs by itself.

- **Devices** open in windows on your Mac, over Thunderbolt, or [Wi-Fi](docs/GUIDE.md#use-it-without-the-cable) when the cable is out.
- **Builds** run there too: debug builds for Android and iOS simulators, with the output on your Mac.
- **Its panel** shows memory and what is running. Pause it, or stop everything at once. Idle devices shut down after 30
  minutes, or a time you choose.

Every step: [add a spare Mac](docs/GUIDE.md#add-a-spare-mac) and [build on it](docs/GUIDE.md#build-on-the-spare-mac).

## AI agents

The app is an MCP server, so Claude Code or another agent can see, tap and type on your devices. Turn on **Let agents use your
devices** in Settings, press **Copy Command**, run it once in Terminal, then ask for what you want:

```text
Open the shop on the iPhone 17 simulator, add a phone to the cart, and record it as a short clip.
```

The device's window shows it happen, and the clip lands in Downloads. The agent can't delete a device or run a command
through the app, and Settings lists what it did. All it can do, and more to ask:
[let an AI agent use your devices](docs/GUIDE.md#let-an-ai-agent-use-your-devices).

## How it works

<p align="center">
  <img src="docs/media/how-it-works.svg" width="720" alt="Your Mac runs the MobileRig app, where every device opens in its own window. It runs its own Android emulators and iOS simulators, and Android apps in droidsim. It shows a QR code that your Android phone scans once; an iPhone pairs in Apple's Device Hub. The phone then connects straight to your Mac over Wi-Fi. A spare Mac, called the rig, is optional: over a Thunderbolt cable, or Wi-Fi when the cable is out, it runs Android emulators, phones on USB, iOS simulators and builds of your project with its own memory.">
</p>

Every device sends its screen to the app as live pictures, and your taps and keys go back the other way.

- **Android phone:** over Wi-Fi with `adb`, which starts a small program of ours. Nothing is installed on the phone.
- **iPhone:** over Wi-Fi with CoreDevice, Apple's own link between Xcode and an iPhone.
- **This Mac's emulators and simulators:** through our server, `mobilerigd`, which only this Mac can reach.
- **droidsim:** the app runs as a program on your Mac, in a sandbox that keeps it from your files.
- **The spare Mac**, called **the rig** in the app: through the same server there. The link is encrypted, and only Macs
  you paired get in.

It is all Swift with no outside packages, except the program on the Android phone, which is Kotlin.

## License

[Apache License 2.0](LICENSE)
