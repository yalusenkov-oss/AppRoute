#!/bin/bash
# Builds, signs and publishes a new version:  ./release.sh 1.1 "Что нового"
# The signing key stays in ~/.approute-release/key. Keep a copy: installed programs accept only updates signed with it.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${1:-}"; NOTES="${2:-}"; SECRET="$HOME/.approute-release/key"
[[ "$VERSION" =~ ^[0-9]+(\.[0-9]+)+$ ]] && [ -n "$NOTES" ] || { echo 'Пример: ./release.sh 1.1 "Что нового"'; exit 1; }
source ./release.conf
[ -n "$REPO" ] || { echo "В release.conf не указан REPO"; exit 1; }
[ -f "$SECRET" ] || { echo "Нет секретного ключа: $SECRET"; exit 1; }
[ "$(cd windows && go run ./tools/release key "$SECRET")" = "$KEY" ] || { echo "Ключ не подходит к release.conf"; exit 1; }

echo "$VERSION" > VERSION
./build.sh dist
mac/dmg.sh dist
rm -rf dist/AppRoute.app   # it is in the archives, and here Spotlight would list it
windows/build.sh
cp windows/build/AppRoute.exe windows/build/AppRoute-Windows.zip dist/
(cd windows && go run ./tools/release sign "$SECRET" "$VERSION" "$NOTES" ../dist/AppRoute.exe ../dist/AppRoute-Mac.zip) > dist/update.json

read -r -p "Опубликовать версию $VERSION в github.com/$REPO? Её увидят все. [y/N] " yes || yes=""
[ "$yes" = y ] || { echo "Не опубликовано. Файлы в папке dist."; exit 0; }
gh release create "v$VERSION" --repo "$REPO" --title "AppRoute $VERSION" --notes "$NOTES" \
  dist/update.json dist/AppRoute.exe dist/AppRoute-Windows.zip dist/AppRoute-Mac.dmg dist/AppRoute-Mac.zip
