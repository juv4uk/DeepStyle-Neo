#!/bin/sh
# Складає кореневе дерево WSM-Neo з пакетів, які вже скачані у build/tree.
#
# Нічого не вигадує й нічого не ставить у систему: розпаковує .txz у теку
# build/rootfs і перевіряє, що в ній справді є те, за чим ми брали пакети -
# українська локаль, розкладка, шрифти. Це перша половина етапу 1: дерево є,
# образу ще немає.
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
tree="$out/tree"
root="$out/rootfs"

[ -d "$tree" ] || { echo "ПОМИЛКА: немає $tree (спершу scripts/fetch-base.sh)" >&2; exit 2; }

rm -rf "$root"
mkdir -p "$root"

# Перелік беремо з маніфесту, а не з find: маніфест - це рівно те, що скачали,
# і він ловить розбіжність, якщо файл зник або лежить не там.
manifest="$out/manifest.txt"
[ -f "$manifest" ] || { echo "ПОМИЛКА: немає $manifest" >&2; exit 2; }

count=0
absent=0
while IFS="$(printf '\t')" read -r series file size sum; do
  [ -n "${file:-}" ] || continue
  pkg="$tree/$series/$file"
  if [ ! -f "$pkg" ]; then
    echo "НЕМАЄ У ДЕРЕВІ: $series/$file"
    absent=$((absent + 1)); continue
  fi
  tar -xJf "$pkg" -C "$root" --no-same-owner --no-same-permissions 2>/dev/null || {
    echo "ПОМИЛКА: не розпакувався $pkg" >&2; exit 1; }
  count=$((count + 1))
done < "$manifest"

# Що мусить бути на місці. Кожен пункт - конкретний файл, а не «дерево схоже
# на правильне».
check() {
  label=$1; path=$2
  if [ -e "$root$path" ]; then
    echo "Є: $label ($path)"
  else
    echo "НЕМАЄ: $label ($path)"
    missing=$((missing + 1))
  fi
}
missing=0
check "українська локаль"      /usr/share/i18n/locales/uk_UA
check "розкладка ua"           /usr/share/X11/xkb/symbols/ua
check "консольні карти"        /usr/share/kbd/keymaps
check "шрифти DejaVu"          /usr/share/fonts/TTF/DejaVuSans.ttf
check "оболонка bash"          /bin/bash
check "ядро системи: ls"       /bin/ls

size=$(du -sm "$root" 2>/dev/null | cut -f1)
echo "ROOTFS packages=$count absent=$absent missing=$missing size=${size}MB"
[ "$absent" -eq 0 ] || exit 1
[ "$missing" -eq 0 ] || exit 1
