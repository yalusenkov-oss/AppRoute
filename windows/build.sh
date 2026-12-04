#!/bin/bash
# Builds AppRoute.exe on any system with Go. icons/make.sh redraws the icons (macOS only).
set -euo pipefail
cd "$(dirname "$0")"
source ../release.conf
FLAGS="-s -w -H windowsgui -X main.version=$(cat ../VERSION)"
if [ -n "$REPO" ]; then FLAGS="$FLAGS -X main.updates=https://github.com/$REPO/releases -X main.updateKey=$KEY"; fi
go test .
go run ./tools/rsrc
GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "$FLAGS" -o build/AppRoute.exe .
cp Инструкция.txt build/
cp build/AppRoute.exe build/AppRoute-Setup.exe   # the same program installs itself
(cd build && rm -f AppRoute-Windows.zip && python3 -I -m zipfile -c AppRoute-Windows.zip AppRoute-Setup.exe Инструкция.txt)
ls -lh build
