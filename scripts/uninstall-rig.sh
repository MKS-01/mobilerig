#!/bin/bash
# Takes off a rig what apps/mac/Rig/system.sh put there. Run it on the rig, with the app quit:
#   sudo bash uninstall-rig.sh          asks first
#   sudo bash uninstall-rig.sh --yes
# Apple's command line tools, Homebrew and what it installed, Remote Login and the app stay.
set -euo pipefail
[[ $# -eq 0 || ( $# -eq 1 && "$1" == --yes ) ]] || { echo "Usage: sudo bash uninstall-rig.sh [--yes]" >&2; exit 2; }
[ "$(id -u)" = 0 ] || { echo "Run it with sudo." >&2; exit 1; }
HOME_OF_MOBILERIG=/var/mobilerig
SERVICE=io.github.mks-01.mobilerig.mobilerigd
SUPPORT="/Library/Application Support/MobileRig"
ADDRESS=10.0.0.1
# The account setup named in the sudo rule, or whoever runs this.
OWNER=$(awk '$2 == "ALL=(_mobilerig)" {print $1; exit}' /etc/sudoers.d/mobilerig 2>/dev/null || true)
OWNER="${OWNER:-${SUDO_USER:-}}"

if [ $# -eq 0 ]; then
  cat <<'WHAT'
This removes the rig setup from this Mac:
  - the rig server and its service
  - the _mobilerig user, with its emulators, Android SDK, projects, builds, keys and audit log
  - simulators made for it
  - the sudo rule, and the SSH keys that paired Macs added
  - staying awake with the lid closed, and the fixed Thunderbolt address
WHAT
  read -r -p "Type yes to go on: " answer || answer=""
  [ "$answer" = yes ] || { echo "Nothing was changed." >&2; exit 1; }
fi
left=()

# The server first, so that nothing starts a device while the rest goes.
launchctl bootout "system/$SERVICE" 2>/dev/null || true
rm -f "/Library/LaunchDaemons/$SERVICE.plist"
# The download that setup may still be running as root.
pkill -f "^/bin/bash $SUPPORT/tools\.sh" || true
uid=$(id -u _mobilerig 2>/dev/null || true)
if [ -n "$uid" ]; then
  launchctl bootout "user/$uid" 2>/dev/null || true
  pkill -u "$uid" || true
  sleep 3
  pkill -9 -u "$uid" || true
fi
rm -f /etc/sudoers.d/mobilerig

# As the owner, so that root writes nothing in their home. Only the keys pairing marked `mobilerig-` go.
if [ -n "$OWNER" ] && [ "$OWNER" != root ]; then
  sudo -u "$OWNER" -H /bin/bash -s <<'KEYS' || left+=("the paired Macs' keys in ~/.ssh/authorized_keys")
set -euo pipefail
rm -f "$HOME/.mobilerig/setup.json" "$HOME/.mobilerig/confirmed"
f="$HOME/.ssh/authorized_keys"
[ -f "$f" ] || exit 0
f=$(readlink -f "$f")
rm -f "$f.mobilerig"
cp -p "$f" "$f.mobilerig"
chmod u+w "$f.mobilerig"
awk '$3 !~ /^mobilerig-/' "$f" >"$f.mobilerig"
mv -f "$f.mobilerig" "$f"
KEYS
else
  left+=("the paired Macs' keys in the owner's ~/.ssh/authorized_keys")
fi

pmset -a disablesleep 0 || left+=("staying awake: sudo pmset -a disablesleep 0")
network=$(networksetup -listallnetworkservices | sed 's/^\*//' | grep -i 'thunderbolt bridge' | head -1 || true)
# Only the address setup gave it: one a person set since is theirs.
if [ -n "$network" ] && networksetup -getinfo "$network" | grep -xF "IP address: $ADDRESS" >/dev/null; then
  networksetup -setdhcp "$network" || left+=("the fixed address on $network")
fi

rm -rf "$SUPPORT" || left+=("$SUPPORT")
rm -rf "$HOME_OF_MOBILERIG" || left+=("$HOME_OF_MOBILERIG")
if dscl . -read /Users/_mobilerig >/dev/null 2>&1; then
  dscl . -delete /Users/_mobilerig || left+=("the user _mobilerig")
fi
if dscl . -read /Groups/_mobilerig >/dev/null 2>&1; then
  dscl . -delete /Groups/_mobilerig || left+=("the group _mobilerig")
fi

if [ ${#left[@]} -gt 0 ]; then
  echo "Not removed:" >&2
  printf '  - %s\n' "${left[@]}" >&2
  echo "macOS may need Full Disk Access for Terminal (System Settings, Privacy & Security). Then run this again." >&2
  exit 1
fi
echo "Removed. Sleep on power is still set to never: change it under System Settings, Energy."
