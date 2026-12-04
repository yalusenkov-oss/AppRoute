#!/bin/bash
# Regenerates Resources/AppIcon.icns after the ghost shape changes.
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
cp Tools/icon.swift "$T/main.swift"
swiftc -swift-version 5 -target arm64-apple-macos13.0 "$T/main.swift" Sources/Ghost.swift -o "$T/icon" 2>/dev/null
mkdir "$T/AppIcon.iconset"
for n in 16 32 128 256 512; do
  "$T/icon" $n "$T/AppIcon.iconset/icon_${n}x$n.png"
  "$T/icon" $((n*2)) "$T/AppIcon.iconset/icon_${n}x$n@2x.png"
done
iconutil -c icns "$T/AppIcon.iconset" -o Resources/AppIcon.icns
