---
name: mobilerig-docs
description: How to keep MobileRig's docs true after a feature, flag, command, wire message or decision changes: which file owns which fact, the README's house style (shared with duskread, appscreenmap and mac-mlx-cluster), and the checks to run. Use after any change a user could notice, before a commit that touches behaviour, or when asked to update, review or sync the README or docs.
---

# Keep MobileRig's docs true

The code is the authority, then `git log`. Never copy a fact from one doc into another:
find it in the source and write it once, in its home. This skill wins over `/forge:sync-docs`
for this repo; use that one's sweep only where this is silent.

## Where each fact lives

| Fact | Home | Never also in |
| --- | --- | --- |
| Why use it, requirements, how it works, and the short setup | `README.md` | CLAUDE.md |
| Every pairing step, builds, agents, updating, and what is checked on phones | `docs/GUIDE.md` | README, beyond a line |
| How to contribute | `CONTRIBUTING.md` | README |
| `mobilerigd`'s flags | `server/Sources/mobilerigd/main.swift` | README |
| Build and verify commands, traps, invariants, the file map | `CLAUDE.md` | README |
| A wire message, route, field, size limit or version rule | `docs/PROTOCOL.md`, in the same commit as the code | README |
| Why, what was rejected, what supersedes what | What stands: `CLAUDE.md`. History, turned down, next: `.mobilerig/PLAN.md` (not in git) | README, `docs/` |
| Reaching the rig, setup steps, macOS traps | `.claude/skills/rig-ops/SKILL.md` | README |
| First-time setup as an AI assistant runs it | `.claude/skills/mobilerig-setup/SKILL.md` | README, beyond pointing to it |
| How the Mac app looks | `.claude/skills/mobilerig-design-system/SKILL.md`; the reasons in `.mobilerig/PLAN.md` | README, CLAUDE.md beyond one line |
| How to verify a change | `.claude/skills/mobilerig-verify/SKILL.md` | README |

A claim about the future (a roadmap, "next", "planned") goes in `.mobilerig/PLAN.md` only. The
README and the guide say what works now, without "early" labels (the user, 2026-12-29). What is built but not yet tried on
real hardware is listed once, at the end of the guide, under "What is checked so far". Take an item off only once the user
says they checked it.

## README style

Short, but not bare (the user, 2026-12-25: 1,500 words was too much text, 700 was cut too far: keep it around 1,000). Each thing is said once;
steps, limits and measured numbers go in `docs/GUIDE.md`, linked from the line. In this order:

1. The same head as readback and appscreenmap (the user, 2026-12-29: the left-aligned one without badges did not look like the other
   READMEs): centred mark, `h1`, an `h3` tagline that says plainly what it does, one sub-line, a row of flat black badges, and a row of links.
2. **One picture, the poster**, 600 wide (the user, 2026-12-29: full width was too big), with no caption; its alt text says it is a drawing. No other product picture
   anywhere: the user found one per section ruined the page. Under it, two sentences on why, and five bullets of what it does.
   No note that the app is early (the user, 2026-12-29: it made no sense there): what is unchecked is in the guide.
3. **Get started**: what it needs in one line, the commands, and three steps for one Mac. No folds.
4. A short section for each part: **Phones**, **On your Mac**, **A spare Mac**, **AI agents**. What it needs, the steps in short, and a
   link to all of them in the guide. **AI agents** has one thing to ask, as a sample; the rest are in the guide.
5. **How it works**: the diagram, then a bullet for how the app reaches each kind of device.
6. **License**. No Security or Contributing section: the user removed them (2026-12-24, 2026-12-26). GitHub links
   `CONTRIBUTING.md` itself. There is no `SECURITY.md` (removed 2026-12-26).

The poster, `docs/media/poster.png`, is the canvas's `LabHeroCBlack` board at twice its size, with sample data: your Mac
(the panel on This Mac's Devices, one panel only: the user dropped + and Builds, 2026-12-25) joined to the spare Mac (its own panel), which its heading calls optional. No phone
window on it (the user, 2026-12-25), nothing overlapping and no emulator or simulator windows. When a page changes,
redraw the board and the picture together.

Voice: short, plain sentences, no slogans, jokes or drama (the user found those cringe), no emoji.
Claim only what works today: every number
is measured and in `.mobilerig/PLAN.md`, and a feature that isn't built (release builds, for now) isn't promised.

## Guide style

`docs/GUIDE.md` is the one doc with the steps: never start a second. In this order: choose your setup, one Mac, a phone, a device's window, this Mac's
own devices, the spare Mac, what works on both, when something does not work, update, remove, what is checked. Steps are numbered and say which Mac
they are on; button names are the app's own, in bold. A message a person can get stuck on has a row under "When something does not work".
Headings are links from the README and the skills: after renaming one, check them all.

## When something changes

Find the change, then update only the homes it touches:

1. `git diff` and `git log` since the last doc commit: list each user-visible fact that moved
   (a command, flag, default, number, screen, message, limit, name).
2. Re-derive, don't recall. The app's wording: its views in `apps/mac/Sources`.
   Daemon flags: `server/Sources/mobilerigd/main.swift`. Defaults and limits: the constant in code
   (for example `defaultMaxMacs`, which the app has too, as `RigTrust.maxMacs`). Wire: `server/Sources/Server/Daemon/Wire.swift`,
   and `apps/mac/Sources/MobileRigSetup/PairMessages.swift` for pairing.
3. Edit each home. If the wire changed, `docs/PROTOCOL.md` is part of the same commit.
4. If a decision was made or reversed, change its line in `.mobilerig/PLAN.md` (and in `CLAUDE.md`'s Decisions, if it changes how code is written), with the date and whose call it was. Replace what it
   supersedes and move what lost to **Turned down**. How a thing was built goes in the commit, not the plan. Once checked on the rig, take its item off
   **Next** and its list out of the acceptance section.
5. If the architecture picture changed, update `docs/media/how-it-works.svg` and its alt text.
6. Sweep: `grep -rn` each old name, flag or number across `README.md`, `docs/GUIDE.md`, `CLAUDE.md`,
   `CONTRIBUTING.md`, `docs/`, `.claude/skills/`. Nothing may say what the code no longer does.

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
- Commands must be runnable as written.
- No Mermaid for diagrams people look at: inline SVG or HTML in the project's tokens.
- Comments in docs say why, and detail belongs in the commit.

## Before committing

```bash
bash scripts/check-private.sh   # no emails, home paths or keys
make check                      # the server, shared/ and their tests still build
```

Commit docs apart from code when they describe code already committed, with a sentence-case
imperative subject. Do not tag, release or publish.
