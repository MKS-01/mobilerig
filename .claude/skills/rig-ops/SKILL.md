---
name: rig-ops
description: Working with the two Macs (yours and the rig, joined by a Thunderbolt Bridge): reaching the rig, what the app installs there, its logs and builds, and macOS traps (openrsync, the _mml user, simulators). Use before running anything on the rig or debugging the link.
---

# Rig operations

This session runs on the **Mac**. A command run here did not run on the rig.

## Reaching the rig

- Link: Thunderbolt Bridge (`bridge0`), static IPv4 with no router: rig `10.0.0.1/24`,
  Mac `10.0.0.2/24`. Reach it as `ssh rig-alpha` (the app writes the alias in
  `~/.mml/rigs/rig-alpha.ssh`, included at the top of `~/.ssh/config`; a `HostName` the user set
  stays theirs). Plain `ssh` from the Mac runs on the rig with a minimal PATH: prefix
  `/opt/homebrew/bin`.
- If `10.0.0.1` stops answering, check the rig's bridge address first
  (`ifconfig bridge0`): macOS can drop back to a `169.254.x.x` link-local address,
  and the two subnets then can't reach each other.
- Pairing is done in the app, by the user, with a person at both keyboards (`mac-mobile-lab-setup`).
- SSH is for setup, updates and the source copy (rsync as `_mml` into `/var/mml/projects`).
  Runtime traffic goes through `mmld`'s mutual TLS, never over SSH tunnels.

## What the app installs on the rig

- Once, as root, `apps/mac/Rig/system.sh`: the `_mml` user, `/etc/sudoers.d/mml` (the owner may run
  things as `_mml`, nothing as root), no sleep on power, the cable's address, the launchd service,
  the command line tools and Homebrew.
- Then, run by the app on the rig: Bun (for builds that use it), JDK 17 and 21, Homebrew rsync, macmon,
  scrcpy-server (pinned), the Android tools, emulator and system image, one AVD, and the server.
- Service `io.github.mks-01.mac-mobile-lab.mmld` under launchd, as `_mml`. The server is one program,
  `mmld`, in `/Library/Application Support/mac-mobile-lab/server`; `mac-mobile-lab-app-update` replaces it.
- Home `/var/mml`. Logs: `ssh rig-alpha 'cd /tmp && sudo -n -u _mml tail /var/mml/mmld.log'`; the audit log is
  `/var/mml/.mml/audit.log`, read the same way.
- With no Mac paired the server exits with "no pinned peers" and launchd retries every 10 s. That is expected.
- Emulators and simulators outlive the server. To stop them all, use **Kill all devices** in the rig's menu bar.
- **Pause** in the rig's app is the file `/var/mml/.mml/paused`: while it is there nothing boots or builds,
  also after a restart. `state.json` beside it says which Macs are connected and whether a build runs.
- `mmld` shuts down a device left idle for 30 minutes (`--idle-minutes`). The time picked in the rig's app
  is kept in `/var/mml/.mml/idle-minutes` and wins; 0 is never.
- **Reset…** in the app makes the two Macs forget each other. The tools, the devices and `_mml` stay.

Never script around a macOS privacy prompt (TCC); tell the user which switch to flip.

## Leftovers from before the rename (rig-alpha, 2026-12-20)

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

- Builds use `_mml`'s own SDK, `/var/mml/android-sdk`, seeded by the app's setup with the licences
  the owner accepted; Gradle downloads platforms and the NDK into it. The owner's SDK stays
  read-only to builds.
- Setup writes `/var/mml/.gradle/gradle.properties`: where JDK 17 and 21 are, and a 10-minute idle
  limit for Gradle's daemon.
- Records, logs and APKs are in `/var/mml/.mml/builds`; sources in `/var/mml/projects`.
- A first build downloads Gradle, dependencies and the NDK, so it is far slower than the next.
- Gradle's NDK download can stall for good (seen once, at 400 MB): check that
  `du -sk /var/mml/android-sdk` still grows. If not, cancel, and copy the parts from the Mac's SDK
  (`rsync -aR ndk/<v> cmake/<v> build-tools/<v> platforms/<v>`, with
  `--rsync-path="cd /tmp && sudo -n -u _mml /opt/homebrew/bin/rsync"`, into `/var/mml/android-sdk/`).

## Traps

- **Simulators as `_mml`:** `cd /tmp && sudo -n -u _mml env HOME=/var/mml
  DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl …`. Without `sudo` you
  get the owner's device set. `xcode-select` may point at the Command Line Tools, so always
  set `DEVELOPER_DIR`.
- macOS ships **openrsync**, not GNU rsync. The app sends source from the Mac with `/usr/bin/rsync`
  and the rig receives it with Homebrew's, by full path. openrsync gives up on a link to nothing.
- Builds and emulators run as `_mml`, never as the owner or root. A command that needs
  the owner's keychain or home folder is a design bug.
- A real phone's trust is `_mml`'s adb key (`~_mml/.android/adbkey`). A phone whose
  screen can't be used can't accept a new prompt, so never delete that folder or run adb as a
  different user against it.
- Emulator adb has no authentication: never expose its port on a network interface.
- Keep emulator boots and cold Gradle builds to the minimum; they are slow on the rig too.
