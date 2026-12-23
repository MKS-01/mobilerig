<p align="center">
  <img src="docs/media/icon.png" alt="mac-mobile-lab" width="96" height="96">
</p>

<h1 align="center">mac-mobile-lab</h1>

<h3 align="center">Turn a spare Mac into your mobile device lab.</h3>

<p align="center">Run Android emulators, Android phones and iOS simulators on it, and use them from an app on your Mac.</p>

<p align="center">
  <img src="https://img.shields.io/badge/status-pre--alpha-0a0a0a?style=flat-square" alt="Pre-alpha">
  <img src="https://img.shields.io/badge/macOS_26-Apple_silicon-0a0a0a?style=flat-square&logo=apple&logoColor=white" alt="macOS 26 on Apple silicon">
  <img src="https://img.shields.io/badge/Swift-0a0a0a?style=flat-square&logo=swift&logoColor=white" alt="Swift">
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
mac-mobile-lab moves them to a second Mac and shows each one in its own window on yours.

- **All your devices in one place.** Emulators, simulators and an Android phone on the spare Mac's
  USB run there, not on your Mac, and open from the menu bar. Tap, type, rotate, take screenshots and
  read logs.
- **Your own phone, without a cable.** Pair an Android 11+ phone by QR code, straight to your Mac.
  It needs `adb` on your Mac (`brew install android-platform-tools`). Early: tried on one phone (a
  Galaxy S22); the delay over Wi-Fi is not measured.
- **Works with any framework.** Build as you do now and drop the `.apk` or zipped `.app` on a
  device's window, or let the spare Mac build your Android app (early).
- **Stays local.** No cloud and no account. The two Macs talk over one Thunderbolt cable.
- **Watches its memory.** It shows how many devices fit and refuses to start one too many. It shuts
  down a device left untouched for 30 minutes, and at the spare Mac you can pause it or stop them
  all at once (early: none of the three has been tried on a real rig).

## Get started

Emulators, simulators and builds need two Apple silicon Macs on macOS 26 or later and a Thunderbolt 4
(or newer) cable. An Android phone on Wi-Fi needs only your Mac, with `adb`. To build
the app you need Xcode 26 or later and [Bun](https://bun.sh). For iOS simulators, the spare Mac
needs Xcode too.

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

**Only one Mac?** Choose **Use this Mac with your phone** on the first page: an Android phone on Wi-Fi
works without a spare Mac.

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
video; your taps and keys go back the other way.

<p align="center">
  <img src="docs/media/how-it-works.svg" alt="Your Mac runs the app and holds its own key. Over one Thunderbolt cable it talks to mmld on the rig by mutual TLS with pinned keys. The rig runs Android emulators, a phone on USB, iOS simulators and builds as a separate user.">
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
