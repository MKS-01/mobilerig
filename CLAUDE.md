# MobileRig

Open-source (Apache-2.0) tool that turns a spare Mac (**the rig**) into an emulator,
simulator and build machine, driven live from a native app on the main Mac
(**the Mac**). The app also runs the Mac's own simulators, its emulators, and Android apps in Google's droidsim, with no second Mac. The
canvas (the README's pictures and the boards the user kept) is at
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab.

Status: **1.1.0.** The GitHub repo is `MKS-01/mobilerig`, private for now.
The Mac app sets up both Macs and is the only client: the command-line tool and the browser viewer were removed
on 2026-12-23. `README.md` is the pitch and the short setup, `docs/GUIDE.md` the full steps.

## Machines

| Role | Machine                   | Runs                                                             |
| ---- | ------------------------- | ---------------------------------------------------------------- |
| Mac  | The Mac you work on       | The Mac app, the user's dev server (Metro etc.)                  |
| Rig  | A spare Apple silicon Mac | `mobilerigd`, emulators, simulators, builds, and the app's panel |

- Link: Thunderbolt 4 or newer only (Thunderbolt Bridge, plain IP). Don't recommend Ethernet. **Wireless** (the user's call 2026-12-25) is a fallback
  for when the cable is out: off until switched on at the rig, never for pairing. The app pairs over Thunderbolt only (pairing over the local network was dropped on
  2026-12-23, and `mobilerigd --lan` and Bonjour are gone with it).
- One rig serves two Macs by default (`--max-macs`; `defaultMaxMacs` in the server's `TLS.swift` and `maxMacs` in the app's `RigTrust.swift`, kept the same). Each is pinned
  under its own name (`peers/<name>.crt` on the rig). Each window picks its own device, and every paired
  Mac may drive a shared one. Two Macs can't be on
  the cable at once yet: the app gives each `10.0.0.2`.
- This session runs on the Mac. Anything for the rig goes there by ssh. Never assume a command ran on
  the rig because it ran here.

## Layout

One stack: Swift, with one exception: the program on an Android phone is Kotlin. Never Java. No outside
packages but Kotlin's own library in it, no JavaScript.

```
server/                     mobilerigd, the rig's server: one Swift package
  Sources/mobilerigd/       the entry point: flags, and `mobilerigd sim <udid>`
  Sources/Server/           one folder per part:
    Daemon/                 routes, stream, tunnels to a Mac's dev server, feeds, idle, pause (Daemon.swift and its Daemon+*.swift), HTTP and
                            WebSocket, TLS pinning, the wire contract (Wire.swift)
    Devices/                the device port (Devices.swift), making and deleting devices (Catalog.swift), and
                            DeviceCommand.swift (`mobilerigd devices`, for the rig's own panel)
    Android/                emulators (their files in Avds.swift, their gRPC, encoded in-process), `adb` (Adb.swift), image downloads (AndroidImages.swift), USB
                            phones (Phones.swift, through native/mobilerig-android), `adb reverse` for tunnels (Reverse.swift)
    Simulators/             iOS simulators (simctl, the mirror child and the server's end of it, logs, and checking an uploaded app)
    Video/                  the H.264 encoder, an emulator's pictures in its format (Convert.swift) and packets
    Builds/                 the build queue, what its logs may say and the settings files lent to a build (BuildFiles.swift), private repos through a Mac
                            (GitReads.swift), the Gradle a project pins (GradleWrapper.swift) and the mobilerig.toml reader
    Host/                   the rig's memory and hardware, child processes, what is kept between runs, the audit log, and
                            helpers for slow or late work (Waiting.swift)
  Sources/SimBridge/        Objective-C over the private simulator APIs
  Sources/CCurl/            the one gRPC call, over macOS's libcurl
  Tests/ServerTests/        refusals in RefusalTests.swift
shared/                     what the server and the app must do the same way, once: reading keys and certificates and the pinned check
                            (Keys.swift), what an Android phone's program is told, reading Android's log and macmon's figures, Google's
                            terms, and every fixed address and port (Endpoints.swift). Only what both use
apps/mac/                   the Mac app: Swift package, macOS 26 or later
  Sources/MobileRigStream/  the pinned link to mobilerigd, the tunnel to a dev server here, stream client, VideoToolbox decode, input mapping, short clips (`ClipRecorder.swift`)
  Sources/MobileRigPhone/   phones this Mac reaches itself. Android over Wi-Fi with this Mac's adb: QR pairing,
                            screen and input through native/mobilerig-android. A real iPhone:
                            devicectl for the list and installs, mobilerig-iphone for the screen
  Sources/MobileRigAgent/   the way in for an AI agent: the MCP messages, the tools' checks and the socket
  Sources/MobileRigTools/   who holds which port on this Mac, what mobile builds leave on its disk, and droidsim (Google's `apksim`, `QuickRun.swift`, its screen in `DroidPictures.swift`)
  Sources/DroidScreen/      the library `apksim` draws through in place of SDL, loaded into the app under test: trust nothing it says
  Sources/MobileRigShell/   running macOS's own tools (`Shell.run`, `Shell.script`). The rig's shell and root are in MobileRigSetup's `Shell+Rig.swift`,
                            which phones and droidsim don't import
  Sources/MobileRigSetup/   LocalServer (this Mac's own `mobilerigd`), and the first run: both sides of pairing, SSH trust, Google's terms, the rig's setup
                            steps, reset, pause, the kill switch, the rig's own numbers and sending a project's source
  Rig/system.sh             what the app runs as root on a rig, once; build-app.sh adds it, mobilerigd and
                            the Android program to the .app
  Sources/MobileRig/        the SwiftUI app: a panel under a menu bar icon of our own (Panel/Panel.swift; every page is a PanelPage), and
                            windows only for devices, logs and a build's output. No Dock icon. build-app.sh makes the .app, signed ad hoc. Device bodies are read
                            from Xcode and the Android SDK at run time (DeviceArt): never copy that art into the repo.
                            Folders: App, Panel, Devices, Windows, Setup, Tools (Ports and Storage)
native/mobilerig-iphone/    Swift package, your Mac's only: a real iPhone's screen and input through CoreDevice,
                            with our interfaces for it in Interfaces/, Apple's own offer maker in Negotiator and the
                            testable wire code in PhoneWire
native/mobilerig-android/   what adb starts on a real Android phone, for its screen and input: Kotlin, built by
                            build.sh with the Android SDK and Android Studio's or Homebrew's Kotlin compiler.
                            Android's hidden calls live only in Hidden.kt
design/app-icon/            the app icon (Icon Composer) and the menu bar icon
samples/nitro-sample/       NitroUI sample app + its mobilerig.toml: the test fixture, not part of the tool
samples/mobilerig.toml      every key of a recipe, commented, to copy: must stay what Recipe.swift accepts (a test reads it)
samples/rn-shop/            Cartload, a heavy React Native shop for load, scrolling and stream checks (its README says how). Swift packages, no
                            CocoaPods, and Bun answers for Node, since a rig has neither
scripts/                    check-private.sh, latency.swift, uninstall-rig.sh (takes the rig setup off again,
                            run on the rig by a person with sudo)
docs/                       GUIDE.md (how to use it), PROTOCOL.md (wire contract), media/ (pictures)
.claude/skills/             project skills (below)
```

The server is one library and a thin `mobilerigd` executable; nothing in it imports the app, and `shared/` imports neither. Tests live next to
their code (`server/Tests/`, `apps/mac/Tests/`, `shared/Tests/`); the server's refusal tests are in
`server/Tests/ServerTests/RefusalTests.swift`, and pairing's in `apps/mac/Tests/MobileRigSetupTests/`.
The repo is meant to be public: `CONTRIBUTING.md` must stay true to the rules below, and nothing private goes in it.

## Rules

- **Framework-blind.** (The app's Ports and Storage pages name tools such as Metro and Gradle, and only name them.) The rig runs devices and shell recipes from `mobilerig.toml`. No code
  path may branch on React Native, NitroUI, Flutter or any other framework. NitroUI and React Native are
  only the sample apps.
- **A recipe holds no credentials and no access checks.** Private repos and settings files are the app's to bring (below), for any package manager.
- **Ports and adapters.** The device contract is `server/Sources/Server/Devices/Devices.swift`. Private Apple
  APIs (CoreSimulator, SimulatorKit, IndigoHID, CoreDevice) live **only** in `server/Sources/SimBridge`
  and `native/mobilerig-iphone`, never elsewhere in the server or in the app.
- **No shared bottleneck.** No thread, queue or lock on one device's video path is shared with another
  device's, and a slow `simctl` or `adb` holds up no other request (the order of locks is in `Daemon/Daemon.swift`).
- **The wire contract is additive-only** within a protocol version. Every change to
  `server/Sources/Server/Daemon/Wire.swift`, or to the pairing messages (`apps/mac/Sources/MobileRigSetup/PairMessages.swift`),
  updates `docs/PROTOCOL.md` in the same commit.
- **Latency is a feature.** A change to the stream path reports glass-to-glass latency
  before and after, measured, not estimated. No buffering added "to be safe".
- **Security is a hard invariant** (five layers: reach, identity, containment, limits, trace). Recipes are shell commands, so controlling `mobilerigd` means a shell on the rig.
  Never weaken any of these, even temporarily or behind a debug flag:
  - `mobilerigd` binds to the bridge interface only (and loopback), never Ethernet or `0.0.0.0`. The one exception: while
    Wireless is switched on at the rig, one private IPv4 address of its Wi-Fi card, under the same pinned TLS.
  - The app's own server for this Mac (`mobilerigd --local`) listens on 127.0.0.1 only, on a port macOS picks, with the same mutual TLS and
    keys of its own in `~/.mobilerig/local`, never this Mac's pairing key. It takes one caller, builds nothing, never goes on Wi-Fi and ends with the app.
  - Every connection is mutual TLS 1.3 with keys pinned at pairing. No unauthenticated
    endpoint exists, health checks included. The one exception is the pairing listener below.
  - Pairing opens only at the rig (the app's pairing listener, its own port, never `mobilerigd`), for 2
    minutes. The Mac shows 6 digits derived from both SSH keys and fresh nonces; the user types
    them on the rig, then confirms on the Mac. At most 3 tries, and reconnects count as tries.
    The rig commits to its nonce before seeing the Mac's: never reorder those messages. No
    home-made crypto: only primitives from CryptoKit and Security.
  - The Mac app holds this Mac's key itself and talks to `mobilerigd` directly, over TLS 1.3 only and only
    to the exact certificate pinned at pairing. It opens no listening port there, and the key is never
    logged, shown or written anywhere new. On the rig the app opens one port, the pairing listener,
    under the rules above, and only while pairing is open.
  - Builds and emulators run as the `_mobilerig` standard user, never as the owner or root. The one exception (the user, 2026-12-25): on
    the Mac you work on, its own emulators and simulators run as you, as from Xcode and Android Studio. Nothing is built there.
  - A build reads private GitHub repos only through the Mac that started it: that Mac runs `git-upload-pack` with its own key, for owners the project's files name, checked on
    both Macs. No key, token or agent is lent to the rig, and there is no message for a push. The rig's end is a Unix socket (0600, the caller's user checked), there only while a build runs.
  - Settings files git ignores (`.env` and the like) go to the rig only once the person has ticked them, only to one that deletes them after the build, and their values are
    hidden in logs. Signing keys and production `.env` files never go.
  - An app in droidsim runs as you, on the Mac you work on, and only inside the sandbox in `QuickRun.rules`: it reads its own `.apk` and data, writes
    its data and temporary files, and reaches no keychain, clipboard, terminal, `adb`, settings or other programs, their environment included. What it sends of its screen is checked in `DroidPictures`. Never on the rig, and never without the sandbox.
  - For a real iPhone, `mobilerig-iphone` takes the picture by UDP on your Mac's end of Apple's CoreDevice tunnel:
    bound only to that private address, hearing only the phone, open only while its window is.
  - AI agents reach the app only by a Unix socket (folder 0700, socket 0600, the caller's user checked), never
    a network port, listening only while the user has agent access on, which starts off. Tools act only on
    devices the app lists; a real phone gets no logs, rotation, clip, start or stop; a saved picture or clip goes to Downloads under a name the app gives it; no tool makes or deletes a device, runs a build or a shell
    command. Each action is listed in the app, never with the typed text.
  - adb and tunnels never listen on a network interface; they ride the TLS channel to
    loopback. `adb` on your Mac, for a wireless phone, keeps its server on loopback: never `-a`. The one
    exception: that `adb` listens for mDNS (UDP 5353) on the local network to find the phone, and takes no
    commands there.
  - Every message is schema-validated with size limits; unknown types are rejected.
  - Signing keys live only in `_mobilerig`'s keychain, are redacted from logs, and are never
    synced or committed.
  - Every privileged action (build, install, making or deleting a device, removing a project, opening a tunnel, reading a private repo, pair, unpair, secrets) is written to the
    rig's audit log. A Wi-Fi phone or a real iPhone never touches
    the rig, so pairing one and installing on it are not.
  - Memory is the device limit, enforced in `mobilerigd` (warn past comfortable, refuse at the
    max), never by the viewer alone. `/v1/activity` names only MobileRig's own workloads.
- **No personal details in logs or the repo.** The app's screens may show a Mac's name from
  System Settings. Logs, the audit log and test output identify machines by callsign and key fingerprint (devices by AVD name or
  `usb-<hash>` or `wifi-<hash>`) only: never a phone serial, a username,
  real hostname, email, home-folder path or IP outside the bridge. Commits use the
  GitHub noreply address. `scripts/check-private.sh` (run by `make check` and the local
  pre-commit hook) blocks emails, home paths and keys; personal strings to block go in
  the gitignored `.mobilerig/private-patterns`.
- Every security control gets a test that proves the refusal (unpaired peer, an
  `Origin` at pairing, oversized frame, out-of-scope action).
- Keep tests lean: one test per behaviour or refusal, in the file that already covers
  that area. No case matrices, no tests of what the type checker or a schema already
  proves, no test per helper. Merge assertions into an existing test before adding one.
- **Real devices:** an Android phone paired by QR code and a real iPhone
  paired in Device Hub, both straight to the Mac you work on. Don't propose `.ipa` or device signing.
- Sample names use NATO callsigns (`rig-alpha`, `rig-bravo`), never real names.
- Apple's system colours only, everywhere: no hue of our own (the user's call, 2026-12-23).
- The Mac app follows Apple's guidelines and system glass, not Ghost (rules in the `mobilerig-design-system` skill).
- The version is `CFBundleShortVersionString` in `apps/mac/Info.plist`; `build-app.sh` stamps the build number and
  commit hashes. No git tags, releases or npm publishes until asked.

## Decisions that stand

- The Mac app is the only client, native SwiftUI: no CLI, browser viewer, webview or cross-platform shell. HTTP, WebSocket
  and MCP are our own: no SwiftNIO, grpc-swift or `ffmpeg`.
- This Mac's own devices come from the same `mobilerigd`: one device port, one stream, one set of tests. No local builds,
  and nothing idle is shut down there.
- Video is H.264 over the pinned WebSocket. Nothing is queued: a late viewer drops to the next key frame, and over Wi-Fi
  the rig skips before the encoder. QUIC and datagrams were measured and lost. One session and one encoder per device.
- A simulator's screen runs in a child process, so a change in Apple's private frameworks ends one stream, not the server.
- Builds are debug only, iOS for simulators only. Source goes by rsync over pairing's SSH link, never a `mobilerigd` route.
  Commands come from the synced `mobilerig.toml`, never from a request. One build at a time.
- Pause is a file the rig's own app writes: no route sets or clears it.
- Nothing runs for a page nobody sees: a Mac's numbers are asked for only while shown, `macmon` runs only while the panel shows what it says, and a device's
  log is read only while a log window or an agent wants it.
- The rig's service is `ProcessType` `Interactive`, so emulators and every picture run at full speed, and builds and downloads are put behind them (`yields` in `Host/Child.swift`). Input to an
  emulator after a quiet moment also keeps one core busy for 70 ms (`Burst`), so the processor is awake when Android draws.
- Nothing boots by itself, and watching a device is not using it. Memory limits booting, never making a device.
- Measure an emulator's memory with `footprint` only: `ps` and the kernel's counter have Android's RAM in twice.
- Simulators boot light: services are stopped after `bootstatus`, at every boot. `sleepd` stays: without it Health loops.
- `mobilerigd` downloads Android versions itself, not with `sdkmanager`. Android itself is not made lighter.
- A real phone connects straight to the Mac you work on, with our own code for its screen. CoreDevice wants a UUID session
  ID and the display named, and an enum in a hand-written interface lists all its cases or release builds crash.
- The app runs no AI. Menu bar only: our own status item and panel, since `MenuBarExtra` can't stay open or open itself.

What is next, measurements and turned-down ideas are kept out of the repo, in `.mobilerig/PLAN.md` where a checkout has
it. Read it before proposing something new, and record there what does not belong in the public repo.

## Commands

```bash
make check      # swift build of the server, shared/ and their tests, then scripts/check-private.sh
make test       # the server's tests and shared/'s
make app        # the Mac app, as apps/mac/dist/MobileRig.app, with mobilerigd inside
make app-test   # its Swift tests; builds mobilerigd first and runs it on loopback for the link tests
make phone-test # the tests of the real iPhone stream's wire code and refusals
make tools-test # the tests of the logic of Ports, Storage and droidsim, part of app-test
make android-test # the tests of the program on an Android phone: who may connect, bad messages, a slow link
make latency    # touch to changed frame on a paired rig (boots an emulator there if none runs)
```

Swift only, but for `native/mobilerig-android` (Kotlin). The apps in `samples/` are JavaScript and keep their own Bun files; never npm/npx there.
Add a command here when the code it runs lands, and keep every line here runnable.

## Skills (`.claude/skills/`)

- `mobilerig-setup`: first-time setup as an AI assistant runs it, and which steps only the person can do
- `mobilerig-app-update`: the new build of the Mac app on both Macs, and the server copy on the rig
- `mobilerig-verify`: the verify recipe in tiers, including the security refusal tests, the Mac app's look and the latency handoff
- `mobilerig-design-system`: tokens and colour rules, and how the Mac app looks
- `mobilerig-docs`: which file owns which fact, the README's house style, and the checks after a change
- `mobilerig-platform-check`: what an Xcode or Android update can break, with a check script, and how to fix it
- `rig-ops`: reaching the rig, what the app installs there, macOS traps (openrsync, `_mobilerig`)

## Verification

- Anything that touches a device or the link is a **manual handoff**: update the app on both Macs
  (`mobilerig-app-update`), then say exactly what the user should see and how to measure.
- Grade a stage against exactly its own acceptance list.
- Keep emulator boots and cold Gradle/Xcode builds to the minimum needed. They are slow
  on the rig too.
