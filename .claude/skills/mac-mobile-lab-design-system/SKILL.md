---
name: mac-mobile-lab-design-system
description: mac-mobile-lab's visual rules, with Apple's system colours only (blue UI, green for Android and for success). The viewer and CLI are Ghost, from packages/design-tokens/tokens.css; the Mac app (apps/mac) is system glass and Apple's guidelines. Use before touching any colour, icon, type, spacing, bar or motion in the viewer, the CLI or the Mac app, when adding a screen or window, or when asked to retheme.
---

# mac-mobile-lab design system

**Apple's system colours only**, everywhere: no hue of our own in the viewer, the CLI or the Mac app.
There are two looks. The viewer and the CLI are Ghost (dark, monospace, hairlines, 8px radius, flat) with
the colours' dark-mode values. The Mac app is system glass and follows Apple's guidelines, not Ghost: see
**The Mac app** below. The decisions, and what was turned down, are in `docs/PLAN.md`.

## Source of truth (viewer and CLI)

`packages/design-tokens/tokens.css`. The viewer imports it; the CLI mirrors the same
hex values in its theme file. A token changes in both places in one commit.

## Colour rules

| Token                    | Value                 | Use for                                                      | Never for           |
| ------------------------ | --------------------- | ------------------------------------------------------------ | ------------------- |
| `--accent`               | `#0091ff`             | links, focus, selection, primary action, iOS tags            | body text           |
| `--android`              | `#30d158`             | Android device and job tags, the `[android]` recipe section  | generic UI          |
| `--success`              | `#30d158`             | passed and running-ok states, always with a check glyph      | use without a check |
| `--warning` / `--danger` | `#ffd600` / `#ff4245` | manual steps and warnings / failures and destructive actions | decoration          |

- Two-colour accents break Ghost's one-accent rule on purpose: the green carries
  information (Android, or success with its check). Do not add a third hue.
- Status is never colour alone: pair it with a glyph (✓ ✕) or a word.
- Selected state: `--accent-08` background plus an `--accent` border and text.
- Text contrast is at least 4.5:1 on `--bg`; `--dim` is the floor for small grey text.

## Icon

A phone in a viewfinder: `apps/viewer/src/icon.svg`, the one file behind the README, the dashboard
header, its loading screen and its browser tab. `docs/media/how-it-works.svg` holds a copy, since
GitHub won't load one SVG from another: change both together. It stays blue and white; never
recolour it green.

## Type, shape, motion (viewer and CLI)

IBM Plex Mono for body text, Martian Mono for display and wordmark. `--radius` is 8px
everywhere. No shadows: depth comes from `--bg` → `--panel` → `--line`. Only two
curves exist, `--ease-out` and `--ease-drawer`. Reduced motion keeps fades and drops
movement.

## The Mac app

Code in `apps/mac/Sources/MacMobileLab/`. Build to the chosen boards on the canvas (35 the panel, 36 its tabs,
37 All devices, 38 glass settings) and put your picture beside the board before saying it matches.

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
- Running is a power symbol, not a play triangle, which the user disliked.

**Bars and lists**

- Every bar comes from `Bars.swift` (`PartsBar`, `DoneBar`, `WaitingBar`): a 6-point pill with no outline. Never the
  system's linear progress bar.
- A pane whose rows all arrive at once is a `ScrollView` with a stack, not a `List`, which cuts them to 24 points.
- In a side list the `.tag` goes last. A `.badge` outside it hides the tag, and the row can't be selected.

**Windows and words**

- Standard windows, toolbars and buttons, none of them prominent. Glass is for controls, never content. Text is
  13 pt by default and never under 10.
- A device's window is only the device. Its body is read from Xcode or the Android SDK at run time, never copied here.
- Say "Boot", never "Start". Show the rig's own names in words: "Fold", not `posture`.

## Reference

The prototype screens (Pair, Devices, Builds) are on the plan canvas:
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab
