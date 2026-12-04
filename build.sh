#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ./release.conf
OUT="${1:-build}"
# Sign outside the Desktop: macOS adds attributes to files there that codesign rejects.
STAGE=$(mktemp -d); trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/AppRoute.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$OUT"

# The tunnel that the service runs (github.com/MetaCubeX/mihomo), downloaded once and checked every time.
mkdir -p vendor
mihomo() {   # architecture, name there, sha256
  [ -f "vendor/$1.gz" ] || curl -fL -o "vendor/$1.gz" "https://github.com/MetaCubeX/mihomo/releases/download/v1.19.34/mihomo-darwin-$2-v1.19.34.gz"
  echo "$3  vendor/$1.gz" | shasum -a 256 -c - > /dev/null
  gunzip -c "vendor/$1.gz" > "$APP/Contents/Resources/mihomo-$1"; chmod 755 "$APP/Contents/Resources/mihomo-$1"
}
mihomo arm64 arm64 1a7a20eca63fbbaec90137717465bfde488d0db2a3a79b8fadebf9b2545b6e4c
mihomo x86_64 amd64-compatible 703bceaa494732fa456f47e6ac2f06bf0bc5593d4c927d5f61e10f1a31039c37

for a in arm64 x86_64; do
  swiftc -O -swift-version 5 -parse-as-library -target $a-apple-macos13.0 Sources/*.swift -o "$STAGE/$a"
done
lipo -create "$STAGE/arm64" "$STAGE/x86_64" -output "$APP/Contents/MacOS/AppRoute"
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
