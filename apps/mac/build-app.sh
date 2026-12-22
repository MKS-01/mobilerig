#!/bin/bash
# Builds dist/mac-mobile-lab.app, signed ad hoc: no Apple account is needed to run it here.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --product MacMobileLab
APP="dist/mac-mobile-lab.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/MacMobileLab" "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
ICONS=../../design/app-icon
cp "$ICONS/MenuBarIcon.svg" "$APP/Contents/Resources/"
xcrun actool "$ICONS/AppIcon.icon" --compile "$APP/Contents/Resources" --app-icon AppIcon \
  --platform macosx --minimum-deployment-target 26.0 --output-partial-info-plist /dev/null >/dev/null
codesign --force --sign - "$APP"
echo "Built apps/mac/$APP. Open it with: open apps/mac/$APP"
