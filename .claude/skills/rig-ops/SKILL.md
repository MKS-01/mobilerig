---
name: rig-ops
description: Working with the two Macs (yours and the rig, joined by a Thunderbolt Bridge): reaching the rig, what the app installs there, its logs and builds, and macOS traps (openrsync, the _mobilerig user, simulators). Use before running anything on the rig or debugging the link.
---

# Rig operations

This session runs on the **Mac**. A command run here did not run on the rig.

## Reaching the rig

- Link: Thunderbolt Bridge (`bridge0`), static IPv4 with no router: rig `10.0.0.1/24`,
  Mac `10.0.0.2/24`. Reach it as `ssh rig-alpha` (the app writes the alias in
  `~/.mobilerig/rigs/rig-alpha.ssh`, included at the top of `~/.ssh/config`; a `HostName` the user set
  stays theirs). Plain `ssh` from the Mac runs on the rig with a minimal PATH: prefix
  `/opt/homebrew/bin`.
- If `10.0.0.1` stops answering, check the rig's bridge address first
  (`ifconfig bridge0`): macOS can drop back to a `169.254.x.x` link-local address,
  and the two subnets then can't reach each other.
- Pairing is done in the app, by the user, with a person at both keyboards (`mobilerig-setup`).
- SSH is for setup, updates and the source copy (rsync as `_mobilerig` into `/var/mobilerig/projects`).
  Runtime traffic goes through `mobilerigd`'s mutual TLS, never over SSH tunnels.

## What the app installs on the rig

- Once, as root, `apps/mac/Rig/system.sh`: the `_mobilerig` user, `/etc/sudoers.d/mobilerig` (the owner may run
  things as `_mobilerig`, nothing as root), no sleep on power, the cable's address, the launchd service,
  the command line tools and Homebrew.
- Then, run by the app on the rig: Bun (for builds that use it), JDK 17 and 21, Homebrew rsync, macmon,
  the Android tools, emulator and system image, a first AVD, and the server. More devices are made in the app (`docs/GUIDE.md`).
- Service `io.github.mks-01.mobilerig.mobilerigd` under launchd, as `_mobilerig`. The server is
  `mobilerigd`, in `/Library/Application Support/MobileRig/server`, with `mobilerig-android.jar` beside it, which it
  puts on a phone; `mobilerig-app-update` replaces both.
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
  `add` and `delete` exist for the rig's own window. A delete takes a person's data for good: that is theirs to press.
- **Reset…** in the app makes the two Macs forget each other. The tools, the devices and `_mobilerig` stay.

Never script around a macOS privacy prompt (TCC); tell the user which switch to flip.

## Moving a rig from mac-mobile-lab (renamed 2026-12-24)

The new app knows nothing of the old install: different user, service, folders, keys and bundle ID. It is a
fresh setup, not an update (`mobilerig-app-update` can't do it). Emulators and the data in them,
simulators, the Android SDK and build records start over.

1. **On the rig, with the old app still installed**, press **Reset…**. That takes every paired Mac's key off the
   rig (Reset on another Mac removes only that one), so the old server has no one to let in. The new app's Reset
   can't remove the old keys.
2. On the rig, before the new setup: stop the old service for good, stop what it leaves running (its adb server
   holds port 5037), and keep what can't be made again. A phone on the rig's USB trusts `_mml`'s adb key, and its
   screen can't be used to accept a new one.
   ```bash
   sudo launchctl disable system/io.github.mks-01.mac-mobile-lab.mmld
   sudo launchctl bootout system/io.github.mks-01.mac-mobile-lab.mmld
   sudo pkill -u _mml
   sudo sh -c 'umask 077; mkdir -p /var/root/adbkey-backup-mml && cp -p /var/mml/.android/adbkey* /var/root/adbkey-backup-mml/'
   sudo cp -p /var/mml/.mml/audit.log /var/root/mml-audit.log
   ```
3. `make app`, install `MobileRig.app` on both Macs, and set the rig up and pair as new (`mobilerig-setup`).
4. For the phone on the rig's USB, give `_mobilerig` the key and restart its adb and server:
   ```bash
   sudo sh -c 'mkdir -p /var/mobilerig/.android && cp -p /var/root/adbkey-backup-mml/adbkey* /var/mobilerig/.android/ && chown -R _mobilerig:_mobilerig /var/mobilerig/.android'
   sudo pkill -u _mobilerig adb
   sudo launchctl kickstart -k system/io.github.mks-01.mobilerig.mobilerigd
   ```
5. Once the devices open, the person removes the old things. On the rig: the `_mml` user and group,
   `/var/mml`, `/etc/sudoers.d/mml`, the old service's plist in `/Library/LaunchDaemons`,
   `/Library/Application Support/mac-mobile-lab`, `/opt/homebrew/share/mml` and the old app. On each Mac:
   `~/.mml` and its `Include` line in `~/.ssh/config`, the old app and its folder in Application Support.
   Never remove the adb key backups in `/var/root`.

An agent added to the old app is removed (`claude mcp remove mac-mobile-lab`) and added again as `mobilerig`.

## Leftovers from localSim (rig-alpha, 2026-12-20)

The project was localSim: user `_lsim`, home `/var/lsim`. Before removing anything of it, all of
these must hold:

- The phone on USB still opens after a restart of the rig. Its screen can't be used to accept a new
  adb key, so back up the key first: `sudo sh -c 'umask 077; mkdir -p /var/root/adbkey-backup &&
  cp -p /var/lsim/.android/adbkey* /var/root/adbkey-backup/'`.
- Each AVD has booted cold once: its snapshots and `hardware-qemu.ini` can still point at `/var/lsim`.
- A simulator opens.
- `ssh rig-alpha true` works with any `~/.lsim` `Include` line commented out of `~/.ssh/config`.
- The old audit log is kept: `sudo cp -p /var/lsim/.lsim/audit.log /var/root/lsim-audit.log`.

Then the user removes `_lsim`, `/var/lsim`, `/etc/sudoers.d/lsim` and `/Users/Shared/localsim` on the
rig, and `~/.lsim` on each Mac. Never remove `/var/root/adbkey-backup`.

## Builds

- Builds use `_mobilerig`'s own SDK, `/var/mobilerig/android-sdk`, seeded by the app's setup with the licences
  the owner accepted; Gradle downloads platforms and the NDK into it. The owner's SDK stays
  read-only to builds.
- Setup writes `/var/mobilerig/.gradle/gradle.properties`: where JDK 17 and 21 are, and a 10-minute idle
  limit for Gradle's daemon.
- Records, logs and APKs are in `/var/mobilerig/.mobilerig/builds`; sources in `/var/mobilerig/projects`.
- A first build downloads Gradle, dependencies and the NDK, so it is far slower than the next.
- Gradle's NDK download can stall for good (seen once, at 400 MB): check that
  `du -sk /var/mobilerig/android-sdk` still grows. If not, cancel, and copy the parts from the Mac's SDK
  (`rsync -aR ndk/<v> cmake/<v> build-tools/<v> platforms/<v>`, with
  `--rsync-path="cd /tmp && sudo -n -u _mobilerig /opt/homebrew/bin/rsync"`, into `/var/mobilerig/android-sdk/`).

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
