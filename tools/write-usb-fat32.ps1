param(
  [Parameter(Mandatory=$true)]
  [ValidatePattern('^[A-Za-z]$')]
  [string]$DriveLetter,

  [Parameter(Mandatory=$true)]
  [string]$SourceDir,

  [switch]$Format,
  [switch]$ClearExisting,
  [string]$VolumeLabel = 'GPU-UNLOCK',

  # Required only when -Format is used. Must match: ERASE <DriveLetter>
  [string]$ConfirmErase = ''
)

$ErrorActionPreference = 'Stop'

function Require-Admin {
  $principal = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
  if (!$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Formatting requires an elevated PowerShell window.'
  }
}

function Assert-SourceTree([string]$Root) {
  $efi = Join-Path $Root 'EFI/BOOT/BOOTX64.EFI'
  if (!(Test-Path -LiteralPath $efi)) {
    throw "Source tree missing EFI payload: $efi"
  }
  $assetDirs = @('GA107M-PROBE/ASSETS','GA107M-UNLOCK/ASSETS','GA104-PROBE/ASSETS','GA104-UNLOCK/ASSETS','RTX3090-UNLOCK/ASSETS')
  $found = @($assetDirs | Where-Object { Test-Path -LiteralPath (Join-Path $Root $_) -PathType Container })
  if ($found.Count -eq 0 -and !(Test-Path -LiteralPath (Join-Path $Root 'GA104-DISCOVERY') -PathType Container)) {
    throw "Source tree missing an expected firmware assets folder: $($assetDirs -join ', ')"
  }
}

$drive = $DriveLetter.ToUpperInvariant()
$src = (Resolve-Path -LiteralPath $SourceDir).Path
Assert-SourceTree -Root $src

$vol = Get-Volume -DriveLetter $drive -ErrorAction SilentlyContinue
if (!$vol) {
  throw "Drive $drive`: not found. Insert USB drive and retry."
}

$part = Get-Partition -DriveLetter $drive -ErrorAction Stop
$disk = Get-Disk -Number $part.DiskNumber -ErrorAction Stop
if ($disk.BusType -ne 'USB') {
  throw "Refusing to write to non-USB disk (Disk $($disk.Number), BusType=$($disk.BusType))."
}

if ($Format) {
  Require-Admin

  $expected = "ERASE $drive"
  if ($ConfirmErase -ne $expected) {
    throw "Formatting is destructive. Re-run with -ConfirmErase '$expected' to proceed."
  }

  Format-Volume -DriveLetter $drive -FileSystem FAT32 -NewFileSystemLabel $VolumeLabel -Confirm:$false -Force | Out-Null
  Start-Sleep -Seconds 1
  $vol = Get-Volume -DriveLetter $drive -ErrorAction Stop
}
if ($vol.FileSystem -ne 'FAT32') {
  throw "Drive $drive`: uses '$($vol.FileSystem)', not FAT32. Back up the USB and format it as FAT32 before retrying; the wizard does not format automatically."
}

$destRoot = "$drive`:\"
if (!(Test-Path -LiteralPath $destRoot)) {
  throw "Drive root unavailable: $destRoot"
}

if ($ClearExisting) {
  Get-ChildItem -LiteralPath $destRoot -Force | Where-Object { $_.Name -ne 'System Volume Information' } | Remove-Item -Recurse -Force
}

Get-ChildItem -LiteralPath $src -Force | Copy-Item -Destination $destRoot -Recurse -Force

$bootx64 = Join-Path $destRoot 'EFI/BOOT/BOOTX64.EFI'
if (!(Test-Path -LiteralPath $bootx64)) {
  throw 'Copy verification failed: BOOTX64.EFI missing on target USB.'
}
if ((Get-FileHash -LiteralPath $bootx64 -Algorithm SHA256).Hash -ne (Get-FileHash -LiteralPath (Join-Path $src 'EFI/BOOT/BOOTX64.EFI') -Algorithm SHA256).Hash) {
  throw 'Copy verification failed: BOOTX64.EFI differs from the staged payload.'
}
if ((Test-Path -LiteralPath (Join-Path $src 'GA104-DISCOVERY') -PathType Container) -and
    !(Test-Path -LiteralPath (Join-Path $destRoot 'GA104-DISCOVERY') -PathType Container)) {
  throw 'Copy verification failed: GA104 discovery directory is missing on target USB.'
}

"USB staging complete on $drive`:"
"  Source: $src"
"  Target: $destRoot"
"  BOOTX64: $bootx64"
