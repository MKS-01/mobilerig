# Contributing

Issues and pull requests are welcome. For a security problem, follow [SECURITY.md](SECURITY.md)
instead. For a large change, open an issue first: some ideas are already recorded as rejected in the
[decision log](docs/PLAN.md).

## Set up

You need an Apple silicon Mac and Xcode 26 or later (27 for the real iPhone's screen). A second Mac is
only needed to try changes on real devices ([Get started](README.md#get-started)).

```bash
make check                          # builds the rig server with its tests, and the personal-details scan
make test                           # the server's tests
make app                            # the Mac app, with the server inside it
make app-test                       # the app's tests
make phone-test                     # the iPhone stream's tests
make android-test                   # the Android phone program's tests; needs the Android SDK and a Kotlin compiler
```

## Rules

- **Framework-blind.** No code path may depend on React Native, Flutter or another app framework.
- **Security.** Don't weaken any promise in [SECURITY.md](SECURITY.md), even behind a debug flag. A
  new security control comes with a test that shows the refusal.
- **The wire contract only grows** within a protocol version. A change to `server/Sources/Server/Daemon/Wire.swift`
  updates [PROTOCOL.md](docs/PROTOCOL.md) in the same commit.
- **No personal details** in code, tests, logs or screenshots. Name sample machines `rig-alpha`,
  `mac-bravo` and so on.
- **Stream changes are measured.** Report the delay before and after, from a real run.
- Keep tests few: one per behaviour or refusal.

The file map and the rest of the rules are in [CLAUDE.md](CLAUDE.md).

## Pull requests

Write commit subjects as short commands ("Add Android debug builds"). Say what changed and what you
checked, including anything you could not run.

Contributions are under the [Apache License 2.0](LICENSE).
