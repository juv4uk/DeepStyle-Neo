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

count=0
while IFS= read -r pkg; do
  tar -xJf "$pkg" -C "$root" --no-same-owner --no-same-permissions 2>/dev/null || {
    echo "ПОМИЛКА: не розпакувався $pkg" >&2; exit 1; }
  count=$((count + 1))
done <<EOF2
$(find "$tree" -name '*.txz' | sort)
EOF2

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
echo "ROOTFS packages=$count missing=$missing size=${size}MB"
[ "$missing" -eq 0 ] || exit 1
