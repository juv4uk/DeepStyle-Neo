#!/bin/sh
# Той самий профіль, що scripts/run-qemu.ps1, але для Linux.
#   sh scripts/run-qemu.sh            # типова машина
#   sh scripts/run-qemu.sh --plain    # мала проста машина
#   sh scripts/run-qemu.sh --download # взяти образ з останнього релізу
set -eu
LC_ALL=C; export LC_ALL

iso=build/wsm-neo.iso
plain=0
for arg in "$@"; do
  case $arg in
    --plain) plain=1 ;;
    --download) mkdir -p build; gh release download --repo juv4uk/DeepStyle-Neo --pattern wsm-neo.iso --dir build --clobber ;;
    *) iso=$arg ;;
  esac
done
[ -f "$iso" ] || { echo "ПОМИЛКА: немає $iso (--download або вкажіть шлях)" >&2; exit 2; }

if [ "$plain" = 1 ]; then
  exec qemu-system-x86_64 -name 'WSM-Neo (проста)' -machine q35 -m 128 -vga std \
    -cdrom "$iso" -boot d -serial stdio -no-reboot -snapshot
fi

dir=build/qemu-disks
mkdir -p "$dir"
for spec in evo:120G hd321kj:298G nvme:932G; do
  name=${spec%%:*}; size=${spec#*:}
  [ -f "$dir/$name.qcow2" ] || qemu-img create -q -f qcow2 "$dir/$name.qcow2" "$size"
done

exec qemu-system-x86_64 -name 'WSM-Neo H170' \
  -machine q35 -cpu Skylake-Client-v3 -smp 4,cores=4,threads=1 -m 16G \
  -smbios type=1,manufacturer='Gigabyte Technology Co. Ltd.',product='H170-Gaming 3' \
  -vga none -device VGA,xres=960,yres=540 \
  -device qemu-xhci,id=xhci \
  -drive "if=none,id=cd,format=raw,file=$iso,media=cdrom,readonly=on" \
  -device ide-cd,drive=cd,bus=ide.2,bootindex=1 \
  -drive "if=none,id=evo,file=$dir/evo.qcow2" -device ide-hd,drive=evo,bus=ide.0,model='Samsung SSD 850 EVO 120GB' \
  -drive "if=none,id=hd,file=$dir/hd321kj.qcow2" -device ide-hd,drive=hd,bus=ide.1,model='SAMSUNG HD321KJ' \
  -drive "if=none,id=nv,file=$dir/nvme.qcow2" -device nvme,drive=nv,serial=WSM-QEMU \
  -nic user,model=e1000e \
  -audiodev none,id=audio -device ich9-intel-hda -device hda-duplex,audiodev=audio \
  -rtc base=localtime -serial stdio -no-reboot
