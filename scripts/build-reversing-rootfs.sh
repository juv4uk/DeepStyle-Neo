#!/bin/sh
# Кореневе дерево профілю «реверс-інжиніринг».
#
# Складається з двох частин:
#   1. пакети Slackware current (база + packages/reversing.list);
#   2. наші власні пакети з build/own (те, чого в Slackware немає: binutils з
#      усіма архітектурами, rizin, dtc, mtd-utils, u-boot-tools, binwalk...).
#
# Після складання дерево перевіряється за списком інструментів. Це головна
# частина скрипта: «зібралося» і «те, що треба, на місці» - різні речі.
#
# Використання: sh scripts/build-reversing-rootfs.sh
#   WSM_STRICT=1 - падати, якщо якогось інструмента немає (типово: попереджати,
#                  доки власні пакети не зібрані всі)
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
root="$out/reversing-rootfs"
tree="$out/tree"
own="$out/own"
strict=${WSM_STRICT:-0}

[ -d "$tree" ] || { echo "ПОМИЛКА: немає $tree (спершу scripts/fetch-base.sh)" >&2; exit 2; }

# --- 1. розпакування пакетів Slackware -------------------------------------
rm -rf "$root"
mkdir -p "$root"

manifest="$out/manifest.txt"
[ -f "$manifest" ] || { echo "ПОМИЛКА: немає $manifest" >&2; exit 2; }

count=0; absent=0
while IFS="$(printf '\t')" read -r series file size sum; do
  [ -n "${file:-}" ] || continue
  pkg="$tree/$series/$file"
  if [ ! -f "$pkg" ]; then
    echo "НЕМАЄ У ДЕРЕВІ: $series/$file"
    absent=$((absent + 1)); continue
  fi
  # Звірка з маніфестом: пакет міг докачатись битим, і тоді дивна поведінка
  # системи шукатиметься тижнями. sha256 у маніфесті вже є - гріх не звірити.
  if [ -n "${sum:-}" ] && command -v sha256sum >/dev/null 2>&1; then
    printf '%s  %s\n' "$sum" "$pkg" | sha256sum -c - >/dev/null 2>&1 || {
      echo "ПОМИЛКА: sha256 не збігається: $pkg" >&2; exit 1; }
  fi
  tar -xJf "$pkg" -C "$root" --no-same-owner --no-same-permissions 2>/dev/null || {
    echo "ПОМИЛКА: не розпакувався $pkg" >&2; exit 1; }
  if [ -f "$root/install/doinst.sh" ]; then
    ( cd "$root" && sh install/doinst.sh ) >/dev/null 2>&1 || \
      echo "ПОПЕРЕДЖЕННЯ: doinst.sh не відпрацював: $file"
  fi
  rm -rf "$root/install"
  count=$((count + 1))
done < "$manifest"
echo "PACKAGES unpacked=$count absent=$absent"

# --- 2. наші власні пакети ------------------------------------------------
# Ставимо ПІСЛЯ материнських: свій binutils лягає в /opt і не зачіпає d/binutils,
# але порядок усе одно такий, щоб материнський файл ніколи не перезаписав наш.
owncount=0
if [ -d "$own" ]; then
  for p in "$own"/*.txz; do
    [ -f "$p" ] || continue
    tar -xJf "$p" -C "$root" --no-same-owner --no-same-permissions || {
      echo "ПОМИЛКА: не розпакувався власний пакет $p" >&2; exit 1; }
    [ -f "$root/install/doinst.sh" ] && ( cd "$root" && sh install/doinst.sh ) >/dev/null 2>&1 || true
    rm -rf "$root/install"
    owncount=$((owncount + 1))
  done
fi
echo "OWN_PACKAGES installed=$owncount"

# --- 3. українська мова з коробки ----------------------------------------
mkdir -p "$root/etc/profile.d" "$root/etc/rc.d"
cat > "$root/etc/profile.d/00-wsm-uk.sh" <<'PROF'
# Українська локаль - первинна, не переклад поверх англійської.
export LANG=${LANG:-uk_UA.UTF-8}
export LC_ALL=${LC_ALL:-uk_UA.UTF-8}
export TZ=${TZ:-Europe/Kyiv}
PROF

# Консоль: розкладка ua і кириличний шрифт. Обидва - з пакетів kbd і
# terminus-font, які вже є в базовому списку; тут ми їх лише вмикаємо.
cat > "$root/etc/rc.d/rc.wsm-console" <<'CONS'
#!/bin/sh
# Розкладка й шрифт консолі. Викликається з rc.local.
for f in /usr/share/kbd/consolefonts/UniCyr_8x16.psfu.gz \
         /usr/share/kbd/consolefonts/UniCyr_8x16.psf.gz; do
  [ -f "$f" ] && { setfont "$f" 2>/dev/null; break; }
done
[ -f /usr/share/kbd/keymaps/i386/qwerty/ua.map.gz ] && loadkeys ua 2>/dev/null
[ -f /etc/kbd/keymaps/ua.map.gz ] && loadkeys ua 2>/dev/null
exit 0
CONS
chmod +x "$root/etc/rc.d/rc.wsm-console"

if [ -f "$root/etc/rc.d/rc.local" ]; then
  grep -q 'rc.wsm-console' "$root/etc/rc.d/rc.local" 2>/dev/null || \
    printf '\n# WSM-Neo: українська консоль\n[ -x /etc/rc.d/rc.wsm-console ] && /etc/rc.d/rc.wsm-console\n' \
      >> "$root/etc/rc.d/rc.local"
  printf '[ -x /etc/rc.d/rc.wsm-binfmt ] && /etc/rc.d/rc.wsm-binfmt\n' >> "$root/etc/rc.d/rc.local"
else
  printf '#!/bin/sh\n# WSM-Neo: українська консоль\n[ -x /etc/rc.d/rc.wsm-console ] && /etc/rc.d/rc.wsm-console\n' \
    > "$root/etc/rc.d/rc.local"
  chmod +x "$root/etc/rc.d/rc.local"
fi

# --- 4. binfmt_misc: чужі бінарники запускаються як рідні ------------------
# Реєструємо лише те, для чого є qemu-*-static; решта - тихо пропускається.
cat > "$root/etc/rc.d/rc.wsm-binfmt" <<'BINF'
#!/bin/sh
# Прозорий запуск бінарників інших архітектур через qemu-user-static.
[ -d /proc/sys/fs/binfmt_misc ] || mount -t binfmt_misc binfmt_misc /proc/sys/fs/binfmt_misc 2>/dev/null
[ -d /proc/sys/fs/binfmt_misc ] || exit 0
reg() {
  arch=$1; magic=$2; mask=$3
  # Спершу статичний (працює і в chroot), потім звичайний: наш пакет
  # qemu-user збирається динамічним, бо статичний QEMU вимагає статичного
  # glib, якого в Ubuntu немає.
  q=/usr/bin/qemu-$arch-static
  [ -x "$q" ] || q=/usr/bin/qemu-$arch
  [ -x "$q" ] || return 0
  [ -e "/proc/sys/fs/binfmt_misc/qemu-$arch" ] && return 0
  printf ':qemu-%s:M::%s:%s:%s:CF' "$arch" "$magic" "$mask" "$q" \
    > /proc/sys/fs/binfmt_misc/register 2>/dev/null
}
# ARM (LE, 32 біт): e_machine=40
reg arm   '\x7fELF\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x28\x00' \
          '\xff\xff\xff\xff\xff\xff\xff\x00\x00\x00\x00\x00\x00\x00\x00\x00\xfe\xff\xff\xff'
# AArch64: e_machine=183
reg aarch64 '\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xb7\x00' \
            '\xff\xff\xff\xff\xff\xff\xff\x00\x00\x00\x00\x00\x00\x00\x00\x00\xfe\xff\xff\xff'
# MIPS (BE): e_machine=8
reg mips  '\x7fELF\x01\x02\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\x08\x00' \
          '\xff\xff\xff\xff\xff\xff\xff\x00\x00\x00\x00\x00\x00\x00\x00\x00\xfe\xff\xff\xff'
# RISC-V 64: e_machine=243
reg riscv64 '\x7fELF\x02\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x02\x00\xf3\x00' \
            '\xff\xff\xff\xff\xff\xff\xff\x00\x00\x00\x00\x00\x00\x00\x00\x00\xfe\xff\xff\xff'
exit 0
BINF
chmod +x "$root/etc/rc.d/rc.wsm-binfmt"
if [ -f "$root/etc/rc.d/rc.local" ]; then
  grep -q 'rc.wsm-binfmt' "$root/etc/rc.d/rc.local" 2>/dev/null || \
    printf '[ -x /etc/rc.d/rc.wsm-binfmt ] && /etc/rc.d/rc.wsm-binfmt\n' >> "$root/etc/rc.d/rc.local"
fi

# Завантаження з пункту «встановити на диск»: у cmdline приходить
# wsm.mode=install, і rc.local запускає інсталятор замість звичайної консолі.
if [ -f "$root/etc/rc.d/rc.local" ]; then
  grep -q 'wsm.mode=install' "$root/etc/rc.d/rc.local" 2>/dev/null || \
    printf 'case "$(cat /proc/cmdline)" in *wsm.mode=install*) /usr/local/sbin/wsm-install ;; esac\n' \
      >> "$root/etc/rc.d/rc.local"
fi

# --- 5. інсталятор і дрібниці -------------------------------------------
install -Dm 0755 scripts/wsm-install.sh "$root/usr/local/sbin/wsm-install" 2>/dev/null || \
  cp scripts/wsm-install.sh "$root/usr/local/sbin/wsm-install"

cat > "$root/etc/wsm-release" <<'REL'
WSM-Neo Reversing Edition
Профіль: реверс-інжиніринг блобів, прошивок і крос-розробка.
Ініціалізація: sysvinit. Без systemd.
REL

cat > "$root/etc/motd" <<'MOTD'

  WSM-Neo, профіль «реверс-інжиніринг»

  Мультиарх:   objdump-all, readelf -a, gdb-multiarch
  Декомпіляція: rizin  (rz-ghidra, якщо зібрано)
  Прошивки:    binwalk, unsquashfs, mkimage, dumpimage, dtc, ubireader_extract_images
  Емуляція:    qemu-arm-static та інші, прозоро через binfmt_misc
  Встановлення на диск:  wsm-install

MOTD

# --- 6. перевірка: що реально є в дереві --------------------------------
# Список - це обіцянка профілю. Кожен рядок або знаходиться, або потрапляє
# в підсумок як відсутній; мовчазного «зібралося» тут не буде.
missing=0; present=0
check_tool() {
  label=$1; shift
  for name in "$@"; do
    if find "$root" -maxdepth 5 -name "$name" -type f 2>/dev/null | head -1 | grep -q .; then
      present=$((present + 1)); return 0
    fi
  done
  echo "НЕМАЄ: $label ($*)"
  missing=$((missing + 1)); return 1
}

# Тільки objdump-all: звичайний objdump приходить із d/binutils і бачить
# лише x86_64. Якщо перевіряти його, профіль «мультиарх» звітує про успіх,
# не маючи жодної підтримки ARM.
check_tool "binutils-all (мультиарх)" objdump-all || true
check_tool "readelf"                readelf      || true
check_tool "gdb-multiarch"          gdb-multiarch gdb || true
check_tool "file"                   file         || true
check_tool "patchelf"               patchelf     || true
check_tool "strace"                 strace       || true
check_tool "hexdump/xxd"            xxd hexdump  || true
check_tool "rizin"                  rizin        || true
check_tool "binwalk"                binwalk      || true
check_tool "unsquashfs"             unsquashfs   || true
check_tool "mtd-utils"              nanddump flash_erase || true
check_tool "u-boot-tools"           mkimage dumpimage || true
check_tool "dtc"                    dtc          || true
check_tool "ubi_reader"             ubireader_extract_images || true
check_tool "flashrom"               flashrom     || true
check_tool "qemu-user"              qemu-arm qemu-arm-static || true
check_tool "fpc"                    fpc          || true
check_tool "gcc/make"               gcc make     || true

# Ініціалізація: образ мусить бути sysvinit, а не systemd.
if [ -e "$root/usr/lib/systemd/systemd" ] || [ -e "$root/lib/systemd/systemd" ]; then
  echo "ПОМИЛКА: у дереві знайшовся systemd - це не WSM-Neo" >&2; exit 1
fi
[ -x "$root/sbin/init" ] || [ -x "$root/usr/sbin/init" ] || {
  echo "ПОМИЛКА: немає /sbin/init (пакет sysvinit)" >&2; exit 1; }

size=$(du -sm "$root" | cut -f1)
echo "REVERSING_ROOTFS tools_present=$present tools_missing=$missing size=${size}MB root=$root"

if [ "$missing" -gt 0 ]; then
  if [ "$strict" = 1 ]; then
    echo "ПОМИЛКА: WSM_STRICT=1 і $missing інструментів немає" >&2; exit 1
  fi
  echo "УВАГА: $missing інструментів ще не зібрані. Образ вийде завантажувальним,"
  echo "       але неповним. Див. docs/REVERSING-ISO.md, розділ «Чого бракує»."
fi
