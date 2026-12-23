# Security

## Report a flaw

Use [private vulnerability reporting](https://github.com/MKS-01/mac-mobile-lab/security/advisories/new).
Please don't open a public issue or pull request for a security problem.

Say what you did, what happened and which commit you were on. Leave out personal details from logs:
serial numbers, host names, user names and IP addresses.

This is a pre-alpha project kept by one person, so no response time is promised. Fixes go to `main`;
there are no releases to patch.

## What counts

The rig runs shell commands from your projects, so **anyone who controls its service (`mmld`) has a
shell on that Mac**. These are the promises to break:

- Only paired Macs connect. Every connection is mutual TLS 1.3 with pinned keys.
- The one exception is pairing, which opens only when started at the rig, for 2 minutes, and needs
  the code typed there.
- `mmld` listens on the Thunderbolt link only, unless you turn on the network with `--lan`.
- Your browser never holds the rig's keys. A web page you visit must not be able to act through the
  `mml` proxy on your Mac.
- The Mac app connects only to the rig it was paired with, and opens no port on your Mac.
- adb and emulator ports stay on the rig's loopback.
- Devices and builds run as a separate user, never as the owner or root.
- Messages over the wire are checked for shape and size.
- Logs and error messages don't carry personal details.

## Known limits

These are known, so no need to report them. A way to get further than described is worth reporting.

- A build runs your project's own scripts as the same user as `mmld`. They can read the rig's key
  and edit the audit log. Build only code you trust.
- Every paired Mac can do everything: there are no per-Mac permissions yet.
- `mml build` or the Mac app copies source to the rig over SSH, which `mmld` does not check or audit.

The reasoning is in the [decision log](docs/PLAN.md) and the wire contract in
[PROTOCOL.md](docs/PROTOCOL.md).
