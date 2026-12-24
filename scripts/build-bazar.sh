#!/bin/sh
# Збирає Базар (пакетний менеджер WSM Desktop, сховище /bazar) і кладе його в
# кореневе дерево. Живе поряд із pkgtools: система лишається на пакетах
# Slackware, Базар ставить свої пакети лише в /bazar.
# Повторно використано з juv4uk/wsm-desktop, tools/pascal/bazar.pas (пін нижче).
# Потрібні git і fpc. Використання: sh scripts/build-bazar.sh [дерево]
set -eu
pin=4b5a9af72cff1d59394d1dac0c66238087cf1d73
out=${WSM_OUT:-build}
root=${1:-$out/rootfs}
src="$out/wsm-desktop"
[ -d "$root" ] || { echo "ПОМИЛКА: немає $root" >&2; exit 2; }

if [ ! -d "$src/.git" ]; then
  git init -q "$src"
  git -C "$src" remote add origin https://github.com/juv4uk/wsm-desktop
fi
git -C "$src" fetch -q --depth 1 origin "$pin"
git -C "$src" checkout -q --detach "$pin"

mkdir -p "$out/bazar-obj" "$root/usr/bin" "$root/bazar"
# LANG: під LC_ALL=C FPC 3.2.2 зашиває кириличні сталі як '?'.
( cd "$src/tools/pascal" && LANG=C.UTF-8 LC_ALL=C.UTF-8 \
    fpc -Mobjfpc -Sh -O2 -FcUTF8 -Fu../../ui/src -FU"$OLDPWD/$out/bazar-obj" \
        -FE"$OLDPWD/$out/bazar-obj" bazar.pas > "$OLDPWD/$out/bazar-fpc.log" ) \
  || { tail -20 "$out/bazar-fpc.log"; exit 1; }
LANG=C.UTF-8 LC_ALL=C.UTF-8 "$out/bazar-obj/bazar" test
install -m 755 "$out/bazar-obj/bazar" "$root/usr/bin/bazar"
echo "BAZAR pin=$pin -> $root/usr/bin/bazar"
