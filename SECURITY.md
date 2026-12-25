# Security

## Report a flaw

Use [private vulnerability reporting](https://github.com/MKS-01/mobilerig/security/advisories/new).
Please don't open a public issue or pull request for a security problem.

Say what you did, what happened and which commit you were on. Leave out personal details from logs:
serial numbers, host names, user names and IP addresses.

This is a pre-alpha project kept by one person, so no response time is promised. Fixes go to `main`;
there are no releases to patch.

## What counts

The rig runs shell commands from your projects, so **anyone who controls its service (`mobilerigd`) has a
shell on that Mac**. These are the promises to break:

- Only paired Macs connect. Every connection is mutual TLS 1.3 with pinned keys.
- The one exception is pairing, which opens only when started at the rig, for 2 minutes, and needs
  the code typed there.
- Wireless is off until someone switches it on at the rig. While it is on, `mobilerigd` also listens on the rig's own private
  Wi-Fi address, so others on that network can reach the port, but only a paired Mac's pinned certificate gets past the
  TLS 1.3 handshake. Pairing itself is never offered there.
- Otherwise `mobilerigd` listens on a bridge interface (the Thunderbolt link) or loopback only, and refuses Wi-Fi and
  Ethernet addresses.
- The Mac app connects to the rig it was paired with and, if you pair one, to your phone. For an
  Android phone it runs your Mac's `adb`, which takes commands on loopback only but listens for mDNS
  (UDP 5353) on your local network to find the phone.
- On the Mac you work on, the app opens no port on your network. For that Mac's own emulators and simulators it starts
  `mobilerigd` on loopback, which takes only the app, with pinned keys of its own, builds nothing and ends with the app.
  The other port it opens is while a real iPhone's window is
  open: UDP on your Mac's end of Apple's own encrypted tunnel to that phone, hearing only the phone.
- adb and emulator ports stay on the rig's loopback.
- AI agents reach the app only through a Unix socket that only your user account can open, never a network
  port, and only while you have switched it on. A real phone gets no logs, rotation, start or stop through
  it, and no tool makes or deletes a device, or runs a build or a command.
- On the rig, devices and builds run as a separate user, never as the owner or root. On the Mac you work on, its own
  devices run as you, as they do from Xcode and Android Studio.
- Messages over the wire are checked for shape and size.
- An Android version is downloaded from Google only, over HTTPS, checked against the checksum in Google's list, and only
  under terms accepted at the rig.
- Logs and error messages don't carry personal details.

## Known limits

These are known, so no need to report them. A way to get further than described is worth reporting.

- A build runs your project's own scripts as the same user as `mobilerigd`. They can read the rig's key
  and edit the audit log. Build only code you trust.
- Every paired Mac can do everything: there are no per-Mac permissions yet.
- Something on the Thunderbolt link, or a program on the rig, that opens thousands of connections a
  second can keep a paired Mac out while it does.
- That checksum is SHA-1, the only one Google's list has, and the list comes from the same server. HTTPS to Google is
  what protects a download.
- Any paired Mac can delete any emulator or simulator on the rig, with its data. The app asks first; the rig only checks that
  it is the same device.
- The app copies a project's source to the rig over SSH, which `mobilerigd` does not check or audit.
- **Pause** on the rig is for freeing its memory, not for shutting a Mac out: a paired Mac has an SSH
  login to the rig and can lift it. To shut one out, use **Reset…** on the rig.
- A phone on Wi-Fi is paired and reached by Android's own `adb`. The app lists every Wi-Fi phone that
  `adb` is connected to, and any program on your Mac can use that connection. To end it, forget your
  Mac under Wireless debugging on the phone. Nothing about a phone is written to the rig's audit log.
- An app in **droidsim** is a program on your Mac, not in a virtual device. macOS's sandbox keeps it from reading your home folder and other
  disks, from changing anything but its own data and temporary files, and from the keychain, the clipboard, `adb`, terminals, and other programs' memory and environment. It can still use the network
  and servers on this Mac, read files outside your home folder that anyone may read, see which programs run, and reach other programs' temporary files and
  the cache all droidsim apps share. Its picture comes through memory it shares with MobileRig, which checks each one's size and place first. Google's `apksim`, which runs it, is new and undocumented. Use it for apps you built or trust.
- A real iPhone is paired and trusted by Apple's own tools (Device Hub, `devicectl`), which any
  program on your Mac can use too. Its screen and touch use private parts of Apple's CoreDevice,
  which an Xcode update can change. Nothing about it is written to the rig's audit log.
- While agent access is on, any program running as you can use it: see your devices' screens, type, and
  install apps. Settings lists the last 100 actions until you quit; nothing else keeps them, so it is not a
  record to rely on afterwards.
- A screen or log an agent reads can hold text meant to mislead it. The app marks log lines as data, but
  cannot make an agent ignore them.
- On an Android phone, `adb` starts a small program that comes with the app. It answers only `adb`'s own user on
  the phone, never another app, runs only while the phone's window is open, and nothing is installed.

The reasoning is in the [decision log](docs/PLAN.md) and the wire contract in
[PROTOCOL.md](docs/PROTOCOL.md).
