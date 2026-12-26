#!/usr/bin/env python3
"""Проба-свідок: кирилиця в .ps1 мусить мати BOM.

Windows PowerShell 5.1 (той, що у власника за замовчуванням) читає файл
без BOM як ANSI, тобто в cp1251. Українські рядки в такому файлі
перетворюються на сміття: `Write-Host 'Беру образ з останнього релізу...'`
показує не те, а шлях чи повідомлення, яке з нього читають, не збігається.

Тому кожен .ps1, у якому є хоч один не-ASCII знак, мусить починатися з
BOM UTF-8. Файл без таких знаків BOM не потребує.

Запуск: python3 scripts/check-ps1-encoding.py
"""

from __future__ import annotations

import sys
from pathlib import Path

BOM = b"\xef\xbb\xbf"
ROOT = Path(__file__).resolve().parents[1]


def utf8_console() -> None:
    """Консоль Windows кодує вивід у cp1251/cp1252 — український текст її валить."""
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except (AttributeError, ValueError, OSError):
            pass


def offenders() -> list[str]:
    found = []
    for path in sorted(ROOT.rglob("*.ps1")):
        if ".git" in path.parts:
            continue
        raw = path.read_bytes()
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError as exc:
            found.append(f"{path.relative_to(ROOT)}: не UTF-8 ({exc})")
            continue
        if any(ord(char) > 127 for char in text) and not raw.startswith(BOM):
            found.append(f"{path.relative_to(ROOT)}: кирилиця без BOM UTF-8")
    return found


def main() -> int:
    utf8_console()
    found = offenders()
    if found:
        print("ПОМИЛКА: .ps1 із кирилицею без BOM — Windows PowerShell 5.1 прочитає як cp1251")
        for line in found:
            print("  " + line)
        return 1
    print("Гаразд: усі .ps1 із кирилицею починаються з BOM UTF-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
