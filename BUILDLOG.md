# Build log

## 2026-12-24: Own phone code works on real phones, merged

**Tried:** replacing scrcpy, baguette and ios-remote-screen with our own code (Kotlin program on Android, Swift for the iPhone), then
running it on a real Galaxy S22 and iPhone 13 mini. Both work. Merged into `main`; the measurements are in `docs/PLAN.md`.

**Surprised:**
- CoreDevice's error 9005 blames a missing client name, but the fault was a session ID sent as text instead of a UUID. Device Hub's own requests,
  in the Mac's log, showed the answer.
- An iPhone gives its screen to the newest program that asks. A test beside the app's open window makes both freeze about every 12 s.
- An enum without cases in a hand-written interface crashes release builds only.
- The Android lag was this Mac's Wi-Fi stalling while a video streamed, plus one skipped picture shown 100 ms late.

**Next:** light simulators, at the top of `docs/PLAN.md`: agreed with the user, measured, not built.

**Left open** (true when written; check `git status` first):
- Not tried: an Android phone on the rig's USB. `~/Desktop/rig-move.sh` may need a second run on the rig first.
- Later: our own wireless protocol.
- Old rig leftovers from before the rename: rig-ops, step 5.

## 2026-12-24: Renamed to MobileRig

**Tried:** renaming mac-mobile-lab to MobileRig everywhere: app, modules, server, rig user and paths, skills,
canvas, README poster, GitHub repo and local folder. It's on `main` and pushed. All `make` targets passed after
the module rename; only `make check` has run since the folder rename. Nothing has run on the rig under the new
name. Own iPhone stream code and Android program are planned for later (top of `docs/PLAN.md`). Earlier today the
rig's server moved to Swift (also in the plan).

**Surprised:**
- `Reset.swift` cut a hard-coded four characters off the old `mml-` prefix. Only the tests caught the rename.
- The first move steps for the rig missed that the old service leaves its `adb` server holding port 5037, and
  that Reset on a client Mac removes only that Mac.
- SwiftPM and Gradle output hold full paths, so it had to be cleared when the folder was renamed.
- The first GitHub rename didn't save. `gh api repos/<owner>/<old-name>` shows what the repo is called now.

**Next:** move to the new app. On the rig, with the old app still installed, press **Reset…**, then follow
"Moving a rig from mac-mobile-lab" in `.claude/skills/rig-ops/SKILL.md`: `make app`, install on both Macs, pair
as new (`mobilerig-setup`). Then open a device and run `make latency`.

**Left open** (true when written; check `git status` first):
- `mksbrew`: branch `rename-mobilerig` (`faa41dc`) is not merged or pushed, `mobilerig.mksbrew.dev` isn't set up,
  and the page text still describes the removed browser viewer. The GitHub repo's website field has the old domain.
- The global harness rules still use the old project and skill names.
- GitHub shows the repo as private, while `CLAUDE.md` says it's public.
- The local `rename-mobilerig` branch here is merged and can be deleted.
