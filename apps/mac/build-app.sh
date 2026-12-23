#!/bin/bash
# Builds dist/mac-mobile-lab.app, signed ad hoc: no Apple account is needed to run it here.
set -euo pipefail
cd "$(dirname "$0")"

# What the app puts on a rig: the rig server as one file, and the helper that encodes video
# and shows simulators.
RIG="$(mktemp -d)"
trap 'rm -rf "$RIG"' EXIT
bun build --target bun ../../server/daemon/src/index.ts --outfile "$RIG/mmld.js" >/dev/null &
SERVER=$!
swift build -c release --package-path ../../native/mml-helper &
HELPER=$!
swift build -c release --product MacMobileLab
wait $SERVER
wait $HELPER
# bun writes the folder it was built in into the file, and with it the account's name.
sed -i '' "s|$(cd ../.. && pwd -P)|/mac-mobile-lab|g" "$RIG/mmld.js"
if grep -q "$HOME" "$RIG/mmld.js"; then echo "mmld.js names this Mac's home folder" >&2; exit 1; fi
cp "$(swift build -c release --package-path ../../native/mml-helper --show-bin-path)/mml-helper" Rig/system.sh "$RIG/"
APP="dist/mac-mobile-lab.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacMobileLab" "$APP/Contents/MacOS/"
# The real iPhone's screen, run on this Mac only: the rig does not get it.
# It is built only with Xcode 27; without it the app lists no iPhone.
IPHONE="$(swift build -c release --package-path ../../native/mml-helper --show-bin-path)/mml-iphone"
if [ -x "$IPHONE" ]; then
  cp "$IPHONE" "$APP/Contents/MacOS/"
  codesign --force --sign - "$APP/Contents/MacOS/mml-iphone"
fi
cp ../../LICENSE ../../NOTICE "$APP/Contents/Resources/"
cp Info.plist "$APP/Contents/"
ICONS=../../design/app-icon
cp "$ICONS/MenuBarIcon.svg" "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/Rig"
cp "$RIG"/* "$APP/Contents/Resources/Rig/"
codesign --force --sign - "$APP/Contents/Resources/Rig/mml-helper"
xcrun actool "$ICONS/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP"
echo "Built apps/mac/$APP. Open it with: open apps/mac/$APP"
