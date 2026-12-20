#!/bin/sh
# Звіряє packages/base.list із PACKAGES.TXT материнського дистрибутива.
#
# Навіщо: список базових пакетів написано з пам'яті, а назви в Slackware
# змінюються між випусками. Скрипт каже, чого в дереві немає, ще до першої
# збірки - щоб не ловити це на етапі ISO.
#
# Використання:
#   sh scripts/check-packages.sh [PACKAGES.TXT] [packages/base.list]
#   sh scripts/check-packages.sh --fetch [URL-до-PACKAGES.TXT]
set -eu

LC_ALL=C; export LC_ALL

fetch_url=${WSM_PACKAGES_TXT:-https://mirrors.slackware.com/slackware/slackware64-current/PACKAGES.TXT}
if [ "${1:-}" = "--fetch" ]; then
  [ -n "${2:-}" ] && fetch_url=$2
  tmp=$(mktemp)
  trap 'rm -f "$tmp"' EXIT
  curl -fsSL "$fetch_url" -o "$tmp" || {
    echo "ПОМИЛКА: не вдалося завантажити $fetch_url" >&2
    exit 2
  }
  set -- "$tmp" "packages/base.list"
fi

pkgs=${1:-PACKAGES.TXT}
list=${2:-packages/base.list}

[ -f "$pkgs" ] || { echo "ПОМИЛКА: немає $pkgs" >&2; exit 2; }
[ -f "$list" ] || { echo "ПОМИЛКА: немає $list" >&2; exit 2; }

# PACKAGES.TXT містить рядки "PACKAGE NAME:  a/bash-5.2.026-x86_64-1.txz"
# Серію (a/, xap/ ...) з обох боків прибираємо: у дереві вона є, у списку теж,
# а порівнюємо тільки ім'я.
names=$(grep -E '^PACKAGE NAME:' "$pkgs" \
  | sed 's/^PACKAGE NAME:[[:space:]]*//' \
  | sed 's/\.t[gbx]z$//' \
  | sed 's/-[^-]*-[^-]*-[^-]*$//' \
  | sed 's#^[^/]*/##' \
  | sort -u)

missing=0
checked=0
while IFS= read -r line; do
  case $line in
    ''|'#'*) continue ;;
  esac
  pkg=${line#\#\?}
  pkg=$(printf '%s' "$pkg" | tr -d ' ')
  [ -n "$pkg" ] || continue
  name=${pkg#*/}
  checked=$((checked + 1))
  if ! printf '%s\n' "$names" | grep -qx "$name"; then
    echo "НЕМАЄ: $pkg"
    missing=$((missing + 1))
  fi
done < "$list"

echo "PACKAGES checked=$checked missing=$missing"
[ "$missing" -eq 0 ] || exit 1
echo "OK: усі пакети зі списку є в дереві"
