# MobileRig plan

What is next, what was decided and why, what was turned down, and what was measured. How the built parts work is in the
code, `PROTOCOL.md` and the commits. The canvas has the designs: https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab

The day by day log up to 2026-12-24 was cut down to this on that day. The whole of it: `git show 3b899f1:docs/PLAN.md`.

## Next

### To try on the rig

All of it is built and installed on both Macs. None of it has been seen working there.

**Devices**
- [ ] Make a device on a system that is there. It is listed, off, and boots.
- [ ] Make one on an Android version that is not there: its size, the progress, and Cancel leaving nothing behind.
- [ ] Add and delete in the rig's own Devices page. Pause while it is adding one: the adding ends.
- [ ] Delete a running device: it is stopped first, and only that one goes.
- [ ] A light simulator runs the sample app. "Boot with all of iOS" boots it complete. The list shows the last measured memory.
- [ ] An emulator's memory is within 10% of `footprint`, also after a restart of the server, and the limit counts with it. A quick boot
      still works, timed.
- [ ] An emulator's typing, rotation and logs.

**Builds**
- [ ] `samples/nitro-sample` builds and opens on a device from the app alone. On a rig with no copied tools the NDK download may stall.
- [ ] A passed build installs on a phone on Wi-Fi, and a dropped file on a device's row.

**The rig itself**
- [ ] **Pause** ends devices and builds, the Mac says so and can start nothing, and **Resume** undoes it. Both are in the audit log.
- [ ] **Kill all devices**: the devices go, and the server is back in about 10 s.
- [ ] The idle timer at 15 min with a device window open: a warning near 13, shut down near 15, and the Mac says why.
- [ ] **Reset…** with a device running leaves nothing of `_mobilerig`'s running.
- [ ] The server is back after a restart of the rig.
- [ ] The Mac posts a notification when setup finishes, and the rig says which Mac is linked.

**AI agents**
- [ ] Asked to open Settings on the iPhone and switch to dark mode, Claude Code does it and it is seen happening. The same on an Android phone.
- [ ] On the rig, an agent starts an emulator, taps in it, reads its logs and shuts it down.
- [ ] Switching access off refuses anything more, and ends typing or a swipe part way.

**Phones and the look**
- [ ] An Android phone on the rig's USB, and its delay. Android 11 to 13, which use an older call.
- [ ] Installing on an Android phone and its logs. A signed `.app` on the iPhone.
- [ ] The app with Reduce Transparency and Increase Contrast.

**The menu bar only app** (built 2026-12-25, not tried with a rig)
- [ ] The acceptance list [below](#acceptance-for-what-is-built-and-not-yet-graded), on both Macs.
- [ ] The panel's glass, in light and dark, and with Reduce Transparency.

**This Mac's own devices, Ports and Storage** (built 2026-12-25, on the branch `local-devices`)
- [ ] An emulator and a simulator of this Mac boot from the panel, open in a window, take touch and typing, and stop.
- [ ] An emulator open in Android Studio says so, and can't be booted or deleted here.
- [ ] The same simulator open on both Macs: two windows, each with its own picture.
- [ ] Quitting the app ends its `mobilerigd`. Its devices go on running, and are listed again when it opens.
- [ ] Ports names the project of a running Metro, and Stop frees 8081.
- [ ] Storage clears one project's build files, and that project builds again.

**droidsim beside this Mac's emulators** (built 2026-12-25)
- [ ] This Mac's Devices has droidsim above the emulators and simulators.
- [ ] A debug APK chosen in the panel opens in a phone's body like any device, takes clicks, typing, Back and rotation, and Stop closes it.
- [ ] Hide keeps the app running, and Show brings the same screen back.
- [ ] Its logs open in a window. A new build of the same file runs when it is run again.
- [ ] Quitting MobileRig closes it.

### To build

1. **Google's next Android emulator**, tried beside the present one with an Android 17 device. The user has to accept its preview licence
   first. See [Dropping today's emulator](#dropping-todays-android-emulator).
2. **Before a second rig or a second Mac on Thunderbolt:** a Mac has one name for all its rigs, and the app gives every Mac `10.0.0.2`.
3. **For agents**, in order: logs and crash reports from phones; performance (slow frames, memory, traces); on emulators and simulators
   the element tree, wipe, permissions, location, dark mode and opening an app, which need wire messages.
4. **iOS builds, what is left:** projects that need CocoaPods; the `[ios]` recipe itself is in (2026-12-25).
5. **Wi-Fi's own pauses**, about 100 ms and 10 to 14 times in 15 s of movement: what is left after 2026-12-25. Try it with AirDrop's radio (AWDL) off. HEVC only if bits turn out to matter.
6. **Later, nothing agreed in detail:** a wireless protocol of our own (the user's call, once the phones are settled); release signing and `.aab`; a
   dev-server tunnel; the rig's adb for Studio and Maestro; a separate build user, so that a recipe can't read the rig's key; permissions per Mac.

**Broken:** Home does nothing on the iPhone Duo, on either screen (seen on the rig, 2026-12-24).

**Small, any time:** the rig's idle picker is blank for a value its list lacks; ending the build daemons after idle has no test; the landing page is
renamed in mksbrew but not deployed.

### Look again at Android and Xcode

The user, 2026-12-25: come back to what Google and Apple have released, and plan from it. Do it when either ships a stable release, and before starting
on droidsim or an emulator again. Run the `mobilerig-platform-check` skill, read the notes, then change this table and **To build**.

| Source | Here on 2026-12-25 | Read that day | What it may change |
|---|---|---|---|
| [Android CLI](https://developer.android.com/tools/agents/android-cli/release-notes) | 1.1.17205650, `apksim` 0.1.0 | Its notes don't mention `apksim` | droidsim is experimental: a new version can drop `DROIDSIM_SDL2_LIB`, the control socket or the words we read. Play services, permissions or a way to stream would let it do more |
| [Emulator](https://developer.android.com/studio/releases/emulator) | 37.3.10 | The next emulator is a preview in Android Studio Rabbit 3 Canary: Android 17 phones only, its window a separate program (Android Device Hub) | Point 1 of **To build**. Look for a stable release, and whether its gRPC stays |
| [Android Studio](https://developer.android.com/studio/releases) | 2026.2 | not read | When the next emulator leaves Canary |
| [Xcode](https://developer.apple.com/documentation/xcode-release-notes) | 27.1 | 27.2: shake, fall, memory pressure and slow motion for simulators, and input to iOS 17 ones. 27.3: checks on simulator runtimes, option-drag for two fingers | Our private simulator calls, on each update. Two fingers and those simulator actions are worth having here too |

### Dropping today's Android emulator

The user's goal (2026-12-24): drop it if one of Google's new programs can take its place. Nothing is decided. Both were read about, not run.

| | Next emulator, "Android Emulator (Preview)" 37.1.12 | `droidsim` 0.1.0, in the Android CLI |
|---|---|---|
| What it is | A whole Android in a virtual machine | One app as a plain Mac process, with stand-ins for the system |
| Memory | "Reduced", no figure given | About 0.3 to 0.5 GB (measured by others) |
| Android | 17 or later | 17 only |
| Google Play services | Not checked | None |

The next emulator is the likely one. `droidsim` can't replace an emulator: no Play services, no permission dialogs, one app at a time, no
home screen, and on a rig the app would run with `_mobilerig`'s own rights, next to the keys. On this Mac it runs beside them.

**Before today's emulator goes, its replacement has to**
1. start without a window as `_mobilerig`, with every port on loopback and a token;
2. give a live picture, touch, keys, rotation and logs, no slower than now (`make latency`);
3. install and run the sample app, and one app that needs Play services;
4. hold less memory than now, on the same Android version;
5. run each Android version the user still tests, or the user gives those up;
6. be on Google's stable channel.

## Decisions that stand

Dates say when. "The user" marks their own call.

### The product
- **MobileRig** (the user, 2026-12-24), before that mac-mobile-lab and localSim. Screened by a search only, not a trademark check. Settled: don't propose others.
- **One Mac app is the only client**, native SwiftUI for both Macs (the user, 2026-12-23). The CLI and the browser viewer are gone.
- **One stack, Swift, with no outside packages** (the user, 2026-12-24). HTTP, WebSocket and the MCP messages are our own. The program on an Android phone is
  Kotlin, never Java. `macmon`, Xcode, the Android SDK, `adb` and Java stay as tools.
- **Framework-blind.** NitroUI is only the test fixture.
- **Apache-2.0**, with nothing personal in the repo. No Apple developer account for now, so the app is signed ad hoc.
- **Your Mac also works by itself** (the user, 2026-12-23 for phones; 2026-12-25 for its own emulators and simulators): "I only have this one" skips the rig.
- **This Mac's devices come from the same `mobilerigd`**, started by the app (2026-12-25). One server means one device port, one stream and one set of tests. They run as you, not
  as `_mobilerig`: they are your devices, and Xcode and Android Studio run them so too. No local builds: a build is a shell, and your own terminal does that. Nothing idle is
  shut down there, as Xcode may be using it.
- **A This Mac / Spare Mac switch** shows once a spare Mac is paired. This Mac has Devices, Ports and Storage; the spare one Devices, Builds and Rig.
- **Ports** lists the programs of yours that listen, by asking macOS and not `lsof` (15 ms). A project is the nearest project folder above the program's own; for a Gradle
  daemon it is the last build in its log. Arguments are read to tell the tool and never shown: they can hold secrets.
- **Storage measures once per launch**, in the background, and on Refresh (the user, 2026-12-25): never by opening the tab. The last sizes are kept, with their time.
- **Storage** clears only what a build or a download makes again. Never through a link, never while Gradle, Metro, Flutter, Xcode or
  CocoaPods runs, and never a project's folder with a file git does not ignore. A `build` beside an Xcode project is left alone: it may be a person's. Emulators, simulators
  and system images are not in it: they hold apps and data, and have their own Delete. Of Android Studio's folder only the index is: Local History is kept beside it.
- **No emulator of our own** (2026-12-25): the gain is in Apple's and Google's, run light. CapDroid and `aglose/apksim` run an app without Android, so not what users have.

### The link
- **Thunderbolt 4 or newer only** (the user, 2026-12-19), at fixed addresses, `10.0.0.1` for the rig: automatic ones change on restart and can land on different subnets.
  Wi-Fi only takes over while the cable is out, once switched on at the rig (2026-12-25, under Wireless).
- **Video is H.264** over a WebSocket. Nothing is queued: a late viewer drops to the next key frame.
- **One session and one encoder per device**, however many windows show it. No part of one device's video path is shared with another's.
- **A simulator's screen runs in a child process**, so a change in Apple's private frameworks ends one stream and not the server.

### Security
Recipes are shell commands, so reaching `mobilerigd` means a shell on the rig. Five layers; the rules themselves are in `CLAUDE.md`, the known limits in `SECURITY.md`.
1. **Reach:** Thunderbolt and loopback only.
2. **Identity:** mutual TLS 1.3, only certificates pinned at pairing.
3. **Containment:** builds and devices run as `_mobilerig`, never the owner.
4. **Limits:** every message checked for shape and size.
5. **Trace:** the audit log. A Mac can clear its build history, but only hide audit entries, never cut them.

- **Pairing by a typed code** (the user, 2026-12-19). Digits are typed on the rig, not compared: a code can't be approved unseen. The Mac confirms too, or a machine
  in the middle could leave it told "paired". The rig commits to its nonce first, or keys could be searched for a matching code. Reconnects count as
  tries, or codes could be drawn until two match.
- **Pairing carries SSH keys; certificates cross over that SSH link.** Its settings live in the app's own file, included at the top of `~/.ssh/config`.
- **Pause is a file the rig's own app writes.** No route on `mobilerigd` sets or clears it.
- **`adb` on your Mac may listen for mDNS** (the user, 2026-12-23): that is how QR pairing finds the phone.
- **A UDP port on your Mac's end of the CoreDevice tunnel** takes an iPhone's picture (the user, 2026-12-23).

### Devices and memory
- **Nothing boots by itself.** Devices idle for 30 minutes are shut down. Watching doesn't count as use, so whoever watches is told 2 minutes before.
- **The limit is memory, not a count.** The budget is all memory less 4 GiB for macOS. One more fits while what is used plus its expected size stays inside. "Comfortable" also sets aside
  8 GiB for a build. Past comfortable the rig asks, at the maximum it refuses. macOS's memory pressure overrides: high stops comfortable at what
  runs now, critical stops both. The 4 and 8 GiB are assumed, not measured.
- **What a device is expected to take** is its last measured figure. Before that: an emulator its RAM plus 1.3 GiB, a light simulator 7 GiB, a whole
  one 10. A whole simulator is never remembered as light.
- **An emulator is measured with `footprint`** (2026-12-24). `ps`, `top` and `proc_pid_rusage` have Android's RAM in twice. Simulators use `proc_pid_rusage`.
- **The emulator sets its own least RAM by screen**, whatever the Android version: 2.5 GB up to 1080x2424, 4 GB from 1280x2856 (12 models tried, 37.3.10).
- **Simulators boot light** (the user, 2026-12-24), with all of iOS as a choice. After `bootstatus` one `launchctl bootout` stops up to 70 services; the list is in
  `LightSimulator.swift`. It has to be done at every boot. Not testable on a light one: Siri, widgets, Reminders, HomeKit, Game Center, Screen Time, Apple Watch.
  Kept: push, StoreKit, HealthKit, calendar, contacts, location, Apple Pay. `sleepd` is kept since 2026-12-25: without it Health retried it some 600 times a
  second and took over two cores of the rig, with the logging that caused.
- **The iPhone Duo folds** (2026-12-24), by the event Xcode's own fold slider sends. Touches on its inner screen go by CoreDevice's service in the simulator,
  which names the screen. The lit screen is the one that isn't black. Delay with this change: not measured.
- **The iPhone Duo turns by its motion sensors** and ignores the message other simulators take: it gets the event of Xcode's orientation picker
  (2026-12-24). Seen on the rig, cover and inner screen.
- **Rotate turns a simulator's picture even when the app stays upright** (the user, 2026-12-24), as Apple's Simulator does.
- **Android itself is not made lighter** (the user, 2026-12-24): it saved little and made apps slower.
- **Making and deleting** (the user, 2026-12-24): one form from the panel's `+`. Delete always asks, and carries a key of the very device, because a simulator's id
  passes to its namesake. Making is never refused for memory; booting is.
- **`mobilerigd` downloads Android versions itself**, not `sdkmanager`: the SDK is the owner's, and it would bring a second emulator. Released Play Store images from
  Android 13, one per version. One nobody uses goes with its last device.
- **The emulator starts with `-gpu host`**, its largest gain in delay, and `hw.keyboard=yes`, without which it drops every key.

### droidsim
- **Beside this Mac's Android emulators, not in their place** (the user, 2026-12-25): it is experimental. Hiding the emulators behind a setting was built and taken out the same
  day. `apksim` is in Google's Android CLI from 1.1.
- **The rig keeps its emulators.** There an app would run with `_mobilerig`'s rights, next to the keys.
- **In a sandbox of ours**, as the app is a plain program of the user's: `sandbox-exec` with the rules in `QuickRun.swift`. Apple calls that tool deprecated, but
  it works on macOS 27 and is the only way to confine a program that is not ours.
- **In our own device window** (the user, 2026-12-25), not Google's. `apksim` offers no stream, only single screenshots: 22 a second at rest, 3 while a finger moves. But it
  loads the SDL library it draws with from `DROIDSIM_SDL2_LIB`, so ours (`DroidScreen`) takes each picture into shared memory, with no video step. That variable is
  undocumented: if it goes, Google's window is what is left.
- **The app under test is not trusted.** The sandbox allows what it does not name, as Google's program needs much of macOS that is not written down. A review found that
  other programs' environment and terminals were open to it that way (2026-12-25): refused now, and tested. The memory is sized once, so it can't be cut short under us, and a picture with an impossible size or place ends the run's screen.
- **A phone's shape of ours** (`apps/mac/droidsim/phone.json`), so that the app leaves room for the Pixel 8's camera. On its side nothing does: the camera can cover a control.

### Real phones
- **They connect straight to the Mac you work on** (the user, 2026-12-23), over Wi-Fi. A phone on the rig's USB is also kept.
- **iPhone: Apple's tools first.** Pairing is Device Hub's; the list, install and launch are `devicectl`'s. Only the screen, touch and keys use private calls, in a
  program of its own, so the server never links CoreDevice. It needs iOS 27. The app signs nothing and takes no `.ipa`.
- **Our own code for both screens** (the user, 2026-12-24), in place of `scrcpy`, `baguette` and `ios-remote-screen`, written from public standards and from watching Apple's tools.
- **The Android program slows down with the link:** when every answer for 150 ms is late it lowers its bit rate and holds pictures back.
- **One program at a time gets an iPhone's screen, the newest.** Two that ask take it from each other about every 12 s.
- What CoreDevice wants, found the hard way: the session ID must be a UUID (error 9005 blames a missing name); the request names the display; the
  picture's format comes once, in an H.264 unit of type 18; a hand-written interface for an enum has to list its cases, or release builds crash.

### Builds
- **Debug builds only, for now** (the user, 2026-12-20; iOS added 2026-12-25), so no signing keys are held.
- **Source goes by rsync over pairing's SSH link**, by git's ignore rules, never signing keys or `.env`. `debug.keystore` is the one ignored file sent. Not a route on
  `mobilerigd`: an upload would widen what a paired Mac can write.
- **Commands come from the synced `mobilerig.toml`**, never from a request. One build at a time.
- Builds have their own Android SDK, so one can't change a program the owner runs. The rig has JDK 17 and 21. Gradle's daemon stays 10 idle minutes.

### AI agents
- **Any agent, over MCP, off until switched on** (the user, 2026-12-24). A real phone gets less than an emulator or simulator. No builds, no shell, no making or deleting a
  device: a build is a shell on the rig and needs its own decision.
- **A Unix socket and macOS's own `nc -U`**, no helper program. An agent uses the device's own window, so the person sees it happen.
- **The app runs no AI.** Ask AI hands a prompt for `mobilerig.toml` to Claude Code, typed in and not sent, or copies it. Adding a project always shows its commands first (the user asked for
  a one-click setup, 2026-12-25).

### The Mac app's look
The rules are in the `mobilerig-design-system` skill. Behind them, all the user's:
- **Menu bar only** (the user, 2026-12-25): one panel is the whole app, from the first run to settings. Only devices and their logs have
  windows, and there is no Dock icon. It is our own status item and panel: a `MenuBarExtra` can't open by itself, stay open or outlive a file picker.
- **The panel** is in macOS 27 system glass by Apple's guidelines.
- **Apple's system colours only, and no blue buttons.** Row buttons are symbols on grey rounded squares ("for now").
- **A device's window is only the device**, with the real body read from Xcode or the Android SDK at run time: that art is not ours to ship.
- **Over Wi-Fi the rig skips before the encoder** (2026-12-25). With 3 pictures unanswered it makes no new one, then the newest, and no key frame comes unasked (they were
  90 to 98 KB, one a second, beside some 17 KB). The app shows a late burst instead of waiting for a key frame. Measured with `make latency`, a Pixel 8, touch to the frame
  that shows it: median 139 ms before, 122 and 117 after; stalls over 100 ms in 15 s: 12, then 10 and 10. An iPhone 17 has 14, with no fair figure from before. In every one of
  the last runs' stalls a ping on the same connection was late too, so they are Wi-Fi's. Measure with a finger that never slows: a circle leaves iOS nothing to draw at its sides.
- **iOS debug builds** (the user, 2026-12-25): an `[ios]` table beside `[android]`, with the same four keys, run by `xcodebuild` as `_mobilerig`. Simulators only, so nothing
  is signed. The `.app` is kept zipped, and an install checks it as it checks an uploaded one. Not for a real iPhone: that needs signing.
- **Wireless is back, as a fallback** (the user, 2026-12-25; it was removed 2026-12-23 as too slow and laggy, on the old one-thread server). The cable
  always comes first; Wi-Fi takes over when it is out, and is off until switched on at the rig. Measured between the two Macs, round trip: a tap 61 ms
  on an idle link, 5 ms with a word every 50 ms; video-sized traffic 10 ms, but 77 ms at 95%. The stalls come from Wi-Fi itself. Datagrams were no quicker at
  95% and lost 1 picture in 10, so no QUIC: the pinned connection stays, and the rig follows the Mac's answers as a phone does.
- **A device window resizes from grips of our own** around the body (the user, 2026-12-25: "resize is hardly possible"). The window's edge is see-through, and macOS
  sends clicks there to the window behind. More > Size has Bigger, Smaller and Fit Screen too.
- **A build clears half-installed SDK packages first** (2026-12-25). A stopped NDK download left a folder Gradle took for an installed NDK, so every later build failed.
- **An unplugged cable is said as such** (the user, 2026-12-25), apart from a spare Mac that does not answer: no Set up button, and a build that was
  running stays in sight. A build never depends on a Mac being connected.
- **Questions are cards in the panel**, not alerts or sheets, and empty states are friendly. **Logs** have their own window, are kept to 5000 lines and never written to disk.
- **The icon** is a MacBook, a Mac mini and a phone, black on white; the menu bar has the MacBook and phone (the user, 2026-12-25).
- **README:** one poster, short sections, long steps in the guide.

## Turned down

Don't propose one of these again unless the user asks.

**The product**
- Names: Bench, Patchbay, Outboard, MacRig, Handful, Cradle, sparerig, devicehost, farboot, tugalong, mac-device-lab, sparemac, simcast, Deskfarm, Simrig, Pitwall.
- A CLI, a browser viewer, a webview, Tauri, Electron, Electrobun.
- SwiftNIO, grpc-swift, `swift-sdk` for MCP, `ffmpeg`.
- `aglose/apksim` and CapDroid: the same idea from someone else, and we don't build on similar tools. Google's own `apksim` is another matter (To build).

**The link and security**
- Pairing over the local network, Ethernet, QUIC or datagrams for the picture (measured 2026-12-25: no quicker, and lossy), a relay over Apple's peer-to-peer Wi-Fi (the same delay spikes), a protocol of our own on Thunderbolt. WebRTC only if Wi-Fi comes back.
- SPAKE2 (no well-tested library when chosen), a bearer token, listening on `0.0.0.0`, a second way to swap certificates.

**Devices**
- `powermetrics` (needs root) or our own IOReport reader for the hardware numbers. A full process list. An override at the memory maximum.
- ScreenCaptureKit or `simctl io recordVideo` for a simulator's screen; `screenrecord` with `input tap` for a phone.
- For an iPhone: our own tunnel (needs root), `CoreDeviceMediaStreamSupport`, `devicectl` screenshots (one a second), QuickTime (USB only), Device Hub as the screen.
- **Light simulators:** `--disabledJob` (does nothing on iOS 27.0), `launchctl disable` (does not last), stopping services while it boots (`bootstatus` never ends), ending the wallpaper
  extensions (1.2 GiB, but they come back within seconds).
- **Emulators:** less RAM (saves 0.1 to 0.3 GiB, opens Maps two to four times slower), `-memory 2048` (ignored), turning off Google's apps (2%), always a cold boot (0.6 GiB less, 11 s and not 2.5).
- **Phone video:** 120 pictures a second, a message every 50 ms to keep Wi-Fi awake, slowing down after a single late answer.

**The app's design** (the boards are in the canvas's Archive)
- Hinge shading of our own on a half open iPhone Duo (the user, 2026-12-24): Apple's body as it is.
- Layout: one window with everything; a main window with pop-outs; soft graphite with a type-to-act panel; an instrument look.
- Colour and buttons: teal, a green of our own, violet or magenta; blue words or filled blue buttons, word capsules, buttons only on hover, clear glass.
- The main window with its side list, search, Android and iOS pages, activity log page, names typed for each Mac, and toolbar Install and Ask AI menus;
  clearing every project's builds at once;
  the Set up and Settings windows; a count beside the menu bar icon (the user, 2026-12-25).
- Side list: by where a thing runs; a rail of icons. Empty states: a column for each Mac; a drawing of the broken link.
- Settings: toolbar tabs; sizes per project. New device: a page of drawings; making one from Search.
- Icon: a phone in a viewfinder, the abstract marks (Lift, Link, Touch), coloured or outline marks, and the other drawings of the three devices.
- Menu bar icon (the user, 2026-12-24): state marks on it, and new marks (memory gauge, slots, hanging phone, stack, tile). Today's stays, with no state.
- Notches and the phone's island on either icon (the user, 2026-12-24): both are drawn flat.
- The app icon without the Mac mini, matching the menu bar exactly, and a wide phone that reads as an iPad (the user, 2026-12-25).
- README: a picture in every section, a row of seven links, a one-screen version, six redrawings of the How it works diagram, and three other posters.

## Measured

**Delay, from a touch to the changed picture.** Drawing on the Mac's display is not counted.

| Device | Median (p90) | Notes |
|---|---|---|
| Emulator on the rig (M1 Pro, Pixel 8, Android 16) | 51 to 54 ms (68 to 69) | the Swift server, two runs; 76 (101) later the same day |
| The same, before | 147 ms (181), then 78 to 92 (104 to 118) | the TypeScript server, drawn in software, then `-gpu host` |
| iPhone 17e simulator on the rig | 64 ms (76) | 24 swipes, 81 pictures a second |
| Galaxy S22 over Wi-Fi | 53 ms (81) | 18 touches; the Mac's own Wi-Fi stalls while a video streams |
| iPhone 13 mini over Wi-Fi | 107 ms (128) | 19 swipes; first picture after 0.7 s, 45 a second in motion |

- Round trip: Thunderbolt 1.2 ms on average, Wi-Fi to the same rig 52 with spikes of 60 to 300. Never compared with the old browser viewer.
- On a link slowed to 3 Mbit/s a picture from an Android phone arrives 20 ms old, and with `scrcpy` over a second.

**Memory**

A simulator can take about four times its memory where macOS does not share Apple's libraries with it (reported for macOS 27.2 with iOS 27). `sharingd` in the simulator tells:
12 MB is well, about 104 MB is not. The Mac worked on (27.3) is well, 2026-12-25; the rig is not checked yet.

| | Held |
|---|---|
| Simulator with all of iOS (iPhone 17e, iOS 27.0, on the rig) | 9.3 to 10.2 GB |
| The same, light | 4.1 GiB just after boot, 6.1 after three apps, 6.2 after ten idle minutes |
| Emulator (Pixel 8, Android 16) | about 3.0 GiB, where `ps` says 5.2; 3.35 came back on shutdown |

- A light simulator boots in 3.7 s and takes 1.4 s more to stop the services. The aim was 5 GB after ten minutes: missed, by the wallpaper extensions.
- `footprint` reads a little low for an emulator: 2.6 GiB where shutdown gave back 3.2.
- By this sum a 32 GB rig holds seven to nine emulators and asks after five or six. Worked out, not tried.

**droidsim** (this Mac, M5 Pro, 2026-12-25; `apksim` 0.1.0, in the sandbox, single runs)

| | duskread (debug) | The small playground app |
|---|---|---|
| To the first picture, installed before | 1.3 to 1.4 s | 1.1 s |
| Held by the app's program | about 480 MB | about 315 MB |

In our own window, with the small app: 117 pictures a second while scrolling, and 17 ms (median of 12, 1 to 27) from a touch to the next picture reaching MobileRig. The display's own
delay is not in that.

lokalgrid's debug build and Beetlebug run too. Google's launcher beside the app holds about 100 MB more.

## Acceptance for what is built and not yet graded

A stage is graded against exactly its list. The checks are under [Next](#to-try-on-the-rig).

**The menu bar only app**
1. No main, Set up or Settings window and no Dock icon: the panel, device windows, log windows and a build's output (the user, 2026-12-25) only.
2. The panel does the first run on both Macs, devices, adding, pairing a phone, builds, the rig's numbers and settings.
3. The pin keeps it open. Setup, pairing and file picking hold it open without the pin.
4. It opens by itself on first launch, and when the app is opened again from Finder.
5. Every trouble state has its page or card, and this Mac's phones stay usable while the rig is away.
6. What was dropped has no code left, and what was not dropped still works.

**Making and deleting devices**
1. `+` opens the sheet with models, name, system, memory and disk.
2. A device on a system that is there appears in the list, off, and boots.
3. A version that is not there shows its size and downloads with progress. Cancel leaves nothing behind; a damaged file, terms not accepted and too little
   disk are refused in clear words.
4. Delete always asks, and only the device asked about goes.
5. While paused both are refused, and audited.
6. The rig's panel lists sizes, deletes and makes devices.
7. A real phone has no Delete, and an agent can do neither.

**Emulators counted right**
1. A running emulator's memory is within 10% of its footprint on the rig.
2. The last figure outlives a restart of the server.
3. The rig's limit counts with it.
4. A quick boot on the rig is timed and still works.

**Light simulators**
1. A simulator starts light by default and holds about 5 GB, still so after 10 minutes. **Not met:** 6.2 GiB.
2. "Boot with all of iOS" starts it complete.
3. The list shows the last measured memory, and the rig's limit counts with it.
4. The sample app installs and runs on a light one.
