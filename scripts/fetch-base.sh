#!/bin/sh
# Готує дерево базових пакетів WSM-Neo зі slackware64-current.
#
# Робить три речі й нічого більше:
#   1. тягне PACKAGES.TXT материнського дерева;
#   2. звіряє з ним packages/base.list (жодної назви «на віру»);
#   3. качає рівно ті пакети, що у списку, у build/tree/<серія>/ і пише
#      build/manifest.txt з розміром і sha256 кожного.
#
# Використання: sh scripts/fetch-base.sh [дзеркало]
set -eu
LC_ALL=C; export LC_ALL

mirror=${1:-${WSM_MIRROR:-https://mirrors.slackware.com/slackware/slackware64-current}}
out=${WSM_OUT:-build}

[ -f packages/base.list ] || { echo "ПОМИЛКА: немає packages/base.list" >&2; exit 2; }

mkdir -p "$out"
echo "== дзеркало: $mirror"
curl -fsSL "$mirror/PACKAGES.TXT" -o "$out/PACKAGES.TXT" || {
  echo "ПОМИЛКА: не вдалося взяти PACKAGES.TXT" >&2; exit 2; }

# CHECKSUMS.md5 - перелік справжніх шляхів у дереві. PACKAGES.TXT віддають з
# кешу й він відстає від файлів, тому назву з версією беремо звідси.
checksums="$out/CHECKSUMS.md5"
curl -fsSL "$mirror/CHECKSUMS.md5" -o "$checksums" 2>/dev/null || : > "$checksums"

echo "== звірка списку"
sh scripts/check-packages.sh "$out/PACKAGES.TXT" packages/base.list

: > "$out/manifest.txt"
missing=0
got=0
while IFS= read -r line; do
  case $line in ''|'#'*) continue ;; esac
  pkg=${line#\#\?}
  pkg=$(printf '%s' "$pkg" | tr -d ' ')
  [ -n "$pkg" ] || continue
  series=${pkg%%/*}
  name=${pkg#*/}
  # повне ім'я файла беремо з PACKAGES.TXT: там версія й архітектура
  # Шукаємо пакет у всьому дереві, без прив'язки до серії: якщо пакет
  # переїхав в іншу серію, список про це не знає, а дерево знає.
  path=""
  if [ -s "$checksums" ]; then
    # Після імені мусить іти цифра: інакше "sysvinit" ловить sysvinit-scripts,
    # а "bash" - bash-completion, і в дерево їде не той пакет.
    path=$(grep -oE "\./slackware64/[^/]*/$name-[0-9][^/]*\.t[gbx]z\$" "$checksums" 2>/dev/null \
      | sort -u | tail -1)
  fi
  if [ -n "$path" ]; then
    real_series=$(printf '%s' "$path" | sed 's#^\./slackware64/##; s#/.*##')
    file=$(printf '%s' "$path" | sed 's#.*/##')
    if [ "$real_series" != "$series" ]; then
      echo "СЕРІЯ: $pkg -> $real_series/$file"
      series=$real_series
    fi
  else
    file=$(awk -v n="$name-" '/^PACKAGE NAME:/{f=$3} f ~ ("^" n) {print f; exit}' "$out/PACKAGES.TXT")
  fi
  [ -n "${file:-}" ] || { echo "ПРОПУСК (немає у дереві): $pkg"; missing=$((missing + 1)); continue; }
  mkdir -p "$out/tree/$series"
  if [ -f "$out/tree/$series/$file" ]; then
    # Файл уже є (повторний прогін) - у маніфест він усе одно мусить потрапити,
    # інакше облік розходиться зі списком.
    size=$(wc -c < "$out/tree/$series/$file" | tr -d ' ')
    sum=$(sha256sum "$out/tree/$series/$file" | cut -d' ' -f1)
    printf '%s\t%s\t%s\t%s\n' "$series" "$file" "$size" "$sum" >> "$out/manifest.txt"
    got=$((got + 1)); continue
  fi

  url="$mirror/slackware64/$series/$file"
  if ! curl -fsSL "$url" -o "$out/tree/$series/$file" 2>/dev/null; then
    # PACKAGES.TXT і каталог можуть розходитися: індекс віддають з кешу, а
    # файли вже оновили. Тоді беремо справжню назву з каталогу серії.
    index="$out/index-$series.html"
    if [ ! -f "$index" ]; then
      curl -fsSL "$mirror/slackware64/$series/" -o "$index" 2>/dev/null || : > "$index"
    fi
    real=$(grep -o "$name-[^\"<>]*\.t[gbx]z" "$index" 2>/dev/null | sort -u | tail -1)
    if [ -n "${real:-}" ] && [ "$real" != "$file" ]; then
      echo "ІНДЕКС: $file -> $real (у PACKAGES.TXT застаріла назва)"
      file=$real
      url="$mirror/slackware64/$series/$file"
      curl -fsSL "$url" -o "$out/tree/$series/$file" 2>/dev/null || {
        rm -f "$out/tree/$series/$file"
        echo "ПОМИЛКА: не скачався $file" >&2; missing=$((missing + 1)); continue; }
    else
      rm -f "$out/tree/$series/$file"
      echo "ПОМИЛКА: не скачався $file" >&2; missing=$((missing + 1)); continue
    fi
  fi
  size=$(wc -c < "$out/tree/$series/$file" | tr -d ' ')
  sum=$(sha256sum "$out/tree/$series/$file" | cut -d' ' -f1)
  printf '%s\t%s\t%s\t%s\n' "$series" "$file" "$size" "$sum" >> "$out/manifest.txt"
  got=$((got + 1))
done < packages/base.list

lines=$(wc -l < "$out/manifest.txt" | tr -d ' ')
echo "FETCH_BASE packages=$got missing=$missing manifest=$lines"
[ "$missing" -eq 0 ] || exit 1
[ "$lines" -eq "$got" ] || {
  echo "ПОМИЛКА: у маніфесті $lines рядків на $got пакетів" >&2; exit 1; }
