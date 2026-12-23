---
name: mac-mobile-lab-verify
description: mac-mobile-lab's verify recipe, in tiers (static, unit + security-refusal tests, Swift helper and Mac app, run on the rig, latency), and how to check the Mac app's look. Use after any change before calling it done, and to grade a milestone against its acceptance list in docs/PLAN.md.
---

# Verify a mac-mobile-lab change

Run the tiers in order and report each as **passed**, **failed** or **skipped** (with the
reason). Never imply a skipped tier passed.

1. **Static:** `make check` (tsc in every workspace, Biome, the personal-details scan).
2. **Unit:** `make test` (`bun test`). A change to `server/packages/security`, `server/packages/protocol` or `mmld`
   routes must keep the **refusal tests** green: an unpaired peer, an oversized frame and an
   out-of-scope action are all rejected. Pairing's refusals are Swift tests, in tier 3. A new control
   adds its own refusal test.
   Keep the suite lean: a change adds at most one test per new behaviour or refusal,
   extending an existing test where one fits. No case matrices or helper-by-helper tests.
3. **Swift:** `make helper` and `make helper-test` when `native/` changed, then `make test` again: the encoder's test is skipped
   without a build. `make app-test` and `make app` when `apps/mac`
   changed (pairing included), or when the protocol or `mmld` did: the app has its own copy of the message shapes and
   its own refusal tests for the pinned link. A change to how the app looks also needs
   **The Mac app's look**, below.
4. **Run it (manual handoff):** anything touching a device, the link or the stream runs
   on the rig. Update both Macs (`mac-mobile-lab-app-update`), then stop and tell the user exactly what to
   open and what they should see. Never drive the rig's devices blind.
   Two Macs on one rig is the same kind of handoff. Never claim it works without the second Mac.
5. **Latency:** for any change on the stream path, the user measures glass-to-glass
   before and after (stopwatch overlay + slow-motion phone video). Report both numbers;
   never estimate them.

## The Mac app's look

Building is not enough: colour, icon and selection faults have passed every test here. Draw the change and look at it.

- **Never open test windows on the user's screen.** Compile the app's views into a throwaway program in the scratchpad,
  with a window placed far off screen, and read it back by its window number.
- **Use made-up data** from a fake rig on 127.0.0.1: `createDaemon` in `server/daemon/src/server.ts` with invented
  devices and throwaway keys, so the app's real requests meet the real server code.
- Draw dark, light, the smallest window size and the first launch.
- **Draw it as the active window too**, with `.environment(\.controlActiveState, .key)` and
  `.environment(\.appearsActive, true)`. Without them a tinted button draws grey here and blue for the user, which
  let blue buttons through. The selected side row still draws wrong off screen: ask for a screenshot of it.
- **Draw each empty state** (no devices, none running, a silent rig): a scroll view with no rows is only as wide
  as its scroll bar, and a message laid over it wraps a letter at a time.
- **Draw the side list crowded:** many projects, the smallest window and Large sidebar icons. Text has drawn through
  its foot, and a fixed height has cut a row.
- **Measure colours**, don't judge them by eye:
  `swift .claude/skills/mac-mobile-lab-verify/scripts/colours.swift shot.png`. It prints Apple's values, then the picture's.
  One step off is rounding.
- The menu bar panel's real glass only exists on the user's desktop. Ask for a screenshot, and say it is unchecked.

## Replacing the installed app

Ask first, every time, then follow `mac-mobile-lab-app-update`: it covers both Macs and the rig's server copy.
On this Mac it is done when `lsof` shows the app connected to port 7412 and listening on none.

## Grading a milestone

For a milestone, grade against exactly the numbered acceptance list in `docs/PLAN.md`,
then hand the diff to the `change-evaluator` agent (and `design-reviewer` for Mac app UI).
