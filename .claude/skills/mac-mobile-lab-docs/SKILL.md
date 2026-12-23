---
name: mac-mobile-lab-docs
description: How to keep mac-mobile-lab's docs true after a feature, flag, command, wire message or decision changes: which file owns which fact, the README's house style (shared with duskread, appscreenmap and mac-mlx-cluster), and the checks to run. Use after any change a user could notice, before a commit that touches behaviour, or when asked to update, review or sync the README or docs.
---

# Keep mac-mobile-lab's docs true

The code is the authority, then `git log`. Never copy a fact from one doc into another:
find it in the source and write it once, in its home. This skill wins over `/forge:sync-docs`
for this repo; use that one's sweep only where this is silent.

## Where each fact lives

| Fact | Home | Never also in |
| --- | --- | --- |
| Why use it and how to get running | `README.md` | CLAUDE.md |
| How to report a flaw, and the known limits | `SECURITY.md` | README |
| How to contribute | `CONTRIBUTING.md` | README |
| `mmld`'s flags | `server/daemon/src/index.ts` | README |
| Build and verify commands, traps, invariants, the file map | `CLAUDE.md` | README |
| A wire message, route, field, size limit or version rule | `docs/PROTOCOL.md`, in the same commit as the code | README |
| Why, what was rejected, what supersedes what | `docs/PLAN.md` (dated, newest first) | README, CLAUDE.md |
| Reaching the rig, setup steps, macOS traps | `.claude/skills/rig-ops/SKILL.md` | README |
| First-time setup as an AI assistant runs it | `.claude/skills/mac-mobile-lab-setup/SKILL.md` | README, beyond pointing to it |
| How the Mac app looks | `.claude/skills/mac-mobile-lab-design-system/SKILL.md`; the reasons in `docs/PLAN.md` | README, CLAUDE.md beyond one line |
| How to verify a change | `.claude/skills/mac-mobile-lab-verify/SKILL.md` | README |

A claim about the future (a roadmap, "next", "planned") goes in `docs/PLAN.md` only. The
README says what works now, and marks anything built but not yet tried on real hardware with
the word **Early** and what is unchecked. Drop the word only
once the user says they checked it on hardware.

## README style

The README says why someone would use this, shows it, then gets them running (the user's calls,
2026-12-20 and 2026-12-24). Reference detail lives elsewhere. In this order:

1. Centred mark, `h1`, a tagline that says plainly what it does, one sub-line, badge row, nav row. No
   status note and no pre-alpha badge (removed 2026-12-24): what is unproven says **Early** where it is described.
2. **One picture, the poster**, and one line saying it is a simplified drawing, not a screenshot. No other
   product picture anywhere: the user found one per section ruined the page (2026-12-24).
3. **What it does**: the problem in two or three sentences, then up to five benefits, each a few
   bold words and a plain line.
4. A short section each for **your own phones** (pairing, their windows and buttons) and **the spare Mac**,
   in words only.
5. **Get started**: requirements, then three numbered steps. The only commands are the ones that build the app.
6. **Build**, **agents**, then **How it works** (two sentences and the diagram).
7. **Security** in a few bullets, **Contributing**, **License**.

The poster, `docs/media/poster.png`, is the canvas's `LabHeroC` board at twice its size, with sample data: your Mac
(menu bar with the app's panel open, main window, one real iPhone) joined to the spare Mac (its menu bar and panel). The
user wants those parts always there, nothing overlapping and no emulator or simulator windows (2026-12-24). When a
part changes, redraw the board and the picture together.

Voice: short, plain sentences, no slogans, jokes or drama (the user found those cringe), no emoji.
Claim only what works today: every number
is measured and in `docs/PLAN.md`, and a feature that isn't built (iOS builds, for now) isn't promised.

## When something changes

Find the change, then update only the homes it touches:

1. `git diff` and `git log` since the last doc commit: list each user-visible fact that moved
   (a command, flag, default, number, screen, message, limit, name).
2. Re-derive, don't recall. The app's wording: its views in `apps/mac/Sources`.
   Daemon flags: `server/daemon/src/index.ts`. Defaults and limits: the constant in code
   (for example `DEFAULT_MAX_MACS`). Wire: `server/packages/protocol/src/index.ts`,
   and `apps/mac/Sources/LabSetup/PairMessages.swift` for pairing.
3. Edit each home. If the wire changed, `docs/PROTOCOL.md` is part of the same commit.
4. If a decision was made or reversed, add or amend a dated entry in `docs/PLAN.md` and mark
   what it supersedes.
5. If the architecture picture changed, update `docs/media/how-it-works.svg` and its alt text.
6. Sweep: `grep -rn` each old name, flag or number across `README.md`, `CLAUDE.md`,
   `SECURITY.md`, `CONTRIBUTING.md`, `docs/`, `.claude/skills/`. Nothing may say what the code no longer does.

## Rules that apply to every doc

- **Names for the two Macs and the link.** The rig is the rig. Every Mac that connects is a
  **Mac**. Never "primary" (it once named both Macs) and never "cable" as the name of a link
  or a Mac: say "Thunderbolt".
  "Cable" is only for the physical thing ("check the Thunderbolt cable", "a USB cable").
  The user has asked for this twice; check new text and code strings for both words.
- Machines are named by callsign (`rig-alpha`, `mac-bravo`): never a real hostname, user
  name, email, home path or an IP outside the bridge. Sample data uses NATO callsigns.
- Never claim a latency, capacity or hardware result that was not measured: say it is not
  measured. A skipped check is reported as skipped.
- Commands must be runnable as written, and Bun only, never npm.
- No Mermaid for diagrams people look at: inline SVG or HTML in the project's tokens.
- Comments in docs say why, and detail belongs in the commit or `docs/PLAN.md`.

## Before committing

```bash
bash scripts/check-private.sh   # no emails, home paths or keys
make check                      # markdown is excluded from Biome; this still catches code
```

Commit docs apart from code when they describe code already committed, with a sentence-case
imperative subject. Do not tag, release or publish.
