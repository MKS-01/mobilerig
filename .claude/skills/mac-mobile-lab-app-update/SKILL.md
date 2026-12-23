---
name: mac-mobile-lab-app-update
description: Put a new build of the Mac app on both Macs and the matching server on the rig, after a fix. Use after any change to apps/mac, mmld, the protocol or native/mml-helper that should reach the installed copies, or when asked to update, replace or reinstall the app on this Mac or the rig.
---

# Update the installed app on both Macs

One build serves both: the app on each Mac, and the rig's server copy inside it (`mmld.js`,
`mml-helper`). A change to `mmld` needs this too, not only a change to the app.

1. **Checks first.** `make check`, `make test`, `make app-test`, then `make app`. A multi-file change
   has passed review (`change-evaluator`).
2. **Commit**, so what is installed can be named.
3. **Ask, then run.** It quits the app on both Macs and drops a live stream for a few seconds. Name
   both in the question. A request to update counts as the answer.

   ```bash
   .claude/skills/mac-mobile-lab-app-update/scripts/update.sh rig-alpha
   ```

   It stops before touching anything if the rig can't be reached. The old app goes to the Trash on
   this Mac and to `/tmp` on the rig; nothing is deleted. Devices keep running through it.
4. **Report** what each line of its output said, and what was not tried on the real rig.

## What it does not do

- **A changed `apps/mac/Rig/system.sh`** runs as root, once. Only the person can approve that: they
  press **Check every step again** in the rig's window and type the password.
- **The CLI's rig server** (`mml rig deploy`) is a different install. See `rig-ops`.
- It does not push, tag or release.
