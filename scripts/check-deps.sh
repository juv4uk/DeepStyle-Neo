#!/bin/sh
# Перевіряє, що кожна бібліотека, якої потребує хоч один ELF у дереві, справді
# є в цьому ж дереві.
#
# Навіщо це саме тут: профіль - це підмножина пакетів, і підмножина легко
# виходить неповною. Материнський Slackware ставиться цілком, тому там такої
# перевірки не потрібно; у нас - потрібно, бо tools/ може приїхати без
# бібліотеки, яку в базі ніхто не тягнув.
#
# Чого перевірка НЕ робить: не звіряє версії soname (libssl.so.3 є, а потрібен
# .so.1 - побачимо як «є»), не ловить dlopen-залежності й плагіни.
#
# Використання: sh scripts/check-deps.sh [дерево]
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
root=${1:-$out/rootfs}

[ -d "$root" ] || { echo "ПОМИЛКА: немає $root (спершу scripts/build-rootfs.sh)" >&2; exit 2; }
command -v readelf >/dev/null 2>&1 || { echo "ПОМИЛКА: потрібен readelf" >&2; exit 2; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Лічильники мусять існувати заздалегідь: інакше «нуль відсутніх» дає
# помилку читання неіснуючого файла замість чистого нуля.
: > "$tmp/count"
: > "$tmp/miss"

# Прохід 1: індекс «soname <TAB> шлях».
find "$root" -type f \( -name '*.so' -o -name '*.so.*' \) -exec sh -c '
  for f do
    s=$(readelf -d "$f" 2>/dev/null | sed -n "s/.*(SONAME).*\[\(.*\)\].*/\1/p" | head -n1)
    [ -n "$s" ] && printf "%s\t%s\n" "$s" "$f"
  done' sh {} + > "$tmp/sonames" 2>/dev/null || : > "$tmp/sonames"

# Кандидати - тільки те, де ELF реально буває: виконувані файли, бібліотеки й
# модулі ядра. Без цього фільтра на повному дереві Slackware (десятки тисяч
# файлів) скрипт форкає readelf на кожну текстову сторінку man і повзе хвилинами.
# Ціна фільтра: ELF без біта виконання і без .so/.ko у назві буде пропущено.
elf=$(printf '\177ELF')

# Прохід 2: для кожного ELF - його NEEDED, і чи є власник.
find "$root" -type f \( -perm -u+x -o -name '*.so*' -o -name '*.ko*' \) -exec sh -c '
  root=$1; idx=$2; elf=$3; res=$4; opt=$5
  shift 5
  for f do
    [ "$(head -c 4 "$f" 2>/dev/null)" = "$elf" ] || continue
    echo "ELF" >> "$res/count"
    readelf -d "$f" 2>/dev/null | sed -n "s/.*(NEEDED).*\[\(.*\)\].*/\1/p" |
    while IFS= read -r need; do
      [ -n "$need" ] || continue
      # linux-vdso - віртуальна, її немає у файловій системі.
      case $need in linux-vdso.so.*) continue ;; esac
      grep -qF "$(printf "%s\t" "$need")" "$idx" 2>/dev/null && continue
      # ld-linux і базові бібліотеки glibc лежать у /lib64, /lib, /usr/lib*,
      # але іноді без SONAME-запису в індексі - шукаємо файлом.
      found=0
      for d in lib lib64 usr/lib usr/lib64; do
        [ -e "$root/$d/$need" ] && { found=1; break; }
      done
      [ "$found" = 1 ] && continue
      # Поряд із самим файлом (RUNPATH $ORIGIN: модулі gconv і подібні).
      [ -e "${f%/*}/$need" ] && continue
      # Власні теки самого ELF (RPATH/RUNPATH): pulseaudio, elogind, libproxy.
      for d in $(readelf -d "$f" 2>/dev/null | sed -n "s/.*(R[UNPATH]*).*\[\(.*\)\].*/\1/p" | tr ":" " "); do
        case $d in
          \$ORIGIN*) d=${f%/*}${d#\$ORIGIN} ;;
          \$\{ORIGIN\}*) d=${f%/*}${d#\$\{ORIGIN\}} ;;
          *) d=$root$d ;;
        esac
        [ -e "$d/$need" ] && { found=1; break; }
      done
      [ "$found" = 1 ] && continue
      # Явно названі необовʼязкові бібліотеки (packages/optional-libs.list).
      grep -qxF "$need" "$opt" 2>/dev/null && continue
      printf "ВІДСУТНЄ: %-30s потрібне для %s\n" "$need" "${f#$root}"
      echo "MISS" >> "$res/miss"
    done
  done' sh "$root" "$tmp/sonames" "$elf" "$tmp" "${0%/*}/../packages/optional-libs.list" {} + 2>/dev/null || true

checked=$(wc -l < "$tmp/count" 2>/dev/null | tr -d ' ' || echo 0)
miss=$(wc -l < "$tmp/miss" 2>/dev/null | tr -d ' ' || echo 0)
checked=${checked:-0}; miss=${miss:-0}

echo "CHECK_DEPS elf=$checked missing=$miss root=$root"
[ "$miss" -eq 0 ]
