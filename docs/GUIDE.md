# Guide

Build the app first: the [README](../README.md#get-started) has what you need and the commands. This page has every step after that.

## Pair your phone

The app is a panel under its icon in the menu bar: there is no Dock icon and no main window. It closes when you click
elsewhere, unless you press the pin. If macOS hides the icon, open the app again from Finder. To quit, right-click the
icon or use Settings.

With no spare Mac, open the app and choose **I only have this one**. If you have one,
[add it](#add-a-spare-mac) first.

For an Android phone press **Pair Android**: the app shows a QR code.

- On the phone, with Developer options on, open **Wireless debugging**.
- Tap **Pair device with QR code** and scan it. The phone is listed, and opens in its own window.

For an iPhone press **Pair iPhone**, which opens Device Hub. There press **+** and **Pair Nearby
Device**, with both on the same Wi-Fi, and turn on **Developer Mode** on the iPhone (Settings › Privacy
& Security). It is then listed in the app.

## What is checked so far

- **Android** (early): the screen and touch work on a Galaxy S22 over Wi-Fi. Not checked: installing on it, its logs, a phone on
  the spare Mac's USB, and Android 11 to 13, which need an older way to show the screen.
- **iPhone** (early): needs iOS 27 and Xcode 27. The screen, touch, scrolling, typing, Home and locking work on an
  iPhone 13 mini over Wi-Fi. Installing a signed `.app` is not checked.

## Use this Mac's own devices

The simulators from Xcode and the emulators from Android Studio on this Mac are listed under **Devices**, and boot, open and
stop there (early). An emulator that is open in Android Studio stays there: stop it first. Quitting MobileRig leaves running devices running.

With a spare Mac paired, **This Mac** and **Spare Mac** at the top switch between the two.

- **droidsim** (early), from Google, runs one Android app without an emulator. There is nothing to boot: choose an `.apk`, or drop one there while the panel is pinned, and
  it opens in a device window, with Back, rotation, screenshots and its logs. Hiding the window keeps the app running. The last three stay listed, and running one again picks up a new build and keeps its data. The first time, **Get** downloads about 280 MB, and
  updates Google's Android CLI if that is older than 1.1. The app can use the network but not read your files.
- **Use an emulator** for what droidsim lacks: Google Play services, permission questions, the camera, a home screen, or an Android other than 17.
- **Ports** shows which program holds which port and for which project, such as Metro on 8081. The square stops it.
- **Storage** shows what Gradle, Xcode, Android Studio, CocoaPods, Bun, npm and the others keep on disk, and what each of your projects has built. It measures once when
  the app opens; the round arrow measures again. The bin clears one, after saying what the next build has to do again. Emulators and simulators are not touched there.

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

## Use it without the cable

Thunderbolt is the way to work. For when it is out, open the app **on the spare Mac** and turn on **Wireless**. Your Mac learns the way the next
time it answers over the cable. After that, with both on the same Wi-Fi, it moves to Wi-Fi when you unplug and back when you plug in; the panel's
header says which one it uses. Live screens stutter now and then over Wi-Fi. Pairing needs the cable.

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

Pull, run `make app` again and replace the app on each Mac. Then, on a spare Mac, press
**Check again** so its server is updated too.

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

[ios]                               # the same four keys; needs Xcode on the spare Mac
dir = "ios"
debug = "xcodebuild -project App.xcodeproj -scheme App -configuration Debug -destination 'generic/platform=iOS Simulator' -derivedDataPath build ARCHS=arm64 build"
artifact = "build/Build/Products/Debug-iphonesimulator/*.app"
```

Leave out the one your project does not have. With both, **Build** asks which.

The commands can be anything your project builds with. `artifact` is where the APK or `.app` ends up, inside
`dir`. **Ask AI** hands the work to your own agent: it opens Claude Code in your project's folder with a
prompt typed in, or copies the prompt for another agent. It runs the project on your phone, writes
`mobilerig.toml`, or fixes a failed build (early). The app itself runs no AI.

**2. Add the project** in the panel: **Builds** › **Choose a folder…** (later **Add a project…**). With no `mobilerig.toml` in it, **Set up with AI**
opens Claude Code there with the prompt typed in, or copies the prompt for another agent. The panel shows the file once it is written. Read the
commands, then press **Add project**.

**3. Press Build** on the project's page. The app sends your latest changes, builds them on the spare Mac and shows the
output; **Open output** gives it a window of its own. Press **Install** on a passed build to put it on a running device, or an Android one on your own
phone. Files git ignores stay on your Mac, and so do signing keys; Android's throwaway
`debug.keystore` does go.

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
