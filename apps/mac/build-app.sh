#!/bin/bash
# Builds dist/mac-mobile-lab.app, signed ad hoc: no Apple account is needed to run it here.
set -euo pipefail
cd "$(dirname "$0")"

# What the app puts on a rig: the rig server as one file, and the helper that encodes video
# and shows simulators.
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
SERVED="$VERSION+$(stamp ../../server ../../native/mml-helper/Sources/mml-helper ../../native/mml-helper/Sources/SimBridge ../../native/mml-helper/Package.swift)"
bun build --target bun --define "MML_VERSION=\"$SERVED\"" ../../server/daemon/src/index.ts --outfile "$RIG/mmld.js" >/dev/null &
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
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD 2>/dev/null || echo 1)" "$APP/Contents/Info.plist"
plutil -replace MMLCommit -string "$COMMIT" "$APP/Contents/Info.plist"
plutil -replace MMLServer -string "$SERVED" "$APP/Contents/Info.plist"
ICONS=../../design/app-icon
cp "$ICONS/MenuBarIcon.svg" "$APP/Contents/Resources/"
mkdir "$APP/Contents/Resources/Rig"
cp "$RIG"/* "$APP/Contents/Resources/Rig/"
codesign --force --sign - "$APP/Contents/Resources/Rig/mml-helper"
xcrun actool "$ICONS/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP"
echo "Built apps/mac/$APP. Open it with: open apps/mac/$APP"
