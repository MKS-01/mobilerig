<p align="center">
  <img src="docs/media/icon.png" alt="mac-mobile-lab" width="96" height="96">
</p>

<h1 align="center">mac-mobile-lab</h1>

<h3 align="center">Turn a spare Mac into your mobile device lab.</h3>

<p align="center">Run Android emulators and iOS simulators on it, and use them, and your Android phone, from one app on your Mac.</p>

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
  <a href="#get-started">Get started</a> ·
  <a href="#build-on-the-spare-mac">Build</a> ·
  <a href="#how-it-works">How it works</a> ·
  <a href="#security">Security</a>
</p>

## What it does

Emulators and simulators take a lot of memory: a single iOS simulator can hold 8 to 12 GB.
mac-mobile-lab is a native Mac app that runs them on a spare Mac and shows them on yours. The same
app goes on both Macs and sets them up.

- **A window for each device.** Emulators, simulators and a phone on the spare Mac's USB, drawn with
  the real device's body where Xcode or the Android SDK on your Mac has it. Tap, type, rotate, fold
  Android foldables, take screenshots, and search the logs in a window of their own.
- **Your own phone, without a cable.** Scan a QR code with an Android 11+ phone on the same Wi-Fi
  (Wireless debugging › Pair device with QR code). It connects straight to your Mac, with or without
  a spare one, and needs `adb` there (`brew install android-platform-tools`). Early: tried on one
  phone (a Galaxy S22); installing on it and the delay over Wi-Fi are not checked.
- **Install or build, with any framework.** Drop an `.apk`, a simulator `.app` or its `.zip` on a
  device's window. Or add your project and let the spare Mac build the Android app (early).
- **All in the menu bar.** Devices, builds and the spare Mac's memory in one panel. It shows how many
  devices fit and won't go past the limit. Early, not tried on a real rig: idle devices shut down
  after 30 minutes (you choose), and the spare Mac can be paused or all its devices stopped at once.
- **Stays local.** No cloud and no account. The two Macs talk over one Thunderbolt cable.

## Get started

Emulators, simulators and builds need two Apple silicon Macs on macOS 26 or later and a Thunderbolt 4
(or newer) cable. To build the app you need Xcode 26 or later and [Bun](https://bun.sh). For iOS
simulators, the spare Mac needs Xcode too.

**Only one Mac?** An Android phone on Wi-Fi needs no spare one. Build the app (step 1), open it and
choose **Use this Mac with your phone**.

**1. Build the app** on the Mac you work on, then move it to Applications.

```bash
git clone https://github.com/MKS-01/mac-mobile-lab && cd mac-mobile-lab
make setup && make app              # builds apps/mac/dist/mac-mobile-lab.app
```

**2. Put a copy on the spare Mac**, for example with AirDrop. The app is not notarised, so the first
time macOS blocks it: allow it under System Settings › Privacy & Security.

**3. Open it on both Macs.** Pick **The spare one** there and **The one I work on** on yours.

- On the spare Mac, give your password once, accept Google's Android terms and turn on Remote Login.
- Yours then shows 6 digits. Type them on the spare Mac, then confirm on yours.
- The rest installs by itself, including a Pixel 8 emulator. Your Mac tells you when it is ready
  (early), and the menu bar offers to boot it. It opens in its own window.

**Using an AI coding agent?** Open the clone in Claude Code and say "set up my rig". The
[setup skill](.claude/skills/mac-mobile-lab-setup/SKILL.md) has it run what it can and tell you the
steps that need a person.

**Updating:** pull, run `make app` again and replace the app on both Macs. Then, on the spare Mac,
press **Check every step again** so its server is updated too.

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
`dir`.

**2. Add the project** in the app: All devices › the Build button › **Add a Project…**, and pick its
folder.

**3. Press Build.** The app sends your latest changes, builds them on the spare Mac and shows the
output. Press **Install** on a passed build to put it on a running Android device, or on your own
phone over Wi-Fi. Files git ignores stay on your Mac, and so do signing keys; Android's throwaway
`debug.keystore` does go.

The first build is slow, since Gradle downloads what the project needs.

## How it works

The spare Mac is called **the rig**. It runs the devices and sends their screens to your Mac as
video; your taps and keys go back the other way. A phone on Wi-Fi skips the rig: your Mac talks to
it with `adb`.

The app is Swift (SwiftUI). The rig's server, `mmld`, is TypeScript on Bun, with a small Swift helper
that encodes the screens and drives the simulators.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the mac-mobile-lab app. It shows a QR code that your Android phone scans once; the phone then connects straight to your Mac over Wi-Fi, with no spare Mac needed. Over one Thunderbolt cable the app also talks to mmld on the spare Mac, the rig, by mutual TLS with pinned keys. The rig runs Android emulators, a phone on USB, iOS simulators and builds as a separate user.">
</p>

## Security

Only Macs you pair can connect, and pairing takes someone at both keyboards.

- Everything between the Macs is encrypted, with each Mac's key pinned on the other (mutual TLS 1.3).
- The rig listens on the Thunderbolt link only.
- Devices and builds run as a separate user with no admin rights, and device actions and builds are
  logged. A build runs your project's own scripts, so build only code you trust.

Found a flaw? [SECURITY.md](SECURITY.md) says how to report it privately, and what is already known.
The details are in the [protocol](docs/PROTOCOL.md) and the [decision log](docs/PLAN.md).

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[Apache License 2.0](LICENSE)
