# SPDX-License-Identifier: LicenseRef-VOLNOSTI
#
# Запуск образу WSM-Neo у QEMU на машині, близькій до заліза власника.
# Профіль той самий, що в wsm-desktop/kernel/run-qemu.ps1:
#   i5-6400 (Skylake, 4 ядра), WHPX, 16 ГіБ, вікно 960x540 на моніторі 1920x1080,
#   плата Gigabyte H170-Gaming 3, три диски (120G SSD, 298G HDD, 932G NVMe),
#   xHCI, e1000e, Intel HDA. Ввід типово PS/2: USB-драйверів у системі ще нема.
#
#   powershell -File scripts\run-qemu.ps1            # типова машина
#   powershell -File scripts\run-qemu.ps1 -Plain     # мала проста машина (128 МіБ)
#   powershell -File scripts\run-qemu.ps1 -FullScreen
#   powershell -File scripts\run-qemu.ps1 -Usb       # USB-клавіатура й миша
#   powershell -File scripts\run-qemu.ps1 -Download  # взяти ISO з останнього релізу
#
# Образ не змінюється (-snapshot), фізичні диски не використовуються.

param(
    [string]$Iso = '',
    [string]$Qemu = '',
    [switch]$Download,
    [switch]$Plain,
    [switch]$Usb,
    [switch]$FullScreen,
    [ValidatePattern('^\d+x\d+$')]
    [string]$Resolution = '960x540',
    [string]$Memory = '16G'
)

$ErrorActionPreference = 'Stop'

if (-not $Qemu) {
    $cmd = Get-Command qemu-system-x86_64 -ErrorAction SilentlyContinue
    if ($cmd) { $Qemu = $cmd.Source } else { $Qemu = 'C:\Program Files\qemu\qemu-system-x86_64.exe' }
}
if (-not (Test-Path $Qemu)) {
    Write-Error "QEMU не знайдено: $Qemu. Встановіть: winget install SoftwareFreedomConservancy.QEMU"
}

if (-not $Iso) { $Iso = Join-Path (Split-Path $PSScriptRoot) 'build\wsm-neo.iso' }
if ($Download -or -not (Test-Path $Iso)) {
    Write-Host 'Беру образ з останнього релізу...'
    New-Item -ItemType Directory -Force (Split-Path $Iso) | Out-Null
    gh release download --repo juv4uk/DeepStyle-Neo --pattern 'wsm-neo.iso' --dir (Split-Path $Iso) --clobber
    if ($LASTEXITCODE -ne 0) { Write-Error 'Не вдалося взяти образ: перевірте gh auth status.' }
}
if (-not (Test-Path $Iso)) { Write-Error "Образ не знайдено: $Iso" }

Write-Host "Образ: $Iso"

if ($Plain) {
    & $Qemu -name 'WSM-Neo (проста)' -machine q35 -m 128 -vga std `
        -cdrom $Iso -boot d -rtc base=localtime -serial stdio -no-reboot -snapshot
    return
}

$diskDir = Join-Path (Split-Path $PSScriptRoot) '..\build\qemu-disks'
New-Item -ItemType Directory -Force $diskDir | Out-Null
$qemuImg = Join-Path (Split-Path $Qemu) 'qemu-img.exe'
$disks = @{ 'evo' = '120G'; 'hd321kj' = '298G'; 'nvme' = '932G' }
foreach ($name in $disks.Keys) {
    $path = Join-Path $diskDir "$name.qcow2"
    if (-not (Test-Path $path)) {
        & $qemuImg create -q -f qcow2 $path $disks[$name]
        if ($LASTEXITCODE -ne 0) { Write-Error "qemu-img не створив $path" }
    }
}

$width, $height = $Resolution -split 'x'
$board = 'manufacturer=Gigabyte Technology Co. Ltd.,product=H170-Gaming 3'
$machine = @(
    '-machine', 'q35', '-accel', 'whpx', '-accel', 'tcg',
    '-cpu', 'Skylake-Client-v3', '-smp', '4,cores=4,threads=1', '-m', $Memory,
    '-smbios', "type=1,$board", '-smbios', "type=2,$board",
    '-vga', 'none', '-device', "VGA,xres=$width,yres=$height",
    '-device', 'qemu-xhci,id=xhci',
    '-drive', "if=none,id=cd,format=raw,file=$Iso,media=cdrom,readonly=on",
    '-device', 'ide-cd,drive=cd,bus=ide.2,bootindex=1',
    '-drive', "if=none,id=evo,file=$diskDir\evo.qcow2",
    '-device', 'ide-hd,drive=evo,bus=ide.0,model=Samsung SSD 850 EVO 120GB',
    '-drive', "if=none,id=hd,file=$diskDir\hd321kj.qcow2",
    '-device', 'ide-hd,drive=hd,bus=ide.1,model=SAMSUNG HD321KJ',
    '-drive', "if=none,id=nv,file=$diskDir\nvme.qcow2",
    '-device', 'nvme,drive=nv,serial=WSM-QEMU',
    '-nic', 'user,model=e1000e',
    '-audiodev', 'none,id=audio', '-device', 'ich9-intel-hda', '-device', 'hda-duplex,audiodev=audio')
if ($Usb) {
    $machine += @('-device', 'usb-kbd,bus=xhci.0', '-device', 'usb-mouse,bus=xhci.0')
    Write-Host 'USB-клавіатура й миша, як на залізі.'
}
$view = @('-display', 'gtk,zoom-to-fit=off')
if ($FullScreen) {
    $view += '-full-screen'
    Write-Host 'Повний екран: Ctrl+Alt+F вихід, Ctrl+Alt+G відпустити мишу.'
}
& $Qemu -name 'WSM-Neo H170' @machine @view -rtc base=localtime -serial stdio -no-reboot
