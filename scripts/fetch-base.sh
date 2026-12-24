#!/bin/sh
# Готує дерево базових пакетів WSM-Neo зі slackware64-current.
#
# Робить три речі й нічого більше:
#   1. тягне PACKAGES.TXT материнського дерева;
#   2. звіряє з ним список пакетів (жодної назви «на віру»);
#   3. качає рівно ті пакети, що у списку, у build/tree/<серія>/ і пише
#      build/manifest.txt з розміром і sha256 кожного.
#
# Використання: sh scripts/fetch-base.sh [дзеркало] [список]
#   список      - тека/файл зі списком, типово packages/base.list
#   WSM_LIST    - те саме через змінну середовища
#   WSM_APPEND=1 - дописати в build/manifest.txt, а не почати його заново;
#                  так профіль додається до бази, а не замінює її
set -eu
LC_ALL=C; export LC_ALL

mirror=${1:-${WSM_MIRROR:-https://mirrors.slackware.com/slackware/slackware64-current}}
out=${WSM_OUT:-build}

list=${2:-${WSM_LIST:-packages/base.list}}
[ -f "$list" ] || { echo "ПОМИЛКА: немає $list" >&2; exit 2; }

mkdir -p "$out"
echo "== дзеркало: $mirror"
curl -fsSL "$mirror/PACKAGES.TXT" -o "$out/PACKAGES.TXT" || {
  echo "ПОМИЛКА: не вдалося взяти PACKAGES.TXT" >&2; exit 2; }

# CHECKSUMS.md5 - перелік справжніх шляхів у дереві. PACKAGES.TXT віддають з
# кешу й він відстає від файлів, тому назву з версією беремо звідси.
checksums="$out/CHECKSUMS.md5"
curl -fsSL "$mirror/CHECKSUMS.md5" -o "$checksums" 2>/dev/null || : > "$checksums"

echo "== звірка списку"
sh scripts/check-packages.sh "$out/PACKAGES.TXT" "$list"

# WSM_APPEND=1 - профіль поверх бази: маніфест дописуємо, а не чистимо.
prev=0
if [ "${WSM_APPEND:-0}" = 1 ]; then
  [ -f "$out/manifest.txt" ] || : > "$out/manifest.txt"
  prev=$(wc -l < "$out/manifest.txt" | tr -d ' ')
  prev=${prev:-0}
  echo "== дописую в $out/manifest.txt (профіль: $list, уже $prev рядків)"
else
  : > "$out/manifest.txt"
fi
# Додає рядок у маніфест, оновлюючи на місці, якщо такий пакет уже є.
# Порядок рядків зберігається: маніфест задає порядок розпакування, і
# переставляти glibc-solibs у кінець лише тому, що прогін був повторний, не можна.
manifest_add() {
  awk -F'\t' -v OFS='\t' \
      -v s="$1" -v f="$2" -v sz="$3" -v sum="$4" '
    { if ($1 == s && $2 == f) { print s, f, sz, sum; found = 1 } else print }
    END { if (!found) print s, f, sz, sum }
  ' "$out/manifest.txt" > "$out/manifest.txt.new"
  mv "$out/manifest.txt.new" "$out/manifest.txt"
}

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
  # "+" у назвах (gtk+3) не має ставати оператором регулярного виразу.
  name_re=$(printf '%s' "$name" | sed 's/+/[+]/g')
  path=""
  if [ -s "$checksums" ]; then
    # Після імені мусить іти цифра: інакше "sysvinit" ловить sysvinit-scripts,
    # а "bash" - bash-completion, і в дерево їде не той пакет.
    path=$(grep -oE "\./slackware64/[^/]*/$name_re-[0-9][^/]*\.t[gbx]z\$" "$checksums" 2>/dev/null \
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
    file=$(awk -v n="$name_re-" '/^PACKAGE NAME:/{f=$3} f ~ ("^" n) {print f; exit}' "$out/PACKAGES.TXT")
  fi
  [ -n "${file:-}" ] || { echo "ПРОПУСК (немає у дереві): $pkg"; missing=$((missing + 1)); continue; }
  mkdir -p "$out/tree/$series"
  if [ -f "$out/tree/$series/$file" ]; then
    # Файл уже є (повторний прогін) - у маніфест він усе одно мусить потрапити,
    # інакше облік розходиться зі списком.
    size=$(wc -c < "$out/tree/$series/$file" | tr -d ' ')
    sum=$(sha256sum "$out/tree/$series/$file" | cut -d' ' -f1)
    manifest_add "$series" "$file" "$size" "$sum"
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
    real=$(grep -o "$name_re-[^\"<>]*\.t[gbx]z" "$index" 2>/dev/null | sort -u | tail -1)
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
  manifest_add "$series" "$file" "$size" "$sum"
  got=$((got + 1))
done < "$list"

lines=$(wc -l < "$out/manifest.txt" | tr -d ' ')
echo "FETCH_BASE list=$list packages=$got missing=$missing manifest=$lines"
[ "$missing" -eq 0 ] || exit 1
# Інваріант маніфесту: кожен пакет рівно один раз, і жодного рядка не загублено.
# Арифметику "рядків == скільки скачав цей прогін" тут тримати не можна: при
# WSM_APPEND=1 у маніфесті лежать і рядки попередніх прогонів.
uniq_lines=$(cut -f1,2 "$out/manifest.txt" | sort -u | wc -l | tr -d ' ')
[ "$lines" -eq "$uniq_lines" ] || {
  echo "ПОМИЛКА: у маніфесті $lines рядків, унікальних $uniq_lines (дублікати)" >&2
  exit 1; }
[ "$lines" -ge "$got" ] || {
  echo "ПОМИЛКА: у маніфесті $lines рядків на $got пакетів" >&2; exit 1; }
