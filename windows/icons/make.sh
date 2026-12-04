#!/bin/bash
# Regenerates the icons from ../../Sources/Ghost.swift (macOS only).
set -euo pipefail
cd "$(dirname "$0")"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
for f in tray:tray.swift app:../../Tools/icon.swift; do
  mkdir "$T/${f%%:*}"; cp "${f#*:}" "$T/${f%%:*}/main.swift"
  swiftc -swift-version 5 -target arm64-apple-macos13.0 "$T/${f%%:*}/main.swift" ../../Sources/Ghost.swift -o "$T/${f%%:*}/run" 2>/dev/null
done
for m in awake asleep scared; do "$T/tray/run" $m 32 $m.png; done
for n in 16 32 48 256; do "$T/app/run" $n app$n.png; done
