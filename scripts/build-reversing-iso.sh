#!/bin/sh
# Гібридний Live/інсталяційний ISO профілю «реверс-інжиніринг».
#
# Чим відрізняється від scripts/build-iso.sh (базовий образ):
#   * корінь лежить у squashfs, а не розсипаний по ISO - образ менший, і його
#     можна покласти на флешку будь-якого розміру;
#   * initrd монтує squashfs і накладає overlayfs із tmpfs - система writable
#     і живе в оперативній пам'яті, носій не чіпається;
#   * завантаження гібридне: BIOS (i386-pc) і UEFI (x86_64-efi) з одного образу.
#
# Використання: sh scripts/build-reversing-iso.sh
#   WSM_OUT=build          - тека збірки
#   WSM_ISO_NAME           - ім'я образу, типово wsm-neo-reversing.iso
#   WSM_DRYRUN=1           - нічого не запускати, лише показати команди
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
root="$out/reversing-rootfs"
iso_dir="$out/iso-reversing"
iso="$out/${WSM_ISO_NAME:-wsm-neo-reversing.iso}"
dry=${WSM_DRYRUN:-0}

[ -d "$root" ] || { echo "ПОМИЛКА: немає $root (спершу scripts/build-reversing-rootfs.sh)" >&2; exit 2; }

# Інструменти, без яких збірка неможлива. Перевіряємо всі одразу, щоб людина
# побачила повний список, а не по одній помилці за прогін.
need="mksquashfs xorriso grub-mkrescue cpio gzip"
absent=""
for t in $need; do command -v "$t" >/dev/null 2>&1 || absent="$absent $t"; done
if [ -n "$absent" ]; then
  if [ "$dry" = 1 ]; then
    echo "УВАГА: не знайдено:$absent (для DRYRUN це не заважає)"
  else
    echo "ПОМИЛКА: не знайдено:$absent" >&2
    echo "  Debian/Ubuntu: apt-get install squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin mtools busybox-static cpio" >&2
    exit 2
  fi
fi

bb=$(command -v busybox-static || command -v busybox || true)
if [ -z "$bb" ]; then
  [ "$dry" = 1 ] || { echo "ПОМИЛКА: немає busybox (потрібен busybox-static)" >&2; exit 2; }
  bb=/bin/true   # у DRYRUN initrd не збирається, шлях лише має бути непорожнім
fi

kver=$(ls "$root"/lib/modules 2>/dev/null | sort -V | tail -1)
[ -n "${kver:-}" ] || { echo "ПОМИЛКА: у дереві немає ядра (пакет kernel-generic)" >&2; exit 2; }
echo "KERNEL $kver"

initpath=$(cd "$root" && find . -maxdepth 3 -name 'init' -type f 2>/dev/null | grep -E '^\./(usr/)?sbin/init$' | head -1)
[ -n "${initpath:-}" ] || { echo "ПОМИЛКА: у дереві немає /sbin/init (пакет sysvinit)" >&2; exit 2; }
echo "INIT $initpath"

vmlinuz=$(ls "$root"/boot/vmlinuz-*"$kver" 2>/dev/null | head -1)
[ -n "${vmlinuz:-}" ] || { echo "ПОМИЛКА: немає vmlinuz для $kver" >&2; exit 2; }

# --- initrd ---------------------------------------------------------------
idir="$out/initrd-reversing"
rm -rf "$idir"
mkdir -p "$idir"/bin "$idir"/sbin "$idir"/proc "$idir"/sys "$idir"/dev
mkdir -p "$idir"/media "$idir"/lower "$idir"/upper "$idir"/newroot
cp "$bb" "$idir/bin/busybox"

# Модулі для initrd. Копіювати дерево /lib/modules цілком не можна: у
# Slackware це 77 МБ стисненого initrd, який вантажиться з флешки щоразу.
# Тому беремо рівно ті модулі, що потрібні для Live-завантаження, і їхні
# залежності з modules.dep.
mkdir -p "$idir/lib/modules/$kver"
if [ -f "$root/lib/modules/$kver/modules.dep" ]; then
  depfile="$root/lib/modules/$kver/modules.dep"
  # Підсистеми: squashfs/overlay/loop для кореня, isofs+cdrom+sr_mod для
  # носія, ahci/ata/libata/sd_mod/usb-storage/nvme/virtio для дисків,
  # ext4+jbd2+crc для встановлення на диск, xz/zstd/lz4/lzo для стиснення.
  want='squashfs|overlay|loop|isofs|sr_mod|cdrom|ahci|ata_piix|ata_generic|libata|sd_mod|usb-storage|uas|xhci|ehci|ohci|usbcore|nvme|virtio|ext4|jbd2|mbcache|crc32c|zstd|lz4|lzo|xz|deflate'
  list="$out/initrd-modules.txt"
  # shellcheck disable=SC2086
  # Шаблон шукаємо ТІЛЬКИ в імені модуля (до двокрапки), а не в усьому рядку:
  # інакше drm.ko потрапляє в initrd лише тому, що в його залежностях згадано
  # libata. Залежності після двокрапки додаємо завжди - вони потрібні.
  awk -v pat="$want" '
    {
      n = split($0, a, " ")
      key = a[1]; sub(/:$/, "", key)
      if (key ~ pat) { print key; for (i = 2; i <= n; i++) print a[i] }
    }
  ' "$depfile" | grep '\.ko' | sort -u > "$list"
  copied=0
  while IFS= read -r m; do
    src="$root/lib/modules/$kver/$m"
    [ -f "$src" ] || continue
    mkdir -p "$idir/lib/modules/$kver/$(dirname "$m")"
    cp "$src" "$idir/lib/modules/$kver/$m"
    copied=$((copied + 1))
  done < "$list"
  echo "== модулів у initrd: $copied (з $(grep -c '\.ko' "$depfile" || echo '?') у дереві)"
  # Індекси потрібні modprobe: без modules.dep він не знайде шлях до .ko.
  for f in modules.dep modules.alias modules.builtin; do
    [ -f "$root/lib/modules/$kver/$f" ] && cp "$root/lib/modules/$kver/$f" "$idir/lib/modules/$kver/"
  done
  if [ "$copied" -lt 20 ]; then
    echo "УВАГА: вибралось лише $copied модулів — беру дерево цілком (надійніше)"
    rm -rf "$idir/lib/modules/$kver"
    cp -a "$root/lib/modules/$kver" "$idir/lib/modules/"
  fi
else
  echo "ПОПЕРЕДЖЕННЯ: немає modules.dep — копіюю дерево модулів цілком" >&2
  cp -a "$root/lib/modules/$kver" "$idir/lib/modules/"
fi

cat > "$idir/init" <<'INIT'
#!/bin/busybox sh
# init у initramfs: знайти носій, змонтувати squashfs, накласти tmpfs-оверлей.
/bin/busybox --install -s
BB=/bin/busybox
export PATH=/bin:/sbin:/usr/bin:/usr/sbin
INITPATH="@INIT@"

say() { echo "wsm-live: $*"; }

$BB mount -t proc proc /proc
$BB mount -t sysfs sys /sys
$BB mount -t devtmpfs dev /dev 2>/dev/null

for m in sr_mod isofs loop squashfs overlay ahci ata_piix ata_generic sd_mod \
         usb-storage uas xhci_hcd ehci_pci nvme virtio_blk virtio_pci; do
  $BB modprobe "$m" 2>/dev/null
done

# Носій шукаємо перебором: CD/DVD, флешка, віртуальний диск. Перший, на якому
# лежить live/filesystem.squashfs, і є наш.
media=""
for dev in /dev/sr0 /dev/sr1 /dev/sda /dev/sdb /dev/sdc /dev/sdd \
           /dev/vda /dev/vdb /dev/nvme0n1 /dev/nvme0n1p1 /dev/nvme0n1p2; do
  [ -b "$dev" ] || continue
  $BB mount -t iso9660 -o ro "$dev" /media 2>/dev/null || continue
  if [ -f /media/live/filesystem.squashfs ]; then media=$dev; break; fi
  $BB umount /media 2>/dev/null
done

[ -n "$media" ] || { say "не знайшов носій із live/filesystem.squashfs"; exec $BB sh; }
say "носій: $media"

# squashfs лежить файлом на ISO, тому монтуємо його через loop, а не сам носій.
$BB mount -t squashfs -o ro,loop /media/live/filesystem.squashfs /lower 2>/dev/null || {
  say "не змонтувався squashfs"; exec $BB sh; }

$BB mount -t tmpfs -o mode=0755 tmpfs /upper || { say "немає tmpfs"; exec $BB sh; }
mkdir -p /upper/rw /upper/work

# tmpfs за замовчуванням бере половину пам'яті; для реверсу цього досить.
$BB mount -t overlay overlay \
  -o lowerdir=/lower,upperdir=/upper/rw,workdir=/upper/work /newroot || {
    say "overlay не змонтувався"; exec $BB sh; }

say "передаю керування: switch_root -> $INITPATH"
exec switch_root /newroot "$INITPATH"
INIT
sed -i "s|@INIT@|$initpath|" "$idir/init"
chmod +x "$idir/init"

echo "== initrd"
if [ "$dry" = 1 ]; then
  echo "DRYRUN: (cd $idir && find . | cpio -o -H newc | gzip -1 > $out/initrd-reversing.gz)"
else
  ( cd "$idir" && find . -print | cpio -o -H newc --quiet | gzip -1 > "../initrd-reversing.gz" ) || {
    echo "ПОМИЛКА: не зібрався initrd" >&2; exit 1; }
  ls -l "$out/initrd-reversing.gz"
fi

# --- squashfs -------------------------------------------------------------
echo "== squashfs"
if [ "$dry" = 1 ]; then
  echo "DRYRUN: mksquashfs $root $out/filesystem.squashfs -comp zstd"
else
  rm -f "$out/filesystem.squashfs"
  mksquashfs "$root" "$out/filesystem.squashfs" \
    -comp zstd -Xcompression-level 19 -noappend -no-progress -quiet || {
    echo "ПОМИЛКА: mksquashfs" >&2; exit 1; }
  ls -l "$out/filesystem.squashfs"
fi

# --- дерево ISO -----------------------------------------------------------
rm -rf "$iso_dir"
mkdir -p "$iso_dir/boot/grub" "$iso_dir/live" "$iso_dir/EFI/BOOT"
cp -L "$vmlinuz" "$iso_dir/boot/vmlinuz"
[ "$dry" = 1 ] || cp -f "$out/initrd-reversing.gz" "$iso_dir/boot/initrd.gz"
[ "$dry" = 1 ] || cp -f "$out/filesystem.squashfs" "$iso_dir/live/filesystem.squashfs"

cat > "$iso_dir/boot/grub/grub.cfg" <<'GRUB'
set timeout=10
set default=0

menuentry "WSM-Neo Reversing: Live (у пам'яті)" {
    linux /boot/vmlinuz console=tty0 console=ttyS0,115200
    initrd /boot/initrd.gz
}
menuentry "WSM-Neo Reversing: Live, докладний вивід" {
    linux /boot/vmlinuz console=tty0 console=ttyS0,115200 debug
    initrd /boot/initrd.gz
}
menuentry "WSM-Neo Reversing: встановити на диск" {
    linux /boot/vmlinuz console=tty0 console=ttyS0,115200 wsm.mode=install
    initrd /boot/initrd.gz
}
GRUB

# --- ISO ------------------------------------------------------------------
# grub-mkrescue з обома модулями (grub-pc-bin для BIOS, grub-efi-amd64-bin для
# UEFI) дає гібридний образ: його можна писати на флешку через dd і він
# завантажиться і на старих машинах, і на нових із UEFI.
echo "== ISO"
if [ "$dry" = 1 ]; then
  echo "DRYRUN: grub-mkrescue -o $iso $iso_dir"
else
  rm -f "$iso"
  grub-mkrescue -o "$iso" "$iso_dir" -- -volid WSM_NEO_REV >/dev/null 2>&1 || {
    echo "ПОМИЛКА: grub-mkrescue не зібрав образ" >&2
    echo "  потрібні: grub-pc-bin, grub-efi-amd64-bin, mtools, xorriso" >&2
    exit 1; }
  size=$(du -sm "$iso" | cut -f1)
  echo "ISO $iso size=${size}MB"
fi
