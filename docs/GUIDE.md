# Guide

Every setup, step by step. The [README](../README.md) says what MobileRig is and what each kind of device needs.

## Choose your setup

| You have | Do this | You get |
| --- | --- | --- |
| One Mac | [Set up one Mac](#set-up-one-mac) | Its emulators and simulators, droidsim, Ports and Storage |
| A phone | [Pair your phone](#pair-your-phone), after either Mac setup | Its screen in a window on your Mac, over Wi-Fi |
| A spare Mac too | [Add a spare Mac](#add-a-spare-mac) | Devices and builds that use its memory, not yours |

Start with one Mac if you are not sure: a phone or a spare Mac can be added at any time.

**After that:** [add and delete devices](#add-and-delete-devices) · [build on the spare Mac](#build-on-the-spare-mac) ·
[use a dev server](#let-devices-use-a-dev-server) · [let an AI agent in](#let-an-ai-agent-use-your-devices) ·
[fix a problem](#when-something-does-not-work) · [update](#update-the-app) · [remove](#remove-it-from-the-spare-mac)

What has been tried on real devices, and what has not: [what is checked so far](#what-is-checked-so-far).

## Set up one Mac

1. Build the app with the commands in the [README](../README.md#get-started), move `MobileRig.app` to Applications and open it.
2. Click its icon in the menu bar and choose **Use this Mac**.
3. Under **Devices**, press the power symbol on an emulator or simulator. It opens in its own window.

With no devices yet, the list says what this Mac needs for each kind: Xcode for simulators, Android Studio for emulators. It notices them once they are
installed. If the app can't make an emulator itself, add one in Android Studio's Device Manager and it is listed here.

The app is a panel under its icon: there is no Dock icon and no main window. It closes when you click elsewhere, unless you press the pin.
If macOS hides the icon, open the app again from Finder. To quit, right-click the icon or use Settings, where **Open at login** is too.

## Pair your phone

The phone and the Mac need the same Wi-Fi. The phone connects straight to the Mac you work on, also when you have a spare one.

### Android

1. On the phone, turn on **Developer options**, then open **Wireless debugging** in them and turn it on.
2. On the Mac, press **+**, choose **Pair a phone**, then **Pair Android**. The app shows a QR code.
3. On the phone, tap **Pair device with QR code** and scan it.
4. Press **Show the phone**.

It is listed while Wireless debugging is on. The crossed-out Wi-Fi symbol on its row disconnects it, and it stays paired. To remove the pairing,
forget this Mac on the phone.

### iPhone

1. On the Mac, press **+**, choose **Pair a phone**, then **Pair iPhone**. Apple's Device Hub opens.
2. There, press **+** and **Pair Nearby Device**.
3. On the iPhone, turn on **Developer Mode** (Settings › Privacy & Security).

It is then listed in the app.

## Use a device's window

Click to tap, drag to swipe, and type on your keyboard. To install an app, drop it on the window: an `.apk` for Android, an `.app` for iOS, which for a real
iPhone has to be signed for it. The buttons are at the top of the window when you point there, and **More** (…) has them all.

| Button | Shortcut | Works on |
| --- | --- | --- |
| Back | ⌘[ | Android |
| Home | ⇧⌘H | all but droidsim, and not yet the iPhone Duo |
| Recent apps | | all but droidsim |
| Rotate | ⌘← or ⌘→ | all but a real iPhone |
| Fold | | foldables and the iPhone Duo |
| Screenshot, saved to Downloads | ⌘S | all |
| Install App… | ⌘O | all but droidsim |
| Logs | ⌘L | all but a real iPhone |
| Bigger, Smaller, Fit Screen | ⌘+, ⌘−, ⌘0 | all |

Closing or hiding a window leaves the device running. The square on its row stops it.

## Use this Mac's own devices

None of this needs a spare Mac. With one paired, it is under **This Mac** at the top of the panel.

### Emulators and simulators

The simulators from Xcode and the emulators from Android Studio on this Mac are listed under **Devices**. The power symbol boots one, the eye
shows its window and the square stops it. **+** makes a new one. What runs is on top; of the rest, three show, just made or used last, and the others are folded.

- An emulator that is open in Android Studio stays there: stop it first.
- Quitting MobileRig leaves running devices running.
- Simulators boot light, without services such as Siri, News and widgets, to save memory. If your app needs those, right-click a simulator that is off
  and choose **Boot with all of iOS**.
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

To let devices reach one, see [Let devices use a dev server](#let-devices-use-a-dev-server).

### Storage

Shows what builds and downloads leave on disk, largest first.

- **Shared by all projects**: Gradle and its versions, Kotlin/Native, Xcode builds, iPhone symbols, Android Studio's index, CocoaPods, Swift, Flutter, Bun
  and npm packages, and Metro. Only those you have are listed.
- **Your projects**: choose the folder they are in, to see what each has built.

It measures once when the app opens; the round arrow measures again. The bin clears one, after saying how much that frees and what the next
build has to do again. It clears nothing while a tool that uses the files is running, nor a project's folder with a file git does not ignore. Emulators,
simulators and Android Studio's Local History are never touched.

## Add a spare Mac

You need two Apple silicon Macs on macOS 26 or later and a Thunderbolt 4 or newer cable. iOS simulators and iOS builds also need Xcode on the spare Mac.
You can do this now or later.

**1. Get both ready.** Connect the cable. Put a copy of the app in Applications on the spare Mac, for example with AirDrop. The app
is not notarised, so the first time macOS blocks it: allow it under System Settings › Privacy & Security.

**2. On the spare Mac,** open the app and choose **I have a spare Mac too**, then **This is the spare one**. Do the three things it lists, then press **Next: pair**:

- **Your Mac password**, once. **What it does** shows the script it runs.
- **Android licences**: read and accept Google's terms.
- **Remote Login**: turn it on.

**3. On your Mac,** open the app and choose **I have a spare Mac too**, then **This is the one I work on**. If you already use the app there, press
**Set up a spare Mac** at the end of **Devices** instead. This Mac's own devices stay in use while the spare one sets up.
macOS may ask for your password, to give the cable an address.

**4. Pair them.** Your Mac shows 6 digits. Type them on the spare Mac and press **Pair**. When it says **Paired**, press **Yes, it does** on yours. Pairing is
open for 2 minutes and takes 3 tries.

**5. Leave it.** The rest installs by itself, including a Pixel 8 emulator. You can close the panel: your Mac tells you when it is ready, and the
panel offers to boot the emulator.

The spare Mac then stays awake with its lid closed, **on battery too**. Don't carry it closed in a bag. If FileVault is on, unlock it after a restart before
your Mac can use it.

**Using an AI coding agent?** Open the clone in Claude Code and say "set up my rig". The
[setup skill](../.claude/skills/mobilerig-setup/SKILL.md) has it run what it can and tell you the steps that need a person.

## Use the spare Mac

**From your Mac,** choose **Spare Mac** at the top of the panel:

- **Devices**: boot, open and stop its emulators and simulators, as on your own Mac.
- **Builds**: [build a project there](#build-on-the-spare-mac).
- **Rig**: its memory, how busy it is, and the link.

**On the spare Mac,** its own panel shows its memory and what is running:

- **Devices** lists every device by size on disk, to make room.
- **Pause…** ends its devices and builds, and your Mac can start nothing there until you press **Resume**.
- **Kill all devices** force quits every device and build at once.
- The gear has **Stop idle devices after**: 30 minutes unless you change it, or never.

A device that would make memory tight asks before it boots. One that does not fit is refused.

## Use it without the cable

Thunderbolt is the way to work. Wi-Fi is for when the cable is out.

1. With the cable in, open the app **on the spare Mac**, press the gear and turn on **Wireless**. Your Mac learns the way the next time it answers.
2. Put both Macs on the same Wi-Fi.
3. Unplug the cable. Your Mac moves to Wi-Fi, and back when you plug in.

The panel says so while it uses Wi-Fi, and the **Rig** tab says how quick the link is. Live screens stutter now and then over Wi-Fi. Pairing needs the cable.

## Add and delete devices

With a spare Mac, first choose **This Mac** or **Spare Mac** at the top: the device is made on the one shown.

**Add one:** press **+** in the panel. Pick a model (Android, iPhone or iPad), a system and a name, and press
**Create**. It shows under **Being added**, then in the list, off.

- An Android version that Mac does not have says how much it downloads, 1.5 to 2.3 GB. **Cancel** ends it. The first boot needs more room:
  the page says about how much disk and memory to expect.
- iPhones and iPads need Xcode on that Mac, and come in the iOS versions it has.

**Delete one:** press **…** on its row, or right-click it, and choose **Delete…**. It says what goes and how much room that frees, and asks first. The device's apps and
data go for good. An Android version goes with the last device that uses it, unless setup installed it.

While the spare Mac is paused nothing can be added or deleted. Your own phones have no Delete.

## Build on the spare Mac

It builds Android debug APKs and iOS debug apps for simulators. The [sample app](../samples/nitro-sample) shows how. Release builds, `.aab` and apps for a real iPhone are not there yet.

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

Leave out the one your project does not have. With both, **Build** asks which. [`samples/mobilerig.toml`](../samples/mobilerig.toml) is a full one to copy, with every key
and the install command for each package manager.

The commands can be anything your project builds with. `artifact` is where the APK or `.app` ends up, inside
`dir`. An optional `launch` is what a build's **Install** opens the app with, for an app that has to be told where its dev server is: a list of
the app's own arguments on iOS, and of `am start`'s on Android, such as `launch = ["--es", "server", "http://localhost:8081"]`.
**Ask AI** hands the work to your own agent: it opens Claude Code in your project's folder with a
prompt typed in, or copies the prompt for another agent. It runs the project on your phone, writes
`mobilerig.toml`, or fixes a failed build. The app itself runs no AI.

**2. Add the project** in the panel: **Builds** › **Choose a folder…** (later **Add a project…**). With no `mobilerig.toml` in it, **Set up with AI**
opens Claude Code there with the prompt typed in, or copies the prompt for another agent. The panel shows the file once it is written. Read the
commands, then press **Add project**.

Use whatever your project does: npm, Yarn, pnpm, Bun and CocoaPods are on the spare Mac, with Node and JDK 17 and 21. Yarn and pnpm run in the version
that `packageManager` in `package.json` names. `prepare = "yarn install --immutable"` is all a Yarn project needs. A spare Mac set up before 1.1.0 gets them with **Check again** in
Settings there.

**3. Press Build** on the project's page. The app sends your latest changes, builds them on the spare Mac and shows the
output; **Open output** gives it a window of its own. Press **Install** on a passed build to put it on a running device, or an Android one on your own
phone. Android's throwaway `debug.keystore` goes along; signing keys never do.

**Download** saves a passed build to your Downloads folder and shows it in Finder: the `.apk`, or for iOS the simulator `.app`, zipped.

**Settings files.** Before the first build the app lists the settings files git ignores, such as `.env`, `.npmrc` or `google-services.json`. Untick any that should
stay. The rest go with each build, are deleted from the spare Mac after it, and their values are hidden in its output. What a build makes from them stays there with
the project. Production `.env` files are never sent. To choose again, press **…** › **Settings Files…**.

**Private GitHub repos** need nothing on the spare Mac. A build reads them through the Mac that started it, with that Mac's SSH key, so
`ssh -T git@github.com` has to greet you there. The key stays on it, and a build can only read, and only from owners your project's files name.
- Give the dependency an SSH address, such as `git+ssh://git@github.com/org/sdk.git`. Short forms such as `github:org/sdk` can be downloaded another way, which has no key.
- Keep that Mac connected until the dependencies are there.
- Every dependency a build runs can read those repos too while it runs.
- Files kept in Git LFS are not fetched. For another host than GitHub, `prepare` has to set `GIT_SSH_COMMAND` itself.

The **…** button on a project's page clears its finished builds, or removes the project from the spare Mac. Your folder stays.

The first build is slow, since Gradle downloads what the project needs. You can unplug the cable while it builds, once any private repos are there: it goes on, and the
result shows once you are back.

macOS notifies you when a build you started passes or fails, and when a new device is ready or could not be made. Point at the notification for the next step: **Install**,
**Show Output**, **Build Again** or **Boot**. A build you stop yourself says nothing. The gear’s **Notifications** row says when macOS
shows none, and opens System Settings › Notifications, where you also turn them off.

## Let devices use a dev server

A debug app can load its JavaScript from the dev server on your Mac, such as Metro, and show your changes as you save.

1. Start the dev server on your Mac as usual.
2. Open **Ports** under **This Mac** and turn on the switch on its row.
3. Open the debug app on a device. It reaches the server as `localhost`, with the same port.

This works for emulators, simulators and phones on USB on the spare Mac, and for this Mac's emulators. Simulators on this Mac share its `localhost` already.

- It is off until you turn it on, and stays on for that port until you turn it off, also when the server is not running.
- While it is on, any program on the spare Mac can reach that one port of yours.
- Two Macs can't share the same port number with one spare Mac: the second is told so.
- Some apps have to be told where the server is. For those, add `launch` to [`mobilerig.toml`](#build-on-the-spare-mac), as the sample app does. Then build and press
  **Install**: choosing your Mac under **Nearby** in a NitroUI app goes over Wi-Fi instead.

## Let an AI agent use your devices

1. In the app's Settings, turn on **Let agents use your devices**.
2. Press **Copy Command** and run it once in Terminal. For Claude Code it adds the app as an MCP server.
3. Start a new session of your agent and ask, for example, "open Settings on my iPhone and switch to dark mode". The device's window shows it.

| Device | The agent can |
| --- | --- |
| Your phone | take screenshots, tap, swipe, type, press Home, open and install apps, switch dark mode |
| Emulators and simulators | screenshots, clips of up to 60 seconds, tap, swipe, type, install, rotate, read logs, start and shut down. Dark mode and opening an app by name are not there yet |

**Things to ask**

| For | Ask |
| --- | --- |
| A demo | "Open the shop on the iPhone 17 simulator, add a phone to the cart, and record it as a short clip" |
| A check of your change | "Install this build on the Pixel 8a, open the cart, and compare it with the design" |
| A bug | "Do these steps on the simulator until it fails, then read the log and find why" |
| A how-to page | "Go through sign-up, save a screenshot of each step, and write `docs/sign-up.md` with them" |

The app gives the agent the screen, the taps and the log. Reading your code and writing files is the agent's own work.

**Clips and saved screenshots**

- They land in Downloads, named after the device and the time. The agent is told where, so it can move them into your project.
- A clip is an `.mp4` without sound. It ends when the agent stops it, or by itself after 30 seconds, or up to 60 if you ask for longer.
- It also ends, and is kept, when the device is turned or goes off, when you close its window or quit the app, and when you switch agent access off.
- The window says **Recording** for as long as it does.
- Open the right screen first, and leave out passwords and personal details.
- Your own phone can't be recorded. A screenshot of it can be saved.

It cannot add or delete a device, or run a build or a command. Settings lists the last 100 actions until you quit the app. What the agent sees on a screen goes
to the service that agent runs on.

## When something does not work

| You see | Do |
| --- | --- |
| No icon in the menu bar | Open the app again from Finder |
| **This Mac has no adb** | Install Android Studio, or run `brew install android-platform-tools`, then press **Try again** |
| No **Pair iPhone** button | Install Xcode 27, build the app again with it, and replace the app |
| **Paired. Connecting** does not end | On the phone, turn Wireless debugging off and on again |
| An emulator won't boot here | It may be open in Android Studio: stop it there |
| **Can’t see the rig** | Check the Thunderbolt cable, and that the app is open on the spare Mac |
| The 6 digits ran out of time | On the spare Mac, press **Open pairing again** |
| **One step did not work** | On the spare Mac, read the reason and press **Try again**. What is done stays done |
| **server isn’t answering** during setup | On the spare Mac, read `/var/mobilerig/mobilerigd.log` |
| The spare Mac **has no room** | It serves two Macs. Press **Reset…** on one you no longer use, with the cable in, or on the spare Mac to remove both, then pair again |
| **The cable is unplugged** | Connect it. The page comes back by itself, and a running build goes on |
| **The spare Mac is away** | Check that it is awake and, after a restart with FileVault on, unlocked |
| **Update needed**, or that it runs another server | [Update the app](#update-the-app) on both Macs |
| The spare Mac no longer accepts yours | Press **Reset…** in Settings on both, then [pair again](#add-a-spare-mac) |

## Update the app

1. In your clone, run `git pull`, then `make app`.
2. Quit the app and replace it in Applications, on each Mac.
3. With a spare Mac: there, press the gear and then **Check again**, with the cable in, so its server is updated too. macOS may ask for
   the password again, when what runs there has changed.

## Remove it from the spare Mac

**Reset…**, in Settings, only makes the two Macs forget each other. To take the setup off as well, quit the app on the spare Mac and run this
there, from a clone of the repo:

```bash
sudo bash scripts/uninstall-rig.sh
```

It asks first. The server, its user with its emulators, projects and builds, the sudo rule, the paired keys, the
Thunderbolt address and staying awake with the lid closed all go. Homebrew, what it installed, Apple's command line
tools and Remote Login stay. Then delete the app.

## What is checked so far

It is tried on one Mac by itself, with a spare Mac, and with real phones over Wi-Fi: a Galaxy S22, and an iPhone 13 mini on iOS 27.

**Known problem:** Home does nothing on an iPhone Duo simulator.

**Not tried yet:**

- a phone on Android 11 to 13, which needs an older way to show the screen, or one on the spare Mac's USB
- installing a signed `.app` on an iPhone
- building a project other than the sample apps
- an agent on an emulator, on the spare Mac or on your own phone
- on the spare Mac: refusing a device that won't fit in memory, shutting down idle ones, and removing the setup
- pairing again after **Reset…** with an older `HostName` for the spare Mac in `~/.ssh/config`
