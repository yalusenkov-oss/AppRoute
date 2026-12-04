#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./release.conf
OUT="${1:-build}"
# Sign outside the Desktop: macOS adds attributes to files there that codesign rejects.
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/AppRoute.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos13.0 Sources/*.swift -o "$APP/Contents/MacOS/AppRoute"
cp -X Resources/Info.plist "$APP/Contents/"
plist() { plutil -replace "$1" -string "$2" "$APP/Contents/Info.plist"; }
plist CFBundleShortVersionString "$(cat VERSION)"
if [ -n "$REPO" ]; then plist AppRouteReleases "https://github.com/$REPO/releases"; plist AppRouteKey "$KEY"; fi
cp -X Resources/*.sh Resources/AppIcon.icns "$APP/Contents/Resources/"
xattr -cr "$APP"
codesign --force --sign - "$APP"
rm -rf "$OUT/AppRoute.app"
ditto "$APP" "$OUT/AppRoute.app"
ditto -c -k --keepParent "$APP" "$OUT/AppRoute-Mac.zip"
echo "Built $OUT/AppRoute.app"
