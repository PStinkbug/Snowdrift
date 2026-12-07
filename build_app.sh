#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="Snowdrift.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
mkdir -p "$APP/Contents/Resources"

[ -f "Resources/AppIcon.icns" ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O -sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -target arm64-apple-macosx13.0 $(find Sources/Snowdrift -name "*.swift") -o "$APP/Contents/MacOS/Snowdrift"
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
touch "$APP"

echo "Done. Run it with: open $APP"
