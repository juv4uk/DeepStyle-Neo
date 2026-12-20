#!/bin/sh
# Перший завантажувальний образ WSM-Neo.
#
# Що робить: бере готове кореневе дерево (build/rootfs), ставить у нього ядро
# з пакета kernel-generic, збирає initrd штатним mkinitrd Slackware і пакує
# все в ISO за допомогою grub-mkrescue.
#
# Чого не робить: не ставить систему на диск, не має інсталятора, не
# претендує на робочу стільницю. Мета одна - щоб образ завантажився до консолі.
set -eu
LC_ALL=C; export LC_ALL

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

# initrd: mkinitrd Slackware працює зсередини системи, тому - chroot.
if [ ! -f "$root/boot/initrd.gz" ]; then
  if [ -x "$root/sbin/mkinitrd" ]; then
    sudo chroot "$root" /sbin/mkinitrd -c -k "$kver" -m ext4:iso9660:sr_mod:ata_piix:ata_generic -f ext4 -r /dev/sr0 -o /boot/initrd.gz \
      || echo "ПОПЕРЕДЖЕННЯ: mkinitrd не відпрацював"
  else
    echo "ПОПЕРЕДЖЕННЯ: у дереві немає /sbin/mkinitrd - образ буде без initrd"
  fi
fi

rm -rf "$iso_dir"
mkdir -p "$iso_dir/boot/grub"
vmlinuz=$(ls "$root"/boot/vmlinuz-*"$kver" 2>/dev/null | head -1)
[ -n "${vmlinuz:-}" ] || { echo "ПОМИЛКА: немає vmlinuz для $kver" >&2; exit 2; }
# Корінь - сам ISO: файли дерева лежать у корені образу, ядро монтує /dev/sr0.
(cd "$root" && tar -cf - --exclude=./boot/vmlinuz-* . 2>/dev/null) | (cd "$iso_dir" && tar -xf -)

# Ядро й initrd кладемо ПІСЛЯ дерева: інакше розпакування може їх зачепити,
# і GRUB каже "file /boot/vmlinuz not found".
mkdir -p "$iso_dir/boot"
cp "$vmlinuz" "$iso_dir/boot/vmlinuz"
[ -f "$root/boot/initrd.gz" ] && cp "$root/boot/initrd.gz" "$iso_dir/boot/initrd.gz"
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
