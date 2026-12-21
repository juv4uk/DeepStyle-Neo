# WSM-Neo Reversing ISO: як збирається і як користуватись

Live/інсталяційний образ для розбору бінарників, прошивок і крос-розробки.
Легкий, без systemd, з українською консоллю з коробки.

## Швидкий старт

```sh
sh scripts/fetch-base.sh                                                  # база
WSM_APPEND=1 WSM_LIST=packages/reversing.list sh scripts/fetch-base.sh    # профіль
sh scripts/build-own-packages.sh                                          # своє
sh scripts/build-reversing-rootfs.sh                                      # дерево
sh scripts/build-iso.sh reversing                                         # образ
```

Результат: `build/wsm-neo-reversing.iso`.

Однією командою те саме робить `scripts/build-iso.sh reversing`, але йому
потрібне вже зібране дерево — тому кроки вище йдуть окремо.

## Що всередині

| Інструмент | Звідки | Навіщо |
|---|---|---|
| `gdb`, `strace`, `valgrind` | Slackware `d/` | покрокове виконання, системні виклики |
| `file`, `xxd`, `hexdump` | Slackware | що це за файл і що в ньому |
| `unsquashfs` | Slackware `a/` | корінь більшості прошивок роутерів |
| `p7zip`, `lz4` | Slackware | архіви всередині прошивок |
| `git`, `gcc`, `make` | Slackware `d/` | збірка власних інструментів на місці |
| **`objdump-all`** | власний пакет | `binutils` з `--enable-targets=all`: x86-64, ARM, MIPS, RISC-V, C-SKY |
| **`rizin`** | власний пакет | консольний реверс-фреймворк, без Java |
| **`dtc`** | власний пакет | Device Tree: без нього `.dtb` — просто блоб |
| **`binutils-all`** | власний пакет | `objdump-all`, `readelf-all`: ARM, MIPS, RISC-V, C-SKY; ставиться в `/opt`, не зачіпає `d/binutils` |
| **`patchelf`** | власний пакет | правити interpreter і RPATH у чужому ELF |
| **`ubi_reader`** | власний пакет | `ubireader_extract_images` для UBI/UBIFS |
| **`binwalk`** | власний пакет | v3 на Rust: пошук форматів усередині блоба |
| **`flashrom`** | власний пакет | читання/запис SPI-флеш, у т.ч. через CH341A |
| **`u-boot-tools`** | власний пакет | `mkimage`, `dumpimage`, `mkenvimage` |
| **`mtd-utils`** | власний пакет | `nanddump`, `flash_erase`, `mkfs.ubifs`, `ubiformat` |
| **`u-boot-tools`** | власний пакет | `mkimage`, `dumpimage`, `mkenvimage` |
| **`ubi_reader`** | власний пакет | розбір UBI-образів NAND |
| **`flashrom`** | власний пакет | читання й запис SPI-флеш |
| **`qemu-user`** | власний пакет | запуск чужих бінарників через `binfmt_misc`: arm, aarch64, mips, mips64, riscv64, ppc64le |
| `fpc` | власний пакет | Free Pascal: «Кісточка» і власні тулзи |

Позначка **жирним** — те, чого в Slackware немає і що збирається з
`packages/own/`. Станом на 21.12.2026 у репозиторії є рецепти для `rizin` і
`dtc`; решта — у черзі (див. «Чого бракує»).

`objdump-all` ставиться в `/opt/binutils-all` і **не** перезаписує `d/binutils`:
правило проєкту — жодних патчів материнських пакетів.

## Як влаштований образ

```
ISO9660 (гібрид: BIOS + UEFI)
├── boot/vmlinuz              ядро з пакета kernel-generic
├── boot/initrd.gz            busybox + модулі + свій init
├── boot/grub/grub.cfg        три пункти меню
└── live/filesystem.squashfs  усе кореневе дерево, zstd
```

**Чому squashfs, а не «дерево розсипом по ISO»** (як у базовому образі):
профіль реверсу важкий, і на флешці він має займати менше. Плюс squashfs
стискається краще за окремі файли.

**Чому overlayfs.** squashfs — read-only. `init` у initrd монтує його в
`/lower`, створює tmpfs у `/upper` і накладає overlay у `/newroot`. Система
стає writable, усі зміни живуть у пам'яті й зникають при вимкненні — носій не
чіпається взагалі. Це і є «Live в оперативній пам'яті».

**Чому гібридне завантаження.** `grub-mkrescue` з `grub-pc-bin` (BIOS) і
`grub-efi-amd64-bin` (UEFI) дає один образ, який стартує і на машині 2008
року, і на новій з UEFI. Той самий образ пишеться на флешку через `dd`.

**Ініціалізація** — sysvinit. Жодного systemd: у дереві його немає, а
`build-reversing-rootfs.sh` окремо перевіряє, що він не проник.

## Запуск у QEMU

```sh
sh scripts/run-qemu.sh build/wsm-neo-reversing.iso     # типова машина проєкту
```

**Не використовуйте `--plain` для цього образу.** У `scripts/run-qemu.sh` це
`-m 128`: базовому образу вистачає, бо корінь лежить на ISO, а реверс-профілю
ні — overlayfs живе в tmpfs, тобто в пам'яті, і 128 МБ скінчаться ще до
завантаження оболонки. Мінімум, на якому це має сенс, — 2 ГБ.

Мінімальний запуск вручну:

```sh
qemu-system-x86_64 -m 2048 -cdrom build/wsm-neo-reversing.iso \
  -boot d -serial stdio -no-reboot
```

Якщо образ узято з релізу, а не зібрано локально:

```sh
gh release download --repo juv4uk/DeepStyle-Neo \
  --pattern wsm-neo-reversing.iso --dir build --clobber
```

(`run-qemu.sh --download` тут не підходить: він качає `wsm-neo.iso`, базовий
образ, а не цей.)

У консолі: вхід `root` без пароля (Live). Далі `rizin`, `objdump-all`,
`unsquashfs`, `binwalk`.

## Запис на флешку

```sh
lsblk                                   # переконайтесь, що бачите СВОЮ флешку
sudo dd if=build/wsm-neo-reversing.iso of=/dev/sdX bs=4M status=progress conv=fsync
```

Помилка з `of=` стирає диск. Перевіряйте двічі.

## Встановлення на диск

З меню GRUB: «WSM-Neo Reversing: встановити на диск» — у cmdline додається
`wsm.mode=install`, і `rc.local` запускає `wsm-install`.

Або з консолі: `wsm-install` (інтерактивно), `wsm-install --dry-run` (лише
показати команди), `wsm-install --disk /dev/sda --yes` (без питань).

Що робить інсталятор: GPT (BIOS boot 1 МіБ + EFI 512 МіБ + ext4 решта),
`mkfs.ext4`, копіювання дерева через `tar`, `/etc/fstab` за UUID,
`grub-install` для **обох** цілей (i386-pc і x86_64-efi), `mkinitrd`, пароль
root. Пароль порожнім не лишається.

## Збірка на власній машині

Debian/Ubuntu:

```sh
sudo apt-get install squashfs-tools xorriso grub-pc-bin grub-efi-amd64-bin \
     mtools busybox-static cpio shellcheck
```

Потрібні саме `grub-pc-bin` **і** `grub-efi-amd64-bin`: з одним із них образ
вийде завантажуваним лише на половині машин.

## CI

`.github/workflows/build-reversing-iso.yml`:

- запуск вручну (`workflow_dispatch`) або на зміни в `scripts/`, `packages/`,
  або на тег `v*`;
- звільняє місце на раннері (прибирає .NET, Android SDK, GHC, CodeQL);
- ставить інструменти збірки;
- `shellcheck -S warning -s sh` на всіх скриптах — падає на помилках і
  попередженнях, не на стилістиці;
- збирає дерево, ISO, рахує `sha256sum`;
- прогонить `boot-test.sh` у QEMU: ядро, носій, передача керування init;
- викладає ISO, `.sha256` і лог завантаження в артефакти;
- на тег `v*` — публікує в Releases.

## Чого бракує

Станом на 21.12.2026 власні пакети є для `rizin`, `dtc`, `binutils-all`,
`patchelf`, `ubi_reader`, `flashrom`, `u-boot-tools` і `binwalk`. Рецепти є для всіх позицій списку. `build-reversing-rootfs.sh` усе одно
друкує `НЕМАЄ:`, якщо пакет не зібрався — це і є сигнал, що образ неповний.

`ltrace` свідомо прибрано з профілю: він майже не розвивається і ламається на
PIE-бінарниках, а сучасні бінарники майже всі PIE. Виклики бібліотек краще
видно через `strace` (системні виклики), `gdb` (breakpoints на функціях) і
`rizin` (статичний розбір).

Дві позиції зроблено інакше, ніж решту, і це варто знати:

- **`qemu-user`** збирається динамічним, а не `-static`: статичний QEMU
  вимагає статичного glib, якого в Ubuntu немає. Для запуску всередині нашої
  системи цього досить; `rc.wsm-binfmt` шукає і `qemu-$arch-static`, і
  `qemu-$arch`. Версію рецепт не фіксує — бере найновішу з `download.qemu.org`,
  щоб новий реліз не обертався 404.
- **`fpc`** ставиться з офіційних бінарників проєкту, а не з джерел: повний
  бутстреп компілятора — ланцюжок на години. `install.sh` із тарболу не
  використовується (він інтерактивний), файли розкладаються явно.

Щоб зробити вимогу жорсткою (як велить філософія проєкту — «тільки перевірене
й зібране»), запускайте з `WSM_STRICT=1` або зніміть галочку `strict` у
workflow. Тоді образ не збереться, поки кожен інструмент не на місці.

Назви пакетів Slackware у `packages/reversing.list` написані з пам'яті:
перший прогін `check-packages.sh` — це звірка, і `missing` мусить стати 0.

## Ризики

- **Ядро й initrd.** Використовується `kernel-generic` зі Slackware: squashfs,
  overlay і loop у ньому — модулі, тому вони мусять бути в initrd. Скрипт не
  копіює `/lib/modules` деревом (це давало initrd на 77 МБ), а вибирає модулі
  з `modules.dep` за підсистемами (squashfs, overlay, loop, isofs, cdrom,
  ahci/libata, sd_mod, usb-storage, nvme, virtio, ext4, zstd/lz4/xz) разом із
  залежностями. Якщо вибралось менше 20 модулів — падає назад на повне дерево,
  щоб не зібрати незавантажуваний образ. Якщо колись з'явиться власне ядро —
  міняється один рядок.
- **Пам'ять.** Overlay живе в tmpfs, тобто в RAM, і це головне обмеження
  профілю: на 128 МБ образ не завантажиться взагалі, на 2 ГБ працює, але
  велике розпакування прошивки може вичерпати tmpfs. Пункт меню з `debug`
  показує, де саме скінчилось.
- **`dd` на флешку** стирає все на носії без питань.
- **`wsm-install` пише на диск.** Захист — тільки підтвердження словом «ТАК» і
  `--dry-run`. Автоматичного вибору диска немає навмисно.

## Перевірено локально

- `shellcheck -S warning -s sh` — чисто на всіх скриптах;
- `sh -n` на кожному скрипті й на згенерованих `rc.local`, `rc.wsm-console`,
  `rc.wsm-binfmt`, `wsm-install`, `init` в initrd;
- `build-reversing-rootfs.sh` на синтетичному дереві пакетів: 7 пакетів
  розпаковано, власний пакет поставлено, 4 інструменти знайдено, 15 — у
  списку відсутніх, `WSM_STRICT=1` падає з кодом 1;
- `build-iso.sh reversing` у `WSM_DRYRUN=1`: правильні команди для cpio,
  mksquashfs, grub-mkrescue; initrd містить `squashfs.ko`, а `gpu` вирізано.

Не перевірено: справжня збірка (немає мережі до дзеркала Slackware у
середовищі розробки), реальне завантаження в QEMU, `wsm-install` на диску.
