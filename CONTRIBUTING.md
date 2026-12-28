# Contributing

Issues and pull requests are welcome. Report a security problem through
[private vulnerability reporting](https://github.com/MKS-01/mobilerig/security/advisories/new), never a public issue. For a large change, open an issue first.

## Set up

You need an Apple silicon Mac and Xcode 26 or later (27 for the real iPhone's screen). A second Mac is
only needed to try changes on real devices ([Get started](README.md#get-started)).

```bash
make check                          # builds the rig server and shared/ with their tests, and the personal-details scan
make test                           # the server's tests and shared/'s
make app                            # the Mac app, with the server inside it
make app-test                       # the app's tests
make phone-test                     # the iPhone stream's tests
make android-test                   # the Android phone program's tests; needs the Android SDK and a Kotlin compiler
```

## Rules

- **Framework-blind.** No code path may depend on React Native, Flutter or another app framework.
- **Security.** Don't weaken any security rule in [CLAUDE.md](CLAUDE.md), even behind a debug flag. A
  new security control comes with a test that shows the refusal.
- **The wire contract only grows** within a protocol version. A change to `server/Sources/Server/Daemon/Wire.swift`
  or to `apps/mac/Sources/MobileRigSetup/PairMessages.swift` updates [PROTOCOL.md](docs/PROTOCOL.md) in the same commit.
- **No personal details** in code, tests, logs or screenshots. Name sample machines `rig-alpha`,
  `mac-bravo` and so on.
- **Stream changes are measured.** Report the delay before and after, from a real run.
- Keep tests few: one per behaviour or refusal.

The file map and the rest of the rules are in [CLAUDE.md](CLAUDE.md).

## Pull requests

Write commit subjects as short commands ("Add Android debug builds"). Say what changed and what you
checked, including anything you could not run.

Contributions are under the [Apache License 2.0](LICENSE).
