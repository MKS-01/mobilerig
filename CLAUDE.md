# mac-mobile-lab

Open-source (Apache-2.0) tool that turns a spare Mac (**the rig**) into an emulator,
simulator and build machine, driven live from a native app on the main Mac
(**the Mac**). Decisions and the roadmap are in `docs/PLAN.md`. The
canvas (the app as it is now, older designs archived below) is at
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab.

Status: **pre-alpha.**
The Mac app sets up both Macs and is the only client: the `mml` CLI and the browser viewer were removed
on 2026-12-23. `README.md` is the pitch and the short setup, `docs/GUIDE.md` the full steps; what is next is at the top of `docs/PLAN.md`.

## Machines

| Role | Machine                   | Runs                                                        |
| ---- | ------------------------- | ----------------------------------------------------------- |
| Mac  | The Mac you work on       | The Mac app, the user's dev server (Metro etc.)             |
| Rig  | A spare Apple silicon Mac | `mmld`, emulators, simulators, builds, and the app's panel  |

- Link: Thunderbolt 4 or newer only (Thunderbolt Bridge, plain IP). Don't recommend Ethernet, or
  tune for Wi-Fi. The app pairs over Thunderbolt only (pairing over the local network was dropped on
  2026-12-23, and `mmld --lan` and Bonjour are gone with it).
- One rig serves two Macs by default (`--max-macs`; one constant, `DEFAULT_MAX_MACS`). Each is pinned
  under its own name (`peers/<name>.crt` on the rig). Each window picks its own device, and every paired
  Mac may drive a shared one (the watch-only rule for a network Mac has no effect now). Two Macs can't be on
  the cable at once yet: the app gives each `10.0.0.2`.
- This session runs on the Mac. Anything for the rig goes there by ssh. Never assume a command ran on
  the rig because it ran here.

## Layout

```
server/                   the TypeScript side, with its Bun files (package.json, biome.json, tsconfig)
  daemon/                 mmld: Bun.serve, mTLS-only (rig)
    src/jobs/             build queue (runs recipes as _mml)
    src/audit/            append-only audit log of privileged actions
  packages/protocol/      the wire contract: message schemas, versions, size limits; depends on nothing
  packages/security/      mTLS pinning and key fingerprints
  packages/devices/       DeviceAdapter port; android/ (emulator gRPC + adb, USB phones via scrcpy),
                          ios/ (simulators: simctl + mml-helper), combine, capacity, macmon sampler
  packages/stream/        encoder bridge, H.264 Annex-B framing, scrcpy packet parser (holds the pinned
                          scrcpy-server version and SHA-256)
  packages/builds/        mml.toml parser, recipe runner
apps/mac/                 the Mac app: Swift package, macOS 26 or later
  Sources/LabStream/      the pinned link to mmld, stream client, VideoToolbox decode, input mapping
  Sources/LabPhone/       phones this Mac reaches itself. Android over Wi-Fi with this Mac's adb: QR pairing,
                          screen and input (scrcpy, the server file and version the rig pins). A real iPhone:
                          devicectl for the list and installs, mml-iphone for the screen
  Sources/LabAgent/       the way in for an AI agent: the MCP messages, the tools' checks and the socket
  Sources/LabSetup/       the first run: both sides of pairing, SSH trust, Google's terms, the rig's setup
                          steps, reset, pause, the kill switch, the rig's own numbers and sending a project's source
  Rig/system.sh           what the app runs as root on a rig, once; build-app.sh adds it, mmld and
                          mml-helper to the .app
  Sources/MacMobileLab/   the SwiftUI app; build-app.sh makes the .app, signed ad hoc. Device bodies are read
                          from Xcode and the Android SDK at run time (DeviceArt): never copy that art into the repo
native/mml-helper/        Swift package, two programs. mml-helper (the rig's): the H.264 encoder for emulators
                          and simulators, simulator screen, HID input, memory use. mml-iphone (your Mac's):
                          a real iPhone's screen and input through CoreDevice, with our interfaces for it in
                          Interfaces/ and the testable wire code in PhoneWire
design/app-icon/          the app icon (Icon Composer) and the menu bar icon
samples/nitro-sample/     NitroUI sample app + its mml.toml: the test fixture, not part of the tool
scripts/                  check-private.sh
docs/                     GUIDE.md (how to use it), PLAN.md (decision log), PROTOCOL.md (wire contract), media/ (pictures)
.claude/skills/           project skills (below)
```

Dependencies point one way: `server/daemon` → `server/packages/*` → `server/packages/protocol`. Packages never
import the daemon; the Swift helper is called as a subprocess, never linked. Tests live next to
their code (`<package>/tests/`, `apps/mac/Tests/`); security refusal tests live in
`server/packages/security/tests/`, and pairing's in `apps/mac/Tests/LabSetupTests/`.
The repo is public: `SECURITY.md` and `CONTRIBUTING.md` must stay true to the rules below.

## Rules

- **Framework-blind.** The rig runs devices and shell recipes from `mml.toml`. No code
  path may branch on React Native, NitroUI, Flutter or any other framework. NitroUI is
  only the sample app.
- **Ports and adapters.** The device contract lives in `server/packages/devices`. Private Apple
  APIs (CoreSimulator, SimulatorKit, IndigoHID, CoreDevice) live **only** in `native/mml-helper`,
  never in TypeScript or the app.
- **The wire contract is additive-only** within a protocol version. Every change to
  `server/packages/protocol`, or to the pairing messages (`apps/mac/Sources/LabSetup/PairMessages.swift`),
  updates `docs/PROTOCOL.md` in the same commit.
- **Latency is a feature.** A change to the stream path reports glass-to-glass latency
  before and after, measured, not estimated. No buffering added "to be safe".
- **Security is a hard invariant** (model in `docs/PLAN.md` and the canvas's Security
  board). Recipes are shell commands, so controlling `mmld` means a shell on the rig.
  Never weaken any of these, even temporarily or behind a debug flag:
  - `mmld` binds to the bridge interface only (and loopback), never Wi-Fi, Ethernet or
    `0.0.0.0`.
  - Every connection is mutual TLS 1.3 with keys pinned at pairing. No unauthenticated
    endpoint exists, health checks included. The one exception is the pairing listener below.
  - Pairing opens only at the rig (the app's pairing listener, its own port, never `mmld`), for 2
    minutes. The Mac shows 6 digits derived from both SSH keys and fresh nonces; the user types
    them on the rig, then confirms on the Mac. At most 3 tries, and reconnects count as tries.
    The rig commits to its nonce before seeing the Mac's: never reorder those messages. No
    home-made crypto: only primitives from CryptoKit and Bun's WebCrypto/`node:crypto`.
  - The Mac app holds this Mac's key itself and talks to `mmld` directly, over TLS 1.3 only and only
    to the exact certificate pinned at pairing. It opens no listening port there, and the key is never
    logged, shown or written anywhere new. On the rig the app opens one port, the pairing listener,
    under the rules above, and only while pairing is open.
  - Builds and emulators run as the `_mml` standard user, never as the owner or root.
  - For a real iPhone, `mml-iphone` takes the picture by UDP on your Mac's end of Apple's CoreDevice tunnel:
    bound only to that private address, hearing only the phone, open only while its window is.
  - AI agents reach the app only by a Unix socket (folder 0700, socket 0600, the caller's user checked), never
    a network port, listening only while the user has agent access on, which starts off. Tools act only on
    devices the app lists; a real phone gets no logs, rotation, start or stop; no tool runs a build or a shell
    command. Each action is listed in the app, never with the typed text.
  - adb and tunnels never listen on a network interface; they ride the TLS channel to
    loopback. `adb` on your Mac, for a wireless phone, keeps its server on loopback: never `-a`. The one
    exception: that `adb` listens for mDNS (UDP 5353) on the local network to find the phone, and takes no
    commands there.
  - Every message is schema-validated with size limits; unknown types are rejected.
  - Signing keys live only in `_mml`'s keychain, are redacted from logs, and are never
    synced or committed.
  - Every privileged action (build, install, pair, unpair, secrets) is written to the
    rig's audit log. A Wi-Fi phone or a real iPhone never touches
    the rig, so pairing one and installing on it are not.
  - Memory is the device limit, enforced in `mmld` (warn past comfortable, refuse at the
    max), never by the viewer alone. `/v1/activity` names only mac-mobile-lab's own workloads.
- **No personal details in logs or the repo.** The app's screens may show a Mac's name from
  System Settings. Logs, the audit log and test output identify machines by callsign and key fingerprint (devices by AVD name or
  `usb-<hash>` or `wifi-<hash>`) only: never a phone serial, a username,
  real hostname, email, home-folder path or IP outside the bridge. Commits use the
  GitHub noreply address. `scripts/check-private.sh` (run by `make check` and the local
  pre-commit hook) blocks emails, home paths and keys; personal strings to block go in
  the gitignored `.mml/private-patterns`.
- Every security control gets a test that proves the refusal (unpaired peer, an
  `Origin` at pairing, oversized frame, out-of-scope action).
- Keep tests lean: one test per behaviour or refusal, in the file that already covers
  that area. No case matrices, no tests of what the type checker or a schema already
  proves, no test per helper. Merge assertions into an existing test before adding one.
- **Real devices** (`docs/PLAN.md`, 2026-12-23): an Android phone paired by QR code and a real iPhone
  paired in Device Hub, both straight to the Mac you work on. Don't propose `.ipa` or device signing.
- Sample names use NATO callsigns (`rig-alpha`, `rig-bravo`), never real names.
- Apple's system colours only, everywhere: no hue of our own (the user's call, 2026-12-23).
- The Mac app follows Apple's guidelines and system glass, not Ghost (rules in `docs/PLAN.md`).
- The version is `CFBundleShortVersionString` in `apps/mac/Info.plist`; `build-app.sh` stamps the build number and
  commit hashes. No git tags, releases or npm publishes until asked.

## Commands

```bash
make setup    # bun install, in server/
make check    # tsc --noEmit in every workspace, biome check, then scripts/check-private.sh
make format   # biome check --write (markdown is excluded: Biome breaks skill frontmatter)
make test     # bun test, in server/
make helper   # release build of native/mml-helper, which mmld run by hand looks for
make helper-test # its Swift tests: the iPhone stream's wire code and refusals
make app      # the Mac app, as apps/mac/dist/mac-mobile-lab.app
make app-test # its Swift tests; they start mmld on loopback, so run make setup first
```

Bun only (`bun install`, `bun run`, `bun --bun x`), never npm/npx. Add a command here when
the code it runs lands, and keep every line here runnable.

## Skills (`.claude/skills/`)

- `mac-mobile-lab-setup`: first-time setup as an AI assistant runs it, and which steps only the person can do
- `mac-mobile-lab-app-update`: the new build of the Mac app on both Macs, and the server copy on the rig
- `mac-mobile-lab-verify`: the verify recipe in tiers, including the security refusal tests, the Mac app's look and the latency handoff
- `mac-mobile-lab-design-system`: tokens and colour rules, and how the Mac app looks
- `mac-mobile-lab-docs`: which file owns which fact, the README's house style, and the checks after a change
- `mac-mobile-lab-platform-check`: what an Xcode or Android update can break, with a check script, and how to fix it
- `rig-ops`: reaching the rig, what the app installs there, macOS traps (openrsync, `_mml`)

## Verification

- Anything that touches a device or the link is a **manual handoff**: update the app on both Macs
  (`mac-mobile-lab-app-update`), then say exactly what the user should see and how to measure.
- Acceptance lists are in `docs/PLAN.md`; grade a stage against exactly its own.
- Keep emulator boots and cold Gradle/Xcode builds to the minimum needed. They are slow
  on the rig too.
