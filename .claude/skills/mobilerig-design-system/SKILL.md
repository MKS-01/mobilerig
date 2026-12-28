---
name: mobilerig-design-system
description: MobileRig's visual rules for the Mac app (apps/mac), with Apple's system colours only (blue UI, green for Android and for success), system glass and Apple's guidelines. Use before touching any colour, icon, type, spacing, bar or motion in the app, when adding a screen or window, or when asked to retheme.
---

# MobileRig design system

**Apple's system colours only**, everywhere: no hue of our own. The app is system glass and follows Apple's
guidelines, not Ghost. The reasons, and what was turned down, are in the private plan, `.mobilerig/PLAN.md`,
where a checkout has it.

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
`.mobilerig/PLAN.md`. Don't offer one of those again unless the user asks. When a screen changes, redraw its **Now**
board and move the round's boards to **Archive**, titled built or turned down. Delete none.

**Colour**

- Take colours from SwiftUI (`.blue`, `.green`, `.orange`), never as hex: they differ in light and dark.
- One blue. Icons and bars say `.blue` themselves. The selected row's fill is the accent, which macOS draws.
- **No blue buttons**, filled or as words: the user found them bad. The chosen part of a switch is grey too (`.panelSwitch()`, 2026-12-25). Never set `.tint` on a root view: it colours
  every button under it. An action on a device's row is a `RowButton` (its symbol on a soft grey rounded square,
  named in a tooltip and to VoiceOver); any other is the system's grey button with `.buttonBorderShape(.capsule)`.
  A row that leads to another page (`PanelLink`) ends in a small grey chevron.
- A coloured symbol gets `.exactColour()` (`Bars.swift`). Without it a glass or sidebar material brightens the symbol, and
  Apple's green comes out neon. Naming the right colour is not enough: measure it (the verify skill says how).
- Colour the symbol and keep the word grey (`Verdict`). A large fill in dark mode uses the colour's dimmer levels.
- Grey text is Apple's `.secondary`, also in light mode, where it measures 3.95:1 on white and misses the usual 4.5:1.
  The user's call (2026-12-23): it follows the system's Increase Contrast setting. Don't darken it by hand.
- Green is good or Android, yellow is high, red is bad. Good news always has a checkmark. No teal.

**Icons**

- SF Symbols as plain outlines (`.symbolRenderingMode(.monochrome)`). The default fills phone screens in halfway.
- Boot is the power symbol, Stop the square. Never a play triangle: the user turned it down twice (it reads as media).

**Bars and lists**

- Every bar comes from `Bars.swift` (`PartsBar`, `DoneBar`, `WaitingBar`): a 6-point pill with no outline. Never the
  system's linear progress bar.
- Rows and small pieces come from `PanelPage.swift` and `DeviceRow.swift`, never built again on a page: `PanelRow` (or `RowIcon` with
  `RowWords` where a row has more in it), `Hint` for a line of small grey text, `Looking`, `UnderWay`, `Chevron`, `MoreMenu` and `WindowButton`.
  A device's or a platform's symbol, colour and name are `device.symbol` and `platform.symbol`, `.colour` and `.word`.
- How busy a Mac is: one `LoadLine` under the memory bar, and the rest on the `ActivityPage` it opens. CPU and GPU are blue, since busy is not bad; memory
  has the colour of its pressure.
- Lists in the panel are plain stacks inside `PanelPage`, which grows to the screen and then scrolls. Not a `List`.

**The panel**

- It is the whole app (`Panel/Panel.swift`): 344 points wide on every page (a wider build page did not fit the menu bar, 2026-12-25). Only devices, logs and a build's output have windows.
- Its window is clear, as large as a page may be on that screen, and never resized while open: only the glass in it is. Resizing the window
  showed the content shifted up (2026-12-25). Lists may be 720 points tall, or 70% of a large display, and always end above the screen's edge.
- Every page is a `PanelPage`: heading, what stays put (tabs, cards), what scrolls, buttons at the foot. Back is at the top left, the pin at the top right.
- A question or a problem is a `PanelCard` above the list, never an alert or a sheet. macOS's own pickers go through `Panel.ask`.
- A page that sends the person elsewhere (the other Mac, the phone) says `.holdsPanel()`. Nothing else keeps an unpinned panel open.
- A home page says how things are; what is set once or rarely is behind its gear, on both Macs. How the rig is doing is a `Verdict` under its name
  (`state`), and a card shows only for what the person has to do something about.
- A list of devices has what runs first, with every phone, then three devices that are off: just made, or used last. The rest is folded under one row that says how many;
  an app that crashed is never in it.
- Its pages exist only while it is open, so their polling stops with it. What must outlive that belongs in a model.

**Adding and deleting**

- What adds something is behind the panel's `+`. A new device is one form (`NewDevicePages`), the same on both Macs.
- Delete is in a row's own menu, never a button beside Boot. The rig's Devices page is the exception: making room is what it is for.
- A delete always asks, in the words of `DeleteWords`: what goes, how much it frees, and that it can't be undone. Never call a device empty
  unless its size was measured.
- What is on its way, or failed, is a row in the list (`AdditionRow`), not an alert.

**Empty and trouble states**

- Every empty page is a `PanelSign` in the panel and an `EmptyState` in a window: a symbol, what is missing, one line on what to do, at most one grey button.
- A spare Mac that is away never takes the phones with it: one sign, then this Mac's phones.
  Nothing that removes the pairing is offered there.
- While it is away, speak for this Mac only ("No iPhone on this Mac"): "none" about a list nobody can ask is
  untrue, and nothing is installed from its old list.
- Until it has first answered it is being reached, not away.
- A state shown by itself is a shape and a colour (a check, a moon), never a coloured dot alone.

**Windows and words**

- Standard windows, toolbars and buttons, none of them prominent. Glass is for controls, never content. Text is
  13 pt by default and never under 10.
- A device's window is only the device. Which Mac it is on is said in its title, or over the screen while the window is too narrow for one or has no picture yet. Its body is read from Xcode or the Android SDK at run time, never copied here.
- Say "Boot", never "Start". Show the rig's own names in words: "Fold", not `posture`.

## Reference

The canvas, with the app as it is under **Now** and everything older under **Archive**:
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab
