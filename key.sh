#!/bin/bash
# Access keys:
#   ./key.sh "Имя"         новый ключ без срока
#   ./key.sh "Имя" 30      новый ключ на 30 дней с активации
#   ./key.sh list          кому выданы ключи
#   ./key.sh revoke НОМЕР  отозвать ключ (номер из списка)
set -euo pipefail
cd "$(dirname "$0")"
source ./release.conf
DIR="$HOME/.approute-release"; LIST="$DIR/keys.tsv"
tool() { (cd windows && go run ./tools/release "$@"); }
[ -f "$DIR/key" ] || { echo "Нет секретного ключа: $DIR/key"; exit 1; }
umask 077; touch "$LIST"
case "${1:-}" in
  ""|-*) sed -n '2,6s/^# *//p' "$0" ;;
  list) if [ -s "$LIST" ]; then cat "$LIST"; else echo "Ключей пока нет"; fi ;;
  revoke)
    ID="${2:-}"
    grep -q "^$ID	" "$LIST" && [ -n "$ID" ] || { echo "Нет ключа с таким номером. Смотри: ./key.sh list"; exit 1; }
    IDS="$( (cat "$DIR/revoked" 2>/dev/null || true; echo "$ID") | sort -u)"
    BODY="$(tool revoke "$DIR/key" $IDS | base64)"
    # `gh api` prints its error text to stdout, so the old version is read only when the file exists.
    SHA="$(gh api "repos/$REPO/contents/revoked.txt" --jq .sha 2>/dev/null)" || SHA=""
    gh api -X PUT "repos/$REPO/contents/revoked.txt" -f message="Update revoked keys" -f content="$BODY" ${SHA:+-f sha="$SHA"} --silent
    echo "$IDS" > "$DIR/revoked"
    sed -i '' "/^$ID	/s/\$/	отозван/" "$LIST"
    echo "Ключ $ID отозван. Программа узнает об этом в течение суток, когда будет в сети." ;;
  *)
    DAYS="${2:-0}"
    [[ "$DAYS" =~ ^[0-9]{1,4}$ ]] || { echo "Срок указывают числом дней, например: ./key.sh \"Имя\" 30"; exit 1; }
    read -r ID KEY <<< "$(tool issue "$DIR/key" "$DAYS")"
    [ "$DAYS" = 0 ] && UNTIL="без срока" || UNTIL="дней с активации: $DAYS"
    # AppRoute downloads this file once, and the panel shows the number of downloads.
    echo AppRoute > "${TMPDIR:-/tmp}/$ID.txt"
    gh release view keys --repo "$REPO" >/dev/null 2>&1 || gh release create keys --repo "$REPO" --prerelease --title "Счётчики ключей" \
      --notes "Служебные файлы: по ним видно, сколько раз использовали ключ. Скачивать их не нужно." >/dev/null
    gh release upload keys "${TMPDIR:-/tmp}/$ID.txt" --repo "$REPO" >/dev/null || echo "Счётчик для ключа не создан, но сам ключ работает."
    rm -f "${TMPDIR:-/tmp}/$ID.txt"
    printf '%s\t%s\t%s\n' "$ID" "${1//	/ }" "$UNTIL" >> "$LIST"
    printf %s "$KEY" | pbcopy
    printf 'Ключ для «%s», %s. Он уже скопирован:\n\n%s\n' "$1" "$UNTIL" "$KEY" ;;
esac
