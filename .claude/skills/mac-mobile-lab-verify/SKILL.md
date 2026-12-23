---
name: mac-mobile-lab-verify
description: mac-mobile-lab's verify recipe, in tiers (static, unit + security-refusal tests, Swift helper and Mac app, run on the rig, latency), and how to check the Mac app's look and replace the installed copy. Use after any change before calling it done, and to grade a milestone against its acceptance list in docs/PLAN.md.
---

# Verify a mac-mobile-lab change

Run the tiers in order and report each as **passed**, **failed** or **skipped** (with the
reason). Never imply a skipped tier passed.

1. **Static:** `make check` (tsc in every workspace).
2. **Unit:** `make test` (`bun test`). A change to `packages/security`,
   `packages/protocol`, the proxy or `mmld` routes must keep the **refusal tests**
   green: an unpaired peer, a wrong Origin or Host, an oversized frame and an
   out-of-scope action are all rejected. A new control adds its own refusal test.
   Keep the suite lean: a change adds at most one test per new behaviour or refusal,
   extending an existing test where one fits. No case matrices or helper-by-helper tests.
3. **Swift:** `make helper` when `native/` changed. `make app-test` and `make app` when `apps/mac`
   changed, or when the protocol or `mmld` did: the app has its own copy of the message shapes and
   its own refusal tests for the pinned link. A change to how the app looks also needs
   **The Mac app's look**, below.
4. **Run it (manual handoff):** anything touching a device, the link or the stream runs
   on the rig. Deploy, start it, then stop and tell the user exactly what to open on the
   Mac and what they should see. Never drive the rig's devices blind.
   Two Macs on one rig is the same kind of handoff: `mml rig deploy --lan`, then say what to
   see. Each Mac opens a different device and both stay live; both opening the same device
   shows VIEW ONLY on the network Mac; `mml pin` on a third Mac is refused; the audit log
   names who booted what (`by`). Never claim it works without the second Mac.
   To screenshot or click through the viewer without the rig (a fake API behind
   `apps/cli/src/viewer-assets.ts`), use Playwright's `chrome-headless-shell`: the installed
   Chrome, headless, quits on its own after about 40 s.
5. **Latency:** for any change on the stream path, the user measures glass-to-glass
   before and after (stopwatch overlay + slow-motion phone video). Report both numbers;
   never estimate them.

## The Mac app's look

Building is not enough: colour, icon and selection faults have passed every test here. Draw the change and look at it.

- **Never open test windows on the user's screen.** Compile the app's views into a throwaway program in the scratchpad,
  with a window placed far off screen, and read it back by its window number.
- **Use made-up data** from a fake rig on 127.0.0.1: `createDaemon` in `apps/daemon/src/server.ts` with invented
  devices and throwaway keys, so the app's real requests meet the real server code.
- Draw dark, light, the smallest window size and the first launch.
- **Draw it as the active window too**, with `.environment(\.controlActiveState, .key)` and
  `.environment(\.appearsActive, true)`. Without them a tinted button draws grey here and blue for the user, which
  let blue buttons through. The selected side row still draws wrong off screen: ask for a screenshot of it.
- **Draw each empty state** (no devices, none running, a silent rig): a scroll view with no rows is only as wide
  as its scroll bar, and a message laid over it wraps a letter at a time.
- **Measure colours**, don't judge them by eye:
  `swift .claude/skills/mac-mobile-lab-verify/scripts/colours.swift shot.png`. It prints Apple's values, then the picture's.
  One step off is rounding.
- The menu bar panel's real glass only exists on the user's desktop. Ask for a screenshot, and say it is unchecked.

## Replacing the installed app

Ask first, every time. Then quit it by its bundle id and wait until it is gone, move the old copy aside instead of
deleting it, `ditto` in `apps/mac/dist/mac-mobile-lab.app`, check it with `codesign --verify --deep` and `diff -r`, and
open it with `open -g`. It is done when `lsof` shows the app connected to port 7412 and listening on none.
A change to the app alone needs no `mml rig deploy`.

## Grading a milestone

For a milestone, grade against exactly the numbered acceptance list in `docs/PLAN.md`,
then hand the diff to the `change-evaluator` agent (and `design-reviewer` for viewer or Mac app UI).
