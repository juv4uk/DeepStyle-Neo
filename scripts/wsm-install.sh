#!/bin/sh
# Встановлення WSM-Neo Reversing з Live-системи на диск.
#
# Свідомо простий: розмітка, ext4, копіювання дерева, GRUB, initrd. Жодного
# розпізнавання «зручних» випадків і жодного автоматичного вибору диска -
# ціна помилки тут - чужий диск із даними.
#
# Використання:
#   wsm-install                 # питає все інтерактивно (dialog, якщо є)
#   wsm-install --dry-run       # нічого не змінює, лише показує команди
#   wsm-install --disk /dev/sda --yes --hostname wsm-lab
#
# Розмітка (GPT, працює і для BIOS, і для UEFI):
#   1) 1 МіБ   - BIOS boot (потрібен grub для i386-pc на GPT)
#   2) 512 МіБ - EFI System (vfat)
#   3) решта   - корінь, ext4
set -eu
LC_ALL=C; export LC_ALL

dry=0; disk=""; assume=0; hostname=wsm-neo

while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) dry=1 ;;
    --yes|-y)  assume=1 ;;
    --disk)    shift; disk=${1:-} ;;
    --hostname) shift; hostname=${1:-wsm-neo} ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "ПОМИЛКА: невідомий аргумент $1" >&2; exit 2 ;;
  esac
  shift
done

run() {
  if [ "$dry" = 1 ]; then echo "DRYRUN: $*"; return 0; fi
  "$@"
}

say()  { echo "== $*"; }
die()  { echo "ПОМИЛКА: $*" >&2; exit 1; }

[ "$dry" = 1 ] || [ "$(id -u)" = 0 ] || die "потрібен root"

have_dialog=0
command -v dialog >/dev/null 2>&1 && have_dialog=1

# --- 1. вибір диска -------------------------------------------------------
if [ -z "$disk" ]; then
  say "диски в системі:"
  lsblk -dno NAME,SIZE,MODEL,TYPE 2>/dev/null | grep -w disk || \
    die "не бачу жодного диска (lsblk)"
  if [ "$have_dialog" = 1 ]; then
    list=""
    for d in /dev/sd? /dev/nvme?n? /dev/vd?; do
      [ -b "$d" ] || continue
      size=$(lsblk -dno SIZE "$d" 2>/dev/null | tr -d ' ')
      list="$list $d $size"
    done
    # shellcheck disable=SC2086
    disk=$(dialog --stdout --title "WSM-Neo: встановлення" \
      --menu "На який диск ставити? ВЕСЬ ВМІСТ БУДЕ СТЕРТО" 15 60 6 $list) || exit 1
  else
    printf 'Введіть диск (напр. /dev/sda): '
    read -r disk
  fi
fi
[ -b "$disk" ] || die "$disk не є блоковим пристроєм"

say "цільовий диск: $disk ($(lsblk -dno SIZE "$disk" 2>/dev/null | tr -d ' '))"

# --- 2. підтвердження -----------------------------------------------------
if [ "$assume" != 1 ]; then
  cat <<WARN

  УВАГА. Далі буде стерто ВСЕ на $disk:
    - таблиця розділів;
    - усі файлові системи й дані на них.

  Скасувати зараз - це Ctrl+C. Продовжити можна лише словом ТАК.

WARN
  printf 'Напишіть ТАК, щоб продовжити: '
  read -r answer
  [ "$answer" = "ТАК" ] || { echo "Скасовано."; exit 1; }
fi

# --- 3. розмітка ----------------------------------------------------------
say "розмітка GPT"
if [ "$dry" = 1 ]; then
  echo "DRYRUN: sfdisk $disk <<EOF ... (BIOS boot 1MiB, EFI 512MiB, ext4 решта)"
else
  # 1 МіБ вирівнювання: інакше grub i386-pc на GPT скаржиться на geometry.
  sfdisk --wipe always "$disk" >/dev/null 2>&1 <<SFDISK || die "sfdisk не зміг розмітити $disk"
label: gpt
start=2048, size=2048, type=21686148-6449-6E6F-744E-656564454649, name="BIOS boot"
size=1048576, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="EFI"
type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="WSM-Neo"
SFDISK
fi

# Імена розділів залежать від типу диска: sda1 / nvme0n1p1.
case $disk in
  *nvme*|*mmcblk*|*loop*) p="p" ;;
  *) p="" ;;
esac
efi="${disk}${p}2"
rootpart="${disk}${p}3"

say "форматування"
run mkfs.vfat -F32 -n WSMEFI "$efi"
run mkfs.ext4 -F -L WSMROOT "$rootpart"

# --- 4. копіювання системи ------------------------------------------------
say "копіювання системи на $rootpart"
mnt=/mnt/wsm-install
run mkdir -p "$mnt"
run mount "$rootpart" "$mnt"
if [ "$dry" != 1 ]; then
  mkdir -p "$mnt/boot/efi"
  mount "$efi" "$mnt/boot/efi" || die "не змонтувався EFI-розділ"
  # Копіюємо через tar: він є і в Live, і не залежить від rsync, якого може
  # не бути. Псевдо-ФС виключаємо явно, інакше отримаємо чужий /proc у корені.
  tar -C / -cf - \
      --exclude=./proc/* --exclude=./sys/* --exclude=./dev/* \
      --exclude=./run/* --exclude=./tmp/* --exclude=./mnt/* \
      --exclude=./media/* --exclude=./lower/* --exclude=./upper/* \
      . 2>/dev/null | tar -C "$mnt" -xf - || die "копіювання не вдалося"
fi

# --- 5. fstab, hostname ---------------------------------------------------
if [ "$dry" != 1 ]; then
  uuid_root=$(blkid -s UUID -o value "$rootpart")
  uuid_efi=$(blkid -s UUID -o value "$efi")
  cat > "$mnt/etc/fstab" <<FSTAB
# /etc/fstab: створено wsm-install
UUID=$uuid_root  /          ext4  defaults,noatime  0 1
UUID=$uuid_efi   /boot/efi  vfat  umask=0077        0 2
tmpfs            /tmp       tmpfs mode=1777         0 0
FSTAB
  printf '%s\n' "$hostname" > "$mnt/etc/HOSTNAME"
  printf '%s\n' "$hostname" > "$mnt/etc/hostname" 2>/dev/null || true
fi

# --- 6. завантажувач і initrd у chroot ------------------------------------
say "GRUB і initrd"
kver=$(ls "$mnt"/lib/modules 2>/dev/null | sort -V | tail -1 || true)
[ -n "${kver:-}" ] || { [ "$dry" = 1 ] || die "у системі немає ядра"; kver=unknown; }

if [ "$dry" = 1 ]; then
  echo "DRYRUN: chroot $mnt grub-install --target=i386-pc $disk"
  echo "DRYRUN: chroot $mnt grub-install --target=x86_64-efi --efi-directory=/boot/efi --bootloader-id=wsm"
  echo "DRYRUN: chroot $mnt mkinitrd -c -k $kver -f ext4 -r /dev/root"
  echo "DRYRUN: chroot $mnt grub-mkconfig -o /boot/grub/grub.cfg"
else
  # BIOS-завантажувач ставимо завжди: якщо машина вміє лише Legacy, це єдиний
  # спосіб завантажитись, а зайвий сектор на диску нічого не коштує.
  chroot "$mnt" grub-install --target=i386-pc --recheck "$disk" >/dev/null 2>&1 || \
    echo "УВАГА: grub для BIOS не встановився (образ усе ще може бути UEFI-здатним)"
  chroot "$mnt" grub-install --target=x86_64-efi --efi-directory=/boot/efi \
    --bootloader-id=wsm --recheck >/dev/null 2>&1 || \
    echo "УВАГА: grub для UEFI не встановився"
  chroot "$mnt" mkinitrd -c -k "$kver" -f ext4 -r "$rootpart" >/dev/null 2>&1 || \
    echo "УВАГА: mkinitrd не відпрацював - система може не завантажитись"
  chroot "$mnt" grub-mkconfig -o /boot/grub/grub.cfg >/dev/null 2>&1 || true
fi

# --- 7. пароль root -------------------------------------------------------
if [ "$dry" != 1 ] && [ "$assume" != 1 ]; then
  say "пароль root (порожній лишати не можна)"
  chroot "$mnt" passwd root || echo "УВАГА: пароль не змінено"
fi

say "розмонтування"
if [ "$dry" != 1 ]; then
  umount "$mnt/boot/efi" 2>/dev/null || true
  umount "$mnt" 2>/dev/null || true
fi

cat <<DONE

  Готово: WSM-Neo встановлено на $disk.
  Дістати носій і перезавантажитись. Перше завантаження може бути довшим:
  система вперше створює кеші.

  Якщо машина не завантажується, перевірте в BIOS порядок завантаження
  (Legacy або UEFI) - образ ставить обидва завантажувачі.

DONE
