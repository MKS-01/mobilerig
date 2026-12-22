---
name: mac-mobile-lab-design-system
description: mac-mobile-lab's tokens and visual rules (packages/design-tokens/tokens.css): Ghost dark base with Apple's system colours only (blue UI, green for Android and for success). Use before touching any colour, type, spacing, radius or motion value in the viewer or CLI, when adding a screen, or when asked to retheme.
---

# mac-mobile-lab design system

Ghost (dark, monospace, hairlines, 8px radius, flat) with **Apple's system colours only**, in
their dark-mode values. No hue of our own, in the viewer, the CLI or the Mac app. The decision and the rejected accents are in `docs/PLAN.md`.

## Source of truth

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
- The Mac app takes them from SwiftUI (`.green`, `.blue`), never as hex. Colour the symbol, keep the word grey.
- Status is never colour alone: pair it with a glyph (✓ ✕) or a word.
- Selected state: `--accent-08` background plus an `--accent` border and text.
- Text contrast is at least 4.5:1 on `--bg`; `--dim` is the floor for small grey text.

## Icon

A phone in a viewfinder: `apps/viewer/src/icon.svg`, the one file behind the README, the dashboard
header, its loading screen and its browser tab. `docs/media/how-it-works.svg` holds a copy, since
GitHub won't load one SVG from another: change both together. It stays blue and white; never
recolour it green.

## Type, shape, motion

IBM Plex Mono for body text, Martian Mono for display and wordmark. `--radius` is 8px
everywhere. No shadows: depth comes from `--bg` → `--panel` → `--line`. Only two
curves exist, `--ease-out` and `--ease-drawer`. Reduced motion keeps fades and drops
movement.

## Reference

The prototype screens (Pair, Devices, Builds) are on the plan canvas:
https://claude.ai/artifact/ENzBErGoVTQU27N5y44DiN#page-mac-mobile-lab
