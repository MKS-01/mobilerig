# MobileRig plan

Decision log and dated plan, newest first. Canvas with the reasoning, architecture
and wireframes: https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab

## 2026-12-24 · Create and delete devices from the app (built, installed on both Macs)

**Decided by the user:** variant A, everything about a new device on one sheet, opened from the toolbar's `+`. Turned down: B, a page of drawings, and
C, making one from Search.

**As built**
- **The sheet:** Android, iPhone or iPad; the model, newest first; a name; the system; about how much memory and disk it takes. The device then shows
  under "Being added" until it is there.
- **Delete** is in a row's own menu and always asks: what goes, how much it frees, which other Mac has it open (not in the rig's own window, which can't know). A running device is stopped first. It
  goes with a key of the very device asked about, because a simulator's id passes to its namesake.
- **On the rig**, its window has a Devices page, largest first, for making room.
- Real phones have no Delete. AI agents have no tool for either. Creating is never refused for memory; booting is, as before.

**Android versions are downloaded by `mobilerigd` itself**, into `_mobilerig`'s `~/android-images`: over HTTPS, against Google's checksum, and only under
terms the owner accepted at setup. Not `sdkmanager`: the SDK is the owner's, and it would bring a second emulator along. `avdmanager` only knows images of the SDK,
so a device is made from the installed one and then pointed at its own. A version nobody uses any more is deleted with its last device. Only
released Play Store images from Android 13 on, one per version.

**An emulator's memory goes by its screen.** 37.3.10 raises an AVD to 2.5 GB up to 1080x2424 and to 4 GB from 1280x2856, whatever the
version (12 models tried, on Android 16 and 17). Counted that way until it is measured.

**Tried on this Mac:** Android 13 downloaded, made and deleted with its image; a foldable on Android 16 booted in 19 s; a simulator made and
deleted. On the rig: one simulator deleted from the Mac. **Not tried there:** making a
device, a download, and the rig window's own actions.

**Reviewed** before it was relied on. The review found that a pause did not end a device being made from the rig's window, and five smaller faults; all are
fixed, with tests for most. The fixes themselves were not reviewed again.

**Done when**
1. `+` opens the sheet with models, name, system, memory and disk.
2. A device on a system that is there appears in the list, off, and boots.
3. A version that is not there shows its size and downloads with progress. Cancel leaves nothing behind; a damaged file, terms not accepted and too little disk are refused in clear words.
4. Delete always asks, and only the device asked about goes.
5. While paused both are refused, and audited.
6. The rig's window lists sizes, deletes and makes devices.
7. A real phone has no Delete, and an agent can do neither.

## 2026-12-24 · Dropping today's Android emulator (the user's goal, nothing decided)

**Asked by the user:** drop today's emulator if one of Google's two new programs can take its place. Read about on 2026-12-24; neither was run here.

| | Next emulator, "Android Emulator (Preview)" 37.1.12 | `droidsim` 0.1.0, in the Android CLI |
|---|---|---|
| What it is | A whole Android in a virtual machine, on a current QEMU | One app as a plain Mac process, on Android 17's framework with stand-ins for the system |
| Memory | "Reduced", no figure given | About 0.3 to 0.5 GB (measured by others) |
| Android | 17 (API 37) or later | 17 only |
| Google Play services | Not checked | None |
| Status | Preview, dev channel, a licence of its own | Preview behind an environment variable, no documentation from Google |

- **The next emulator is the likely replacement:** still a whole device. Google keeps existing AVDs on the present one "for now".
- **`droidsim` can't replace an emulator:** no Play services, no permission dialogs, no background or offline checks, one app at a time. For
  us it also lacks a live picture: without a window it is said to give screenshots and an `adb` with a few commands, so neither the emulator's gRPC nor
  `mobilerig-android` would work. An app in it is no longer inside a virtual machine: on a rig it would run with `_mobilerig`'s own
  rights, next to the keys. It is light enough to run on the Mac you work on, without a rig.
- **`apksim`** (aglose/apksim, Apache-2.0) is the same idea from someone else: not used, as we don't build on similar tools. It does say it has a sandbox.

**Before today's emulator goes, its replacement has to**
1. start without a window as `_mobilerig`, with every port on loopback and a token;
2. give a live picture, touch, keys, rotation and logs, no slower than now (`make latency`);
3. install and run the sample app, and one app that needs Play services;
4. hold less memory than now, on the same Android version;
5. run each Android version the user still tests, or the user gives those up;
6. be on Google's stable channel.

**Next:** try the next emulator beside the present one, with an Android 17 device. The user has to accept its preview licence first.

## 2026-12-24 · Emulators counted right, not made lighter (built, installed on both Macs)

**Decided by the user:** leave Android as it is, and count each emulator by what it really holds. The light simulator's idea does not carry over.

**Why.** An emulator already holds about 3 GiB, half of a light simulator. `mobilerigd` read its memory with `ps`, which said 5.2 GiB where Apple's
`footprint` said 3.0; shutting that one down gave the Mac 3.35 GiB back. This supersedes the 2026-12-18 choice of `ps`, made because
the two were thought to be within a few percent. A 32 GB rig so refused its sixth emulator and asked before the fifth. By the same sum, with each one
measured, it now holds seven at 3.6 GiB (after a quick boot) or nine at 3.0, and asks after five or six (worked out, not tried).

**As built.** The server runs `footprint` (0.04 s). The reading is not used in the emulator's first minute, and the last one is kept in
`emulators.json` (`Kept.swift`, shared with the simulators). Until it is measured it counts as its RAM plus 1.3 GiB, as before. The rig's own
window asks the same tool, as `_mobilerig`.
- **Not the kernel's own counter** (`proc_pid_rusage`, right for simulators) and not `top`: both said 5.6 GiB for an emulator whose
  shutdown gave 3.2 back. They seem to have Android's RAM in twice. A first version used it, and only a real emulator showed the mistake.
- `footprint` is a little low: 2.6 GiB for that one, and 3.0 for the one that gave 3.35 back.

**Tried and dropped.** Pixel 8, Android 16 with the Play Store, the rig's settings, on this Mac, one run each, the three sizes side by side:

| Android's RAM | Footprint after five apps | Maps, first start | Back to Maps |
|---|---|---|---|
| 2,560 MB, what the emulator picks itself | 3.0 GiB | 0.5 s | 0.07 s |
| 2,048 MB (`-lowram`) | 2.9 GiB | 0.9 s | 0.19 s |
| 1,536 MB (`-qemu -m 1536`) | 2.7 GiB | 2.2 s | 0.68 s |

- **Less RAM:** saves 0.1 to 0.3 GiB, makes apps slower, and Android closes more of them in the background. `-memory 2048` is ignored:
  the emulator raises it to 2,560 MB.
- **Turning off 25 Google apps:** 2% less memory. Android fills what RAM it has with its cache.
- **Always a cold boot:** 0.6 GiB less than a quick boot, but 11 s and not 2.5.

**The emulator raises an AVD's RAM to its least by itself**, by its screen: see "Create and delete devices".

**Done when**
1. A running emulator's memory is within 10% of its footprint on the rig.
2. The last figure outlives a restart of the server.
3. The rig's limit counts with it.
4. A quick boot on the rig is timed and still works.

**Graded:** nothing on the rig yet. On this Mac, with a real emulator and the server's own code, 1 was met
(2,402 MiB against `footprint`'s 2,403) and so was 2. The last figure can be an idle one, below what the same emulator takes in use.

## 2026-12-24 · Light simulators (built, installed on both Macs)

**Decided by the user:** a simulator starts light by default, with all of iOS as a choice in the device's menu ("Boot with all of iOS"). The
device list shows each simulator's last measured memory in place of the same "~10 GB" for all. Boot has to be fast too.

**As built.** `mobilerigd` waits for `bootstatus`, then stops up to 70 services with one `launchctl bootout user/foreground <plist> <plist> …`
(`LightSimulator.swift`). `simulators.json` keeps each simulator's last figure, light and whole, so a restart forgets nothing.
Until it is measured a light one counts as 7 GiB. One whose services are not known to be stopped counts as 10 and is never remembered as light.

Measured on the rig, iPhone 17e, iOS 27.0, not its first boot:

| | Light |
|---|---|
| Boot until `bootstatus` is done | 3.7 s |
| Stopping the services | 1.3 to 1.4 s (61 calls, eight at a time: 21 s right after a boot) |
| Memory 14 s after the boot, with the first 57 services stopped | 4.1 GiB, 115 processes |
| The same after Settings, Safari and Maps | 6.1 GiB |
| Ten minutes idle, with the full list (69 stopped) | 5.6 GiB after 1 minute, 5.9 after 3, 6.2 from 5 to 10, 6.6 at 11 (18 more processes had just started) |

**Tried and dropped**
- `simctl boot --disabledJob=…`: accepted, does nothing on iOS 27.0. The services ran, and `launchctl print-disabled` listed none.
- Stopping them while it boots: `bootstatus` then never ended (stopped waiting after about 100 s).
- The wallpaper extensions, 17 processes and about 1.2 GiB. `pluginkit -e ignore` hides them from its list and they still run; ended as
  processes, 22 were back 15 s after 16 were ended.

**Seen on the light one:** home screen and wallpaper normal, the Maps and Calendar widgets blank, Safari loads a page, the location prompt shows.

**More services than first planned.** `remotemanagementd` started 14 helpers four minutes after boot, so it went, with 12 others nobody needs
to test an app. `amsengagementd` stays: StoreKit may use it.

**Why.** Its memory is some 220 to 280 small processes, most of them of no use when testing an app. Measured on the rig, an iPhone 17e on iOS 27.0,
summed footprints (the rig's total fell by about as much):

| Running | Memory |
|---|---|
| All of iOS, a few minutes after boot | 9.3 to 10.2 GB |
| Less Siri and AI, News, Mail, fitness, Home, Screen Time, photo analysis (60 services) | 7.2 GB |
| Less widgets too (`chronod`) | 6.2 GB |
| Less the 17 or so wallpaper extensions (`…Poster…appex`) too | 5.1 GB |

**What was found first**
- `simctl spawn <udid> launchctl bootout system/com.apple.<name>` stops a service until the next boot; some are under `user/foreground`
  instead. There is no shell in a simulator, so it is one call each; eight at a time worked.
- `launchctl disable` does not outlast a restart: all came back. So `mobilerigd` has to do this after every `bootstatus`.
- The wallpaper extensions are not services. They were killed as processes, and one of them came back within 12 s.
- Settings and Safari opened at 6.2 GB. Nothing was opened at 5.1 GB, and none of it was watched for more than a minute or two.
- What stops being testable: Siri, widgets, Reminders, HomeKit, Game Center, Screen Time, Apple Watch features. Kept on purpose: push, StoreKit,
  HealthKit, calendar, contacts, location, Apple Pay.

**The 60 services** (four have no file of that name in iOS 27.0 and were left out; `chronod`, the widgets, was added; the list in use is in `LightSimulator.swift`): `intelligenceflowd intelligencecontextd assistantd suggestd siriinferenced generativeexperiencesd corespeechd sirittsd
textunderstandingd modelcatalogd modelmanagerd siri.context.service assistant_cdmd siriknowledged voicebankingd
spotlightknowledged.updater jetpackassetd siriactionsd newsd weatherd financed ap.promotedcontentd ap.adprivacyd triald email.maild
icloudmailagent remindd eventkitsyncd homed homeeventsd nanotimekitcompaniond activitysharingd fitcore fitnesscoachingd activityawardsd
fitnessintelligenced sleepd nanoregistryd nanoprefsyncd.2 brook.brookcompaniond carkitd ScreenTimeAgent FamilyControlsAgent
ScreenTimeSettingsAgent ManagedSettingsAgent UsageTrackingAgent familycircled photoanalysisd mediaanalysisd geoanalyticsd sociallayerd
peopled gamed findmy.findmylocated SafariBookmarksSyncAgent WebBookmarks.webbookmarksd avatarsd navd biomesyncd communicationtrustd`

**Done when**
1. A simulator starts light by default and holds about 5 GB, still so after 10 minutes.
2. "Start with all of iOS" starts it complete.
3. The list shows the last measured memory, and the rig's limit counts with it.
4. The sample app installs and runs on a light one.

**Graded:** 1 is not met in full: light by default, but 6.2 GiB after ten minutes and not about 5; the wallpaper extensions are the difference.
**Still open:** 2, 3 and 4 on the real rig, through the app.

## 2026-12-24 · Our own iPhone stream code and Android phone program

**Status:** both stages are done. Installed on both Macs on 2026-12-24, the first
install under the new name, and the rig is set up. An Android phone works over Wi-Fi. So does a real iPhone.
Merged into `main` the same day.

The user wants our own code in place of other people's for the two real-phone paths.

Stages, smaller first:
1. **Our own real-iPhone stream code**, replacing what is adapted from `baguette` and `ios-remote-screen`.
2. **Our own Android program in place of `scrcpy`**, for a phone on Wi-Fi and one on the rig's USB.

Acceptance:
1. A real iPhone's screen and input work as before.
2. `NOTICE` drops a project only once none of its code is left. The new code comes from public standards
   and our own observation of Apple's tools, not from the old files: rewording them doesn't count.
3. A real Android phone's screen and input work as before, both ways of connecting, and nothing of `scrcpy`
   is downloaded. No security rule is loosened for it.
4. Each stage reports glass-to-glass latency before and after, measured.

**iPhone, as built.** Apple's own `AVCMediaStreamNegotiator` (AVConference, private) makes the offer in our process, so
none is written by hand. We narrow it to H.264 without long-term references, which Apple's own answerer accepts.
The start request's shape was read from Apple's framework. RTP, RTCP and H.264 unpacking follow RFC 3550, 4585,
5104 and 6184. The stream files, key tables and CoreDevice interface were deleted without being opened, and written new.
- A review compared old and new. It found the touch and key file still close to `ios-remote-screen`'s, so that is
  replaced too, by another design (`Steps.swift`, `Hands.swift`), though its author had seen the old file. A few lines about
  the tunnel and the sequence wrap match our own earlier code, not either project's. `NOTICE` drops both projects.
- `NOTICE` itself was removed later (2026-12-24): only Kotlin's library was left in it, which `LICENSE` covers.

**Android, as built** (`native/mobilerig-android`). `adb` starts it on the phone; nothing is installed or downloaded. It uses
one connection, and `PROTOCOL.md` has the bytes. The iPhone helper and `mobilerigd sim` speak the same video framing.
- **Kotlin** (the user's call; a first version was Java, and is gone). The SDK's R8 leaves out what is unused of Kotlin's
  library, so it is 38 KB. Building it takes a Kotlin compiler: Android Studio's, or Homebrew's `kotlin`.
- **Only `adb`'s own user on the phone may connect.** Tried on Android 15: an app's user and the system's are hung up on with
  nothing sent, and `adb` still gets in after.
- **The phone stays awake while charging and shown.** The last viewer puts the setting back, and one that was killed is put
  right by the next.
- The rig's setup loses its "Phone mirroring" step: the program arrives with the server, in setup and in an update.

**Measured, touch to changed frame, on emulators on this Mac** (27 touches each, runs alternating): `scrcpy` 47 ms median
(p90 53) and our first version 46 ms (p90 54) on Android 16; that version and the Kotlin one both 32 ms (p90 40) on Android 17.
A higher encoder clock and thread priority made no difference there; whether they help on a real phone is not known.

**The phone slows down with the link** (the user asked for more speed). The Mac answers each picture; when every answer for
150 ms is late, the phone lowers its bit rate, from 8 to at least 1 Mbit/s, and holds new pictures back so none queue. `scrcpy`
sends at one rate whatever the link does. Age of a picture on arrival while a finger drags, on an emulator (Android 17), link
slowed on purpose, two 6 s runs each:

| Link | `scrcpy`, median / p90 | Ours, median / p90 |
| --- | --- | --- |
| free (one run) | 1 / 2 ms | 1 / 2 ms |
| 3 Mbit/s | 1137 / 1413 and 979 / 1385 ms | 20 / 428 and 23 / 191 ms |
| short stalls, as Wi-Fi has | 3 / 55 and 3 / 56 ms | 3 / 57 and 3 / 57 ms |

Reacting to a single late answer was tried and dropped: it nearly halved the bit rate in the short stalls for nothing.

**On the Galaxy S22 over Wi-Fi** (the user saw some lag), touch to changed frame, runs alternating, the app's window streaming too:
- **Not the new code:** `scrcpy` 68 ms median (p90 147), ours 56 (p90 152), 14 touches each, and both froze for over 50 ms 14
  times in 6 s of dragging. The Mac's own Wi-Fi stalled, about every 0.5 s; the phone's did not. When the user stopped
  a video, the freezes went from 13 to 0. AirDrop's link (`awdl0`) was suspected and never tested: macOS turns it back on at once.
- **Fixed: one touch in six took 100 ms longer.** The phone draws 120 pictures a second and we take 60, so a change close behind
  another was skipped until the still screen was sent again, 100 ms later. It is now sent again after 20 ms: p90 157 to 81 ms,
  median 53 both (18 touches each).
- **Tried and dropped:** 120 pictures a second (about 100 arrive, each some 10 ms older); a message every 50 ms to keep
  the Wi-Fi awake (no change).

The rig's emulator over the cable: 76 ms median (p90 101, 30 touches, `make latency`).

**On an iPhone 13 mini** (iOS 27.3.1, CoreDevice 651.13.5, over Wi-Fi), the first try of our own code gave no picture. Four faults, found
from Device Hub's own requests in the Mac's log and from the packets:
- The session ID must be a UUID, not text: error 9005, whose message blames a missing name.
- The picture's format comes once, in an H.264 unit of type 18 that no standard defines: four bytes, then MP4's `avc1` box.
- The request now names the display, as Device Hub's does. Without it the phone went silent within seconds in 8 of 10 runs; with it, in
  none of 7. The app was asking for the screen too during most of them, so this may matter only then.
- Our interface for `CodableValue` listed no cases, so release builds crashed on a second option.

Now: first picture after 0.7 s, about 20 a second on a still screen and 45 in motion, 600 of 600 decoded in 30 s. The user tried
touch, fast scrolling, typing, Home and locking in the app: all work.

**Delay, swipe to changed picture:** old code 120 ms median (p90 129, 12 swipes), ours 107 (p90 128, 19 swipes). Few swipes, so no worse
rather than faster. The iPhone 17e simulator on the rig, over the cable: 64 ms (p90 76, 24 swipes), 81 pictures a second.

**One program at a time gets an iPhone's screen, the newest.** The other's picture stops, and the app asks again after 8 s, so two
of them take it from each other about every 12 s.

**Checked on emulators:** picture, turning, two fingers, typing, Backspace on Android 15; two viewers, a dropped link, a killed
viewer and bad messages on Android 17, which stayed at its lock screen, so turning and typing are not tried there; the Mac's and the rig server's own code against the Android 15 one.

**Not checked on a real phone:**
- **Android:** a phone on the rig's USB, and its delay. Android 11 to 13 use an older
  call that no emulator image here covers.

**Later:** a wireless protocol of our own, once this is settled (the user's call).

- **Staying, the user's call:** `macmon`, Xcode, the Android SDK, `adb` and Java.

## 2026-12-24 · Renamed from mac-mobile-lab to MobileRig

- **The project is MobileRig** (the user's call, and their name for it). It drops "Mac", which is Apple's
  trademark, and keeps "rig", the word the app already uses for the spare Mac. Supersedes the 2026-12-20 name.
- **Everything is renamed**: the app and its bundle ID, `mobilerigd`, `mobilerig-iphone`, `mobilerig.toml`,
  `~/.mobilerig`, the `_mobilerig` user and `/var/mobilerig`, the project skills, and the Mac app's modules
  (`Lab…` is now `MobileRig…`, not `Rig…`, which would read as the spare Mac's). The canvas page is renamed too;
  its link keeps the old anchor. Entries below keep the old names, as history.
- **The wire names changed inside protocol 1**, a second exception before any release (`PROTOCOL.md`).
- **No compatibility code.** The rig is set up afresh; the steps are in the `rig-ops` skill.
- **Screened, not a legal or trademark search:** nothing by the name in the Mac or iOS App Store or in
  Homebrew, two tiny GitHub repos, `mobilerig.app` and `.dev` unregistered, `.com` taken.
- Turned down: Bench, Patchbay, Outboard, MacRig, Handful.
- **The GitHub repo (`MKS-01/mobilerig`) and the local folder are renamed** (the same day).
- **Not done:** the landing page is renamed in mksbrew, not deployed.

## 2026-12-24 · Delay to an Android phone over Wi-Fi

- **Touch to changed frame on this Mac: 98 ms median** (p90 159, 68 to 237, 30 of 30 seen). A Galaxy S22 and the
  Mac on the same Wi-Fi (5 GHz, Wi-Fi 6). Decoding took 2 ms; ping averaged 7 to 12 ms.
- The app's window was streaming the phone during the run, so the phone encoded two streams. Drawing on the
  Mac's display is not counted.
- **The user's verdict:** hardly any noticeable difference in use, so no tuning and no second run.
- **Steps:** unlock the phone; push the pinned scrcpy-server and start it with the app's options; turn on
  Android's pointer overlay (`pointer_location`); press Home; put a finger down mid-screen 30 times, 0.8 to 1.4 s
  apart, timing each to the first decoded frame that changes there; cancel each touch (`ACTION_CANCEL`) so
  nothing is pressed; restore the overlay. The script was temporary and is not in the repo.

## 2026-12-24 · Typing on the emulator

- **`mmld` sets `hw.keyboard=yes` in an AVD's `config.ini` before booting it.** `avdmanager` leaves it off, and
  the emulator then silently drops every key. This covers AVDs that exist already, with no setup step to rerun.
- **The on-screen keyboard stays** (`show_ime_with_hard_keyboard`, set once, when the keyboard is added):
  Android hides it when a keyboard is attached, and apps need trying with it.
- An emulator already running keeps the old setting until it is stopped and started.
- Not checked: typing on the rig, on an emulator or on a simulator. A simulator takes keys by its own path.

## 2026-12-24 · One stack: the rig's server moves to Swift

The user's call: the server moves to Swift, the project keeps one stack, and nothing is made more complicated
than it needs to be. No single thread may become the bottleneck as more runs on a rig. Supersedes "mmld on the
rig stays TypeScript" and "Rejected: rewriting mmld in Swift now" (2026-12-23). Branch `swift-server`.

**Why:** one language, one toolchain and one build. Today `mmld` is one JavaScript thread: every raw emulator
picture (about 3.5 MB) is decoded on it and copied through a pipe to `mml-helper`, along with every other
device's traffic and every request.

**Chosen while building, say if wrong:**

- `server/` becomes a Swift package with **no outside packages**: Network.framework for mutual TLS, HTTP and
  WebSocket written here (only a paired Mac gets past the handshake), macOS's own libcurl for the emulator's
  gRPC, and a small reader for `mml.toml`. Not taken: SwiftNIO and grpc-swift.
- Emulator pictures are encoded inside `mmld`, with no second process or pipe. Each device's capture, encoder
  and sending run on their own queues.
- A simulator's screen stays in a child process (`mmld sim`), so a change in Apple's private frameworks ends
  one stream and not the server.
- `mml-iphone` is the only program left under `native/`.
- The wire contract does not change, so the app's link code does not either.
- The test pattern and `ffmpeg` go. USB phones on the rig stay. Bun stays on the rig as a build tool only.

**Done when:**

1. The rig runs one Swift binary. No TypeScript, Bun or `ffmpeg` is left in the tool (`samples/` aside).
2. The app's link to the rig works with no change to its wire code.
3. Every refusal test has a Swift counterpart that passes.
4. On the rig, `mmld` listens on the Thunderbolt address only.
5. No thread, queue or lock on one device's video path is shared with another device's; a slow `simctl` or
   `adb` holds up no other request.
6. `make latency`: touch to changed frame is no slower than the TypeScript server, and no fewer frames a second.
7. By hand on the rig: an emulator boots, streams, takes touches and keys, rotates and stops; a build installs;
   a simulator shows its screen and takes a touch.

**Latency before** (`make latency`: a Pixel 8, API 36, on an M1 Pro rig over Thunderbolt, the TypeScript server
`0.0.0-m0`; the app's own decoding and drawing are not counted):

| Emulator rendering | Touch to picture, median (p90) | Frames a second while moving |
| --- | --- | --- |
| Software (SwiftShader), as `mmld` started it | 147 ms (181) | 30 |
| The Mac's GPU (`-gpu host`), three runs | 78 to 92 ms (104 to 118) | 50 to 60 |
| The Swift server, `-gpu host`, two runs (2026-12-24, `db8060f`) | 51 to 54 ms (68 to 69) | 49 to 57 |

The network round trip is 0.5 ms. **The emulator's GPU, not the server, was the largest cost**: the AVD has
`hw.gpu.enabled=no`, and `mmld` passed no `-gpu` flag. The Swift server passes `-gpu host`, and is compared with
the second row. At 60 frames a second with one device, `mmld` peaked near 30% of one core and `mml-helper` near
23%. The emulator warns that hardware OpenGL is deprecated on macOS; one screen checked looked right.

**Built the same day.** The TypeScript server is gone; `server/` is one Swift package.
- HTTP/1.1 and WebSocket are our own, over Network.framework, which takes `requiredLocalEndpoint` and
  listens on that address only. TLS verifies the peer's certificate byte for byte against the pinned one.
- The emulator's gRPC goes over macOS's libcurl through a small C target, its few protobuf messages
  written by hand. No frame is piped between processes any more.
- The `drive` message is no longer sent: it only ever told a Mac on a network to watch, and there is no
  network listener. It stays reserved in the protocol.
- USB phones plugged into the rig are kept. Bun stays on the rig only as a tool for builds that need it.
- A rig set up before this needs **Check every step again** and the password once: its service still
  starts the old server, which only root can change.
- On rig-alpha: the server listens on the Thunderbolt address only, and touch to picture is faster (table
  above). The hardware readings arrive. Not yet checked by hand: an emulator's keys, rotation and logs, a
  build, a simulator.


## 2026-12-24 · The app icon: MacBook, Mac mini and phone

The user wanted all three in it. Picked canvas board **A4f**: a MacBook with its notch, a Mac mini under it and a phone
cut into the MacBook's corner, white on graphite, near their real proportions. It replaces the two-device icon; the
menu bar icon is unchanged.

Turned down: the other drawings of the three (on the screen, on a shelf, joined by a line, phone first, the mini as the
laptop's base), the other stacks, smaller phones alone (the screen was nearly square and the mini as wide as the
MacBook: "ratio is not upto mark"), and both proportioned layouts with the phone beside.

## 2026-12-24 · A shorter README, and a guide

The user's call: the row of seven section links was too much, and nobody reads that far. The row is now two links, and
the pre-alpha badge, the poster's caption and the Security section are gone (`SECURITY.md` says all of it). The long steps (pairing, the spare Mac, builds, agents) moved to
`docs/GUIDE.md` with their wording kept; the README has a short section for each.

Turned down: a one-screen README with only the poster and three steps ("don't cut and remove everything").

## 2026-12-24 · The How it works diagram, refreshed

The user found it outdated. It keeps its three boxes and two links; the QR code is larger and opens this repo, the
iPhone is in it, and it has icons, the poster's colours and less text.

Turned down, six redrawings in two rounds (on the canvas): **A** the three in a row, **B** the picture as a QR code, **C** three
steps, **D** the app's icon in the middle, **E** a desk, **F** seen from above with a Mac mini. "All this looks bad, update
what we have now only".

## 2026-12-24 · One poster in the README

The user found the README with a picture in every section ruined, and wanted one picture at the top. Picked board
**C** (`LabHeroC`, `docs/media/poster.png`): your Mac (its menu bar with the app's panel open, the main window with its
toolbar, one real iPhone) joined by a cable to the spare Mac (its own menu bar and panel). The two headings say what
other tools don't do: every phone in one app, and the emulators' memory on another Mac. The screens are simplified;
the alt text says it is a drawing. The five section pictures are deleted, and the toolbar section with them.

Turned down: **A**, the app as it is with every window open, and **B**, one landscape across every screen (C is A in
B's look); on the way to C, overlapping windows and full device lists ("too messy", "too much stuff"), a bar naming
every button, a version with no panel or menu bar, and emulator and simulator windows.

## 2026-12-24 · A short side list

The user found the side list too long (ten rows in four groups) and wanted iPhone and iPad in one. Picked **A**
(`LabSideA`): **All devices**, **Android**, **iOS**, the projects, then **Spare Mac** and **Settings** at the foot.

- **Phones** is gone: your phones are a section of the device pages, between what runs and what is off.
- **Running** is the first section of All devices, not a row.
- **Status**, **Activity log** and **Macs** are tabs on the **Spare Mac** page. Its row shows whether that Mac
  answers, by a shape and a colour.

Turned down: **B**, the list by where a thing runs, with Android and iOS as a filter on each page (every iPhone
takes two presses); **C**, a rail of four icons (not the usual Mac side list, and custom to keep).

## 2026-12-24 · Empty states, and the spare Mac being away

The user found the full-page "not answering" error unfriendly and picked board **A** (`LabEmptyA`). A devices page
now says it in one banner (**Set up…** only) and keeps listing this Mac's own phones, which work without the spare
one; the side list counts those. **Reset** left the error: it removes the pairing, which a sleeping Mac is no
reason for. It stays in Settings, and on the Status tab while the spare Mac answers. Until the first answer
a page says **Reaching**, not that the Mac is away.

Every other empty page in a window follows one pattern (`EmptyState`; the menu bar panel and the pairing
window are not changed): a symbol, what is missing, one line on what to do,
and at most one grey button (the two ways to pair count as one).

Turned down: **B**, a column for each Mac (a second layout to keep, tight in a narrow window); **C**, a drawing of
the two Macs and the broken link (the trouble still took most of the page).

## 2026-12-24 · AI agents use the devices, over MCP

The user's call: any agent should be able to run, check and test on these devices, with more control than each
platform's own tool gives. The app is that layer, through the Model Context Protocol. One set of tools covers
both platforms, an agent taps a real iPhone with no signing and no helper app on the phone, the person watches
it happen in the device's window, and it is off until switched on. Settles "what agents use once the CLI is
gone". Not a new CLI.

**Two levels** (the user's call the same day). A real phone is someone's own and gets less: see, tap, swipe,
type, buttons, dark mode, open and install. An emulator or simulator gets rotate, logs, start and stop, but
not yet dark mode or opening an app by name, which the rig has no message for. No
level runs a build or a shell command: a build is a shell on the rig, and giving that to an agent needs its own
decision.

**Security** (the user's OK, 2026-12-24). The app listens on a Unix socket, never a network port, only while
the switch is on. Its folder is 0700, the socket 0600, and the caller must be the same user. **Any program run
by that user can use it while it is on.** Messages are size-limited and arguments checked strictly. Switching off
stops waiting actions, typing and swipes (the finger lifts where it is); an install, launch, start or stop
already sent still finishes. Each action on a device is listed (the last 100, until the app quits), never with the
typed text. What the agent reads (screen, logs, phone models) goes to
whatever service it runs on.

**Chosen while building, say if wrong:** no helper program, since macOS's `nc -U` carries the messages
(`claude mcp add --scope user mac-mobile-lab -- /usr/bin/nc -U <socket>`); the protocol by hand (about 80
lines) in `LabAgent`, not `swift-sdk`, so the app keeps no outside packages; an agent's screen actions use the
device's own window and open it if needed; an agent cannot confirm "more devices than are comfortable".

**Checked, with no phone connected and no rig:** the socket's permissions; nothing listening with the switch
off; Claude Code connects; devices are listed; a real iPhone is refused logs; unknown devices, tools and
arguments are refused.

**Not checked:** every action on a device, everything on the rig's devices, the Settings rows and menu banner on
screen, and another user being refused (needs a second account).

**A fresh review failed the first version** (same day), and it was fixed: a caller hanging up could end the
app; switching off let the running action finish; non-ASCII typing dropped a rig device's stream; a closed
window still answered "Done"; only five actions showed. Also: 32 connections instead of 4, one action at a
time on each device, a second copy of the app leaves the socket alone, and adb installs, launches and dark
mode have a time limit. A second review found two more, also fixed: a swipe cut off jumped to its end, and a
hung install held its phone until the app was restarted.
Switching off mid-action has no test (the app target has none), and was not tried on a device.

**Not possible yet:** dark mode and opening an app on the rig's devices (no wire message; the agent can use the
screen), an iPhone's logs and rotate, an element tree (screenshots only on a real iPhone).

**Next, in order:** logs and crash reports from phones; performance (slow frames, memory, traces); more for
emulators and simulators (element tree, wipe, permissions, location), which needs wire messages.

**Done when:**

1. Asked to open Settings on the iPhone and switch to dark mode, Claude Code does it and it is seen happening.
2. The same kind of request works on an Android phone.
3. On a rig: an agent starts an emulator, taps in it, reads its logs and shuts it down.
4. Switching off refuses anything more, and ends typing or a swipe part way.

## 2026-12-24 · A prompt for writing mml.toml

The user's call: AI help for a project, as a prompt to copy or a new session, on hand whenever it is needed. The
app runs no AI. **Ask AI** is in the window's toolbar, on a project's page and in the message for a folder with no
`mml.toml`: **Open in Claude Code** (a `claude-cli://open` link: the prompt is typed in, not sent) and **Copy
Prompt** for any other agent. It runs a project on this Mac's own phones (no rig needed; the
prompt names their models and versions only), writes or corrects `mml.toml`, and for a failed build carries the
end of its output, marked as data. The person checks the changes and commands before the next build.
Not taken for now: a form in the app that fills the file in from the Gradle project; it needs mock-ups.

## 2026-12-23 · A version on the app and the rig's server

The user's call: a version system. The number is written once, `CFBundleShortVersionString` in
`apps/mac/Info.plist` (0.1.0, chosen while building, say if wrong), and `build-app.sh` adds the build (git's
commit count) and the commit, with `+` for uncommitted work. Settings shows all three. The rig's `mmld`
reports the number with the last commit under its own folders, in `hello.version`, so a change to the app alone
doesn't restart a rig's server (in a shallow clone it does), and Settings says when the rig's server differs. No tags or releases.

**The main window opens square** (860x860; it was 1160x760), the user's call. It stays resizable down to
760x420, and macOS keeps the size last given to it.

## 2026-12-23 · Real iPhones, screen and input

The user's call: build it now, on its own branch (`ios-real-device`). No cable if it can be helped, no memory
taken on a Mac, Apple's own tools where they exist, and everything for mobile testing in one app, so someone
with spare phones needs no device cloud. Built with no rig connected and no iPhone.

**Tried the same day** on an iPhone 13 mini (iOS 27.2.1), paired in Device Hub, over Wi-Fi with no cable:
CoreDevice 651.13.5 took the stream request, the first picture came after 0.7 s, then 21 a second at
1080x2340 on a mostly still screen, and the input channel reported ready. No input was sent. The delay is not
measured. The user then used it in the app: the picture shows and taps work.

### Chosen while building, say if wrong

- **The iPhone connects to the Mac you work on**, as the Android phone does. No rig is needed.
- **Apple's tools first.** Pairing is Device Hub's (wireless with iOS 27); the list, install and launch are
  `devicectl`'s. Only the live screen, touch and keys use private calls.
- **CoreDevice from our own Swift, in a program of its own** (`mml-iphone`), against hand-written module
  interfaces. No root, no entitlement: a plain signed-ad-hoc binary linked and called it here. Private Apple APIs
  now live in two places, `SimBridge` and `mml-iphone`. It is separate from `mml-helper` so that the rig's copy
  never links CoreDevice.
- **The phone's H.264 is passed on as it is**, in the framing the app already reads: nothing is re-encoded or
  queued. H.264 only, since the phone's HEVC is reported to break up in motion.
- **A UDP socket on this Mac's end of the CoreDevice tunnel** takes the picture. It is bound only to a private
  address on the tunnel, and hears only the phone's. This is new: until now the app opened no port on the Mac
  you work on. The user's OK, 2026-12-23.
- **Only an `.app` already signed for the phone is installed** (and opened). The app signs nothing, takes no
  `.ipa`.
- The list shows the phone's model, not the name its owner gave it.

Not taken: our own tunnel to the phone (needs root); Apple's `CoreDeviceMediaStreamSupport` to draw the stream
(reported to refuse other programs); `devicectl` screenshots as the screen (about one a second); QuickTime's
capture (cable only); Device Hub as the screen (a second window, outside the app).

Read for this: [tddworks/baguette](https://github.com/tddworks/baguette) (Apache-2.0) and
[agrim0312/ios-remote-screen](https://github.com/agrim0312/ios-remote-screen) (MIT), credited in `NOTICE`.

**Checked without a phone:** every private symbol links against CoreDevice 651.13.5; the helper refuses a phone
CoreDevice does not list; the app, with no rig paired, lists a stand-in iPhone, shows a stand-in stream cut to
the screen's size and sends touch and Home.

**Not known:** whether typing, Home, Recent apps and installing work on a phone; what the stream does when the phone turns
or locks (8 s of silence now ends it and starts again); the delay.

**Not built:** landscape and rotate, an iPhone's logs, two fingers, iOS builds.

**Done when,** on an iPhone with iOS 27, paired in Device Hub, with no rig:

1. It is listed within seconds, over Wi-Fi with no cable.
2. Its window shows its screen, live.
3. A click taps, a drag swipes, typing types, Home and Recent apps work.
4. Screenshot saves the screen at its own size.
5. A dropped `.app` signed for it installs and opens.
6. No identifier, address or owner's name of the phone is on a screen or in a log of ours.

## 2026-12-23 · What was missing from setup and the rig's panel

The user's call: build what needs a rig first, the rest later. Built, tested in code and installed on both
Macs (2026-12-23); **none of it is tried by hand on the rig yet**.

### Decided

- **Pause the rig** means: emulators and simulators shut down, builds are cancelled, and `mmld` refuses
  boot, build and install until **Resume**. The Macs stay paired and connected. A phone on USB is not
  touched, but is not shown either. It stays paused over a restart; a Reset ends it. Chosen while
  building, say if wrong. It is a file the rig's app writes as `_mml`: no route on `mmld` sets or
  clears it.
- **Warn before pairing a second Mac** while a build runs, in place in the panel, since a dialog closes
  the menu bar's panel. This settles the question left open by the setup review.
- **The rig's app reads who is connected from `mmld`** (`state.json`), by name. It replaces counting
  connections with `netstat`, which could not say which Mac.
- **Tests were cut down** (the user's call): happy paths a schema already proves, repeats and split cases,
  and the browser viewer's last helper. Every refusal test stays.

**Done when:**

1. With a rig paired and nothing booted yet from this Mac, the panel offers the first Android device and
   **Add a project…**.
2. The Mac posts a notification when the rig's setup finishes.
3. **Pause** on the rig shuts its devices down and cancels builds; the Mac says paused and cannot boot,
   build or install; **Resume** undoes it; both are in the audit log.
4. With two Macs paired, the rig names the one connected.
5. **Pair…** on the rig asks first while a build runs.
6. The app says to update when the rig speaks another protocol version.

Not built: a name per rig, and a second Mac's own address on Thunderbolt.

**"Not answering" while a simulator boots** (reported by the user, fixed, installed). Measured
on the rig booting an iPhone 17e, before the fix: `/v1/hello` 1 to 6 ms and no ping lost, but `/v1/devices` and `/v1/activity`
22 to 23 s, waiting on `simctl`, with the load at 93 on 10 cores. The app gave up after 4 s. Now `mmld` gives
the last simulator list after 1 s while `simctl` is busy, and the app takes 30 s over those two requests;
only `hello` decides that the rig is not answering. `mmld` itself also cut any request at 10 s (Bun's
default), so those reads are now given 40. After, over two boots: the two requests took at most 13 s and
then 6 s, `hello` at most 2.2 s, and the simulator was up in about 23 s. Measured with the app's requests
from a script, so the app's window during a boot is still to be seen.

## 2026-12-23 · Where it stands, and what is next

The app sets up both Macs from nothing and both run it (merged to `main`, 2026-12-23).
On the rig, launchd runs the app's copy of `mmld` as `_mml`. The app is the only client: `mml` and the
browser viewer are removed (A6).

**First, on the rig.** Built and tested in code, never run on real devices:

- [ ] **Kill all devices** in the rig's menu bar: the devices go, and the server is back in about 10 s.
- [ ] The idle timer: pick 15 min and leave a device window open. A warning near 13 min, shut down near 15,
      and the Mac says why.
- [ ] **Reset…** with a device running leaves nothing of `_mml`'s running.
- [ ] The rig server after a restart of the rig.
- [ ] An iOS simulator under launchd: it boots and stops (audit log); its picture is not confirmed.

**Then, in this order:**

1. [x] **A6: the older code is gone** (2026-12-23). `apps/cli`, `apps/viewer`, `packages/provision`,
       `packages/design-tokens`, `tests/e2e`, `scripts/rig-bootstrap.sh` and the `mml build` source sync, with
       their docs and skills. `mmld` and the packages it imports stay in TypeScript. **Keep `~/.mml`** on each
       Mac: it holds the keys the app pairs with. The `mml` command and the old server copy are off both Macs.
       Settled first, both the user's call:
   - the app sends a project's source to the rig. **Add a Project…** takes a folder, and Build sends its latest
     changes first: over pairing's SSH link into `_mml`'s folder, by git's ignore rules, never signing keys or
     `.env`. Not a new `mmld` route: an upload would widen what a paired connection can write. Tried once on the
     rig with a throwaway project, not yet from the app's own buttons.
   - pairing over the local network was `mml` only, and is **dropped**, not rebuilt. The app pairs over
     Thunderbolt. Supersedes the network half of **Two Macs on one rig** (2026-12-18). It leaves a second Mac
     with no address of its own: the app gives every Mac `10.0.0.2`, so two on the cable at once would clash
     (untried).
   - nothing replaces `mml` for agents and scripts, for now. Superseded for agents on 2026-12-24 (MCP).
2. [ ] A1's latency readings (criterion 6 below). Never measured. The Chrome side of the comparison now needs a
       checkout of `55208f7`, the last commit with the viewer, on both Macs.
3. [ ] A2: a look with Reduce Transparency and Increase Contrast.
4. [ ] A3: done when `samples/nitro-sample` builds and opens on a device from the app alone.
5. [ ] Missing from setup and the rig's panel. The notification, pause, which Mac is linked, the first
       device card, the pairing warning and the `hello.protocol` check are built (above); to try on the rig.
       Left:
   - before several rigs: a Mac has one name for all of them
   - a second Mac on the cable needs its own address
6. [ ] The app's new name (done 2026-12-24: MobileRig), and names from each Mac's system settings (both under **Open** and **After the
       native app**). The name goes first, before another rig is set up.
7. [ ] Real devices: an Android phone by QR code, then real iPhones (top of this file). Both built; the iPhone's
       screen and taps work on one.

**Done the same day** (the user's call): `mmld --lan`, `packages/link` and Bonjour are removed, so `mmld` takes
only Thunderbolt and loopback addresses. So is the TypeScript pairing (`packages/security`,
`packages/protocol`, the CLI's identity script): pairing lives in Swift alone, and its tests no longer check it
against a fixed value and no longer against a second implementation. A rig that still serves a network from an
older build is warned about in setup.

Supersedes what earlier entries say about `--lan` as an opt-in link. The rule that a Mac on the network only
watches a shared device can no longer trigger. Its code is still there, and whether it goes is not decided.

The TypeScript then moved into `server/` (`apps/daemon` to `server/daemon`, `packages/` to `server/packages/`), so
the root reads as the Swift project it mostly is. Entries below use the old paths.

**Emulator screens are encoded by `mml-helper`** (the user's call), no longer piped through `ffmpeg`. A first
piece of Swift in the server's video path; porting the rest of `mmld` is not decided. Done means: each picture
comes out before the next goes in, also after a turn; the protocol and the app are unchanged; a rig without Xcode
still shows Android devices. Measured on the Mac, synthetic 720×1600 pictures, the encoding step only:

| From a picture going in to its video coming out | `ffmpeg` | `mml-helper` |
| --- | --- | --- |
| One change on a still screen (median of 20) | 307 ms | 15 ms |
| Continuous movement (median of 120) | 89 ms | 10 ms |

Not measured: glass to glass, the rig, a real emulator. Apple's low-latency encoder mode was tried and left out:
the encoder's usual settings already hold nothing back, and that mode drops the periodic key frames. The stream
does not declare its colour matrix: declaring it adds the header that `mmld`'s no-reordering rewrite leaves alone,
so the two would have to change together. `ffmpeg` is
still installed, for the test pattern only.

**Small, any time:** take `ffmpeg` out of setup and the test pattern; look at emulator colours on a screen
(they were slightly off through `ffmpeg`, and the BT.709 used now reads back exact); no test that the idle
timer ends build daemons; the rig's time picker is blank for a value its list lacks; iPhone Duo folding (parked).

## 2026-12-23 · Real devices now, Android first

### Decided

- **Real devices are built now**, ahead of what is left of the native app (the user's call). Supersedes "after the
  native app" below and "simulators only until it is complete".
- **An Android phone first, then real iPhones** (the user's call).
- **The phone connects straight to the Mac you work on**, not through the rig (the user's call, as first proposed).
- **`adb` may listen for mDNS on that Mac** (the user's call), the one exception to "never on a network
  interface": QR pairing finds the phone that way, and no command is taken there. Not taken: discovery in the
  app with `adb`'s own turned off, which is more work and does nothing when another tool started `adb`.

### Steps

1. [x] Pairing, no screens (`LabPhone`): the QR text, finding the phone that scanned, `adb pair` and `connect`.
       The password goes on stdin, only an IPv4 address reaches `adb`, and a phone is called `wifi-<hash>`.
       Tested against a stand-in `adb`. **Not tried with a phone.**
2. [x] Mirroring and input: a scrcpy client in Swift (`PhoneEngine`) that feeds the device window, with keys,
       rotate, screenshot, logs and `.apk` installs. Picture, touch, keys, logs, rotate and cleanup are tested
       against a stand-in `adb` and scrcpy-server; a successful `.apk` install is not.
3. [x] The screens: a pairing window with the QR code, and "Phones on Wi-Fi" in the panel and All devices.
       **Built without mockups** (the user's call, "build everything first"), so their look is open to change.
4. [ ] On a real phone: working on a Galaxy S22 with Android 16 (the user, 2026-12-23). That phone paired
       but did not announce its connection until Wireless debugging was switched off and on. Still to check:
       the delay over Wi-Fi, Wi-Fi dropping, the screen sleeping off the charger, and each control one by one.

Then asked for (the user, 2026-12-23): a build from the Build section, and a dropped file, on every kind of
Android device. Built: `GET /v1/builds/:id/artifact` brings a passed build's APK to the Mac for a phone on its
Wi-Fi; Install is in the project page and the panel's Builds tab; a device's row takes a dropped file as its
window does. A phone's row has Disconnect (the app drops `adb`'s connection and leaves the phone alone; it
stays paired, since only the phone can forget a Mac) and then Connect. "Pair a phone" became a full button,
also in the All devices toolbar, after the user found the grey text too small. **Not tried on a real device.**

**The Mac you work on also works by itself** (the user, 2026-12-23): "Use this Mac with your phone" on the
first page skips the rig; the panel and All devices then show only Wi-Fi phones, and a spare Mac can be set up
later. Emulators, simulators and builds still need the rig.

**Clearing history** (the user, 2026-12-23): a project's page deletes its finished builds from the rig
(`POST /v1/builds/clear`, audited). The activity page's Clear only hides entries on that Mac: the audit log is
the record of who did what, so no paired Mac can cut it.

**Names and Settings** (the user, 2026-12-23): the app shows each Mac by its name in System Settings, or one
typed in Settings. Callsigns stay the identity in certificates, the audit log and logs. Settings also clears the
build history and the activity list.
Layout A of three (one page, the Macs drawn with their names under them), on both Macs. Turned down: toolbar
tabs (names a click away) and C's look (sizes per project). On the Mac you work on it is a page in the All
devices window, not a window of its own (the user, 2026-12-23); the spare Mac has no such window.

Each Mac sends the rig its System Settings name, so the rig's screen shows it too. The rig keeps those in
`names.json` (its build user only, removed by Reset). This supersedes "the rig's files keep the callsign" from
the roadmap idea; logs and the audit log still do.

**Chosen while building, say if wrong:** the `adb` already on the Mac is used and none is shipped; it works
with no rig paired; `scrcpy-server` is fetched once into Application Support and checked against the rig's
pinned SHA-256; the list shows every Wi-Fi phone `adb` has, also one paired by another tool; phones have
their own page and are not in the Android and Running counts.

**Acceptance:** a code in the app pairs a phone on the same Wi-Fi; it is listed and opens in a device window;
picture, touch, keys, the three buttons, rotate, screenshot and dropping an `.apk` work; its address and serial
reach no screen or log of ours; it works with no rig paired.

## 2026-12-23 · A native Mac app replaces the CLI and the browser viewer

### Decided

- **One SwiftUI app for both Macs** (the user's call). On first launch it asks for a role: use this
  Mac as a rig, or connect to a rig. The `mml` CLI and the React viewer go once the app does what
  they do; until then they keep working. The user has since confirmed that both go completely (A6), so the
  app shares no code with them: pairing, the rig's setup and its root script are written again in the app.
- **No webview** (the user's call). The stream is decoded with VideoToolbox and drawn natively.
- **The Mac app is all Swift, and talks to `mmld` directly** (the user's call, later the same day).
  Supersedes "the TypeScript core stays", which bundled the proxy as a background process. The proxy
  exists because a browser can't be trusted with the rig's keys. An app can, so it needs no second
  process, no Bun, no port on 127.0.0.1 and no extra hop in the stream.
  - The app holds this Mac's key, in its own memory: mutual TLS 1.3, and only the exact certificate
    pinned at pairing. The wire contract does not change.
  - Pairing (A4) is written again in Swift, with the same messages, limits and refusal tests.
  - `mmld` on the rig stays TypeScript. A Swift port is possible later, behind the same contract.
- **No Apple developer account for now.** Local builds are signed ad hoc, which was tried on the Mac
  with a small SwiftUI app and works. Sharing a download would need Developer ID and notarization.
- **Menu bar first** (the user's pick): a list in the menu bar, and each device in its own window. Not
  picked: one window with everything, and a main window with pop-outs (which was the
  recommendation). The user gave no reason against either, and their boards are off the canvas.
  Builds and rig status get their own tabs in the panel (board 36).
- **The look is macOS 27 system glass** (the user's pick), following Apple's guidelines instead of
  Ghost. Not picked: B2, soft graphite with a type-to-act panel, and B3, an instrument look with a
  rig window. The user gave no reason against either, and their boards are off the canvas. Ghost and
  `packages/design-tokens` still apply to the viewer and the CLI until they go.
- **Rules taken from Apple's guidelines** for the app:
  - Glass is for controls and navigation, never for content. The device's buttons are in the window's
    toolbar, not floating over the stream.
  - Standard windows, toolbars and buttons, not copies of them, and at most one or two prominent
    buttons in a view. Inner corners are concentric with the window's.
  - Text is 13 pt by default and never under 10 pt.
  - It must stay readable with Reduce Transparency, Increase Contrast and the macOS 27 glass slider
    (board 38).
  - macOS can hide menu bar icons, so everything is also reachable from a normal window (board 37),
    and the person chooses whether the icon shows.
  - One departure: Apple prefers a menu to a popover in the menu bar. Tabs, progress and buttons
    don't fit a menu, which is the exception Apple allows.
- **A device's window is only the device** (the user's call): a drawn body with its bezel, buttons and
  camera, and no window around it. The system's own title bar and toolbar show above it while the
  pointer is at the top of it, as in Apple's iPhone Mirroring, and the same actions are in a Device
  menu. When the device rotates the body turns for 0.25 s, or not at all with Reduce Motion.
  Supersedes the screen on plain black in a standard window.
- **The body is the real device's** (the user's call, later the same day; supersedes bodies drawn by
  family). Apple's bezels come from Xcode and Google's frames from the Android SDK's `skins`, both read
  from this Mac when the app runs. They are never copied into the app or the repo, because they are not
  ours to ship. The drawn family bodies stay for a Mac without those tools, and for the open iPhone
  Duo, which Apple has not drawn yet. iOS draws the Dynamic Island itself.
- **The setup flow is boards 39 to 45** (the user asked for it to be built, 2026-12-23): everything that
  needs a person comes first, then pairing, then the install runs unattended with its progress on both Macs.
  The pairing rules do not change. Its blue buttons became grey ones, by the rule above.
- **On the rig the app opens one port, for pairing**, for 2 minutes, on the Thunderbolt address, as
  `mml pair --on-rig` does. On the Mac the person works on it still opens none.
- **launchd runs `mmld` on a rig that the app set up**, as `_mml`, from one bundled file. Emulators must outlive a
  restart of the server, so the service sets `AbandonProcessGroup`.
- Rejected: rewriting `mmld` in Swift now (about 5,000 lines that work, plus their tests), Tauri (adds
  Rust for little), Electrobun (young), Electron (heavy, weak Mac feel).

### Open

- The app icon, replaced 2026-12-24 (see the top of this file). Earlier pick, canvas board 46: a phone filling a cut in the corner of the Mac's
  screen, white on graphite. Source in `design/app-icon/`: `AppIcon.icon` (Icon Composer) and
  `MenuBarIcon.svg`, a one-colour template for the menu bar. `make app` puts both in the app. Turned down:
  the coloured rounds and the outline marks (not liked), and five other cut-outs (the user picked
  this one).
- Stream latency in Swift against Chrome, measured before the app is built on it.
- **A more meaningful name**: settled 2026-12-24 as MobileRig (top of this file).

### Build plan (branch `native-mac-app`, proposed)

Each stage builds on its own and leaves `mml` and the browser viewer working. A1 decides whether the
rest goes ahead.

**A1 · One device, live, in a Swift window.** The app connects to the rig, opens one window and plays
the stream. No menu bar, no glass, no onboarding: this stage is about the picture and its delay.

- `apps/mac/`: a Swift package, macOS 26 or later (where the glass APIs start). `make app` builds the
  `.app` and signs it ad hoc.
- The link: the identity and pinned certificate that `mml pair` left in `~/.mml`, over mutual TLS 1.3.
- Video: `/v1/stream`, then VideoToolbox, then a display layer, off the main thread. Same rules as
  `apps/viewer/src/stream/worker.ts`: start at a key frame, drop when behind, never queue, reconnect
  when no picture comes.
- Input: click, drag and typing, with Back and Home in the window's toolbar.

Done when:

1. `make app` builds from a clean checkout with no Apple account, and the app opens on the Mac.
2. It shows a running emulator from the rig, and a rotation keeps the picture right.
3. A click lands within 2 px of where it was aimed, and Back and Home work.
4. Quitting or killing the app closes the stream on the rig and leaves no process behind.
5. A rig with another certificate, a Mac that is not paired and TLS below 1.3 are refused (test).
6. Glass-to-glass latency is measured by hand in the app and in Chrome: same device, same cable, ten
   readings each, both medians written here. **Go on if the app is no slower than Chrome.** If it is
   slower, find out why before A2.

**A2 · The menu bar app** (boards 35 to 38). The panel with Devices, Builds and Rig tabs, one window
per running device, the All devices window, install by dropping an APK on a window, screenshots, logs,
and the chosen icon. *Done when* everything the viewer's Devices page does can be done here, and it
reads well with Reduce Transparency and Increase Contrast on.

**A2 so far (2026-12-23):** the menu bar icon and panel with the devices, starting and stopping them
(with the rig's own question when memory is short), one window per device, the All devices window and
the app icon. Checked against `mmld`'s own server with made-up devices, and an iPhone 17 simulator from
the rig. Still to do: folding the iPhone Duo (parked),
and a look with Reduce Transparency and Increase Contrast.

**Folding (2026-12-23):** a foldable's window and the Device menu offer the postures the rig lists for it
(closed, half open, open). Closed and open are read from the picture's shape, so a fold made elsewhere
shows too. Half open has the same picture as open, so the app remembers it and shades the body along the
hinge. Checked on the rig's Pixel 9 Pro Fold, upright and on its side: the window follows in about 0.4 s.
The Device menu and the Fold menu carry the same icons as the bar (canvas board 47).

**Closer to the boards (2026-12-23):** the panel follows boards 35 and 36: the link and its round trip under
the rig's name, the three tabs, and "Boot" on an off device. The Rig tab shows how long the rig service
has run, not how long the Mac has been awake, colours the memory bar by macOS memory pressure (green
normal, yellow high, red critical, always with the word), and names the paired Macs without saying who is away: the
rig does not report either. The device window's buttons sit at the right in two groups, Back, Home and
Recents, then Rotate, Fold and Screenshot; what does not fit goes in the system's overflow menu. The app
says "Boot", never "Start". All devices is a scrolling stack, not a `List`: on first launch the list cut
every row to 24 points.

**Apple's system colours only (2026-12-23, the user's call, for the whole tool).** The system teal was close to
cyan and disliked, a full system green was too bright, and a softer green of our own was turned down for not
being Apple's. So green is good, yellow is high and red is bad. In the Mac app only the symbol carries the
colour and the word stays grey; the memory bar uses the dimmer levels of the same colour in dark mode. Android
devices are green too, so good news always has a checkmark; the box beside a build is grey, so a failed build
shows no green. The browser viewer and the terminal use the dark-mode values of the same colours. This
replaces the "platform pair" hues below; Ghost's greys, type and spacing stay in the viewer.
Every bar (memory, room, booting, building) is the same 6-point pill without an outline; the system's linear
progress bar did not match the others.

**Installing (2026-12-23):** drop an app file on a device's window, or choose Install App… in the Device menu. An
`.apk` goes as it is; a simulator `.app` is a folder, so the app zips it first, which the browser viewer could
not do. The wrong kind of file, a real-iPhone build or one over 512 MB is refused before anything is sent.
A Mac that only watches may install too, as the protocol says. The app is not opened afterwards.

**Logs (2026-12-23):** each device has a log window of its own (Device menu, ⌘L), a standard Mac window with a
table, a level, a search and the whole message of the selected line. The device's window stays only the device,
so a drawer on its side was not considered further; one window for all devices would need a stream for
devices nobody watches. Lines come with the device window's stream, so they stop when it closes, and the log
window then says so. The last 5000 are kept in memory and never written to disk. Checked with 400 lines a
second beside a 60 fps picture: the picture kept 60 fps.

**All devices window (2026-12-23):** rebuilt to match board 37, which the first version did not. The list at
the side has Devices, Projects and Rig (Status, Activity log, Macs). What runs is shown with a small picture of
its screen, what is off with its system and the memory it is expected to take. A picture needs the device's
window open on this Mac, since nothing else sends one; without it there is an icon. It is made off the stream's
queue, every 3 s, and only while the All devices window is open. A project's page has its builds, the output of
the chosen one, and Install for a passed build, so most of A3's builds are here already. Two differences from
the board: Running has a green power symbol, not a teal play icon, and the search field is the system's width.
The rig sends its last 20 audit entries, so the activity log shows no more than those.
Colours are checked by pixel (2026-12-23, the user saw they were off): a sidebar brightens coloured symbols, so
green came out as `#00f96d` instead of `#30d158`. Symbols now opt out of that (`exactColour`), and bars use system
blue like the icons, not the accent blue.
**No blue buttons (2026-12-23, the user's call: they looked bad).** Every action, Boot and Build included, is the
system's grey capsule. Turned down: blue words for "Boot" and "All" in the panel (as on board 35), which looked like
web links beside the capsules, and a filled blue Build. Blue stays on icons, bars and the selected row.
**Row buttons are symbols on grey rounded squares (2026-12-23, the user picked board B1 "for now").** Boot, Stop,
Show and Hide, in All devices and in the panel; Stop no longer waits for the pointer. The capsules had still come out
blue on the real window, since each window set `.tint(.blue)`; no window does now. Not picked: word capsules (A), a
button only on hover (C), clear glass (D), and B's circle, short capsule, joined pair and thin ring.
The side list's icons are plain outlines, smaller than the system's own (too big, the user said), all in one
width, and white on the selected row of the active window, where a blue icon would vanish.

**Stopping (2026-12-23):** a device's window closes as soon as the rig accepts the stop, or when it sees the
device being stopped from another Mac. An emulator that has not shut down after 30 s is killed, so it cannot
keep its memory, and a simulator can be stopped while it is still booting. If a device dies by itself the
window stays and says so.

**iPhone Duo folding: parked (2026-12-23).** `simctl` has no command for it. Xcode's device window sends an
HID event (page 0xff61, usage 0x5b) holding a slider named `hinge-slider-control`, 0 to 180. We can send the
same event to the simulator's `com.apple.coredevice.feature.remote.hid.vendordefined` service as
`{messageType: "IndigoVendorDefinedEvent", payload: {usagePage, usage, version, data}}`. The service takes
it, but the phone stays closed, and nothing found in iOS 27.1 names that slider: it may be meant for Apple's
virtual machines. Next: how iOS itself gets the angle (`kIOHIDEventTypeHingeAngle`). The helper also has to
follow the inner screen; it shows only the first one.

**A3 · Builds and rig status.** Queue, live log, rebuild and install; memory, activity and linked Macs.
*Done when* `samples/nitro-sample` builds and opens on a device without a terminal or a browser.

**A4 · First run on the Mac you work on** (boards 39 to 45). Role, finding the rig, the six digits,
confirming. The Mac's half of pairing is written in Swift; its messages and limits do not change. *Done
when* a new Mac pairs from the app, and a wrong code, a timeout and three failed tries end as they do
today (the refusal tests exist in Swift too).

**A5 · First run on the rig.** The three things that need a person, then `mml rig setup`'s steps
unattended with progress on both Macs, and `mmld` started by launchd as `_mml`. *Done when* a rig goes
from the app to a booted emulator with one password prompt, and `mmld` is back after a restart.

**A4 and A5 so far (2026-12-23):** written, and checked on one Mac only. The Swift and TypeScript sides of pairing
pair with each other, the refusals have Swift tests, and the bundled `mmld` answers a paired Mac on loopback.

- The root script and a rig set up from start to finish have since run (below). What is still not run or not
  built is listed at the top of this file.
- Found on the way: `mmld` needs `ffmpeg`, which `mml rig setup` never installs. The app installs it.
- The design review's findings are handled. The code and security review failed it at `1b9e2f5` (M1 to M8).
  **M1 to M8 are fixed** (2026-12-23), each refusal with a Swift test except M3's page, which was not rendered:
  a failed or cut-short tools download is offered again and never runs twice; an SSH key locked with a
  passphrase is passed over; a full rig ends setup with Back, and a taken name is swapped for a free one;
  reconnect exhaustion is audited; SSH errors lose `user@`; stopping while a Mac is being let in says paired;
  any pinned rig is found; and the server lives in `/Library/Application Support/mac-mobile-lab/server`, where
  only root can create it.
  **S1 to S5 are fixed too** (2026-12-23): a first run quit halfway is gone back to, with "Start over" as the
  way out; a rig that was set up opens on its own page and says when the cable is out; the rig's password row
  says when setup will end a server's network listening (the app's server is Thunderbolt only); FileVault and
  Xcode's state are said; and one press opens pairing once, while a refused code sent again costs no try.
  Still open:
  - To decide: pairing a second Mac restarts `mmld`, which stops a running build. Warn first?
  - Before several rigs (M4): a Mac has one name for all its rigs, so changing a taken one affects the others.

**First run on the real rig (2026-12-23):** the user set it up from the app. All six steps finished, launchd runs
`mmld` as `_mml`, the Mac paired under its old name and an Android emulator booted. Not checked yet: the server
after a restart of the rig, and an iOS simulator under launchd.

**Idle devices are shut down, and Reset frees the rig (2026-12-23, both asked for by the user).** The user reset
and paired again, and the emulator and the simulator booted before it were still holding the rig's memory: both
outlive `mmld`, and Reset only restarted it. With no Mac left paired, Reset now ends everything running as
`_mml`; a Mac removing itself while another stays paired leaves that one's devices alone. `mmld` also shuts down
an emulator or simulator nothing was done on for 30 minutes (`--idle-minutes`, or the picker in the rig's
window: 15 min to 4 h, or never) and then ends the Gradle daemons. Opening a device, touch, keys, device actions
and installs count, and so does a window reconnecting after a lost link; watching the screen does not, so
whoever watches is told 2 minutes before. A build or an install holds the
timer. A phone on USB is never shut down. The timer is in `mmld`, so it works with the other Mac asleep.
The rig's menu bar panel also has **Kill all devices** (asked for the same day): one click, no confirmation,
force quits all of `_mml`'s processes, running builds included, and launchd starts `mmld` again.

**Reset and the rig's numbers (2026-12-23, asked for by the user after that run):**

- **Reset… on both Macs** goes back to "Which Mac is this?". On the Mac it first takes itself off the rig (its
  certificate and SSH key, audited); on the rig it removes every paired Mac. The tools, devices, build user and
  accepted terms stay, so setting up again needs no password. Uninstalling is a different thing, not built.
  A key added to the rig by hand is not touched, and the Mac says when it can still log in. Open at login is
  switched off. The reviewer's first pass failed it for reporting success with a Mac still let in; fixed.
- **The rig's window and menu bar panel** show memory with macOS's pressure, processor load, what is running and
  whether the Mac is linked (board 44). The rig holds no key to ask its own server, so the app reads `vm_stat`,
  `ps` and `netstat` itself, splitting memory as `packages/devices/src/host.ts` does. "Pause the rig" is not built.
- All devices no longer shows a blank page when the rig is silent, and no old window opens over a first run.

**A6 · Remove the CLI and the viewer.** Done 2026-12-23: see the top of this file.

To check in A1, since each could change the plan:

- macOS asks permission before an app reaches the local network. An ad hoc signature changes with every
  build, so it may ask again each time.
- The rig's macOS version, for A5: 27.2.1.

**A1 so far (2026-12-23), checked on one Mac against `mmld`'s own server with a made-up device:**

- Criteria 1, 4 and 5 hold. 2 and 3 hold for the made-up device: 60 fps, a rotation both ways, and
  clicks that arrive on the pixel aimed at.
- **On the rig, with the Pixel 8 emulator:** it streams to the app over Thunderbolt. The user tried it
  and found most of it working and fast. **6, the latency, is not measured**: going on to A2 rests on
  the user's eye, and the readings against Chrome are still to do.
- **The screen must stay off the window's edge.** A window's outer few points are its resize grip, so
  with the picture edge to edge a swipe from the device's edge never arrived. The body around it
  now gives that room.
- **A device slow to open could leave the window black for good.** The app asked again while `mmld` was
  still opening it, and the second request closed the device the first had opened. Fixed on both
  sides, with a test in `mmld`; the browser viewer is helped by the same fix.
- **About 1 in 256 identity keys could not be read.** The openssl in macOS drops a key's leading zero
  byte and CryptoKit refuses the rest. The app now puts it back, with a test.
- **Colours are slightly off, and the cause is on the rig:** ffmpeg encodes BT.601 and does not say so in
  the stream, and macOS assumes BT.709. The fix belongs in the encoder. Whether Chrome shows the same
  shift is not checked.

### After the native app

Asked for by the user (2026-12-23), to build once A1 to A6 are done.

- **Add an Android phone over the network with a QR code** (the user's idea, 2026-12-23; design not agreed).
  The user wants the phone to connect straight to the Mac they work on, not through the rig, with the app's
  existing device list and windows. The app shows the code, and the phone scans it in Developer options ›
  Wireless debugging (Android 11 or later). Recommended: a small `adb` and scrcpy client in Swift beside the
  rig's stream, not a second `mmld` on the Mac, which would bring back Bun and a second process. To settle:
  where `adb` comes from; `adb` listens on loopback only, and `CLAUDE.md`'s "no listening port" line for the
  Mac app says so; a wireless phone's `adb` name holds its serial, so logs must mask it; the mirroring delay
  over Wi-Fi, measured; whether it works with no rig paired. Android only; iPhones are the next item.
- **Real iPhones, screen and input** (the user's call, 2026-12-23; supersedes "simulators only"). Possible since
  iOS 27, as checked that day. Community projects get HEVC screen video and touch from a plugged-in iPhone through
  CoreDevice (`screencaptureservice` or `displayservice`, and `hid.universalhidservice`), with Developer Mode and
  the Xcode 27 disk image, and nothing installed or signed on the phone. iOS 26 and earlier refuse. These are
  private APIs; buttons and typing are less proven than touch. `devicectl` in Xcode 27.1 installs, launches,
  screenshots and records, but has no live stream or input. Not known: whether our own Swift can use Apple's
  tunnel without root, which the libraries' own tunnel needs. Start with a spike on that, with one
  iPhone on a cable: one frame and one tap, without root. The app connects to the phone from the Mac, as with
  the Android QR code. Sources: [go-ios #849](https://github.com/danielpaulus/go-ios/pull/849),
  [pymobiledevice3 recipes](https://github.com/doronz88/pymobiledevice3/blob/master/docs/guides/cli-recipes.md)
  (GPL-3.0: read it, don't ship it).

## 2026-12-20 · Back, Home and Recents on the emulator

- **The three buttons go through `adb shell input keyevent`.** The emulator's gRPC sends them as
  keyboard keys, and the rig's AVDs have `hw.keyboard=no`, so Android never received them.
- **The user checked the three buttons on the rig:** they work.
- Not checked: typing uses the same keyboard path, so it is likely dropped on these AVDs too.

## 2026-12-20 · Builds (M2): Android first

### Decided

- **The Builds tab and `mml build` cover Android only for now** (the user's call). iOS builds are
  done separately, later.

- **A build installs on a stopped emulator in one press:** the tab boots it (asking first past the
  comfortable number), then installs and opens the app. The user asked for it.

### Later: iOS builds

- `[ios]` recipes running `xcodebuild`, installed on a simulator as a zipped `.app`.
- To work out then: Xcode as `_mml` (its home, DerivedData, package managers), and anything that
  needs an Apple account or signing. Simulator builds need neither, and real iPhones stay out of
  scope.

### Agreed (the user's go-ahead on the proposal)

- **Debug builds only**, so M2 holds no signing keys. Settles the open question of 2026-12-16.
- **Source by rsync over SSH, written as `_mml`** (rsync was decided on 2026-12-16). Starting a
  build and reading its log go through `mmld` over mutual TLS. Only the project's name crosses
  that wire: the commands come from the synced `mml.toml`, never from a request. The catch: the
  copy itself is not checked or audited by `mmld`. This widens "SSH is for provisioning and
  deploys only" to source sync.
- **A project is connected by its `mml.toml`** and `mml build` run in its folder. The tab lists
  what the rig has received and can rebuild that copy; it can't read folders on a Mac.
- **Builds get their own Android SDK** in `_mml`'s home, where Gradle can fetch platforms and the
  NDK. The SDK the owner account runs stays read-only to builds, so a build can't change a
  program the owner runs.
- One build at a time, the rest queued.
- Not in this step: release signing and `.aab`, a QR code for a phone (it needs a download with
  no authentication) and the dev-server tunnel.

**Done when:**

1. `mml build` in `samples/nitro-sample` syncs, runs the recipe as `_mml`, streams the log and
   exits with the build's result.
2. The Builds tab shows queued, running, passed and failed builds with their logs, and can rebuild
   the last synced source.
3. A passed build installs on a running emulator from the tab, and the app opens.
4. An unpaired Mac, a wrong Origin, a project name with a path in it and an oversized message are
   refused, each shown by a test.
5. Builds are in the audit log, and logs carry no username or home path.

### Found by the first build and the reviews

- **The rig needs JDK 17 as well as 21:** the sample's Gradle plugin asks for a 17 toolchain, as
  many Android projects do. Setup installs it and tells Gradle where both are.
- **Gradle's daemon stays warm for 10 idle minutes,** not its default 3 hours: it holds GBs that
  the memory limit does not count.
- A source sync removes old files before it copies, so a case-only rename, or a file that became a
  folder, is not lost or stuck.

- **`debug.keystore` is the one ignored file that is sent:** projects usually ignore it, and a debug
  build signs with it. Its password is Android's public default.
- **Passed on the rig:** `mml build` of the sample (`app-debug.apk`, 96 MB; 7 s with everything
  cached). The first builds failed on JDK 17, then a stalled NDK download (the NDK and build tools
  were copied from a Mac over Thunderbolt), then the missing keystore.
- **The user checked install from the Builds tab on the rig:** it works.

### Not yet

- A first build on a fresh rig with no copied tools: the NDK download may stall again.
- A recipe runs as the same user as `mmld`, so it can read the rig's key and edit the audit log. A
  separate build user would close that.
- Any paired Mac can start a build: per-Mac scopes are not built.

## 2026-12-20 · Devices page: a bench for what is running

### Decided

- **Running devices are cards on top; every device is a compact row below**, grouped as Android,
  iPhone and iPad (the user's pick from canvas boards 20 to 22). A rig with 14 devices showed 14
  equal cards and 14 Boot buttons. The room meter moved to the header of the bench, and the
  install bar stays at the bottom of the window and takes a drop anywhere on the page.
- Rejected for now: one table with a side rail, and a device list with a detail pane (scales
  furthest, but booting takes an extra click).
- **Running devices are one row that scrolls sideways past four**, in the order they were booted,
  so a boot never moves the list or a button under the cursor. Supersedes the wrapping grid.
- **One install at a time:** the whole page takes a drop, so a drop during an upload is ignored.
- **The user checked the layout on the rig**, before the fixes from the design review.

### Not yet

- The review fixes were checked against a fake rig only.
- Installing a real build from the new bar has not been checked.

## 2026-12-20 · The rig moved to the new name, paired with a code

- **Done on hardware** (the user ran the pairing and sudo steps): `mml pair` on a rig that
  rejected the Mac's SSH key, the move from `_lsim` to `_mml` (adb key backed up, `.android`
  copied), `mml rig setup`, `mml rig deploy` and the dashboard connecting.
- **Not checked yet:** a device boot and stream, the USB phone, iOS simulators (to be created
  again), and a new rig from start to finish. The old `_lsim` files are still on the rig.
- **A setup skill for AI assistants** (`mac-mobile-lab-setup`, the user's ask). Pairing stays
  with the person: the assistant never runs it.
- **`mml rig deploy` serves the emulators by default** (the user's call): from the menu it streamed
  the test pattern, so a new rig showed no devices. `--source test-pattern` still gives that.
- **`pair --on-rig` has its own menu row**: the menu could only start the Mac's half.

## 2026-12-20 · Renamed from localSim to mac-mobile-lab

### Decided

- **The project is mac-mobile-lab** (the user's call). `localSim` undersold it: the devices are not
  on the local Mac, and it runs emulators, phones and builds as well as simulators. The name
  says what it is and sits beside mac-mlx-cluster. Supersedes the name in the 2026-12-16 entry.
- **Everything is renamed, not only the title**: `mml`, `mmld`, `mml-helper`, `@mml/*`, `MML_*`,
  `mml.toml`, `~/.mml`, the `_mml` user and `/var/mml`, `_mml._tcp`, `x-mml-from` and the pairing
  labels. Entries below keep the old names (`lsim` is now `mml`), as history.
- **The wire names changed inside protocol 1**, a one-time exception to additive-only while
  nothing is released. Both Macs update together.
- **No compatibility code for the old names.** One rig exists, so the move is a list of steps in
  the `rig-ops` skill. `LSIM_MAX_PRIMARIES` and `LSIM_PRIMARY_IP` are dropped with it.
- Rejected: sparerig, devicehost, farboot, tugalong and other coined names (hard to remember, or
  the user disliked them); mac-device-lab ("device" could be any hardware); sparemac and simcast
  (existing products do something close).

- **The icon is a phone in a viewfinder** (the user's pick from six on canvas board 19): the
  device's screen, live in your browser. One file, `apps/viewer/src/icon.svg`, used by the README
  and the dashboard. The rules are in the design-system skill.

### Not yet

- The move had not been run on the rig (it has since: see the entry above).
- Parts of the plan canvas still have the old name. The GitHub repo and the local folder are renamed.
- npm, domains and trademarks were not checked. "Mac" is Apple's trademark.

## 2026-12-19 · Pairing with a typed code

### Decided

- **`lsim pair` replaces carrying keys and scripts between the Macs.** `lsim pair --on-rig` opens
  it at the rig; `lsim pair` on the Mac shows 6 digits. Supersedes the copied SSH key and the
  hand-written `~/.ssh/config` entry. The messages are in `docs/PROTOCOL.md`.
- **The digits are typed on the rig, not compared** (the user's call). Amends "both Macs show 6
  digits" in the 2026-12-17 entry: the maths is the same, but a typed code can't be approved
  without looking at the other Mac.
- **The Mac confirms too.** With a machine in the middle the rig refuses, but the Mac could
  still be told "paired". So the Mac saves nothing until the user says the rig's screen agrees.
- **The rig commits to its nonce first, and reconnects count as tries.** Without the first, keys
  could be searched for a matching code; without the second, a machine in the middle could
  reconnect until the codes matched.
- **Pairing carries SSH keys; certificates still cross with `lsim pin`**, which pairing (or `rig
  setup`, on a rig with no `_lsim` yet) runs itself over that SSH link. A new rig has no
  `_lsim` to hold a TLS identity, and SSH is needed for setup anyway. Rejected: a second
  way to swap certificates inside pairing.
- **The pairing listener is the one endpoint without a pinned key**, so it is a separate process
  and port that exists only while open, and `lsimd`'s TLS is untouched.
- **Pairing's ssh settings live in lsim's own file**, included at the top of `~/.ssh/config`, so
  the proven host key wins over an older entry or a lax `Host *`. `HostName` stays in the user's
  entry, since it picks the link. Rejected: editing the user's entry.
- **Only a person in a terminal can pair**, and the rig side refuses to open over SSH.
- **Not built:** unpairing with one command, and scopes per Mac.
- **Not checked on hardware yet:** a new rig from start to finish, and `--lan`.

## 2026-12-19 · Thunderbolt 4 or newer only, and iOS checked by hand

- **localSim supports Thunderbolt 4 and newer only, for now** (the user's call). Ethernet is no
  longer offered as a fallback, which supersedes the recommendation in the entries below. Wi-Fi
  stays in the README only as an experiment. `--lan` is unchanged in the code, so either can
  come back without a rewrite; nothing checks the Thunderbolt version.
- **iOS simulators verified by the user** in the browser, so the README no longer calls them
  early. Still not measured: glass-to-glass latency.

## 2026-12-18 · Wi-Fi tried from a second Mac: too slow and laggy

- **The user connected a second Mac over Wi-Fi and found it too slow and laggy to work with.**
  The README now warns against it. **Wi-Fi mode is an experiment**, not a supported way to
  work (the user's call): it stays opt-in behind `--lan`. Thunderbolt is the way to work, Ethernet
  the fallback. The link's measured delay is in the LAN entry below.
- **Cause, in part:** the radio's delay spikes (AWDL, in that entry). Not measured: how much our
  stream adds. Video goes over TCP, so one lost packet holds up every frame behind it. WebRTC (M4) is the candidate fix.

## 2026-12-18 · iOS simulators on the rig

### Decided

- **Simulators only. Real iPhones and iPads are out of scope** (the user's call): no device
  signing, no `.ipa`, no USB iOS mirroring. This supersedes ".ipa" in the M3 roadmap line.
- **Simulators run as `_lsim`, in its own device set**, with no login session. The owner's
  simulators are separate and never listed.
- **The screen comes from CoreSimulator's framebuffer surface**, pushed on every change, so
  **Screen Recording is not needed** and that manual step is gone. Rejected: ScreenCaptureKit
  on Simulator.app (needs a login session and the permission) and `simctl io recordVideo`
  (no input, and it writes a movie container).
- **`lsim-helper` encodes the picture itself** (VideoToolbox, surface to H.264 with no trip
  through `lsimd`), and speaks scrcpy's framing so one tested parser reads phones and
  simulators. Android emulators stay on ffmpeg for now.
- **All private API is in one Objective-C target, `SimBridge`**, loaded at run time with each
  lookup checked: an Xcode that changed it gives an error message, not a crash. Read from and
  checked against Xcode 27.1.
- **A simulator counts as 10 GiB until it has run for a minute**, then as measured. Measured on
  the rig with iOS 27.0 on an iPhone 17e: 14 GB of system memory came back on shutdown after a
  first boot, and 8 to 12 GB is held once settled, over some 280 processes. 32 GB of memory holds two.
- **Logs show installed apps only**, plus Apple's own lines inside them when they are errors.
  iOS logs about 900 lines a second on its own. `print()` does not reach the system log.
- **Installs take a zipped `.app`**, unpacked and checked before `simctl` sees it. `file:` URLs
  are refused, since a simulator shares the rig's file system.
- **Xcode is optional.** Without it the rig lists no simulators and `lsim doctor` still says ready.

### Acceptance

1. The rig's simulators are listed beside the Android devices, tagged iOS.
2. Boot and Stop work from the viewer, under the same memory guard and audit log.
3. Live screen, touch, typing, Home, app switcher and rotate.
4. Open URL, launch, stop, uninstall, and the app's logs.
5. A zipped simulator `.app` installs; device builds and hostile archives are refused.
6. Everything runs as `_lsim`; a rig without Xcode behaves as before.
7. `lsim doctor` checks Xcode, and `lsim rig deploy` builds the helper.

Checked on the rig from a script and headless Chrome: boot 34 s the first time and 4 s after,
taps landing on the exact point in both orientations, and every action and refusal above.
**Still to do by hand:** using one in the browser, and glass-to-glass latency, which is not
measured. **Not built:** pinch, the iPhone Duo's fold, and recipes that run `xcodebuild` (M2's
builds).

## 2026-12-18 · Loading, progress and icon states in the viewer

- **Four patterns, one icon set** (plan canvas board 18): a skeleton for a page's first
  load, a bar with a number where bytes are known (upload), a moving stripe where length is
  unknown (install on the rig, boot), and a busy button that keeps its width. Status is an
  icon plus a word plus a colour; the text glyphs (✓ ✕ ○ …) are gone from the viewer.
- **No bar fills on a guess.** The boot bar that climbed to 90% is now the stripe; the
  words and the clock carry the information. The skeleton line "Asking <rig>" shows only
  after 400 ms. Reduced motion stops the pulse, stripe and spinner.
- **Devices page gained two read-only sections** under Install a build: room on the rig
  (running, comfortable, only-without-a-build, memory in use) and the last five audit
  entries, both from data the rig already sends and both linking to Rigs.
- **Not built:** boot phases as a checklist (the rig reports no real phase, only elapsed
  time, so the words stay time-based), a cancel button for uploads.

## 2026-12-18 · A real Android phone over USB, checked on hardware

- **Verified by the user on a real Android phone** plugged into the rig: it appears as a
  device and works like an emulator. This closes the hardware handoff from the USB phone
  entry below. Not measured: glass-to-glass latency on the phone.

## 2026-12-18 · Two Macs on one rig, one on Thunderbolt and one on the network

### Decided

- **One listener per address, not a wildcard.** With `--lan`, `lsimd` binds the bridge
  address and each network address the rig's certificate names (at most 4), as separate
  servers with the same TLS, routes and viewers. Rejected: `0.0.0.0`, which would also listen
  where the user never opted in.
- **One certificate per primary, named by callsign** (`peers/<name>.crt`, `lsim pin --as`,
  default `primary` so a single-Mac rig is unchanged). `lsim pin` refuses to overwrite a name
  another Mac holds, and checks that before changing anything on the rig.
- **The rig's certificate only gains addresses.** Pinning merges what it names already with
  what is wanted. Otherwise a Mac pinned without `--lan` would shrink the certificate and
  break the Mac pinned with it. When a pin does change it, `lsim pin` says to re-pin the others.
- **The audit log says which Mac acted** (`by`, additive), from an `x-lsim-from` header the
  proxy sends. It is a label from a peer that passed mutual TLS, not proof: every pinned
  peer already has the same scope. Rejected: reading the peer certificate in `lsimd`,
  which Bun's server does not expose.

- **Each Mac picks its own device.** A device has one session and one encoder however many
  viewers watch it, closed when the last leaves; a new viewer starts on the device shown
  last. The older HTTP `select` still shows a device on every viewer. Rejected: one stream
  per viewer of the same device, which would encode it twice for nothing.
- **The Mac on Thunderbolt drives a shared device; the others watch.** "For now", as the user
  put it: no Mac on Thunderbolt means everyone may drive. It covers touch, keys and device
  actions; boot, stop and install stay open to every pinned Mac. `lsimd` enforces it (the
  viewer only hides what would be refused). Rejected for now: a setting for who drives.
- **One rig and two Macs by default, one constant to change.** `DEFAULT_MAX_MACS = 2`,
  overridable with `--max-macs` on `lsim pin`, `lsim rig deploy` and `lsimd`, or
  `LSIM_MAX_MACS`. `lsim pin` refuses a third Mac before changing the rig; `lsimd`
  refuses to start with more certificates than that.
  Renamed from `--max-primaries` / `LSIM_MAX_PRIMARIES` / `DEFAULT_MAX_PRIMARIES`: "primary" named
  both Macs. The old flag and variable still work; `rig-bootstrap.sh` takes `mac` or `primary`.
- **`lsim scan` finds the rig over Bonjour** (`_lsim._tcp`, TXT `rig` and `v=1`), announced
  only with `--lan`. Everything it hears is untrusted: callsign, port and address are
  validated, `dns-sd` gets arguments and never a shell, and the output shows callsigns, not
  hostnames or addresses. It only finds where to look: the pinned keys decide who gets in.
  `--write` appends the `Host` entry to `~/.ssh/config`; it never edits an existing one.
  Rejected: scanning the subnet for open ports, which is noisier and finds nothing Bonjour
  would not.

### Not yet

- Measured behaviour with two real Macs: latency on the Wi-Fi Mac, and what two encoders
  cost the rig's CPU.
- A per-device setting for who drives, instead of the Thunderbolt rule.

## 2026-12-18 · Rig activity center and device capacity

Canvas (page, the sum, data sources, terminal view): https://claude.ai/artifact/MAGDXY6PqnCQJUcVS9ofso

### Decided

- **An Activity tab on the Rigs page**, shaped like macmon: CPU, GPU, RAM, power and
  heat tiles, then a capacity panel, then localSim's own workloads. Polled `GET /v1/activity`
  (1, 2 or 5 s), not a pushed WebSocket message: simpler, same proxy and checks, and lsimd
  samples only while a page polls. Rejected: a WebSocket `activity` message (subscription
  state to manage for no gain).
- **macmon is the hardware source**, installed by `lsim rig setup`, started by lsimd as a
  subprocess. No root, and the private IOReport API stays out of our TypeScript, the same
  rule as the Swift helper. Rejected: `powermetrics` (needs root), our own IOReport reader
  (private API to maintain; revisit if macmon breaks).
- **Only localSim's workloads are named.** Everything else is one "everything else" row, so
  no process names, users or paths leave the rig. Rejected: a full process list like macmon's.
- **Capacity is a sum of memory, not a count.** Budget = total − 4 GiB baseline. An emulator's
  footprint = its AVD RAM + 1.3 GiB (measured resident memory once it runs). Max =
  running + floor((budget − used) ÷ footprint). Comfortable is the same with an 8 GiB build
  reserve set aside. The kernel's memory pressure overrides: high caps comfortable at what
  runs now, critical caps max too. USB phones cost the rig almost nothing and never take a
  slot. The three constants are **assumed**, not measured yet.
- **Boot warns past comfortable and refuses at max**, in lsimd (not only the viewer), and the
  refusal is audited. Rejected: refuse already at comfortable (a build is not always
  running), and an override at max (a critical-pressure rig drops frames and can hang a
  stream, which defeats a spare Mac).

### Open

- Measure the baseline, overhead and build reserve on rig-alpha, then replace the assumptions.
- Confirmed on rig-alpha: macmon runs as `_lsim` and reports chip, GPU cores, load and
  temperatures. It reports no media-engine power on the rig's chip, so that tile reads "n/a".
- The terminal view (`lsim top`) from the canvas is designed, not built.

## 2026-12-18 · Real Android phones on the rig's USB, pulled forward from M4

### Decided

- **A USB phone is a device like an emulator**, behind the same `DeviceManager` port
  (`packages/devices/src/android/usb.ts`). No branch on what runs on it. Plugged into the
  **rig**, not the primary: the rig already has adb, `_lsim` and the TLS channel. Mirroring
  and touch must work with nothing visible on the phone itself, since its screen may be broken.
- **Video and touch from scrcpy-server v5.1**, pinned by version and SHA-256 in
  `packages/stream/src/scrcpy.ts`; `lsim rig setup` downloads it and refuses other bytes.
  It gives hardware H.264 straight from the phone, so there is no ffmpeg re-encode, and a
  control socket for touch and keys. Pushed to the phone over adb, reached through an
  `adb forward` on the rig's loopback; nothing listens on a network interface.
- **The phone's serial never leaves the rig.** The wire carries `usb-` plus 8 hex digits
  of its hash. Additive protocol fields: `kind` and `detail` on `Device`.
- **`_lsim`'s adb key is the phone's trust.** The rig's adb server runs as `_lsim` and
  has been authorized once. A broken screen can't accept a new "Allow USB debugging"
  prompt, so wiping `~_lsim/.android` locks the phone out.
- **Stays awake while plugged in** (scrcpy's `stay_awake`, restored on exit): a phone that
  sleeps and locks can't be woken by hand.
- Rejected: `adb screenrecord` + `input tap` as the source (3-minute cap, slower, laggier;
  kept in mind as a fallback). Rejected: plugging into the primary (a second adb server
  and key to trust, and it breaks the "builds and devices live on the rig" shape).

### Open

- Glass-to-glass latency on a real phone is not measured yet.
- Samsung may refuse hardware-encoder options at some sizes; `max_size` is the same box as
  the emulator's (1600).

## 2026-12-18 · M0 step 5: memory on the Rigs page

### Decided

- **Memory as Activity Monitor splits it**, for both Macs: App (anonymous − purgeable),
  Wired, Compressed, Cached (file-backed + purgeable), from `vm_stat`. Used = the first
  three; cached files are freed on demand. Rejected: total − free, which counted cache as
  used and showed the rig as nearly full when it wasn't.
- **Colour follows the kernel's memory pressure** (`kern.memorystatus_vm_pressure_level`),
  not a percentage threshold of ours: green normal (teal until 2026-12-23), yellow high, red critical, always with
  ✓ / ! / ✕ and a word. The bar's parts are shades of that one tone.
- **Per emulator: resident memory of its process** (pid from the discovery file) against
  the AVD's `hw.ramSize`. Rejected for now: `footprint`, slower and needs more parsing for
  a number within a few percent. (Superseded 2026-12-24: `ps` is some 2 GiB too high, so it is `footprint` now.)
- **This Mac's numbers come from the proxy** (`/local/host`, same session check), never
  from the rig. The rig fields are optional, so an older lsimd still shows its single
  meter.

### Superseded

The per-emulator table, the "room to boot another" message and the single-meter fallback
were removed on 2026-12-18. The Activity tab's capacity panel and workloads list carry
those numbers, and `lsimd`'s boot guard does the check. The fields stay on `/v1/rig`
(additive-only). The memory split and kernel-pressure colour above still stand.

## 2026-12-17 · M0 step 4: the rig without Thunderbolt (opt-in)

### Decided

- **The local network is an opt-in link, pulled forward from M4.** `--lan` on `lsim pin`
  and `lsim rig deploy`; lsimd itself refuses a non-bridge, non-loopback address without
  it (checked against its own interfaces, tested). Same mutual TLS, pinned keys, audit;
  adb and emulators stay on the rig's loopback. Thunderbolt stays the default.
- **The rig's cert names every address it is reached at.** `pin --lan` re-issues it from
  the same key with the bridge and network addresses; a fixed address (DHCP reservation)
  is recommended. Rejected: checking the pin instead of the name, since Bun's WebSocket
  client ignores `checkServerIdentity` (fetch honours it), and the stream is a WebSocket.
- **`HostName` in `~/.ssh/config` picks the link**, as a name or an IP; the primary's
  route to it says Thunderbolt, Wi-Fi or Ethernet, shown in `lsim open` and the page header
  with the live round trip. Network IPs stay out of lsimd's logs and errors.
- **Measured:** Thunderbolt 0.97/1.2/1.4 ms (min/avg/max); Wi-Fi to the same rig 5.6/52/93 ms,
  and in a 40-ping run every other ping took 60–300 ms (AWDL hopping the radio, both
  Macs on channel 44). Ethernet is the non-Thunderbolt recommendation.
- **Rejected for now: an AWDL (peer-to-peer Wi-Fi) relay.** With the rig staying on the
  network it shares the radio with infra Wi-Fi, so the spikes remain; 2–4 days plus a
  new radio-range listener for little gain. WebRTC (UDP, no head-of-line blocking) stays
  M4 for Wi-Fi.

## 2026-12-17 · M0 step 3: devices home, boot on demand, install from the browser

### Decided

- **The device list is the dashboard's default page; nothing boots on its own.** Every
  AVD starts `off` until the user presses Boot. lsimd lists `_lsim`'s AVDs, boots them
  headless on demand (console from 5554, gRPC from 8554, token required) and shows only
  the device a viewer selects. Reason: a spare Mac should not spend 4–6 GB per emulator
  nobody asked for. Replaces starting the emulator by hand before lsimd, and covers M0
  acceptance item 1 from the dashboard instead of a CLI command.
- **Switching devices restarts the stream, not the socket.** The rig sends a `device`
  message and the next frame is a key frame; the viewer never shows the old picture.
- **APK install from the browser, pulled forward from M2.** Upload streams through the
  proxy (64 KiB cap lifted on that one path only, 512 MiB there) to a private file on
  the rig, is checked for the zip signature, installed as `_lsim` and audited.
  Rejected for now: `.aab` (needs bundletool, lands with M2 builds).
- **Rigs page is read-only**: identity, health, peers by callsign and fingerprint, recent
  audit entries. Pairing stays M1.
- **Tests stay lean**: one test per behaviour or refusal (now in `CLAUDE.md` and the
  verify skill).
- **A silent stream recovers on its own.** An idle emulator sends no new frames, so a
  lost key frame froze the picture until a page reload. The worker now decodes frames
  strictly in order and, after 4 s without a picture (or 1.5 s of undecodable frames),
  reconnects so lsimd replays its latest key frame, up to 3 times; then it says so, with
  a Reload stream button. lsimd tells viewers when its video source stops.
- **Foldables are supported.** Frames now take up to 32 MiB over the emulator's gRPC
  (a near-square inner screen is ~7.4 MB raw, past the 4 MiB default, which had
  stopped the stream). Touches map onto the folded screen's region. Postures (`closed`,
  `half`, `open`) come from the AVD's hinge config and go through `setPosture`; the
  answer quotes Android's committed device state, since half and open look alike.
  Open question: an unfolded frame has about twice the pixels of a phone's, so its
  latency needs measuring.

## 2026-12-17 · M0 step 2: reaching the rig

### Decided

- **Static bridge addresses:** rig `10.0.0.1/24`, primary `10.0.0.2/24`, no router.
  Rejected: automatic `169.254.x.x` link-local, which can change across reboots and
  left the two Macs on different subnets when only one side was set by hand.
- **Rig setup in two parts, pulled forward from M1.** `scripts/rig-bootstrap.sh` runs
  once by hand at each Mac (bridge address; on the rig, the primary's SSH key and a
  Remote Login check), because nothing can reach the rig over SSH before it.
  Everything else becomes idempotent steps in `packages/provision` behind
  `lsim rig setup`, written as each step is first done on the rig in M0.

## 2026-12-17 · M0 step 1: mutual TLS confirmed

### Decided

- **Bun's TLS server enforces client certificates**, so the Noise fallback is dropped.
  `mtlsServerOptions` in `packages/security` sets `requestCert`, `rejectUnauthorized`
  and `ca` = the pinned peers' certificates only (this replaces the public root store).
  The tests in `packages/security/tests/mtls.test.ts` prove the refusals: an unpaired
  peer, no certificate, TLS 1.2 and plain HTTP. Each one was checked to fail when its
  control is removed.
- **TLS 1.3 only** through the typed `secureOptions` (`SSL_OP_NO_TLSv1*`). Bun accepts
  TLS 1.2 by default. Its untyped `minVersion` works only as the number `0x0304`; the
  Node-style string `"TLSv1.3"` throws.
- Traps found: in TLS 1.3 the server checks the client certificate after the handshake,
  so a refused client sees the connection close, not a handshake error. Bun also asks
  for a certificate whenever `ca` and `rejectUnauthorized` are set, even with
  `requestCert` off, contrary to its type docs. An empty pinned list throws rather than
  risk falling back to the public roots.

## 2026-12-17 · Stack and pairing

### Decided

- **Pairing by numeric comparison**, replacing SPAKE2. The user opens pairing at the rig.
  The two Macs exchange public keys over TLS, and each shows 6 digits derived from both
  keys and fresh nonces. The user confirms the match on the rig. An attacker in the
  middle holds different keys, so the digits differ. The method is Bluetooth's numeric
  comparison. Rejected: SPAKE2, which has no well-tested JavaScript library, so we would
  be writing our own crypto.
- **Stack approved:**

  | Layer | Choice |
  |---|---|
  | Runtime / language | Bun 1.4, TypeScript 7 (strict) |
  | Daemon | `Bun.serve` with its built-in router, TLS and WebSocket; no web framework |
  | API | JSON over HTTPS for commands; a WebSocket for the stream (binary) and events (JSON) |
  | Message checking | Zod 4; `docs/PROTOCOL.md` generated from its JSON Schema |
  | CLI | Ink + `util.parseArgs`, compiled with `bun build --compile` |
  | Viewer | React 19 on Bun's bundler, Zustand, no router, CSS Modules + `tokens.css`, inline SVG icons |
  | Video | Swift helper: emulator gRPC frames → VideoToolbox → Unix socket → `lsimd` → WebSocket → WebCodecs in a worker. M0 may use ffmpeg `h264_videotoolbox` for the first pixels. A USB phone skips this: scrcpy-server's own hardware H.264 passes straight through |
  | Keychain, Bonjour | Swift helper (Security and Network frameworks) |
  | Crypto | Bun WebCrypto / `node:crypto` only |
  | Sync | Homebrew GNU rsync (macOS ships openrsync) |
  | Quality | Biome (lint + format, not markdown), `bun test`; browser end-to-end tests in M1 |
  | Later | GitHub Actions on macOS runners; codesigned, notarised arm64 releases; Homebrew tap |

## 2026-12-16 · Planning

### Decided

- **Name:** localSim, with the `lsim` CLI and the `lsimd` rig daemon. Rejected: Deskfarm,
  Simrig, Pitwall.
- **Hardware:** Apple silicon on both Macs, so arm64 emulator images run natively and iOS is
  possible on the rig.
- **Link:** a Thunderbolt Bridge carrying plain IP. LAN later on the same code path.
  Rejected: a custom Thunderbolt protocol (no gain, and it locks out LAN).
- **Video:** VideoToolbox H.264 on the rig → binary WebSocket → WebCodecs in the browser.
  Rejected for now: WebRTC (built for lossy internet paths, adds a jitter buffer;
  revisit for use away from the desk). MJPEG (bandwidth, no inter-frame coding).
- **Rig daemon:** Bun, plus one Swift helper where Apple frameworks demand it.
- **CLI:** Bun + Ink, a compiled binary.
- **Viewer:** React 19 on Bun's built-in server and bundler, desktop browsers only for
  now. The video canvas runs outside React's render path. Rejected: Vue (fine, but
  wants Vite beside Bun) and a native viewer app.
- **Sample app:** NitroUI, used only as the test fixture. A React Native sample comes in
  M4 to prove the tool ignores the framework.
- **Android tools:** expose the rig's adb through the link so Studio, Maestro and
  appscreenmap see the emulator as local.
- **Build sync:** rsync over the link, .gitignore-aware, with dependencies installed on
  the rig. Rejected: git push (needs a commit), NFS/SMB (Gradle and Metro dislike
  network file systems).
- **Licence and openness:** Apache-2.0. The plan is to open-source it on GitHub (MKS-01)
  once M0–M1 prove out, so nothing personal, no secrets and no real names in the repo from
  day one.
- **Palette: "platform pair"** (its hues replaced on 2026-12-23 by Apple's system colours, see A2)**.** Ghost's dark base with Xcode blue `#4da3ff` as the UI accent.
  Android green `#3ddc84` marks Android devices and jobs only; iOS items use the blue.
  Success moves from green to teal `#2fc7c7` and always carries a ✓ so it never relies on
  colour alone. This is a deliberate exception to Ghost's one-accent rule, because the colour
  carries information (which platform). Rejected: violet, magenta, ember, lime, amber, mono.
- **Security model** (canvas board 10). Recipes are shell commands, so `lsimd` is
  treated as remote shell access and defended in layers:
  1. Reach: bind to the bridge only.
  2. Identity: mutual TLS 1.3 with keys pinned at pairing. Pairing opens only at the rig,
     for 2 minutes, by numeric comparison (see below), with 3 tries.
  3. Scope: view, control, install, build and admin, granted per paired machine.
  4. Containment: builds and emulators run as the `_lsim` standard user, and signing keys
     sit in its keychain.
  5. Trace: an audit log and one-command unpair.

  The browser reaches the rig only through the CLI's loopback proxy, with Host and Origin
  checks, against CSRF and DNS rebinding. adb and tunnels never touch a network interface.
  Doctor requires FileVault and a screen lock on the rig. Rejected: a bearer token over
  plain HTTP (one leak equals a shell), and the browser connecting to the rig directly
  (it can't pin keys and is open to DNS rebinding). Open: M0 must confirm that Bun's TLS
  server enforces client certificates; the fallback is a Noise handshake over the
  WebSocket. Limits: this does not defend against a compromised primary or someone who
  knows the rig's login password.
- **Rig setup:** `lsim rig setup` runs from the primary over SSH and installs everything that
  can be scripted: Homebrew, Bun, a JDK, the Android SDK, emulator, system images and AVDs, and
  turns sleep off. It is idempotent and `lsim doctor` verifies it. Manual, once, at the rig:
  turn on Remote Login, accept the SDK licences and give sudo, sign in with an Apple ID to
  download Xcode (M3), and grant Screen Recording (M3; macOS allows only a person to grant
  it). It is a CLI command, not a Claude skill, so open-source users get it too; a thin
  project skill can wrap it for agent use. Lands in M1.

### Pending the user's confirmation

- **Android first** (M0–M2), iOS in M3. Reason: the emulator is headless with a
  documented gRPC API for frames and input. iOS needs private CoreSimulator APIs and
  signing.
- **Builds in M2:** debug only, or release-signed too?

### Roadmap

- **M0 · spike:** pixels across Thunderbolt (below).
- **M1 · the Android loop:** rig setup, pair, doctor, devices, boot, open; a viewer with input and
  logcat; remote adb; replace ffmpeg with the Swift encoder.
- **M2 · builds:** lsim.toml recipes, rsync, warm Gradle, .apk/.aab, install and QR; a
  dev-server tunnel; the NitroUI sample running on the rig.
- **M3 · iOS simulators:** the Swift helper for simulator frames and HID (built, 2026-12-18);
  `xcodebuild` recipes follow builds. Real iPhones come after the native app (2026-12-23).
- **M4 · reach:** LAN rigs, several rigs, MCP for agents, WebRTC,
  a React Native sample.

### M0 acceptance

1. One command on the primary starts a headless Pixel emulator on the rig.
2. Its screen shows in Chrome and Safari on the primary at 30 fps or more (aim for 60).
3. A click lands within 2 px of where you pointed.
4. Glass-to-glass latency is measured and recorded (stopwatch overlay + slow-motion
   phone video). Target ≤ 50 ms over Thunderbolt.
5. It keeps running with the rig's lid closed, on power.
6. An unpaired machine, and a request with a wrong Origin, are both refused (shown by a
   test). Keys may be pinned by hand before pairing exists, but never plain HTTP.
