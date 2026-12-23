<p align="center">
  <img src="docs/media/icon.png" alt="mac-mobile-lab" width="96" height="96">
</p>

<h1 align="center">mac-mobile-lab</h1>

<h3 align="center">Every phone you test on, in one Mac app.</h3>

<p align="center">Your own Android phone and iPhone over Wi-Fi, with no USB cable. Emulators and simulators on a spare Mac, so yours keeps its memory. No cloud and no account.</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-pre--alpha-0a0a0a?style=flat-square" alt="Pre-alpha">
  <img src="https://img.shields.io/badge/macOS_26-Apple_silicon-0a0a0a?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-0a0a0a?style=flat-square&logo=swift&logoColor=white" alt="Swift">
  <img src="https://img.shields.io/badge/TypeScript-0a0a0a?style=flat-square&logo=typescript&logoColor=white" alt="TypeScript">
  <img src="https://img.shields.io/badge/Bun-0a0a0a?style=flat-square&logo=bun&logoColor=white" alt="Bun">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-0a0a0a?style=flat-square" alt="Apache-2.0 License"></a>
</p>

<p align="center">
  <a href="#what-it-does">What it does</a> ·
  <a href="#your-own-phones">Your phones</a> ·
  <a href="#the-spare-mac">Spare Mac</a> ·
  <a href="#the-toolbar">Toolbar</a> ·
  <a href="#get-started">Get started</a> ·
  <a href="#security">Security</a>
</p>

<p align="center">
  <img src="docs/media/main.png" alt="The main window. A side list with All devices, Android, iOS, a project, Spare Mac and Settings; then the running emulator, your own iPhone and Android phone, and the simulators that are off.">
</p>
<p align="center"><sub>The pictures here are drawn from the app's code with sample data. They are not screenshots.</sub></p>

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

**Scan to pair.** The app shows a QR code, and an Android 11+ phone on the same Wi-Fi scans it.

<p align="center">
  <img src="docs/media/pair.png" alt="The Pair a phone window shows a QR code with two steps, beside a phone whose camera frames the code.">
</p>

**Use the real device.** Tap, swipe and type on your phone from your Mac, take screenshots, and drop
an app on its window to install it.

<p align="center">
  <img src="docs/media/phones.png" alt="An iPhone and an Android phone, each in its own window with its buttons above it, both showing the same sample app.">
</p>

- **Android** (early): tried on one phone, a Galaxy S22. Installing on it and the delay over Wi-Fi
  are not checked.
- **iPhone** (early): needs iOS 27 and Xcode 27. The screen and taps work on an iPhone 13 mini over
  Wi-Fi; typing, installing a signed `.app` and the delay are not checked.

## The spare Mac

The app calls it **the rig**. The same app runs on it, sets it up and keeps watch over it.

<p align="center">
  <img src="docs/media/spare-mac.png" alt="The Spare Mac page: tabs for Status, Activity log and Macs, with memory, processor, temperature and up time.">
</p>

- **Emulators and simulators** open on your Mac, in the real device's body where Xcode or the Android
  SDK has it, and Android foldables fold. Early: a simulator boots from the app, but its picture is
  not confirmed on the current setup.
- **Builds** run there too, as a separate user ([below](#build-on-the-spare-mac)).
- **It looks after itself.** The menu bar shows memory and how many devices fit. Early, not tried on a
  real rig: idle devices shut down after 30 minutes (you choose), and you can pause it or stop every
  device at once.

## The toolbar

<p align="center">
  <img src="docs/media/toolbar.png" alt="The main window toolbar: Pair a phone, Install an app, Ask AI, Build and Search. An Android window has Back, Home, Recent apps, Rotate, Screenshot and Logs. An iPhone window has Home, Recent apps and Screenshot.">
</p>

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

**2. Pair your phone.** With no spare Mac, open the app and choose **Use this Mac with your phone**.
If you have one, do step 3 first. For an Android phone press **Pair Android**: the app shows a QR code.

- On the phone, with Developer options on, open **Wireless debugging**.
- Tap **Pair device with QR code** and scan it. The phone is listed, and opens in its own window.

For an iPhone press **Pair iPhone**, which opens Device Hub. There press **+** and **Pair Nearby
Device**, with both on the same Wi-Fi, and turn on **Developer Mode** on the iPhone (Settings › Privacy
& Security). It is then listed in the app.

**3. Add a spare Mac**, now or later. Put a copy of the app on it, for example with AirDrop. The app
is not notarised, so the first time macOS blocks it: allow it under System Settings › Privacy &
Security. Open it on both Macs, and pick **The spare one** there and **The one I work on** on yours.

- On the spare Mac, give your password once, accept Google's Android terms and turn on Remote Login.
- Yours then shows 6 digits. Type them on the spare Mac, then confirm on yours.
- The rest installs by itself, including a Pixel 8 emulator. Your Mac tells you when it is ready
  (early), and the menu bar offers to boot it.

**Using an AI coding agent?** For two Macs, open the clone in Claude Code and say "set up my rig". The
[setup skill](.claude/skills/mac-mobile-lab-setup/SKILL.md) has it run what it can and tell you the
steps that need a person.

**Updating:** pull, run `make app` again and replace the app on each Mac. Then, on a spare Mac, press
**Check every step again** so its server is updated too.

## Build on the spare Mac

Early: it builds Android debug APKs, and so far only the [sample app](samples/nitro-sample) has been
built this way. iOS builds, release builds and `.aab` are not there yet.

**1. Add `mml.toml`** to your project's root. The project must be a git repository.

```toml
[project]
name = "my-app"                     # letters, digits, - and _

[android]
dir = "android"                     # where the Gradle project is; leave out if it is the root
prepare = "bun install"             # optional, runs in the project root first
debug = "./gradlew :app:assembleDebug"
artifact = "app/build/outputs/apk/debug/*.apk"
```

The commands can be anything your project builds with. `artifact` is where the APK ends up, inside
`dir`. **Ask AI** hands the work to your own agent: it opens Claude Code in your project's folder with a
prompt typed in, or copies the prompt for another agent. It runs the project on your phone, writes
`mml.toml`, or fixes a failed build (early). The app itself runs no AI.

**2. Add the project** in the app: All devices › the Build button › **Add a Project…**, and pick its
folder.

**3. Press Build.** The app sends your latest changes, builds them on the spare Mac and shows the
output. Press **Install** on a passed build to put it on a running Android device, or on your own
phone. Files git ignores stay on your Mac, and so do signing keys; Android's throwaway
`debug.keystore` does go.

The first build is slow, since Gradle downloads what the project needs.

## Let an AI agent use your devices

Early: Claude Code connects and lists devices, but no action on a device has been tried yet.

1. In the app's Settings, turn on **Let agents use your devices**.
2. Press **Copy Command** and run it once in Terminal. For Claude Code it adds the app as an MCP server.
3. Ask, for example, "open Settings on my iPhone and switch to dark mode". The device's window shows it.

| Device | The agent can |
| --- | --- |
| Your phone | take screenshots, tap, swipe, type, press Home, open and install apps, switch dark mode |
| Emulators and simulators | screenshots, tap, swipe, type, install, rotate, read logs, start and shut down. Dark mode and opening an app by name are not there yet |

It cannot run a build or a command. Settings lists the last 100 actions until you quit the app. What the agent sees on a screen goes
to the service that agent runs on.

## How it works

The app on your Mac reaches an Android phone with `adb`, an iPhone with Apple's own `devicectl` and
CoreDevice, and a spare Mac, called **the rig**, through its
server there. Screens come back as video, and your taps and keys go the other way.

The app is Swift (SwiftUI). The rig's server, `mmld`, is TypeScript on Bun, with a small Swift helper
that encodes the screens and drives the simulators. For a phone, the app downloads
[scrcpy](https://github.com/Genymobile/scrcpy)'s server once and checks it before using it.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the mac-mobile-lab app. It shows a QR code that your Android phone scans once; the phone then connects straight to your Mac over Wi-Fi, with no spare Mac needed. Over one Thunderbolt cable the app also talks to mmld on the spare Mac, the rig, by mutual TLS with pinned keys. The rig runs Android emulators, a phone on USB, iOS simulators and builds as a separate user.">
</p>

## Security

- **Your phone** pairs through Android's own Wireless debugging or Apple's Device Hub. Your Mac's `adb`
  takes commands from your Mac only, and listens on the local network just to find the phone.
- **The two Macs** pair with someone at both keyboards. Everything between them is encrypted with
  pinned keys (mutual TLS 1.3), and the rig listens on the Thunderbolt link only.
- **On the rig**, devices and builds run as a separate user with no admin rights, and device actions
  and builds are logged. A build runs your project's own scripts, so build only code you trust.
- **Agents** are off until you switch them on, and reach the app through a socket on your Mac, not the
  network. While it is on, any program you run can use it.

Found a flaw? [SECURITY.md](SECURITY.md) says how to report it privately, and what is already known.
The details are in the [protocol](docs/PROTOCOL.md) and the [decision log](docs/PLAN.md).

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[Apache License 2.0](LICENSE)
