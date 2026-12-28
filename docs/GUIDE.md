# Guide

Build the app first: the [README](../README.md#get-started) has what you need and the commands. This page has every step after that.

## Pair your phone

The app is a panel under its icon in the menu bar: there is no Dock icon and no main window. It closes when you click
elsewhere, unless you press the pin. If macOS hides the icon, open the app again from Finder. To quit, right-click the
icon or use Settings.

With no spare Mac, open the app and choose **I only have this one**. If you have one,
[add it](#add-a-spare-mac) first.

To add a phone, press **+** and choose **Pair a phone**. For an Android phone press **Pair Android**: the app shows a QR code.

- On the phone, with Developer options on, open **Wireless debugging**.
- Tap **Pair device with QR code** and scan it. The phone is listed, and opens in its own window.

For an iPhone press **Pair iPhone**, which opens Device Hub. There press **+** and **Pair Nearby
Device**, with both on the same Wi-Fi, and turn on **Developer Mode** on the iPhone (Settings › Privacy
& Security). It is then listed in the app.

A phone's buttons are at the top of its window when you point there: Home, Recent apps and Screenshot, and on Android also Back and Rotate.
Screenshots go to your Downloads folder. **More** (…) has the rest, such as an Android phone's logs. To install an app, drop it on the window.

## What is checked so far

- **Android** (early): the screen and touch work on a Galaxy S22 over Wi-Fi. Not checked: installing on it, its logs, a phone on
  the spare Mac's USB, and Android 11 to 13, which need an older way to show the screen.
- **iPhone** (early): needs iOS 27 and Xcode 27. The screen, touch, scrolling, typing, Home and locking work on an
  iPhone 13 mini over Wi-Fi. Installing a signed `.app` is not checked.
- **Simulators on a spare Mac** (early): only the iPhone 17e, iPhone Air and iPhone Duo have been tried.
- **The spare Mac looking after itself** (early): not tried on a real rig are its warning when memory gets tight, refusing a device that won't
  fit, shutting down idle devices after 30 minutes (you choose), pausing it, and stopping every device at once.
- **This Mac's own devices, droidsim, Ports and Storage** are early too.

## Use this Mac's own devices

All of this is early, and needs no spare Mac: on the app's first screen choose **I only have this one**. You can still
[add a spare Mac](#add-a-spare-mac) later. With one paired, **This Mac** and **Spare Mac** at the top switch between the two.

### Emulators and simulators

The simulators from Xcode and the emulators from Android Studio on this Mac are listed under **Devices**. The power symbol boots one, the eye
shows its window and the square stops it. **+** makes a new one. What runs is on top; of the rest, three show, just made or used last, and the others are folded.

- An emulator that is open in Android Studio stays there: stop it first.
- Quitting MobileRig leaves running devices running.
- The line under the memory bar says how busy and warm the Mac is. Click it for graphs of the last minute and what each device uses. The spare
  Mac's own panel has the same. These figures come from [macmon](https://github.com/vladkens/macmon): setting up a spare Mac installs it there, and on this Mac you run `brew install macmon`.

### Android apps without an emulator

**droidsim**, from Google, runs one Android app as a program on your Mac, so there is nothing to boot.

1. The first time, press **Get** on the droidsim row. It downloads about 280 MB, and updates Google's Android CLI if that is older than 1.1.
   Without the CLI, **Get** opens Google's page for it.
2. Press **Choose APK…**, or drop an `.apk` there while the panel is pinned. A debug build is fine.
3. The app opens in a device window. Click, scroll and type in it; Back, rotation, screenshots and its logs are in the window's bar and menu.

- Hiding the window keeps the app running. The square stops it, and so does quitting MobileRig.
- The last three apps stay listed. One that is not running can be under the row that says how many **more** there are. Running one again picks up a new build and keeps its data. To start as new, right-click it and choose
  **Erase Its Data and Run…**
- If an app crashes, its row says so and its logs stay there.
- The app can use the network, but can't read your home folder or other disks. Use it for apps you built or trust.
- **Use an emulator** for what droidsim lacks: Google Play services, permission questions, the camera, a home screen, or an Android other
  than 17. With the phone on its side, the drawn camera can cover a button.
- The two apps measured held about 315 and 480 MB of memory, with about 100 MB more for Google's launcher.
- droidsim is experimental at Google, so an update of theirs can break it.

### Ports

Shows the dev tools that hold a port, such as Metro, Expo, Flutter, Gradle, `adb` and emulators, with the project, how long each has run and
its memory. Your other programs are under **Other programs**.

The square stops one. It asks first for an emulator or a program it doesn't know, and before it forces one that won't stop.

**Let devices use a dev server** (early, not tried on a device yet): turn on the switch on its row. Your devices then reach it as `localhost`, with the same port: on
the spare Mac, emulators, simulators and phones on its USB; on this Mac, its emulators. A debug app there loads its JavaScript from your Mac, and shows your
changes as you save.

- It is off until you turn it on, and stays on for that port until you turn it off, also when the server is not running.
- While it is on, any program on the spare Mac can reach that one port of yours.
- Two Macs can't share the same port number with one spare Mac: the second is told so.
- Some apps have to be told where the server is. For those, add `launch` to [`mobilerig.toml`](#build-on-the-spare-mac), as the sample app does. Then build and press
  **Install**: choosing your Mac under **Nearby** in a NitroUI app goes over Wi-Fi instead.

### Storage

Shows what builds and downloads leave on disk, largest first.

- **Shared by all projects**: Gradle and its versions, Kotlin/Native, Xcode builds, iPhone symbols, Android Studio's index, CocoaPods, Swift, Flutter, Bun
  and npm packages, and Metro. Only those you have are listed.
- **Your projects**: choose the folder they are in, to see what each has built.

It measures once when the app opens; the round arrow measures again. The bin clears one, after saying how much that frees and what the next
build has to do again. It clears nothing while a tool that uses the files is running, nor a project's folder with a file git does not ignore. Emulators,
simulators and Android Studio's Local History are never touched.

## Add a spare Mac

You can do this now or later. Put a copy of the app on it, for example with AirDrop. The app
is not notarised, so the first time macOS blocks it: allow it under System Settings › Privacy &
Security. Open it on both Macs, and pick **The spare one** there and **The one I work on** on yours.

- On the spare Mac, give your password once, accept Google's Android terms and turn on Remote Login.
- Yours then shows 6 digits. Type them on the spare Mac, then confirm on yours.
- The rest installs by itself, including a Pixel 8 emulator. Your Mac tells you when it is ready
  (early), and the menu bar offers to boot it.

**Using an AI coding agent?** For two Macs, open the clone in Claude Code and say "set up my rig". The
[setup skill](../.claude/skills/mobilerig-setup/SKILL.md) has it run what it can and tell you the
steps that need a person.

The spare Mac then stays awake with its lid closed, **on battery too**. Don't carry it closed in a bag.

## Use it without the cable

Thunderbolt is the way to work. For when it is out, open the app **on the spare Mac** and turn on **Wireless** in its Settings. Your Mac learns the way the next
time it answers over the cable. After that, with both on the same Wi-Fi, it moves to Wi-Fi when you unplug and back when you plug in; the panel
says so while it uses Wi-Fi, and the Rig tab says how quick the link is. Live screens stutter now and then over Wi-Fi. Pairing needs the cable.

## Add and delete devices

Early: tried on one Mac by itself. On a real rig only deleting a simulator has been.

**Add one:** press **+** in the panel. Pick a model (Android, iPhone or iPad), a system and a name, and press
**Create**. It shows under **Being added**, then in the list, off.

- An Android version that is not on the spare Mac says how much it downloads, 1.5 to 2.3 GB. **Cancel** ends it. The first boot needs more room:
  the page says about how much disk and memory to expect.
- iPhones and iPads need Xcode on the spare Mac, and come in the iOS versions it has.

**Delete one:** press **…** on its row, or right-click it, and choose **Delete…**. It says what goes and how much room that frees, and asks first. The device's apps and
data go for good. An Android version goes with the last device that uses it, unless setup installed it.

**On the spare Mac**, open the panel and choose **Devices**: every device by size on disk, to make room, with the same two actions.

While the spare Mac is paused nothing can be added or deleted. Your own phones have no Delete.

## Update the app

Pull, run `make app` again and replace the app on each Mac. Then, on a spare Mac, open Settings
and press **Check again** so its server is updated too.

## Remove it from the spare Mac

**Reset…**, in Settings, only makes the two Macs forget each other. To take the setup off as well, quit the app on the spare Mac and run this
there, from a clone of the repo:

```bash
sudo bash scripts/uninstall-rig.sh
```

It asks first. The server, its user with its emulators, projects and builds, the sudo rule, the paired keys, the
Thunderbolt address and staying awake with the lid closed all go. Homebrew, what it installed, Apple's command line
tools and Remote Login stay. Then delete the app. Early: not tried on a real rig.

## Build on the spare Mac

Early: it builds Android debug APKs and iOS debug apps for simulators, and so far only the [sample app](../samples/nitro-sample) has been
built this way. Release builds, `.aab` and apps for a real iPhone are not there yet.

**1. Add `mobilerig.toml`** to your project's root. The project must be a git repository.

```toml
[project]
name = "my-app"                     # letters, digits, - and _

[android]
dir = "android"                     # where the Gradle project is; leave out if it is the root
prepare = "bun install"             # optional, runs in the project root first
debug = "./gradlew :app:assembleDebug"
artifact = "app/build/outputs/apk/debug/*.apk"

[ios]                               # the same keys; needs Xcode on the spare Mac
dir = "ios"
debug = "xcodebuild -project App.xcodeproj -scheme App -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 build"
artifact = "build/Build/Products/Debug-iphonesimulator/*.app"
```

Leave out the one your project does not have. With both, **Build** asks which.

The commands can be anything your project builds with. `artifact` is where the APK or `.app` ends up, inside
`dir`. An optional `launch` is what a build's **Install** opens the app with, for an app that has to be told where its dev server is: a list of
the app's own arguments on iOS, and of `am start`'s on Android, such as `launch = ["--es", "server", "http://localhost:8081"]`.
**Ask AI** hands the work to your own agent: it opens Claude Code in your project's folder with a
prompt typed in, or copies the prompt for another agent. It runs the project on your phone, writes
`mobilerig.toml`, or fixes a failed build (early). The app itself runs no AI.

**2. Add the project** in the panel: **Builds** › **Choose a folder…** (later **Add a project…**). With no `mobilerig.toml` in it, **Set up with AI**
opens Claude Code there with the prompt typed in, or copies the prompt for another agent. The panel shows the file once it is written. Read the
commands, then press **Add project**.

**3. Press Build** on the project's page. The app sends your latest changes, builds them on the spare Mac and shows the
output; **Open output** gives it a window of its own. Press **Install** on a passed build to put it on a running device, or an Android one on your own
phone. Files git ignores stay on your Mac, and so do signing keys; Android's throwaway
`debug.keystore` does go.

The **…** button on a project's page clears its finished builds, or removes the project from the spare Mac. Your folder stays.

The first build is slow, since Gradle downloads what the project needs. You can unplug the cable while it builds: it goes on, and the
result shows once you are back.

## Let an AI agent use your devices

Early: Claude Code connects and lists devices, but no action on a device has been tried yet.

1. In the app's Settings, turn on **Let agents use your devices**.
2. Press **Copy Command** and run it once in Terminal. For Claude Code it adds the app as an MCP server.
3. Ask, for example, "open Settings on my iPhone and switch to dark mode". The device's window shows it.

| Device | The agent can |
| --- | --- |
| Your phone | take screenshots, tap, swipe, type, press Home, open and install apps, switch dark mode |
| Emulators and simulators | screenshots, tap, swipe, type, install, rotate, read logs, start and shut down. Dark mode and opening an app by name are not there yet |

It cannot add or delete a device, or run a build or a command. Settings lists the last 100 actions until you quit the app. What the agent sees on a screen goes
to the service that agent runs on.
