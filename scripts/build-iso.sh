#!/bin/sh
# Перший завантажувальний образ WSM-Neo.
#
# Що робить: бере готове кореневе дерево (build/rootfs), ставить у нього ядро
# з пакета kernel-generic, збирає initrd штатним mkinitrd Slackware і пакує
# все в ISO за допомогою grub-mkrescue.
#
# Чого не робить: не ставить систему на диск, не має інсталятора, не
# претендує на робочу стільницю. Мета одна - щоб образ завантажився до консолі.
#
# Профіль: sh scripts/build-iso.sh [base|reversing]
#   base      (типово) - цей самий образ: корінь розсипаний по ISO;
#   reversing - делегується scripts/build-reversing-iso.sh: squashfs + overlay,
#               гібридне завантаження BIOS/UEFI, інсталятор на диску.
set -eu
LC_ALL=C; export LC_ALL

profile=base
for arg in "$@"; do
  case $arg in
    base|reversing) profile=$arg ;;
    *) echo "ПОМИЛКА: невідомий профіль '$arg' (base|reversing)" >&2; exit 2 ;;
  esac
done

if [ "$profile" = reversing ]; then
  exec sh scripts/build-reversing-iso.sh
fi

out=${WSM_OUT:-build}
root="$out/rootfs"
iso_dir="$out/iso"
iso="$out/wsm-neo.iso"

[ -d "$root" ] || { echo "ПОМИЛКА: немає $root (спершу scripts/build-rootfs.sh)" >&2; exit 2; }

# Версію беремо з теки модулів: у /boot лежать і vmlinuz-generic-7.3.10, і
# посилання vmlinuz-generic, тому «tail -1» давав слово "generic".
kver=$(ls "$root"/lib/modules 2>/dev/null | sort -V | tail -1)
[ -n "${kver:-}" ] || { echo "ПОМИЛКА: у дереві немає ядра (пакет kernel-generic)" >&2; exit 2; }
echo "KERNEL $kver"

# initrd збираємо самі, на хості. Штатний mkinitrd Slackware розраховує на
# повну систему зсередини (grep, tar, pcre2, libacl) - у нашому мінімальному
# дереві цього немає, і в chroot він падає. Тому: статичний busybox + модулі
# з дерева + простий init, який монтує ISO як корінь.
bb=$(command -v busybox || true)
[ -n "$bb" ] || { echo "ПОМИЛКА: немає busybox (потрібен busybox-static)" >&2; exit 2; }

# Де в дереві init - питання не риторичне: у current /sbin/init може лежати
# як посилання або взагалі бути в /usr/sbin. Шукаємо заздалегідь і падаємо
# з ясною помилкою, а не панікою в QEMU.
initpath=$(cd "$root" && find . -maxdepth 3 -name 'init*' -type f 2>/dev/null | sort | head -3)
echo "INIT_CANDIDATES: $(echo $initpath)"
initpath=$(echo "$initpath" | grep -E '^\./(usr/)?sbin/init$' | head -1)
if [ -z "$initpath" ]; then
  echo "ПОМИЛКА: у дереві немає /sbin/init (пакет sysvinit)" >&2; exit 2
fi
echo "INIT $initpath"

initrd_dir="$out/initrd-tree"
rm -rf "$initrd_dir"
# busybox --install -s ставить посилання в /bin, /sbin, /usr/bin, /usr/sbin -
# без цих тек він сипле "No such file or directory" і не ставить жодного аплета,
# а тоді init не має навіть sh і помирає з панікою.
mkdir -p "$initrd_dir/bin" "$initrd_dir/sbin" "$initrd_dir/usr/bin" "$initrd_dir/usr/sbin" \
         "$initrd_dir/proc" "$initrd_dir/sys" "$initrd_dir/dev" "$initrd_dir/newroot"
cp "$bb" "$initrd_dir/bin/busybox"
mkdir -p "$initrd_dir/lib/modules"
cp -a "$root/lib/modules/$kver" "$initrd_dir/lib/modules/" 2>/dev/null || \
  echo "ПОПЕРЕДЖЕННЯ: у дереві немає модулів $kver"

# Heredoc у лапках: інакше зовнішній shell розкриває $BB і падає з set -u.
# Шлях до init підставляємо окремо, через sed.
cat > "$initrd_dir/init" <<'INIT'
#!/bin/busybox sh
INITPATH="@INIT@"
/bin/busybox --install -s
BB=/bin/busybox
$BB mount -t proc proc /proc
$BB mount -t sysfs sys /sys
$BB mount -t devtmpfs dev /dev 2>/dev/null
for m in sr_mod isofs ata_piix ata_generic; do $BB modprobe "$m" 2>/dev/null; done
echo "WSM-Neo initrd: монтую /dev/sr0"
$BB mount -t iso9660 -o ro /dev/sr0 /newroot || {
  echo "WSM-Neo initrd: не вдалося змонтувати корінь"; exec $BB sh; }
echo "WSM-Neo initrd: перевіряю /sbin/init"
$BB ls -l /newroot/sbin/init /newroot/bin/sh 2>&1
$BB ls -l /newroot/lib64/ld-linux-x86-64.so.2 /newroot/lib/ld-linux-x86-64.so.2 2>&1
$BB ls -l /newroot/lib64 2>&1
echo "WSM-Neo initrd: switch_root -> $INITPATH"
exec switch_root /newroot "$INITPATH"
INIT
sed -i "s|@INIT@|$initpath|" "$initrd_dir/init"
chmod +x "$initrd_dir/init"

( cd "$initrd_dir" && find . | cpio -o -H newc 2>/dev/null | gzip -1 > "../initrd.gz" ) || {
  echo "ПОМИЛКА: не зібрався initrd" >&2; exit 1; }
ls -l "$out/initrd.gz" | head -2

rm -rf "$iso_dir"
mkdir -p "$iso_dir/boot/grub"
vmlinuz=$(ls "$root"/boot/vmlinuz-*"$kver" 2>/dev/null | head -1)
[ -n "${vmlinuz:-}" ] || { echo "ПОМИЛКА: немає vmlinuz для $kver" >&2; exit 2; }
# Корінь - сам ISO: файли дерева лежать у корені образу, ядро монтує /dev/sr0.
(cd "$root" && tar -cf - --exclude=./boot/vmlinuz-* . 2>/dev/null) | (cd "$iso_dir" && tar -xf -)

# Ядро й initrd кладемо ПІСЛЯ дерева: інакше розпакування може їх зачепити,
# і GRUB каже "file /boot/vmlinuz not found".
mkdir -p "$iso_dir/boot"
# У дереві /boot/vmlinuz - це посилання на vmlinuz-generic-<версія>, і після
# копіювання дерева воно лишається висячим. Прибираємо й копіюємо справжній
# файл (-L), інакше cp відмовляється писати крізь посилання.
rm -f "$iso_dir/boot/vmlinuz" "$iso_dir/boot/initrd.gz"
cp -L "$vmlinuz" "$iso_dir/boot/vmlinuz"
cp -f "$out/initrd.gz" "$iso_dir/boot/initrd.gz"
ls -l "$iso_dir/boot" | head -10

cat > "$iso_dir/boot/grub/grub.cfg" <<'GRUB'
set timeout=5
set default=0
menuentry "WSM-Neo (перша спроба)" {
    linux /boot/vmlinuz root=/dev/sr0 ro console=ttyS0,115200
    initrd /boot/initrd.gz
}
menuentry "WSM-Neo (без initrd, діагностика)" {
    linux /boot/vmlinuz root=/dev/sr0 ro console=ttyS0,115200
}
GRUB

grub-mkrescue -o "$iso" "$iso_dir" >/dev/null 2>&1 || {
  echo "ПОМИЛКА: grub-mkrescue не зібрав образ" >&2; exit 1; }

size=$(du -sm "$iso" | cut -f1)
echo "ISO $iso size=${size}MB"
