#!/bin/sh
# Шукає пакети Slackware для бібліотек, яких бракує в дереві, дописує їх у
# packages/deps.list і повторює, доки check-deps.sh не пройде.
# Перед запуском: дерево вже скачане й розпаковане (fetch-base, build-rootfs).
# Використання: sh scripts/resolve-deps.sh   (завантажує пакети, запускати в CI)
set -eu
LC_ALL=C; export LC_ALL
out=${WSM_OUT:-build}
mirror=${WSM_MIRROR:-https://mirrors.slackware.com/slackware/slackware64-current}
list=packages/deps.list

curl -fsSL "$mirror/slackware64/MANIFEST.bz2" -o "$out/MANIFEST.bz2"
# Індекс «файл бібліотеки <TAB> серія/пакет».
bzcat "$out/MANIFEST.bz2" | awk '
  /Package:/ { n = $NF; sub(/^\.\//, "", n); sub(/^slackware64\//, "", n); sub(/\.t[gbx]z$/, "", n)
               sub(/-[^-]*-[^-]*-[^-]*$/, "", n); pkg = n; next }
  /\.so/     { f = $6; sub(/.*\//, "", f); if (pkg != "") print f "\t" pkg }
' > "$out/libindex.tsv"

round=0
while ! sh scripts/check-deps.sh > "$out/check-deps.log"; do
  round=$((round + 1))
  [ "$round" -le 8 ] || { echo "ПОМИЛКА: за 8 кіл не зійшлося"; tail -30 "$out/check-deps.log"; exit 1; }
  awk '/^ВІДСУТНЄ:/ {print $2}' "$out/check-deps.log" | sort -u > "$out/missing.txt"
  : > "$out/new.list"
  while IFS= read -r need; do
    # aaa_libraries - збірна копія чужих бібліотек: беремо, лише коли інших нема.
    found=$(awk -F'\t' -v n="$need" '$1 == n || index($1, n ".") == 1 {print $2}' "$out/libindex.tsv" | sort -u)
    best=$(printf '%s\n' "$found" | grep -v 'aaa_libraries' | head -1)
    [ -n "$best" ] || best=$(printf '%s\n' "$found" | head -1)
    if [ -z "$best" ]; then
      # Інший номер soname у файлі (посилання створює doinst.sh): за основою назви.
      stem=${need%%.so*}.so
      best=$(awk -F'\t' -v n="$stem" 'index($1, n ".") == 1 || $1 == n {print $2}' "$out/libindex.tsv" | grep -v 'aaa_libraries' | sort -u | head -1)
    fi
    if [ -z "$best" ]; then
      # Файл зветься інакше, ніж soname: libelf-0.197.so, libXaw7.so.7, libopenblasp-r0.3.so.
      base=$(printf '%s' "${need%%.so*}" | sed 's/+/[+]/g')
      best=$(awk -F'\t' -v re="^$base([0-9]+|p)?(-r?[0-9.]+)?[.]so" '$1 ~ re {print $2}' "$out/libindex.tsv" | grep -v 'aaa_libraries' | sort -u | head -1)
    fi
    if [ -z "$best" ]; then echo "НЕМАЄ В ДЕРЕВІ SLACKWARE: $need"; continue; fi
    grep -qxF "$best" packages/base.list packages/reversing.list "$list" 2>/dev/null \
      || echo "$best" >> "$out/new.list"
  done < "$out/missing.txt"
  sort -u "$out/new.list" -o "$out/new.list"
  [ -s "$out/new.list" ] || { echo "ПОМИЛКА: нових пакетів нема, а бібліотек бракує"; cat "$out/check-deps.log"; exit 1; }
  echo "== коло $round: +$(wc -l < "$out/new.list") пакетів"
  cat "$out/new.list" >> "$list"
  WSM_APPEND=1 WSM_LIST="$list" sh scripts/fetch-base.sh > "$out/fetch.log" 2>&1 \
    || { grep -v '^СЕРІЯ' "$out/fetch.log" | tail -30; exit 1; }
  sh scripts/build-rootfs.sh >/dev/null
done
echo "== зійшлося; packages/deps.list:"
cat "$list"
