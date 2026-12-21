#!/bin/sh
# Збирає власні пакети (packages/own/*/*.SlackBuild) у build/own/*.txz.
#
# Це саме те, чого немає в Slackware: binutils з усіма архітектурами, rizin,
# dtc, mtd-utils, u-boot-tools, binwalk. Кожен пакет - окремий SlackBuild,
# материнські файли не перезаписуються (правило проєкту).
#
# Використання: sh scripts/build-own-packages.sh [ім'я ...]
#   без аргументів - усе, що є в packages/own/*/
#   WSM_OWN_FAIL=1 - падати на першій невдачі (типово: зібрати що вдалось)
set -eu
LC_ALL=C; export LC_ALL

out=${WSM_OUT:-build}
mkdir -p "$out/own"

fail=0; built=0; skipped=0
targets="$*"
if [ -z "$targets" ]; then
  targets=$(cd packages/own && for d in */; do
    [ "$d" = "_template/" ] && continue
    ls "$d"*.SlackBuild >/dev/null 2>&1 && echo "${d%/}"
  done)
fi

[ -n "$targets" ] || { echo "немає власних пакетів у packages/own"; exit 0; }

for name in $targets; do
  sb=$(ls packages/own/"$name"/*.SlackBuild 2>/dev/null | head -1)
  if [ -z "$sb" ]; then echo "ПРОПУСК: немає SlackBuild для $name"; skipped=$((skipped+1)); continue; fi
  echo "== $name ($sb)"
  if sh "$sb"; then
    built=$((built + 1))
  else
    echo "ПОМИЛКА: $name не зібрався"
    fail=$((fail + 1))
    [ "${WSM_OWN_FAIL:-0}" = 1 ] && exit 1
  fi
done

echo "OWN_BUILD built=$built failed=$fail skipped=$skipped dir=$out/own"
[ "$fail" -eq 0 ] || [ "${WSM_OWN_FAIL:-0}" != 1 ] || exit 1
