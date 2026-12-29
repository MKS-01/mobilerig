---
name: mobilerig-setup
description: Set up MobileRig for someone, on one Mac, with a phone, or from two unpaired Macs to a device in its own window. Use when asked to set up or install it, to pair a phone, the two Macs or a rig, when the rig stops accepting this Mac, or when writing a project's mobilerig.toml. Says which steps to run yourself and which only the person can do.
---

# Set up MobileRig

You are helping someone set this up. Run what you can yourself. For a step marked **Person**,
say which Mac it happens on and what to press, and wait. One handover at a time.

**Ask which setup they want** if they have not said. The steps they follow are in `docs/GUIDE.md`; send them there, don't repeat them.

| Setup | Your part | Theirs, in the guide |
| --- | --- | --- |
| One Mac | step 3 below | "Set up one Mac" |
| A phone | check the needs: `adb` for Android; for an iPhone, iOS 27 and an app built with Xcode 27 | "Pair your phone" |
| A spare Mac | everything below | "Add a spare Mac" |

The rest of this page is the spare Mac. The **rig** is the spare Mac. Your session should be on the other one, the person's own **Mac**.
Ask if you can't tell. The app does the setup itself: there is no command line tool.

## 1. See what is already done

Skip the steps that already hold.

```bash
ls -d /Applications/MobileRig.app                      # installed on this Mac?
test -f ~/.mobilerig/rigs/rig-alpha.crt && echo paired            # certificates swapped?
ssh -o BatchMode=yes -o ConnectTimeout=5 rig-alpha true     # can this Mac SSH to the rig?
```

A missing `Host rig-alpha` or a refused key means this Mac is not paired.

## 2. What they need

Two Apple silicon Macs on macOS 26 or later, a Thunderbolt 4 (or newer) cable, and on this Mac
Xcode 27 or later. iOS simulators also need Xcode on the rig. The rig
needs nothing installed first: the app installs Homebrew and the rest.

## 3. Build the app (you)

From the clone:

```bash
make app                    # apps/mac/dist/MobileRig.app
```

**Person:** move it to Applications, and with a spare Mac put a copy there too (AirDrop). It is not notarised, so
macOS blocks the first open: allow it under System Settings › Privacy & Security.

## 4. First run (Person, both Macs)

The app is open on both, with the Thunderbolt cable between them.

1. On the rig: **I have a spare Mac too**, then **This is the spare one**. Then three things on one page: allow the setup with their
   password (**What it does** shows the script that runs as root), read and accept Google's Android
   terms, and turn on Remote Login. Then **Next: pair**.
2. On this Mac: the same, then **This is the one I work on** (or **Set up a spare Mac** under Devices, if the app is in use there). It shows 6 digits. They type them on the rig, then confirm
   here. Pairing is open for 2 minutes. macOS may ask for a password to give the cable its address.

Never press these buttons for them, or read the code off one screen and type it on the other. A
person doing that is what proves both Macs are theirs.

The rig then installs the tools, the Android emulator with one Pixel 8 device and the server by itself. It takes a while the
first time; the panel can be closed.

## 5. Check and hand over

```bash
ssh -o BatchMode=yes rig-alpha true                                              # returns silently
ssh rig-alpha 'launchctl print system/io.github.mks-01.mobilerig.mobilerigd | grep state'   # running
```

**Person:** in the panel choose **Spare Mac**, boot a device with its power symbol, wait for it to open, and tap the screen. Say
it works only once they tell you it does.

For more devices, see "Add and delete devices" in `docs/GUIDE.md`; for builds, "Build on the spare Mac";
for Metro and the like, "Let devices use a dev server".

## Builds that fetch private repos

Do this whenever you write or change a project's `mobilerig.toml`. A build on the rig runs as `_mobilerig`, which has none of
the person's SSH keys, not even those of their own login on the rig.

**Read the project first.** Look for `git@` and `ssh://` addresses in `package.json` and its lockfile, `Package.swift`,
`Package.resolved`, `Podfile`, `.gitmodules` and any fetch or install script. **With no private repo among them, add nothing.** If
you can't tell whether one is private, ask.

Otherwise start `prepare` with this check, in each of `[android]` and `[ios]` that fetches them, so a build stops at once and
names the repo it can't read:

```toml
prepare = '''
for repo in git@example.com:your-org/sdk-one.git git@example.com:your-org/sdk-two.git; do
  GIT_SSH_COMMAND="ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=10" \
    git ls-remote "$repo" HEAD >/dev/null || { echo "The rig's build user can't read $repo"; exit 1; }
done
bun install
'''
```

Their own repo addresses replace the examples, and their install command goes where `bun install` is. Its repo addresses stay in that project, never in this one.

**If the check fails on the rig**, `_mobilerig` needs a key of its own, once. First tell them that any build or dependency on
the rig can read and copy it, so a GitHub account that can only read those repos is safer than theirs.

**Person,** in Terminal on the rig:

```bash
cd /tmp
sudo -H -u _mobilerig mkdir -p -m 700 /var/mobilerig/.ssh
sudo -H -u _mobilerig ssh-keygen -t ed25519 -N "" -C mobilerig-builds -f /var/mobilerig/.ssh/id_ed25519
sudo -H -u _mobilerig cat /var/mobilerig/.ssh/id_ed25519.pub
```

They add that line on GitHub under **Settings › SSH and GPG keys**, and press **Configure SSO** if the organisation has it. Then
`sudo -H -u _mobilerig ssh -T -l git github.com` should greet them. The first time it asks to trust GitHub, whose Ed25519
fingerprint is `SHA256:+DiY3wvvV6TuJJhbpZisF/zLDA0zPMSvHdkr4UvCOqU`. Uninstalling the rig removes the key from it, not from GitHub.

## When something fails

| You see | Do |
| --- | --- |
| `Permission denied (publickey…)` or `Could not resolve hostname rig-alpha` | Not paired. Step 4. |
| A step marked failed in the rig's panel | Read its reason there. **Try again** goes on from there. |
| `10.0.0.1` stops answering | `rig-ops`, "Reaching the rig". |
| The rig stopped accepting this Mac | **Person**: Reset, in the app's Settings, on both Macs, then step 4. |
| Anything the app itself says | "When something does not work" in `docs/GUIDE.md` |
| Anything else | `rig-ops`, "What the app installs on the rig", for the logs. |

## Rules

- Never ask for, type or store their password.
- Never loosen the security rules in `CLAUDE.md` to get past a step.
- Never delete `/var/mobilerig/.android`: a phone on USB trusts the key inside it.
