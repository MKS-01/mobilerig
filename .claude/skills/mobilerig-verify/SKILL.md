---
name: mobilerig-verify
description: MobileRig's verify recipe, in tiers (static, unit + security-refusal tests, Mac app, run on the rig, latency), and how to check the Mac app's look. Use after any change before calling it done, and to grade a milestone against its acceptance list in .mobilerig/PLAN.md.
---

# Verify a MobileRig change

Run the tiers in order and report each as **passed**, **failed** or **skipped** (with the
reason). Never imply a skipped tier passed.

**The user runs the tests and the latency runs**: they load the Mac heavily. Build, hand over the exact command and what a pass looks like, and
report the tier as skipped until they give the result.

1. **Static:** `make check` (the server, `shared/` and their tests build; the personal-details scan).
2. **Unit:** `make test`. A change to `shared/` (`Keys.swift` above all), `TLS.swift`, `HTTP.swift`, `Tunnel.swift`, `Wire.swift` or a route must keep the
   **refusal tests** green: an unpaired peer, an oversized frame and an out-of-scope action are all
   rejected. A new control adds its own refusal test.
   Keep the suite lean: a change adds at most one test per new behaviour or refusal,
   extending an existing test where one fits. No case matrices or helper-by-helper tests.
3. **App:** `make app-test` and `make app` when `apps/mac` or `shared/` changed (pairing included), or when the wire or
   `mobilerigd` did: the app has its own copy of the message shapes and its own refusal tests for the pinned
   link, run against the real `mobilerigd`. `make android-test` when `native/mobilerig-android` changed, `make phone-test` when `native/mobilerig-iphone` changed. A change to how
   the app looks also needs **The Mac app's look**, below.
4. **Run it (manual handoff):** anything touching a device, the link or the stream runs
   on the rig. Update both Macs (`mobilerig-app-update`), then stop and tell the user exactly what to
   open and what they should see. Never drive the rig's devices blind.
   Never make or delete a device on the rig to test: use an empty home on this Mac, where simulators are still your own real ones, so
   delete only what the test made: `HOME=<empty folder> server/.build/debug/mobilerigd devices list --home <folder>/.mobilerig --sdk <sdk>`.
   An emulator started with another `HOME` refuses this Mac's `adb`: look for "Boot completed" in its output.
   Two Macs on one rig is the same kind of handoff. Never claim it works without the second Mac.
   For a change to the dev-server tunnel, the user turns on a port's switch in **Ports**, opens a debug app that loads from `localhost` on an emulator and
   on a simulator of the rig, and edits a file. Then the switch goes off, and a reload fails.
5. **Latency:** for any change on the stream path, `make latency` (touch to changed frame) before and
   after, and the user measures glass-to-glass (stopwatch overlay + slow-motion phone video). Report both numbers;
   never estimate them.

## The Mac app's look

Building is not enough: colour, icon and selection faults have passed every test here. Draw the change and look at it.

- **Never open test windows on the user's screen.** Compile the app's views into a throwaway program in the scratchpad,
  with a window placed far off screen, and read it back by its window number.
- **Use made-up data** from a fake rig on 127.0.0.1: a throwaway program that imports the `Server` library and
  starts `Daemon` with a `DeviceManager` of invented devices and throwaway keys (`Tests/ServerTests/Support.swift`
  has both), so the app's real requests meet the real server code.
- **A drawing program with the app's own name reads the user's settings**, and so asks the real rig and lists real phones. Empty `RigModel.poll()` in
  the copy, or its made-up list is replaced within a second.
- Draw dark, light and the first launch.
- **Draw it as the active window too**, with `.environment(\.controlActiveState, .key)` and
  `.environment(\.appearsActive, true)`. Without them a tinted button draws grey here and blue for the user, which
  let blue buttons through.
- **Draw each empty state** (no devices, none running, a silent rig): a scroll view with no rows is only as wide
  as its scroll bar, and a message laid over it wraps a letter at a time.
- **Draw the panel crowded:** many devices, cards and additions at once, and the wide project page.
- **Measure colours**, don't judge them by eye:
  `swift .claude/skills/mobilerig-verify/scripts/colours.swift shot.png`. It prints Apple's values, then the picture's.
  One step off is rounding.
- The menu bar panel's real glass only exists on the user's desktop. Ask for a screenshot, and say it is unchecked.

## Replacing the installed app

Follow `mobilerig-app-update`, which says when to ask: it covers both Macs and the rig's server copy.
On this Mac it is done when `lsof` shows the app connected to port 7412 and listening on none.

## Grading a milestone

For a milestone, grade against exactly the numbered acceptance list in `.mobilerig/PLAN.md`,
then hand the diff to the `change-evaluator` agent (and `design-reviewer` for Mac app UI).
