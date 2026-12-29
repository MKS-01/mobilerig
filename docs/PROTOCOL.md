# MobileRig wire protocol

The contract between a Mac (the MobileRig app) and `mobilerigd` (the rig). Source of truth:
`server/Sources/Server/Daemon/Wire.swift`, and `apps/mac/Sources/MobileRigSetup/PairMessages.swift` for
[pairing](#pairing). Within a protocol version every change is additive-only.

**Version 1.**

## Overview

Two hops carry a device's screen to a window on the Mac. Only the first is this contract.

| Hop | Carries | Protection |
|---|---|---|
| **App ↔ `mobilerigd`, this document** | HTTPS requests and one WebSocket per window, `/v1/*` | Mutual TLS 1.3, both keys pinned, every message schema-checked with a size limit |
| `mobilerigd` ↔ the device | adb, the emulator's gRPC and [the program on a phone](#a-real-phones-own-hop) on the rig's loopback; `simctl` for iOS, with `mobilerigd sim`, a child process, for each simulator's screen and input | Never leaves the rig; runs as `_mobilerig` |

Two kinds of traffic share the link. **Request and answer** (HTTP) lists devices, boots and stops
them, installs a build, runs builds and reads the rig's state. **The stream** (one WebSocket per viewer)
carries video down and input, logs and notices both ways. Every viewer (a Mac's device window) has its own stream and
its own device; see [One session, step by step](#one-session-step-by-step).

## Transport

- `mobilerigd` listens on concrete IPs, never a wildcard: a bridge interface's address, or loopback.
  It refuses a Wi-Fi or Ethernet address. One listener per address, at most 4, all with the
  same TLS and the same pinned peers. One bad address stops it before any listener opens;
  one that is not there yet (the cable is out) is waited for, and checked the same way when it comes.
- `mobilerigd --local`, which the app runs for its own Mac's devices, speaks this protocol on 127.0.0.1 only, on a port macOS picks and
  its first line names. Its `rig` is `this-mac`, its texts say "this Mac", and every `/v1/builds` route answers 404.
- **Wireless**, off by default: while a file the rig's own app writes is there, it also listens on one private IPv4
  address of the rig's Wi-Fi card, same port, same TLS, same peers. It follows the address, and closes with the switch.
  `GET /v1/hello` then has `wireless`, the rig's `.local` name, which the Mac keeps for when the cable is out.
- A stream that came over Wi-Fi starts with `{ type: "pace" }` from the rig. The Mac then answers every binary message with
  `{ type: "seen" }` and sends `ping` every 50 ms, which keeps both radios awake. From the answers the rig lowers the
  picture's bit rate (8 to 1 Mbit/s), and with 3 pictures on the way it makes no new one until an answer comes, then the newest. A
  device that several Macs watch is not held for one of them: past 120 ms late, that one skips to a key frame.
  While every viewer is on Wi-Fi no key frame comes by itself: a Mac that needs one sends `{ type: "refresh" }`.
  A Mac never sends `seen` or `refresh` unasked.
- Every connection is mutual TLS 1.3. Each side trusts only the other's pinned certificate.
  The app swaps them over the SSH link that [pairing](#pairing) set up. Each Mac is pinned
  under its own callsign, so several can share one rig.
- A Mac sends `x-mobilerig-from: <callsign>` on each request and on the stream upgrade, and
  the audit log records it as `by`. It is a label from a peer that already passed mutual
  TLS, not a second proof of identity; a name that is not a pinned peer's is dropped.
- A rig serves at most `--max-macs` pinned Macs (default 2); more pinned certificates
  stop `mobilerigd`. It announces itself nowhere.
- The rig's certificate names every address it is reached at (`subjectAltName`).

## Pairing

The rig's app opens a separate listener on port 7413, for 2 minutes. `mobilerigd` is not
involved and never accepts an unpinned peer. It is TLS 1.3 with a throwaway certificate the Mac
cannot check; the typed code is what proves the two sides. One WebSocket, `/v1/pair`, JSON text,
at most 4096 bytes a message, one Mac at a time. A request with an `Origin`, an unknown or
out-of-order message, or a peer that stalls for 10 s before its code is refused.

| # | From | Message |
| --- | --- | --- |
| 1 | Mac | `{ type: "pair.hello", v: 1, name, sshKey }` |
| 2 | Rig | `{ type: "pair.offer", v: 1, rig, account, hostKey, commit }` |
| 3 | Mac | `{ type: "pair.nonce", nonce }` |
| 4 | Rig | `{ type: "pair.reveal", nonce }` |
| 5 | Rig | `{ type: "pair.result", ok, text }` |

Nonces are 32 random bytes in hex. Keys are public key lines without their comment. Each hash is
SHA-256 over a JSON array of strings, results in lowercase hex:

- `terms` = H(`"mobilerig-pair-terms-1"`, name, sshKey, rig, account, hostKey)
- `commit` = H(`"mobilerig-pair-commit-1"`, terms, rig nonce). The Mac checks it at step 4.
- code = the first 6 bytes of H(`"mobilerig-pair-code-1"`, terms, Mac nonce, rig nonce) as a
  big-endian number, modulo 1,000,000, padded to 6 digits.

The Mac shows the code and the user types it on the rig. Three wrong codes, or three codes handed
out without a pairing, close the listener. `pair.result` is only a hint: the Mac saves nothing
until the user confirms that the rig's own screen says it paired.

## One session, step by step

What crosses the link when a Mac opens a device. The app pinned the rig's certificate at pairing.

1. **Hello.** `GET /v1/hello` answers `{ "protocol": 1, "daemon": "mobilerigd", ... }`. The app asks
   it once per connection, and will not go on with a `protocol` it does not speak.
2. **List.** `GET /v1/devices` answers the devices and their `state`. Nothing runs until asked.
3. **Boot.** `POST /v1/devices/Pixel_8/boot`. Past comfortable the rig answers `409` with
   `{ "ok": false, "confirm": true, "text": "..." }`; the app asks, then repeats with
   `?confirm=1`. At the most it answers `409` and refuses, whatever is sent.
4. **Connect the stream.** The app opens `/v1/stream`. The rig answers at once with a `device`
   message (where this window starts, `null` if nothing), then a key frame and recent logs if a
   device is shown and this viewer wants them.
5. **Choose a device.** The app sends `{ "type": "select", "avd": "Pixel_8" }`. Only this
   connection changes. The rig opens the device's session if no other window has, answers
   `{ "type": "device", "avd": "Pixel_8" }`, and sends a key frame, then video.
6. **Watch and drive.** Video frames arrive as binary messages. The app sends
   `{ "type": "touch", "id": 0, "x": 0.42, "y": 0.77, "down": true }`, `key`, `rotate`,
   `openUrl` and `app`.
7. **Answers.** An action's result comes back to the viewer that asked, as
   `{ "type": "notice", "level": "info", "text": "..." }`, and is written to the audit log.
8. **Leave.** Closing the WebSocket takes the viewer off its device. When no viewer is left on
   a device, its session closes.

`ping` and `pong` run every second on each stream; a Mac that hears nothing for 5 s
reports the rig as not linked.

## Who may do what

Every pinned Mac is equal: each may watch and drive any device, boot, stop, install and build. A boot
is refused at the memory limit, whoever asks. An unpinned peer cannot connect at all: the TLS
handshake fails.

`mobilerigd` speaks as much HTTP/1.1 and WebSocket as the app uses: a request body needs a `Content-Length`
(no chunked bodies), and a WebSocket message is one unfragmented frame, with no extensions.

## Pause

The rig's own app can pause it. While paused `mobilerigd` cancels builds, shuts down emulators and
simulators and closes every device's session, saying why in a `notice`, and every [tunnel](#websocket-v1tunnel). `boot`, both installs and
`POST /v1/builds` and `/v1/projects/remove` answer `409` and are audited, and `select` is refused in words. `stop`, reading and
the lists still work. No route sets or clears it.

Two files in `~/.mobilerig` on the rig pass between `mobilerigd` and that app, which holds no key to ask it:
`paused` (there or not, written by the app, audited as `rig.pause` and `rig.resume`) and `state.json`
(`{ "linked": [callsigns heard from in the last 20 s], "building": bool }`, written by `mobilerigd`).

## Compatibility

- Within version 1 a change only adds: a field, a message `type`, a route, an optional query
  parameter. Nothing is renamed, removed or made stricter.
- A message with an unknown `type` or an extra key is refused, and on the stream it closes the
  connection with `1008`. So a Mac and a rig on the same version always agree on every
  message either of them can send.
- A new message type is sent only to a peer that can have asked for it, or is safe to ignore.
  `select` is sent only by the viewer.
- A change that cannot be additive makes version 2, and `hello.protocol` says which. The app
  checks it, and asks for both Macs to be updated.
- `docs/PROTOCOL.md` changes in the same commit as `server/Sources/Server/Daemon/Wire.swift`, or as the pairing
  messages in `apps/mac/Sources/MobileRigSetup/PairMessages.swift`.

## Limits

| Limit | Bytes |
|---|---|
| JSON control message, either direction | 65,536 |
| `POST /v1/builds` request body | 65,536 |
| Binary video frame (header + one access unit) | 2,097,152 |
| Build upload, `POST /v1/devices/:avd/install` only | 536,870,912 |
| One piece of a [tunnelled](#websocket-v1tunnel) connection or a [repo](#websocket-v1git) | 65,536 |

A message over a limit is refused before it is parsed.

## HTTP

### `GET /v1/hello`

```json
{ "protocol": 1, "daemon": "mobilerigd", "version": "1.1.0+abc1234", "rig": "rig-alpha" }
```

`rig` is a callsign (`^[a-z][a-z0-9-]{0,31}$`), never the hostname. Unknown keys are
refused. `version` is the app's version and the server's last commit, stamped when the app is built
(`0.0.0-dev` when run from source). The app compares it with its own to say the rig's server differs.

### `GET /v1/devices`

```json
{
  "devices": [
    { "avd": "Pixel_8", "name": "Pixel 8", "platform": "android",
      "api": 36, "abi": "arm64-v8a", "state": "off" }
  ],
  "active": null
}
```

`adding` (optional, absent when nothing is) lists the devices being made:
`{ id, name, platform, model, system, phase, doneBytes?, totalBytes?, error? }`, with `phase` one of `waiting`,
`downloading`, `creating` or `failed`. One that is there leaves it and is among `devices`; a failed one stays, with why in
`error`, until it is dismissed. `paused` (optional) is `true` while the rig is [paused](#pause). `tablet` (optional) is `true` on a tablet, whose name need not say so.

Simulators and phones are read at most every 3.5 s, whoever asks, so a change made outside `mobilerigd` can show that much later.
`simctl` takes 20 s and more while a simulator boots, so the simulators can also be a read old: `mobilerigd`
waits 1 s and then gives the last list, with `booting` and `stopping` still current. A Mac should give
this request and `/v1/activity` longer than `hello`, which stays quick.

The rig's devices. `avd` is a device's id, an AVD name for an emulator, and matches `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`;
`state` is `off`, `booting`, `running` or `stopping`. Nothing boots on its own: every
device is `off` until a `boot`. `active` is the device most recently shown, where a new
viewer starts, or `null`. Each viewer then picks its own over the stream (`select` below).
A foldable also carries `postures`: the ones its hinge sensor defines, from `closed`,
`half` and `open`. An iPhone Duo simulator carries all three. The field is absent on a device that
does not fold.

A real phone on a USB cable also appears here, with `kind: "usb"` (absent means an
emulator) and an `avd` of `usb-` plus 8 hex digits, a hash of its serial: the serial
itself never leaves the rig. It is `running` when adb has it authorized and `off`
otherwise, and then `detail` says why in words. `boot` and `stop` on it are refused.

An emulator that Android Studio runs is `off` with a `detail`: `boot` and `delete` on it are refused.

An iOS simulator has `platform: "ios"`, `kind: "simulator"`, `os` (such as `"iOS 27.0"`),
`api: null` and an `avd` of `ios-<name>-<version>`, such as `ios-iphone-17e-27.0`. Only a rig
with Xcode lists any. A viewer from before `"ios"` existed refuses the whole list, so update
MobileRig on every Mac before starting this `mobilerigd` on a rig with Xcode.

### `POST /v1/devices/:avd/<action>`

No body, except `install`. Every answer is `{ "ok": boolean, "text": string ≤ 500 }`.

| Action | Does | Audited |
|---|---|---|
| `boot` | Starts the emulator or simulator headless, as `_mobilerig`; answers at once, `state` shows `booting` until it is up. A simulator boots light, without iOS services an app test has no use for (the list is in `LightSimulator.swift`); `?whole=1` boots it with all of iOS | `device.boot`, the target ending in `(all of iOS)` for `whole` |
| `stop` | Stops it, also while it boots; if it was on the stream, the stream shows nothing. An emulator still up after 30 s is killed. The rig does the same on its own to an emulator or simulator nothing was done on for `--idle-minutes` (30; 0 never; the rig's window can change it), after a 2-minute warning, audited with the target `<id> (idle)` | `device.stop` |
| `select` | The older way: shows a running device on every connected viewer, each getting a `device` message and a key frame. A viewer now chooses for itself with the stream's `select` message | no |
| `install` | Body: one APK, or for iOS a zip holding one simulator `.app`. `Content-Length` required, at most 512 MiB, streamed to a private file, checked for the zip signature, installed with `adb install -r -t` or `simctl install`, then deleted | `install` |

`boot` also checks the rig's memory (see `GET /v1/activity`). At the most the rig holds it
answers `409` and refuses, even with `?confirm=1`, and audits the refusal. Between
comfortable and the most it answers `409` with `"confirm": true` (an optional field on any
action answer) and does nothing until the request is repeated with `?confirm=1`. `whole=1`
counts a simulator at its `wholeBytes`, and is repeated along with it. Any other device ignores `whole`.

Refusals: an unknown AVD → `404`; a device in the wrong state → `409`; `install` without
`Content-Length` → `411`, over the limit → `413`, not a zip → `415`.

An iOS zip is unpacked and checked first. These answer `409`: more than 2 GiB or 50,000
entries unpacked, a link that leaves the archive, not exactly one `.app`, or a build for a
real iPhone.

### Making and deleting devices

Emulators and simulators only: a real phone is neither. Both are refused with `409` while the rig is [paused](#pause), and audited.

| Request | Does | Audited |
|---|---|---|
| `GET /v1/catalog` | `{ models, systems, freeBytes, isPartial? }`: what can be made. A model is `{ id, name, platform, family, systems, memBytes }`, with `family` one of `phone`, `foldable`, `tablet`, and `systems` the ids it can run. A system is `{ id, name, platform, diskBytes, downloadBytes? }`; `downloadBytes` is there when the rig has to download it first. `memBytes` and `diskBytes` are about what to expect. `isPartial` is `true` when Google's list did not load. Up to 256 KiB | no |
| `POST /v1/devices` `{ "model", "system", "name" }` | Starts making one and answers at once; it is in `adding` until it is there. At most 8 wait, one per platform is made at a time. A download is checked against Google's checksum, and refused unless the rig's owner has accepted that version's terms | `device.create`, when it ends, with the model and system and never the name |
| `POST /v1/adding/:id/cancel` | Ends one that is being made, or takes a failed one off the list. `404` for any other | the `device.create` it ends, as failed |
| `GET /v1/devices/:avd/belongings` | `{ bytes?, key, system?, openOn }`: what a delete frees (absent when it could not be measured), an Android version that goes too as no other device uses it, and the names of the other Macs showing the device. `404` for a phone | no |
| `POST /v1/devices/:avd/delete` `{ "key": "<key>" }` | Stops the device if it runs, then deletes it and its data. `key` is from `belongings` and names that very device: an id can pass to another one. A wrong key answers `409` and nothing is touched | `device.delete` |

`name` is at most 40 letters, digits, spaces and `. _ - ( ) '`, starting with a letter or digit. A body needs a `Content-Length` (`411`), is at
most 64 KiB (`413`) and takes no other key (`400`). A name in use, a model or system not in the catalog and too little disk space end as
`failed` in `adding`.

The rig's own panel holds no key, so it does the same with `mobilerigd devices`, run as `_mobilerig`: `list`, `catalog`, `add <model> <system>
<name>`, `delete <id> <key>`. JSON lines out, the last one the answer; exit `0` done, `1` refused or failed, `2` not a command. It obeys the pause, also
one that begins while a device is made, and writes the same audit entries, without `by`.

### Builds

A build runs a project's own recipe (`mobilerig.toml`) on the rig, as `_mobilerig`. The source gets there
outside this contract: the Mac app copies it with rsync over SSH to `/var/mobilerig/projects/<name>`,
and `mobilerigd` neither checks nor audits that copy. Over the wire goes only the project's name, never
a command or a path. Debug builds: an Android APK, or an iOS app for simulators.

| Request | Does | Audited |
|---|---|---|
| `GET /v1/builds` | `{ projects, platforms, builds }`: the projects the rig holds (at most 32), what each one's recipe builds for (`{ "<name>": ["android", "ios"] }`, without a project whose recipe can't be read) and up to 30 builds, newest first | no |
| `POST /v1/builds` `{ "project": "<name>", "platform"? }` | Queues a build of the copy the rig has, for `android` or `ios`; without `platform`, Android if the project has it. `{ ok, text, id }`. A project already waiting for that platform keeps its place | `build.start`, then `build.end` |
| `GET /v1/builds/:id/log?from=<n>` | `{ build, from, next, lines }`: at most 500 lines of 1000 characters, from line `n` | no |
| `POST /v1/builds/clear` `{ "project": "<name>" }` | Deletes that project's finished builds, with their output and apps; waiting and running ones stay. `{ ok, text }`, `409` when there is none. Build numbers are not reused | `build.clear` |
| `POST /v1/projects/remove` `{ "project": "<name>" }` | Deletes the project from the rig: its source, what was installed beside it and its builds. `{ ok, text }`, `409` for an unknown project, one that is being built or files that would not go, and while paused. The body follows the same rules as `POST /v1/builds`. Sending the folder again brings it back | `project.remove` |
| `POST /v1/builds/:id/cancel` | Cancels a waiting build, or stops the running one's process group (Gradle's daemon is not in it: it cancels its build, then exits after 10 idle minutes) | `build.cancel` |
| `POST /v1/builds/:id/install/:avd` | Installs a passed build on a running device of its platform and opens it, with the recipe's `launch` arguments if it has any. `409` for a device of the other platform | `build.install` |
| `GET /v1/builds/:id/artifact` | A passed build's app, for a Mac to keep or to install on its own phone: the APK, or for iOS the zipped simulator `.app`. `404` for any other build | `build.download` |

A project's name matches `^[A-Za-z0-9][A-Za-z0-9_-]{0,47}$`: no dots or slashes, since it names a
folder. The `POST /v1/builds` body needs a `Content-Length` (`411`), is at most 64 KiB (`413`) and
takes no other key (`400`). An unknown project, a full queue (10 waiting) or a finished build to
cancel answers `409`; the log or install of an unknown build `404`.

A build is `{ id, project, platform?, status, queuedAt, startedAt?, finishedAt?, error?, artifact?, by? }`,
with `status` one of `queued`, `running`, `passed`, `failed`, `canceled`, times in milliseconds
on the rig's clock, and `artifact` `{ name, bytes, appId? }` once passed (an iOS app is a zipped `.app`). No `platform` means Android. One build runs at a
time, for at most 60 minutes, and 45 more once `prepare` is done. The last 20 finished ones are kept; one under way when `mobilerigd`
restarts is `failed`. Log lines have the build user's home, other home folders, the rig's
hostname and private network addresses replaced.

### `GET /v1/activity`

What the rig is doing now. The Mac app asks with the device list, every 2 s, and only while it shows the
rig. With `?hardware=0`, `hardware` is `null` and macmon is left alone: the app asks for the hardware only
while it shows it. What each device takes is read at most every 3.5 s, whoever asks. `rig`, then:

- `hardware`: `chip`, `gpuCores`, `p` and `e` (`pct`, `mhz`, `cores`, and `label`, macmon's
  letter for the kind of core: `E`, `P` or `S`; which two a chip has differs), `gpu` (`pct`, `mhz`), `power` (`cpuW`, `gpuW`, `mediaW`, `totalW`), `tempC`, `fansRpm`. A `pct` is the share
  of time it was busy, 0 to 100. From macmon, which
  mobilerigd runs only while someone asks for it (it stops 6 s after the last request). `null` where
  macmon is not installed.
- `memory`: the same `HostMemory` as `/v1/rig`.
- `paused` (optional): `true` while the rig is [paused](#pause), absent otherwise.
- `capacity`: `running`, `comfortable`, `max` devices (emulators and simulators), and the numbers behind them
  (`footprintBytes`, `baselineBytes`, `reserveBytes`, `devicesBytes`, `totalBytes`). The sum
  is in `server/Sources/Server/Host/Host.swift`.
- `workloads` (at most 32): `id`, `name`, `kind` (`emulator`, `simulator`, `usb`, `build`, `system`),
  `state`, `memBytes`, `cpuPct` (of one core), `gpuPct`, `stream` (`fps`, `mbps`, only
  for the device on the stream), `upS`. Only MobileRig's own workloads are named; everything
  else on the Mac is one `system` row. No serials, users, paths or process names.

### `GET /v1/rig`

The rig's callsign, `version`, key fingerprint (`key`, SHA-256 as colon-separated hex),
`uptimeS`, `source`, `cpu` (0–1, the 1-minute load average over all cores),
`memUsedBytes`, `memTotalBytes`, `computer` (optional: the rig's name in System Settings), `peers`
(`{ name, key, computer? }`: callsign, fingerprint and that Mac's own name), and `activity`: up to 50 audit
entries `{ t, action, target, ok, by? }` (`by` is the pinned Mac's callsign, absent on older entries), newest
first.

A Mac says its own name in `x-mobilerig-computer`, percent-encoded, on `GET /v1/rig`. The rig takes it only with a
pinned `x-mobilerig-from`, drops control characters, cuts it to 64, and keeps it in `names.json` for the two Macs'
screens. Names are never logged.

Added in M0 step 5, both optional (an older mobilerigd leaves them out):

- `memory`: a `HostMemory`, `{ totalBytes, appBytes, wiredBytes, compressedBytes,
  cachedBytes, swapUsedBytes, pressure }`, split as Activity Monitor does (app = anonymous
  − purgeable, cached = file-backed + purgeable; used = app + wired + compressed).
  `pressure` is `"normal" | "warn" | "critical"`, the kernel's
  `kern.memorystatus_vm_pressure_level`. When present, `memUsedBytes` is that used total.
- `emulators`: up to 64 `{ avd, name, running, usedBytes, configuredBytes, expectedBytes?, wholeBytes? }`,
  simulators included. `usedBytes` is the footprint of the emulator's process (as `footprint` says it, not `ps`), or of a
  simulator's processes together; null when off, and for a device's first minute.
  `configuredBytes` is the AVD's `hw.ramSize`, null if unset. `expectedBytes` is what the device took when
  last measured. An emulator not measured yet has none, and counts as `configuredBytes` plus 1.3 GiB. A
  simulator has no configured size: its `expectedBytes` is for running light while it is off, and a stand-in
  until it is measured. `wholeBytes` is the same with all of iOS.

## WebSocket `/v1/stream`

Text messages are JSON control messages. Binary messages are video frames, rig → Mac.

### Video frame (binary)

| Bytes | Field |
|---|---|
| 0 | kind: `1` = video. Any other value is refused. |
| 1 | flags: bit 0 = key frame (decodable alone, carries SPS and PPS). Other bits must be 0. |
| 2–9 | capture time on the rig, microseconds since the Unix epoch, big-endian unsigned |
| 10– | one H.264 access unit, Annex-B (start-code delimited) |

- Baseline profile, no B-frames. The SPS carries a VUI with `max_num_reorder_frames = 0`,
  so a decoder shows each frame the moment it is decoded (VideoToolbox writes no VUI;
  `mobilerigd` adds one).
- A new viewer's first frame is a key frame: `mobilerigd` replays the frames since the last
  key frame on connect, so a still screen shows at once. While the source is idle,
  the last picture is repeated at 2 fps (a simulator's first five times at 10 fps), with a
  key frame at least every 5 seconds or so. A viewer that falls behind (over 512 KiB
  unsent) has frames dropped, not queued, and resumes at the next key frame.

| `type` | Direction | Fields |
|---|---|---|
| `ping` | Mac → rig | `id`: non-negative integer |
| `pong` | rig → Mac | `id`: the ping's `id` |
| `touch` | Mac → rig | `id`: finger 0–9; `x`, `y`: position as a fraction of the screen, 0–1; `down`: `true` while pressed, `false` on release |
| `key` | Mac → rig | `key`: a web key name (`"a"`, `"Enter"`, `"GoBack"`, `"GoHome"`, `"AppSwitch"`), 1–24 printable ASCII characters |
| `rotate` | Mac → rig | `to`: `"portrait"` or `"landscape"` |
| `posture` | Mac → rig | `to`: `"closed"`, `"half"` or `"open"`. Foldables only; any other device answers with an error `notice`. Audited |
| `openUrl` | Mac → rig | `url`: up to 2000 characters, a scheme then no whitespace, quotes, backslashes or backticks |
| `app` | Mac → rig | `action`: `launch`, `stop`, `clear` or `uninstall`; `package`: an Android application id or iOS bundle id (≤ 128 chars; the device's adapter applies its platform's own rule). iOS refuses `clear` |
| `notice` | rig → Mac | `level`: `info` or `error`; `text`: ≤ 500 characters. The answer to one `rotate`, `posture`, `openUrl` or `app`, sent to the viewer that asked; also sent to every viewer when the video source stops, and to a device's viewers before the rig shuts it down for being idle |
| `select` | Mac → rig | `avd`: a running device to show on this connection only, or `null` for none. Others are unaffected. The answer is a `device` message; if the device is not running or can't open, a `notice` with the reason, and the viewer stays where it was |
| `device` | rig → Mac | `avd`: the device this connection now shows, or `null`. Sent on connect (when the rig serves devices) and on every change |
| `pace` | rig → Mac | Nothing else. First on a stream over Wi-Fi: answer each picture |
| `seen` | Mac → rig | Nothing else. A binary message has arrived. Only after `pace` |
| `refresh` | Mac → rig | Nothing else. The next picture has to be a key frame. Only after `pace` |
| `logs` | both | `on`: a boolean. First from the rig, `false`: the device's log is off, and this Mac may now ask. From the Mac: whether to send it. Only on a stream opened with `?logs=0` |
| `drive` | rig → Mac | `allowed`: whether this connection may drive the device it shows. Not sent since 2026-12-24: it told a Mac on a network to watch only, and `mobilerigd` listens on Thunderbolt and loopback alone. The app treats a connection as allowed until told otherwise, so the type stays reserved |
| `log` | rig → Mac | `lines`: up to 200 of `{ t, level, tag, pid, msg }`: `t` ms since the epoch (device clock), `level` one of `V D I W E F`, `tag` ≤ 64 chars, `msg` ≤ 1000 chars (the rig cuts longer ones) |

Touch coordinates are fractions so the viewer needs no device size; `mobilerigd` scales them
to the device's pixels, following the picture's orientation. Input and actions go only
to the device this connection shows. Each device has one session however many viewers
watch it, and it closes when the last one leaves; a new viewer starts on the device shown
last. No message can carry a command or a file: `openUrl` and
`app` values are checked against the patterns above in `mobilerigd`
before they are single-quoted into the device's shell. `app` and `openUrl` are written to
the rig's audit log (time, action, target, result).

A device's log is read only while a viewer wants it. The app opens `/v1/stream?logs=0`, and sends `logs` when a
log window or an agent reads the log. A stream opened without it gets the log from the start, as an older app
expects; an older `mobilerigd` takes no notice of the query, never sends `logs` and must not be sent it. Asked for,
the log starts with up to its last 500 lines (a simulator's of the last 5 minutes, after a second or two), then comes in `log`
batches every 100 ms. When the device rotates or folds, the picture changes shape and the stream restarts at
the new size with a key frame. A simulator's picture turns after a `rotate` also when the app on
screen stays upright, and then shows that app sideways. A viewer that sends `log`, `notice`, `device`,
`drive` or `pace` is closed with `1008`.

An unknown `type`, an extra key, non-JSON, an oversized message or a binary one from the Mac closes
the socket with code `1008` (policy violation). A control frame over 125 bytes closes it with `1002`.

A peer can't make `mobilerigd` hold work or bytes without end. Of the `select`s sent while a device opens,
only the newest is acted on, and a rig opens at most 8 devices at once. A device takes 8 actions at once, running and waiting; further ones are
answered with an error `notice` and audited as failed. A connection with over 16 MiB unsent is closed.

## WebSocket `/v1/tunnel`

Lets a device reach a dev server on the Mac as its own `localhost`. The Mac opens every connection: it listens nowhere for this, and the rig never
names a port or an address to it.

1. The Mac opens `/v1/tunnel?port=8081`. `mobilerigd` listens on the rig's `127.0.0.1:8081`, never on another address, and sends
   `{ "type": "ready" }`. The port stays open as long as this WebSocket. The Mac sends no messages on it, only WebSocket pings.
2. A device connects to that port. `mobilerigd` sends `{ "type": "open", "id": "<32 lowercase hex>" }`.
3. Within 10 s the Mac opens `/v1/tunnel/<id>`, connects to the same port on its own loopback, and copies. An id is random and works once; any
   other answers `404`.
4. On that WebSocket each binary message is the next bytes of the connection, at most 65,536. An empty one says that this side has finished
   sending; the other may go on. When both have, the rig closes it with `1000`. Neither side reads faster than the other takes it.
   A connection is ended when either end takes nothing for 60 s once the buffers are full, as an app stopped in a debugger can.

- **Ports:** 1024 to 65535, but not the rig's own: 5037, 5554–5683, 7412, 7413 and 8554–8682, and none that a program on the rig already has.
- **At most** 8 ports, and 32 connections in all: further ones are closed at once.
- The same Mac opening the same port again takes it over, since the rig can be slow to notice a pulled cable. Another Mac is refused.
- **Silence:** `mobilerigd` ends any WebSocket it has heard nothing on for 120 s, so the Mac pings both kinds.
- **Closed by the rig:** `1000` when both sides have finished; `1011` when the device's connection was cut; `1001` when the rig ends it (it was
  paused, or the port was opened again); `1008` when a port is refused, for any message on a port's WebSocket and for a text one on a connection's. The
  reason is in words. An older `mobilerigd` answers `404`.
- **Audited** as `tunnel.open`, refusals included, and `tunnel.close` with the port, never what went through.
- **Devices:** a simulator shares the rig's loopback as it is. For each emulator and USB phone that is up, `mobilerigd` runs `adb reverse` for the open
  ports, within a few seconds of the port opening or the device being ready, and takes off what it set when the port closes.
- **`mobilerigd --local`** answers `ready` and does not listen: a simulator on that Mac already shares `localhost` with the dev server, which holds the
  port. Its emulators get `adb reverse` in the same way.
- **What it lets in:** while a port is open, any program on the rig, a build included, can talk to that dev server.

## WebSocket `/v1/git`

Lets a build read private GitHub repos through the Mac that started it. That Mac's SSH key never leaves it, and the rig has no way to ask for a
push. Only on a rig, which builds.

1. Before it asks for a build, the Mac opens `/v1/git?project=my-app&owners=org-one,org-two`: the GitHub owners that the project's files name, 1 to 20.
   `mobilerigd` sends `{ "type": "ready" }`. The Mac sends no messages on it, only WebSocket pings.
2. In a build, git runs `mobilerigd git-read` in place of ssh (`GIT_SSH_COMMAND`), which asks at a Unix socket (`~/.mobilerig/git.sock`, mode 0600, its
   caller's user checked). The socket is there only while a build runs. An `https://github.com/` address of an offered owner is read the same way.
3. `mobilerigd` sends `{ "type": "read", "id": "<32 lowercase hex>", "repo": "org-one/sdk" }`, without `.git`.
4. Within 10 s the Mac opens `/v1/git/<id>`, checks the owner again, runs `git-upload-pack` for that repo on `git@github.com` with its own ssh, and copies, in
   the pieces and with the endings of [`/v1/tunnel/<id>`](#websocket-v1tunnel). When it can't, it sends `{ "type": "failed", "why": "repo" }` (no such repo, or
   not for this account) or `"github"` (GitHub did not take its key). git prints the reason, and a build that fails has it in `error`.

- **Whose build:** only one of that project that the same Mac started. Another Mac's build is refused, and so is every other owner, host and git command.
- **Closed by the rig:** `1000` when no build of that project by that Mac is left; `1001` when the rig is paused or the Mac offers again; `1008` for a bad
  request, a pause or any message. An older `mobilerigd` answers `404`.
- **At most** 32 reads at once.
- **Audited** as `git.offer`, `git.close` and `git.read` with the project and the repo's name, never its owner.

## Settings files

Not a route: the app sends them with the source, over SSH, when the person has ticked them. It lists them first, each path ended by a zero byte, in
`projects/<project>.config`. `mobilerigd` deletes the listed files once no build of the project is waiting or running, after 15 minutes when no build
came, and when it starts. Their values are `<hidden>` in build logs. `clearsConfig` in `GET /v1/builds` says that it does so; the app sends none to a rig
that does not say it.

## A real phone's own hop

Not part of the contract above: both ends ship together in one app, so it has no version to keep. It is here
because four programs speak it. Numbers are big-endian. An unknown kind, an oversized length or a bad value
ends the connection.

**Video**, from the program on an Android phone, `mobilerig-iphone` and `mobilerigd sim`: the bytes `MRV1`,
then messages of a kind (1 byte), a length (4 bytes) and that many bytes, at most 8 MiB.

| Kind | Bytes |
| --- | --- |
| 1 size | width and height, 4 bytes each: before the first picture and after each turn |
| 2 config | SPS and PPS, Annex B |
| 3 key picture, 4 picture | one H.264 access unit, Annex B |

**Input**, to the program on an Android phone, on the same connection:

| Kind | Bytes after it |
| --- | --- |
| 1 touch | phase (0 down, 1 move, 2 up), finger (0 to 9), then x and y, 2 bytes each, as fractions of 65535 |
| 2 key | 1 down or 0 up, then Android's key code, 2 bytes |
| 3 text | a length, 2 bytes, at most 1200, then UTF-8 |
| 4 got a picture | none: said once for each picture that has arrived. When these come late, the phone lowers its picture's bit rate and holds new pictures back |

The program listens on an abstract local socket with a random name, reached by `adb forward`, takes one
connection, and only from `adb`'s own user (shell or root). It ends with the connection, or after 15 s if nobody comes.

## Refusals

What a refusal looks like, so a client knows what it is looking at.

| Where | Code | Meaning |
|---|---|---|
| Rig | `404` | No device by that name, or this rig has no device manager |
| Rig | `409` | The action cannot run: the device is not running, the rig is full, or `confirm` is needed |
| Rig | `415` | An install that is not an APK |
| Rig | `426` | `/v1/stream`, `/v1/tunnel` or `/v1/git` without a WebSocket upgrade |
| Stream | close `1008` | A malformed or unknown message, a message in the wrong direction, or too large |
| TLS | handshake fails | The peer is not pinned, or the rig is reached at an address its certificate does not name |

Refusals of privileged actions (a boot at the limit, a bad install) are also written to the
rig's audit log.
