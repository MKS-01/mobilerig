#!/bin/bash
# Builds dist/mac-mobile-lab.app, signed ad hoc: no Apple account is needed to run it here.
set -euo pipefail
cd "$(dirname "$0")"

# What the app puts on a rig: the server, one program, and the script that sets the rig up.
RIG="$(mktemp -d)"
trap 'rm -rf "$RIG"' EXIT
# The number is Info.plist's; commits come from git, with "+" for work not committed. The server is stamped
# with the last commit under its own folders, so a change to the app alone doesn't replace it on a rig.
VERSION="$(plutil -extract CFBundleShortVersionString raw Info.plist)"
stamp() {
  local commit
  commit="$(git log -1 --format=%h -- "$@" 2>/dev/null || true)"
  [ -z "$(git status --porcelain -- "$@" 2>/dev/null)" ] || commit="$commit+"
  echo "${commit:-nogit}"
}
COMMIT="$(stamp ../..)"
SERVED="$VERSION+$(stamp ../../server)"
# The server reads its version from an Info.plist linked into it. In the temporary folder, so it is linked again each time.
plutil -create xml1 "$RIG/mmld.plist"
plutil -insert CFBundleIdentifier -string io.github.mks-01.mac-mobile-lab.mmld "$RIG/mmld.plist"
plutil -insert CFBundleShortVersionString -string "$SERVED" "$RIG/mmld.plist"
swift build -c release --package-path ../../server --product mmld \
  -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$RIG/mmld.plist" &
SERVER=$!
swift build -c release --product MacMobileLab
wait $SERVER
cp "$(swift build -c release --package-path ../../server --show-bin-path)/mmld" Rig/system.sh "$RIG/"
rm "$RIG/mmld.plist"
# Debug notes name the folder it was built in, and with it the account's name.
strip -S "$RIG/mmld"
if grep -q "$HOME" "$RIG/mmld"; then echo "mmld names this Mac's home folder" >&2; exit 1; fi
APP="dist/mac-mobile-lab.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacMobileLab" "$APP/Contents/MacOS/"
# The real iPhone's screen, run on this Mac only: the rig does not get it.
# It is built only with Xcode 27; without it the app lists no iPhone.
swift build -c release --package-path ../../native/mml-iphone
IPHONE="$(swift build -c release --package-path ../../native/mml-iphone --show-bin-path)/mml-iphone"
if [ -x "$IPHONE" ]; then
  cp "$IPHONE" "$APP/Contents/MacOS/"
  codesign --force --sign - "$APP/Contents/MacOS/mml-iphone"
fi
cp ../../LICENSE ../../NOTICE "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
plutil -replace MMLCommit -string "$COMMIT" "$APP/Contents/Info.plist"
plutil -replace MMLServer -string "$SERVED" "$APP/Contents/Info.plist"
ICONS=../../design/app-icon
cp "$ICONS/MenuBarIcon.svg" "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/Rig"
cp "$RIG"/* "$APP/Contents/Resources/Rig/"
codesign --force --sign - "$APP/Contents/Resources/Rig/mmld"
xcrun actool "$ICONS/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP"
echo "Built apps/mac/$APP. Open it with: open apps/mac/$APP"
