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
scripts=0
while IFS="$(printf '\t')" read -r series file size sum; do
  [ -n "${file:-}" ] || continue
  pkg="$tree/$series/$file"
  if [ ! -f "$pkg" ]; then
    echo "НЕМАЄ У ДЕРЕВІ: $series/$file"
    absent=$((absent + 1)); continue
  fi
  tar -xJf "$pkg" -C "$root" --no-same-owner --no-same-permissions 2>/dev/null || {
    echo "ПОМИЛКА: не розпакувався $pkg" >&2; exit 1; }
  # Кожен пакет кладе свій install/ у спільну теку, тож doinst.sh мусить
  # відпрацювати одразу, поки його не перезаписав наступний пакет.
  if [ -f "$root/install/doinst.sh" ]; then
    ( cd "$root" && sh install/doinst.sh ) >/dev/null 2>&1 || \
      echo "ПОПЕРЕДЖЕННЯ: doinst.sh не відпрацював: ${file}"
    scripts=$((scripts + 1))
  fi
  rm -rf "$root/install"
  count=$((count + 1))
done < "$manifest"

# Що мусить бути на місці. Шукаємо за взірцем, а не за жорстким шляхом:
# Slackware переходить на об'єднаний /usr, і /bin/bash може лежати як
# /usr/bin/bash. Перевірка мусить пережити цей переїзд, але не пробачати
# відсутність файла.
missing=0
check() {
  label=$1; pattern=$2
  found=$(find "$root" -path "$pattern" -print -quit 2>/dev/null)
  if [ -n "$found" ]; then
    echo "Є: $label -> ${found#$root}"
  else
    echo "НЕМАЄ: $label ($pattern)"
    missing=$((missing + 1))
  fi
}
check "українська локаль"   '*/i18n/locales/uk_UA'
# У current дані xkeyboard-config лежать у /usr/share/xkeyboard-config-2/,
# а /usr/share/X11/xkb - лише посилання. Тому шукаємо за іменем файла.
check "розкладка ua"        '*/symbols/ua'
check "консольні карти"     '*/kbd/keymaps'
check "шрифти DejaVu"       '*/fonts/*/DejaVuSans.ttf'
check "оболонка bash"       '*/bin/bash'
check "ядро системи: ls"    '*/bin/ls'

size=$(du -sm "$root" 2>/dev/null | cut -f1)
echo "ROOTFS packages=$count absent=$absent missing=$missing size=${size}MB"
[ "$absent" -eq 0 ] || exit 1
[ "$missing" -eq 0 ] || exit 1
