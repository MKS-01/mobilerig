---
name: mobilerig-app-update
description: Put a new build of the Mac app on both Macs and the matching server on the rig, after a fix. Use after any change to apps/mac, mobilerigd, the protocol, server/ or shared/ that should reach the installed copies, or when asked to update, replace or reinstall the app on this Mac or the rig.
---

# Update the installed app on both Macs

One build serves both: the app on each Mac, and the rig's server inside it (`mobilerigd`). A change to
`server/` or `shared/` needs this too, not only a change to the app.

1. **Checks first.** `make check`, then `make app`. The user runs the tests: give them `make test` and `make app-test`. A multi-file change
   has passed review (`change-evaluator`).
2. **Commit**, so what is installed can be named.
3. **Run it.** After a code change it needs no question; docs and skills alone need no install. It quits the app on both Macs, drops a live stream for a few seconds and, when
   the server changed, stops a running build and a device being made (its download starts over). If a build or a new device is under way there, ask first.

   ```bash
   .claude/skills/mobilerig-app-update/scripts/update.sh rig-alpha
   ```

   With the cable out and Wireless on, put `RIG_HOST=<the rig's name>.local` before it. It stops before touching anything if the rig can't be reached. The old app goes to the Trash on
   this Mac and to `/tmp` on the rig; nothing is deleted. Devices keep running through it.
4. **Report** what each line of its output said, and what was not tried on the real rig.

## What it does not do

- **A changed `apps/mac/Rig/system.sh`** runs as root, once. Only the person can approve that: they
  press **Check again** in the rig's own panel, behind the gear, with the cable in, and type the password.
- It does not push, tag or release.
