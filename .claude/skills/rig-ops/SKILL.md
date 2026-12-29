---
name: rig-ops
description: Working with the two Macs (yours and the rig, joined by a Thunderbolt Bridge): reaching the rig, what the app installs there, its logs and builds, and macOS traps (openrsync, the _mobilerig user, simulators). Use before running anything on the rig or debugging the link.
---

# Rig operations

This session runs on the **Mac**. A command run here did not run on the rig.

## Reaching the rig

- Link: Thunderbolt Bridge (`bridge0`), static IPv4 with no router: rig `10.0.0.1/24`,
  Mac `10.0.0.2/24`. Reach it as `ssh rig-alpha` (the app writes the alias in
  `~/.mobilerig/rigs/rig-alpha.ssh`, included at the top of `~/.ssh/config`, with its cable address: it
  wins over an older `HostName` of the user's, and the app says the address itself). Plain `ssh` from the Mac runs on the rig with a minimal PATH: prefix
  `/opt/homebrew/bin`.
- If `10.0.0.1` stops answering, check the rig's bridge address first
  (`ifconfig bridge0`): macOS can drop back to a `169.254.x.x` link-local address,
  and the two subnets then can't reach each other.
- Pairing is done in the app, by the user, with a person at both keyboards (`mobilerig-setup`).
- SSH is for setup, updates and the source copy (rsync as `_mobilerig` into `/var/mobilerig/projects`).
  Runtime traffic goes through `mobilerigd`'s mutual TLS, never over SSH tunnels.
- A dev server on the Mac reaches the rig's devices the same way ("Dev-server tunnel", below).

## What the app installs on the rig

- `scripts/uninstall-rig.sh`, run on the rig, takes all of this off again. It deletes devices and builds: the person runs it.
- Once, as root, `apps/mac/Rig/system.sh`: the `_mobilerig` user, `/etc/sudoers.d/mobilerig` (the owner may run
  things as `_mobilerig`, nothing as root), no sleep on power, the cable's address, the launchd service,
  the command line tools and Homebrew.
- Then, run by the app on the rig: Bun, Corepack (with it Node, npm, Yarn and pnpm) and CocoaPods for builds, JDK 17 and 21, Homebrew rsync, macmon,
  the Android tools, emulator and system image, a first AVD, and the server. More devices are made in the app (`docs/GUIDE.md`).
- Service `io.github.mks-01.mobilerig.mobilerigd` under launchd, as `_mobilerig`. The server is
  `mobilerigd`, in `/Library/Application Support/MobileRig/server`, with `mobilerig-android.jar` beside it, which it
  puts on a phone; `mobilerig-app-update` replaces both.
- That service is `ProcessType` `Interactive`. Without it macOS runs the server, and the emulators it starts, as background work, and a
  touch takes about twice as long to show. `ps -o pri` tells: 31 or more is right, 20 is not. An emulator takes this from the server that booted it, so one that
  was already running stays slow until it is booted again. Simulators belong to Apple's own service; only their picture is made under ours. Builds are kept at 20 on purpose (`yields` in `Host/Child.swift`).
- Home `/var/mobilerig`. Logs: `ssh rig-alpha 'cd /tmp && sudo -n -u _mobilerig tail /var/mobilerig/mobilerigd.log'`; the audit log is
  `/var/mobilerig/.mobilerig/audit.log`, read the same way.
- With no Mac paired the server exits with "no pinned peers" and launchd retries every 10 s. That is expected.
- Emulators and simulators outlive the server. To stop them all, use **Kill all devices** in the rig's menu bar.
- **Pause** in the rig's app is the file `/var/mobilerig/.mobilerig/paused`: while it is there nothing boots or builds,
  also after a restart. `state.json` beside it says which Macs are connected and whether a build runs.
- `mobilerigd` shuts down a device left idle for 30 minutes (`--idle-minutes`). The time picked in the rig's app
  is kept in `/var/mobilerig/.mobilerig/idle-minutes` and wins; 0 is never.
- Android versions downloaded for new devices are in `/var/mobilerig/android-images`, not in the owner's SDK; an AVD's `config.ini` names its
  image by full path. `mobilerigd` deletes one with its last device, and what a stopped download left when it starts. Don't tidy it by hand.
- What each emulator and simulator last took is in `emulators.json` and `simulators.json` beside the audit log. The keys are hashes and
  simulator ids, not names.
- What is there and how big, without a paired Mac (it changes nothing; `catalog` says what can be made):
  ```bash
  ssh rig-alpha 'cd /tmp && sudo -n -H -u _mobilerig "/Library/Application Support/MobileRig/server/mobilerigd" devices list'
  ```
  `add` and `delete` exist for the rig's own panel. A delete takes a person's data for good: that is theirs to press.
- **Reset…** in the app's Settings makes the two Macs forget each other. The tools, the devices and `_mobilerig` stay.

Never script around a macOS privacy prompt (TCC); tell the user which switch to flip.

## Builds

- Builds use `_mobilerig`'s own SDK, `/var/mobilerig/android-sdk`, seeded by the app's setup with the licences
  the owner accepted; Gradle downloads platforms and the NDK into it. The owner's SDK stays
  read-only to builds.
- Setup writes `/var/mobilerig/.gradle/gradle.properties`: where JDK 17 and 21 are, and a 10-minute idle
  limit for Gradle's daemon.
- Records, logs and APKs are in `/var/mobilerig/.mobilerig/builds`; sources in `/var/mobilerig/projects`.
- `projects/<name>.files` lists what the app last sent, `<name>.config` the settings files among them (`.env` and the like). `mobilerigd` deletes those after the builds
  and keeps their names in `<name>.config.gone`.
- `~/.mobilerig/git.sock` is there while a build runs: its git asks there for private repos, which the Mac that started it reads (`Builds/GitReads.swift`).
- `mobilerigd` fetches the Gradle a project pins with curl before the build (`Builds/GradleWrapper.swift`): `gradlew` tries one address of the download host, and fails when it is dead.
- A first build downloads Gradle, dependencies and the NDK, so it is far slower than the next.
- Gradle's NDK download can stall for good (seen once, at 400 MB): check that
  `du -sk /var/mobilerig/android-sdk` still grows. If not, cancel, and copy the parts from the Mac's SDK
  (`rsync -aR ndk/<v> cmake/<v> build-tools/<v> platforms/<v>`, with
  `--rsync-path="cd /tmp && sudo -n -u _mobilerig /opt/homebrew/bin/rsync"`, into `/var/mobilerig/android-sdk/`).

## Dev-server tunnel

- Switched on per port in **Ports** on the Mac. `mobilerigd` then listens on the rig's `127.0.0.1:<port>` and the Mac connects out: it opens no port.
  The messages are in `docs/PROTOCOL.md`, the code in `Daemon/Tunnel.swift` and `Android/Reverse.swift`.
- Simulators share the rig's loopback. Emulators and USB phones get `adb reverse`, asked for again every 30 s; one that another tool set is left alone.
- "Port N is in use on this rig" is a program there: `ssh rig-alpha lsof -nP -iTCP:<port> -sTCP:LISTEN` shows the owner's, and the same through
  `sudo -n -u _mobilerig` shows the devices' and builds'.
- The audit log has `tunnel.open`, refusals too, and `tunnel.close`.

## Traps

- **Simulators as `_mobilerig`:** `cd /tmp && sudo -n -u _mobilerig env HOME=/var/mobilerig
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl …`. Without `sudo` you
  get the owner's device set. `xcode-select` may point at the Command Line Tools, so always
  set `DEVELOPER_DIR`.
- macOS ships **openrsync**, not GNU rsync. The app sends source from the Mac with `/usr/bin/rsync`
  and the rig receives it with Homebrew's, by full path. openrsync gives up on a link to nothing.
- Builds and emulators run as `_mobilerig`, never as the owner or root. A command that needs
  the owner's keychain or home folder is a design bug.
- A real phone's trust is `_mobilerig`'s adb key (`~_mobilerig/.android/adbkey`). A phone whose
  screen can't be used can't accept a new prompt, so never delete that folder or run adb as a
  different user against it.
- **An emulator ignores a small `hw.ramSize`:** it takes at least 2.5 GB, or 4 GB for a screen from about 1280x2856, whatever its Android version.
- `avdmanager` makes an AVD only from an image inside the SDK it belongs to, and needs Java (`JAVA_HOME`).
- Emulator adb has no authentication: never expose its port on a network interface.
- Keep emulator boots and cold Gradle builds to the minimum; they are slow on the rig too.
