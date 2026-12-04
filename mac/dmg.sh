#!/bin/bash
# Packs AppRoute.app into a disk image that people open to install it:  mac/dmg.sh dist
set -euo pipefail
OUT="$1"; HERE="$(dirname "$0")"
WORK=$(mktemp -d); VOLUME="$WORK/AppRoute"
trap 'hdiutil detach -quiet "$VOLUME" 2>/dev/null || true; rm -rf "$WORK"' EXIT
mkdir "$VOLUME"
hdiutil create -quiet -size 220m -fs HFS+ -volname AppRoute "$WORK/rw.dmg"
hdiutil attach -quiet -nobrowse -mountpoint "$VOLUME" "$WORK/rw.dmg"
ditto "$OUT/AppRoute.app" "$VOLUME/AppRoute.app"
ln -s /Applications "$VOLUME/Программы"
cp -X "$HERE/Инструкция.txt" "$VOLUME/"
cp -X "$HERE/background.png" "$VOLUME/.background.png"
python3 -I "$HERE/layout.py" "$VOLUME"
hdiutil detach -quiet "$VOLUME"
hdiutil convert -quiet -ov -format ULMO -o "$OUT/AppRoute-Mac.dmg" "$WORK/rw.dmg"
echo "Built $OUT/AppRoute-Mac.dmg"
