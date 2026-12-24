---
name: mobilerig-design-system
description: MobileRig's visual rules for the Mac app (apps/mac), with Apple's system colours only (blue UI, green for Android and for success), system glass and Apple's guidelines. Use before touching any colour, icon, type, spacing, bar or motion in the app, when adding a screen or window, or when asked to retheme.
---

# MobileRig design system

**Apple's system colours only**, everywhere: no hue of our own. The app is system glass and follows Apple's
guidelines, not Ghost. The decisions, and what was turned down, are in `docs/PLAN.md`.

## Icon

A MacBook, a Mac mini under it and a slim phone cut into the MacBook's corner, drawn flat with no notch or island,
black on white with room around it (white on graphite in the dark icon style). Source in `design/app-icon/`:
`AppIcon.icon` (Icon Composer) and `MenuBarIcon.svg`, the menu bar template, which has no mini (its ports would not
show at 18 pt). Keep the phone slim: a wide one reads as an iPad. `docs/media/icon.png` is the README's copy, made
from the built app with `sips`. `docs/media/how-it-works.svg` uses the same system colours.

## The Mac app

Code in `apps/mac/Sources/MobileRig/`. Build to the boards under **Now** on the canvas and put your picture
beside the board before saying it matches.

**Before you propose a design**, read the canvas's **Archive** section and the "Turned down" section of
`docs/PLAN.md`. Don't offer one of those again unless the user asks. When a screen changes, redraw its **Now**
board and move the round's boards to **Archive**, titled built or turned down. Delete none.

**Colour**

- Take colours from SwiftUI (`.blue`, `.green`, `.orange`), never as hex: they differ in light and dark.
- One blue. Icons and bars say `.blue` themselves. The selected row's fill is the accent, which macOS draws.
- **No blue buttons**, filled or as words: the user found them bad. Never set `.tint` on a root view: it colours
  every button under it. An action on a device's row is a `RowButton` (its symbol on a soft grey rounded square,
  named in a tooltip and to VoiceOver); any other is the system's grey button with `.buttonBorderShape(.capsule)`.
  A way to another window ("All 10") is small grey text with a chevron.
- A coloured symbol gets `.exactColour()` (`Bars.swift`). Without it a sidebar's material brightens the symbol, and
  Apple's green comes out neon. Naming the right colour is not enough: measure it (the verify skill says how).
- Colour the symbol and keep the word grey (`Verdict`). A large fill in dark mode uses the colour's dimmer levels.
- Grey text is Apple's `.secondary`, also in light mode, where it measures 3.95:1 on white and misses the usual 4.5:1.
  The user's call (2026-12-23): it follows the system's Increase Contrast setting. Don't darken it by hand.
- Green is good or Android, yellow is high, red is bad. Good news always has a checkmark. No teal.

**Icons**

- SF Symbols as plain outlines (`.symbolRenderingMode(.monochrome)`). The default fills phone screens in halfway.
- In the side list, smaller than the system's size and all in one width (`SidebarIcon`): the user found the default too
  big. Mac symbols are far wider than phones, so they get a smaller size still.
- The selected row of the active window is filled with blue, so its icon turns white (`backgroundProminence`). A blue
  icon would vanish there.
- A power symbol means running, not a play triangle, which the user disliked.
- The side list stays short: the device pages, the projects, then Spare Mac and Settings at the foot. A new thing
  about the spare Mac is a tab on its page, not a row.

**Bars and lists**

- Every bar comes from `Bars.swift` (`PartsBar`, `DoneBar`, `WaitingBar`): a 6-point pill with no outline. Never the
  system's linear progress bar.
- A pane whose rows all arrive at once is a `ScrollView` with a stack, not a `List`, which cuts them to 24 points.
- In a side list the `.tag` goes last. A `.badge` outside it hides the tag, and the row can't be selected.
- The side list's foot (Spare Mac, Settings) is a second `List` stacked under the first. Not a `safeAreaInset`, which
  draws no backdrop so rows show through, and not a `safeAreaBar`, which greys them. Its height follows
  `sidebarRowSize`. A nil selection is a press on empty space: make the lists again, keep the page. Arrow keys don't
  cross between the two; Tab does.

**Adding and deleting**

- What adds something is in the toolbar's `+`, by which Mac it lands on. A new device is one sheet (`NewDeviceSheet`), the same on both Macs.
- Delete is in a row's own menu, never a button beside Boot. The rig's Devices page is the exception: making room is what it is for.
- A delete always asks, in the words of `DeleteWords`: what goes, how much it frees, and that it can't be undone. Never call a device empty
  unless its size was measured.
- What is on its way, or failed, is a row in the list (`AdditionRow`), not an alert.

**Empty and trouble states**

- Every empty page in a window is an `EmptyState` (not the menu bar panel or the pairing window): a symbol, what is missing, one line on what to do, at most one grey button.
- A spare Mac that is away never takes over a devices page: one banner, then this Mac's phones (`SpareAway.swift`).
  Nothing that removes the pairing is offered there.
- While it is away, speak for this Mac only ("No iPhone on this Mac"): "none" about a list nobody can ask is
  untrue, and nothing is installed from its old list.
- Until it has first answered it is being reached, not away.
- A state shown by itself is a shape and a colour (a check, a moon), never a coloured dot alone.

**Windows and words**

- Standard windows, toolbars and buttons, none of them prominent. Glass is for controls, never content. Text is
  13 pt by default and never under 10.
- A device's window is only the device. Its body is read from Xcode or the Android SDK at run time, never copied here.
- Say "Boot", never "Start". Show the rig's own names in words: "Fold", not `posture`.

## Reference

The canvas, with the app as it is under **Now** and everything older under **Archive**:
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab
