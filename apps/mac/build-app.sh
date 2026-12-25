#!/bin/bash
# Builds dist/MobileRig.app, signed ad hoc: no Apple account is needed to run it here.
set -euo pipefail
cd "$(dirname "$0")"

# What the app puts on a rig: the server, one program, and the scripts that set the rig up and take it off.
RIG="$(mktemp -d)"
trap 'rm -rf "$RIG"' EXIT
# The number is Info.plist's; commits come from git, with "+" for work not committed. The server is stamped
# with the last commit under its own folders and the phone program's, so a change to the app alone doesn't replace it on a rig.
VERSION="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
stamp() {
  local commit
  commit="$(git log -1 --format=%h -- "$@" 2>/dev/null || true)"
  [ -z "$(git status --porcelain -- "$@" 2>/dev/null)" ] || commit="$commit+"
  echo "${commit:-nogit}"
}
COMMIT="$(stamp ../..)"
SERVED="$VERSION+$(stamp ../../server ../../native/mobilerig-android)"
# The server reads its version from an Info.plist linked into it. In the temporary folder, so it is linked again each time.
plutil -create xml1 "$RIG/mobilerigd.plist"
plutil -insert CFBundleIdentifier -string io.github.mks-01.mobilerig.mobilerigd "$RIG/mobilerigd.plist"
plutil -insert CFBundleShortVersionString -string "$SERVED" "$RIG/mobilerigd.plist"
swift build -c release --package-path ../../server --product mobilerigd \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$RIG/mobilerigd.plist" &
SERVER=$!
swift build -c release --product MobileRig
# What droidsim draws through, loaded by Google's program and not by the app.
swift build -c release --product DroidScreen
wait $SERVER
cp "$(swift build -c release --package-path ../../server --show-bin-path)/mobilerigd" Rig/system.sh Rig/uninstall.sh "$RIG/"
rm "$RIG/mobilerigd.plist"
# What adb starts on a real Android phone, from this Mac or the rig. Without the SDK the app builds, but shows none.
if ../../native/mobilerig-android/build.sh; then
  cp ../../native/mobilerig-android/dist/mobilerig-android.jar "$RIG/"
elif [ $? -ne 3 ]; then
  exit 1
fi
# Debug notes name the folder it was built in, and with it the account's name.
strip -S "$RIG/mobilerigd"
if grep -q "$HOME" "$RIG/mobilerigd"; then echo "mobilerigd names this Mac's home folder" >&2; exit 1; fi
APP="dist/MobileRig.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MobileRig" "$APP/Contents/MacOS/"
# The real iPhone's screen, run on this Mac only: the rig does not get it.
# It is built only with Xcode 27; without it the app lists no iPhone.
swift build -c release --package-path ../../native/mobilerig-iphone
IPHONE="$(swift build -c release --package-path ../../native/mobilerig-iphone --show-bin-path)/mobilerig-iphone"
if [ -x "$IPHONE" ]; then
  cp "$IPHONE" "$APP/Contents/MacOS/"
  codesign --force --sign - "$APP/Contents/MacOS/mobilerig-iphone"
fi
cp ../../LICENSE "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
plutil -replace MobileRigCommit -string "$COMMIT" "$APP/Contents/Info.plist"
plutil -replace MobileRigServer -string "$SERVED" "$APP/Contents/Info.plist"
ICONS=../../design/app-icon
cp "$ICONS/MenuBarIcon.svg" "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/Rig"
cp "$RIG"/* "$APP/Contents/Resources/Rig/"
codesign --force --sign - "$APP/Contents/Resources/Rig/mobilerigd"
mkdir "$APP/Contents/Resources/droidsim"
cp droidsim/phone.json "$(swift build -c release --show-bin-path)/libDroidScreen.dylib" "$APP/Contents/Resources/droidsim/"
strip -S "$APP/Contents/Resources/droidsim/libDroidScreen.dylib"
codesign --force --sign - "$APP/Contents/Resources/droidsim/libDroidScreen.dylib"
xcrun actool "$ICONS/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP"
echo "Built apps/mac/$APP. Open it with: open apps/mac/$APP"
