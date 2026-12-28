#!/bin/bash
# Puts apps/mac/dist's build on this Mac and on the rig, and its server copy on the rig.
# Usage: update.sh [rig]    (an SSH alias; run `make app` first)
# RIG_HOST=<name>.local goes over Wi-Fi while the cable is out; the pinned host key is still checked.
set -euo pipefail

RIG="${1:-rig-alpha}"
NAME=MobileRig.app
DEST="/Applications/$NAME"
BUILD="$(cd "$(dirname "$0")/../../../.." && pwd)/apps/mac/dist/$NAME"
WAY=(-o BatchMode=yes -o ConnectTimeout=5)
[ -z "${RIG_HOST:-}" ] || WAY+=(-o "HostName=$RIG_HOST")
SSH=(ssh "${WAY[@]}")

[ -d "$BUILD" ] || { echo "No build yet: run make app." >&2; exit 1; }
codesign --verify --deep "$BUILD"
# Before anything is touched here: a rig that can't be reached leaves both Macs as they were.
TMP="$("${SSH[@]}" "$RIG" 'mktemp -d /tmp/mobilerig-app.XXXXXX')"
ZIP="$(mktemp -d)/app.zip"
trap 'rm -rf "$(dirname "$ZIP")"' EXIT
ditto -c -k --keepParent "$BUILD" "$ZIP"
scp -q "${WAY[@]}" "$ZIP" "$RIG:$TMP/app.zip"

echo "== this Mac"
pkill -f "$DEST/Contents/MacOS" || true
for _ in $(seq 20); do pgrep -f "$DEST/Contents/MacOS" >/dev/null || break; sleep 0.5; done
if pgrep -f "$DEST/Contents/MacOS" >/dev/null; then echo "The app would not quit." >&2; exit 1; fi
# Moved aside, never deleted.
[ ! -d "$DEST" ] || mv "$DEST" "$HOME/.Trash/MobileRig-before-$(date +%H%M%S).app"
ditto "$BUILD" "$DEST"
codesign --verify --deep "$DEST"
diff -r "$BUILD" "$DEST"
open -g "$DEST"
echo "replaced, the old one is in the Trash"

echo "== $RIG"
"${SSH[@]}" "$RIG" bash -s -- "$TMP" <<'RIG'
set -euo pipefail
tmp="$1"
dest=/Applications/MobileRig.app
shared="/Library/Application Support/MobileRig/server"

ditto -x -k "$tmp/app.zip" "$tmp/new"
codesign --verify --deep "$tmp/new/MobileRig.app"
pkill -f "$dest/Contents/MacOS" || true
for _ in $(seq 20); do pgrep -f "$dest/Contents/MacOS" >/dev/null || break; sleep 0.5; done
if pgrep -f "$dest/Contents/MacOS" >/dev/null; then echo "The app would not quit." >&2; exit 1; fi
[ ! -d "$dest" ] || mv "$dest" "$tmp/old.app"
mv "$tmp/new/MobileRig.app" "$dest"
codesign --verify --deep "$dest"
rm -f "$tmp/app.zip"
open -g "$dest"
echo "replaced, the old one is in $tmp"

# The server is a separate copy: the app only refreshes it while running its setup steps.
parts="$dest/Contents/Resources/Rig"
if [ ! -d "$shared" ]; then echo "No server yet: finish setup in the rig's app."; exit 0; fi
# Only root can change the service: if it is missing or starts another program, the app has to redo it.
if ! grep -qF "<string>$shared/mobilerigd</string>" /Library/LaunchDaemons/io.github.mks-01.mobilerig.mobilerigd.plist; then
  echo "server: not updated. Open the app on the rig, press Check again in Settings and type the password."
  exit 0
fi
# A service from before 2026-12-28 still runs, only slower.
grep -qF "<string>Interactive</string>" /Library/LaunchDaemons/io.github.mks-01.mobilerig.mobilerigd.plist \
  || echo "service: runs as slow background work. Open the app on the rig, press Check again in Settings and type the password. Then stop and boot any running emulator."
# The server and the program it puts on a phone, which an app built without the Android SDK lacks.
changed=""
for f in mobilerig-android.jar mobilerigd; do
  cmp -s "$parts/$f" "$shared/$f" && continue
  if [ ! -e "$parts/$f" ]; then
    [ ! -e "$shared/$f" ] || { rm "$shared/$f"; changed=1; }
    continue
  fi
  # Written beside its place and moved in, so the rig never starts half a server.
  cp "$parts/$f" "$shared/.$f"
  chmod 755 "$shared/.$f"
  mv "$shared/.$f" "$shared/$f"
  changed=1
done
if [ -z "$changed" ]; then echo "server: already current"; exit 0; fi
# launchd starts it again. Devices keep running.
sudo -n -u _mobilerig pkill -f "$shared/mobilerigd" || true
for _ in $(seq 40); do
  sleep 0.5
  if netstat -an -p tcp | grep -q '\.7412 .*LISTEN'; then echo "server: updated and listening"; exit 0; fi
done
echo "server: updated, but not listening yet" >&2
exit 1
RIG
