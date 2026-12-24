#!/bin/sh
# Пакує вже зібране кореневе дерево у .tar.gz, який приймає `wsl --import`.
#
# Навіщо окремий скрипт: вимоги WSL не збігаються з вимогами ISO.
#   * архів мусить бути .tar або .tar.gz - .tar.xz WSL не читає взагалі;
#   * у дереві мусять бути /bin/sh, /etc/passwd і /etc/group, інакше імпорт
#     проходить, а інстанс не стартує;
#   * /etc/wsl.conf задає монтування дисків Windows і поведінку PATH.
#
# Чого тут немає: systemd. Slackware везе sysvinit, а WSL без systemd не
# запускає init узагалі - інстанс це корінь плюс оболонка, без rc-скриптів.
# Для реверсу це радше плюс: нічого не крутиться у фоні.
#
# Використання: sh scripts/build-wsl.sh [дерево]
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
root=${1:-$out/rootfs}
name=${WSM_WSL_NAME:-wsm-neo}
dst="$out/$name-wsl.tar.gz"

[ -d "$root" ] || { echo "ПОМИЛКА: немає $root (спершу scripts/build-rootfs.sh)" >&2; exit 2; }

# Три перевірки, на яких найчастіше спотикаються.
if [ ! -e "$root/bin/sh" ] && [ ! -e "$root/usr/bin/sh" ]; then
  echo "ПОМИЛКА: у дереві немає /bin/sh - інстанс не запуститься" >&2; exit 1; fi
[ -f "$root/etc/passwd" ] || { echo "ПОМИЛКА: немає /etc/passwd" >&2; exit 1; }
[ -f "$root/etc/group" ]  || { echo "ПОМИЛКА: немає /etc/group" >&2; exit 1; }

# Дерево не чіпаємо: wsl.conf дописуємо в копію, зроблену жорсткими лінками.
stage="$out/.wsl-stage"
rm -rf "$stage"
cp -al "$root" "$stage" 2>/dev/null || cp -a "$root" "$stage"

cat > "$stage/etc/wsl.conf" <<'CONF'
# /etc/wsl.conf - налаштування WSM-Neo для WSL 2.
# Файл перезаписується при кожній збірці образу, правки тут не переживуть її.

[automount]
enabled = true
root = /mnt/
options = "metadata,umask=22,fmask=11"

[interop]
enabled = true
# PATH Windows не додаємо: інакше перша ж команда знаходить notepad.exe
# замість системної утиліти. Кому треба - увімкне собі сам.
appendWindowsPath = false

[network]
hostname = wsm-neo
generateResolvConf = true
CONF

# Користувача не створюємо: у Slackware root уже є, а useradd у профілі може
# бути відсутнім. Імпорт заходить під root - і це чесно записано в docs.

# gzip, не xz: wsl --import не читає .tar.xz (перевірено на документації й на
# практиці; .tar.zst теж не варто - не всі збірки wsl.exe його знають).
rm -f "$dst"
# Деякі службові файли (dbus-daemon-launch-helper) не читаються тим, хто збирає.
find "$stage" -type f ! -perm -u+r -exec chmod u+r {} +
# Власник у архіві - root, а не той, хто збирав: інакше setuid веде в нікуди.
tar -czf "$dst" -C "$stage" --numeric-owner --owner=0 --group=0 .

rm -rf "$stage"

size=$(wc -c < "$dst" | tr -d ' ')
mb=$((size / 1048576))
echo "BUILD_WSL image=$dst size=${mb}MB"
echo "  wsl --import $name %LOCALAPPDATA%\\WSL\\$name $(basename "$dst") --version 2"
echo "  wsl -d $name"
