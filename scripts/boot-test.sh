#!/bin/sh
# Пробує завантажити зібраний образ у QEMU і каже, чи дійшло до init.
#
# Це не «образ працює»: ми лише перевіряємо, що ядро стартує, знаходить
# корінь на /dev/sr0 і передає керування init. Стільниця, мережа й диски
# тут не перевіряються.
set -eu
LC_ALL=C; export LC_ALL

iso=${1:-build/wsm-neo.iso}
log=${WSM_BOOT_LOG:-build/boot.log}

[ -f "$iso" ] || { echo "ПОМИЛКА: немає $iso" >&2; exit 2; }

# -nographic віддає серійну консоль у stdout; таймаут - бо система без init
# може зависнути назавжди, і тоді збірка не має чекати.
# -cpu max: busybox-static зібраний з інструкціями, яких типовий qemu64 не має,
# і падає з "invalid opcode" ще до того, як щось встигає статися.
timeout 120 qemu-system-x86_64 \
  -m 1024 -cpu max -cdrom "$iso" -boot d -no-reboot \
  -nographic -serial mon:stdio > "$log" 2>&1 || true

lines=$(wc -l < "$log" | tr -d ' ')
echo "BOOT_TEST log_lines=$lines"

ok=0
check() {
  label=$1; pattern=$2
  if grep -qE "$pattern" "$log"; then
    echo "Є: $label"
    ok=$((ok + 1))
  else
    echo "НЕМАЄ: $label"
  fi
}
check "ядро стартувало"        'Linux version [0-9]'
check "знайшло корінь"         'sr0|ISO9660|isofs'
# Ознаки того, що керування перейшло цільовій системі: switch_root з нашого
# initrd, повідомлення rc-скриптів Slackware (tmpfs, zram) або INIT:.
check "передало керування init" 'switch_root ->|Run /sbin/init|INIT:|zram|tmpfs'

if grep -qE 'Kernel panic' "$log"; then
  echo "ПОМИЛКА: kernel panic під час завантаження" >&2; exit 1
fi
# Три перевірки вище - обов'язкові всі. Раніше «немає паніки» стояло серед
# них і рахувалося як успіх, коли паніка БУЛА - тобто CI міг сказати OK на
# зламаному образі.
[ "$ok" -ge 3 ] || { echo "ПОМИЛКА: образ не дійшов до init" >&2; exit 1; }
echo "OK: образ завантажується до init"
