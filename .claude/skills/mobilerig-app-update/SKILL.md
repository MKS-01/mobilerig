---
name: mobilerig-app-update
description: Put a new build of the Mac app on both Macs and the matching server on the rig, after a fix. Use after any change to apps/mac, mobilerigd, the protocol, server/ or shared/ that should reach the installed copies, or when asked to update, replace or reinstall the app on this Mac or the rig.
---

# Update the installed app on both Macs

One build serves both: the app on each Mac, and the rig's server inside it (`mobilerigd`). A change to
`server/` or `shared/` needs this too, not only a change to the app.

1. **Checks first.** `make check`, `make test`, `make app-test`, then `make app`. A multi-file change
   has passed review (`change-evaluator`).
2. **Commit**, so what is installed can be named.
3. **Ask, then run.** It quits the app on both Macs, drops a live stream for a few seconds and, when
   the server changed, stops a running build and a device being made (its download starts over). Name both Macs in the question. A request to update counts as the answer.

   ```bash
   .claude/skills/mobilerig-app-update/scripts/update.sh rig-alpha
   ```

   It stops before touching anything if the rig can't be reached. The old app goes to the Trash on
   this Mac and to `/tmp` on the rig; nothing is deleted. Devices keep running through it.
4. **Report** what each line of its output said, and what was not tried on the real rig.

## What it does not do

- **A changed `apps/mac/Rig/system.sh`** runs as root, once. Only the person can approve that: they
  press **Check again** in Settings in the rig's panel and type the password.
- It does not push, tag or release.
