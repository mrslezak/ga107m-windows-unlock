# Modified 2026-10-19/20 for Windows GPU UNLOCK; changes documented in CHANGES.md.
param(
 [string]$Clang='clang',
 [string]$LldLink='lld-link',
 [string]$Python='python',
 [switch]$ExperimentalUnlock,
 [switch]$BoardGGNC51518,
 [switch]$Probe,
 [string]$Profile,
 [ValidateSet('GA107M','GA104')][string]$GpuFamily='GA107M',
 [ValidateSet('entryLatchedSs1Preserve','entryLatchedSs1Full')][string]$StockProfile='entryLatchedSs1Full'
)
$ErrorActionPreference='Stop'
Push-Location -LiteralPath $PSScriptRoot
try {
 if(!(Test-Path -LiteralPath $PSScriptRoot)){throw 'Missing output parent'}
 if($ExperimentalUnlock -and !$PSBoundParameters.ContainsKey('StockProfile')){throw '-StockProfile is required with -ExperimentalUnlock'}
 if(!$ExperimentalUnlock -and $PSBoundParameters.ContainsKey('StockProfile')){throw '-StockProfile is only valid with -ExperimentalUnlock'}
 if($Probe -and $ExperimentalUnlock){throw '-Probe cannot combine with -ExperimentalUnlock'}
 if($Profile -and $BoardGGNC51518){throw '-Profile cannot combine with -BoardGGNC51518'}
 if($GpuFamily -eq 'GA104' -and $BoardGGNC51518){throw 'GA104 cannot combine with -BoardGGNC51518'}
 if($GpuFamily -eq 'GA104' -and !$Probe -and !$Profile){throw 'GA104 unlock/preflight requires this machine profile; run Step 1 first'}

 . (Join-Path $PSScriptRoot 'toolchain.ps1')
 $toolchain=Resolve-EfiToolchain -Clang $Clang -LldLink $LldLink -ExplicitClang $PSBoundParameters.ContainsKey('Clang') -ExplicitLldLink $PSBoundParameters.ContainsKey('LldLink')
 $Clang=$toolchain.Clang
 $LldLink=$toolchain.LldLink
 Write-Host "LLVM compiler: $Clang"
 Write-Host "LLVM linker:   $LldLink"

 function Normalize-Hex([string]$Value,[string]$FieldName){
  if([string]::IsNullOrWhiteSpace($Value)){throw "Missing profile field: $FieldName"}
  $v=$Value.Trim().ToLowerInvariant()
  if($v.StartsWith('0x')){$v=$v.Substring(2)}
  if($v -notmatch '^[0-9a-f]+$'){throw "Invalid hex value for ${FieldName}: $Value"}
  return "0x${v}"
 }

 $profileObj=$null
 if($Profile){
  $profilePath=(Resolve-Path -LiteralPath $Profile).Path
  $profileObj=Get-Content -LiteralPath $profilePath -Raw | ConvertFrom-Json
  if($profileObj.schema_version -ne 1){throw "Unsupported profile schema_version: $($profileObj.schema_version)"}
  if(!$profileObj.board -or !$profileObj.igpu -or !$profileObj.bar0 -or !$profileObj.cold_pins){throw 'Profile is missing required sections'}
 }

 $out=if($ExperimentalUnlock -and $BoardGGNC51518){"build/experimental-ggnc51518/$StockProfile"}elseif($ExperimentalUnlock){"build/experimental/$StockProfile"}elseif($BoardGGNC51518 -and $Probe){'build/ggnc51518-probe'}elseif($BoardGGNC51518){'build/ggnc51518'}elseif($Probe){'build/probe'}else{'build'}
 $name=if($ExperimentalUnlock){"GA107M-EXPERIMENTAL-$StockProfile"}elseif($Probe){'GA107M-PROBE'}else{'GA107M-PREFLIGHT'}
 $defines=@()
 if($GpuFamily -eq 'GA104'){
  $out=if($ExperimentalUnlock){"build/ga104-experimental/$StockProfile"}elseif($Probe){'build/ga104-probe'}else{'build/ga104-preflight'}
  $name=$name.Replace('GA107M','GA104')
  $defines+='-DGU_PROFILE_GA104'
  if(!$profileObj){$defines+='-DGU_DISCOVER_NVIDIA'}
 }
  if($ExperimentalUnlock){$defines+= '-DGU_EXPERIMENTAL_3090';$defines+=$(switch($StockProfile){'entryLatchedSs1Preserve'{'-DGU_ENTRY_LATCHED_SS1_PRESERVE'} 'entryLatchedSs1Full'{'-DGU_ENTRY_LATCHED_SS1_FULL'}})}
  if($BoardGGNC51518){$defines+= '-DGU_BOARD_GGNC51518'}
  if($Probe){$defines+= '-DGU_PROBE_DECODE'}
 $targetPciHex='0x25A010de'
 if($GpuFamily -eq 'GA104'){$targetPciHex='0x0'} # Discovery sentinel, not a target identity.
 if($BoardGGNC51518){$targetPciHex='0x25A210de'}
 if($profileObj){
  $targetPciHex=Normalize-Hex -Value $profileObj.board.target_pci_id -FieldName 'board.target_pci_id'
  $defines+='-DGU_PROFILE_EXTERNAL'
  $defines+="-DGU_BOARD_ID=$((Normalize-Hex -Value $profileObj.board.id -FieldName 'board.id'))U"
  $defines+="-DGU_BOARD_SUBSYSTEM=$((Normalize-Hex -Value $profileObj.board.subsystem -FieldName 'board.subsystem'))U"
  $defines+="-DGU_BOARD_CLASS_DWORD=$((Normalize-Hex -Value $profileObj.board.class_dword -FieldName 'board.class_dword'))U"
  $defines+="-DGU_IGPU_ID=$((Normalize-Hex -Value $profileObj.igpu.id -FieldName 'igpu.id'))U"
  $defines+="-DGU_IGPU_SUBSYSTEM=$((Normalize-Hex -Value $profileObj.igpu.subsystem -FieldName 'igpu.subsystem'))U"
  if($profileObj.prom_sha256 -notmatch '^[0-9a-f]{64}$'){throw 'Invalid PROM SHA256'}
  $defines+=('-DGU_BOARD_PROM_SHA256=\"'+$profileObj.prom_sha256+'\"')
  $defines+="-DGU_BAR0_BASE=$((Normalize-Hex -Value $profileObj.bar0.base -FieldName 'bar0.base'))ULL"
  $defines+=('-DGU_CARD_PROFILE_PROM_SHA256=\"'+$profileObj.prom_sha256+'\"')
  $defines+="-DGU_EXPECTED_CHIP=$((Normalize-Hex -Value $profileObj.cold_pins.chip -FieldName 'cold_pins.chip'))u"
  $defines+="-DGU_EXPECTED_GFW_PLM=$((Normalize-Hex -Value $profileObj.cold_pins.gfw_plm -FieldName 'cold_pins.gfw_plm'))u"
  $defines+="-DGU_EXPECTED_GFW_BOOT=$((Normalize-Hex -Value $profileObj.cold_pins.gfw_boot -FieldName 'cold_pins.gfw_boot'))u"
  $defines+="-DGU_EXPECTED_GFW_CPUCTL=$((Normalize-Hex -Value $profileObj.cold_pins.gfw_cpuctl -FieldName 'cold_pins.gfw_cpuctl'))u"
  $defines+="-DGU_EXPECTED_WPR2_HI=$((Normalize-Hex -Value $profileObj.cold_pins.wpr2_hi -FieldName 'cold_pins.wpr2_hi'))u"
  $defines+="-DGU_EXPECTED_FEAT_PLM=$((Normalize-Hex -Value $profileObj.cold_pins.feat_plm -FieldName 'cold_pins.feat_plm'))u"
  $defines+="-DGU_DEVICE_MEMORY_SIZE=$((Normalize-Hex -Value $profileObj.cold_pins.memory -FieldName 'cold_pins.memory'))U"
    if($GpuFamily -eq 'GA104'){
     $gpuId=[Convert]::ToUInt64((Normalize-Hex $profileObj.board.id 'board.id').Substring(2),16)
     $subId=[Convert]::ToUInt64((Normalize-Hex $profileObj.board.subsystem 'board.subsystem').Substring(2),16)
     if(($gpuId -band 0xffff) -ne 0x10de -or ($gpuId -shr 16) -eq 0 -or $gpuId -gt 4294901759 -or
       $subId -eq 0 -or $subId -ge 4294967295){throw 'Invalid discovered NVIDIA PCI/subsystem identity'}
     if($profileObj.gpu_family -ne 'GA104' -or $profileObj.board.target_pci_id -ne $profileObj.board.id -or
      $profileObj.cold_pins.chip -ne '0xb74000a1' -or !$profileObj.board.bdf -or !$profileObj.igpu.bdf -or !$profileObj.config_pin){throw 'Missing or incompatible GA104 machine profile'}
    if($profileObj.igpu.id -notmatch '8086$' -or $profileObj.bar0.size -ne '0x1000000'){throw 'GA104 requires Intel hybrid display and 16 MiB BAR0'}
    foreach($entry in @(@('GPU',$profileObj.board.bdf),@('IGPU',$profileObj.igpu.bdf))){
     foreach($field in @('segment','bus','device','function')){
      $v=$entry[1].$field
      $max=switch($field){'segment'{65535} 'bus'{255} 'device'{31} 'function'{7}}
      if($null -eq $v -or $v -notmatch '^\d+$' -or [int64]$v -gt $max){throw "Invalid GA104 BDF $field"}
      $defines+="-DGU_$($entry[0])_$($field.ToUpperInvariant())=$($v)U"
     }
    }
    $offset=[int]$profileObj.config_pin.offset
    if($offset -lt 64 -or $offset -gt 252 -or ($offset%4)){throw 'Invalid config pin offset'}
    $defines+="-DGU_EXPECTED_CONFIG_CAP_OFFSET=$offset"
    $defines+="-DGU_EXPECTED_CONFIG_CAP_VALUE=$((Normalize-Hex $profileObj.config_pin.value 'config_pin.value'))U"
    foreach($selector in @('ss0','ss1')){
     $value=Normalize-Hex $profileObj.cold_pins.$selector "cold_pins.$selector"
     $n=[Convert]::ToUInt64($value.Substring(2),16)
     if(($selector -eq 'ss1' -and $n -gt 15) -or ($selector -eq 'ss0' -and ($n -eq 0 -or $n -gt 4294967294 -or ($n -band 0x88888888) -ne 0))){throw 'Invalid GA104 entry selectors'}
     $defines+="-DGU_EXPECTED_ENTRY_$($selector.ToUpperInvariant())=${value}U"
    }
    }elseif($profileObj.gpu_family -eq 'GA104' -or $profileObj.cold_pins.chip -eq '0xb74000a1'){throw 'GA104 profile requires -GpuFamily GA104'}
 }
 $targetPciDefine="-DGU_TARGET_PCI_ID=${targetPciHex}U"
 New-Item -ItemType Directory -Path $out -Force | Out-Null
 $sources=@('app','app_io','ownership','format','runtime','sha256','checks','port','compat',
  'vendor/unlock_610','vendor/prep_610','vendor/layout_610','vendor/vbios_610','vendor/gfw_eval')
 $objects=@()
 foreach($source in $sources) {
  $object="$out/"+($source -replace '/','_')+'.obj'
  & $Clang -target x86_64-pc-windows-msvc -std=c11 -ffreestanding -fno-builtin -fno-stack-protector -mno-red-zone -fshort-wchar -Os -Wall -Wextra -Werror -Wno-unused-parameter -D__KERNEL__ -DGU_UEFI_PORT $targetPciDefine @defines -I compat -I ../deps/edk2/MdePkg/Include -I ../deps/edk2/MdePkg/Include/X64 -c "$source.c" -o $object
  if($LASTEXITCODE -ne 0){throw "Compile failed: $source"};$objects+=$object
 }
 & $LldLink /nologo /nodefaultlib /subsystem:efi_application /entry:efi_main /machine:x64 /base:0 /dynamicbase /nxcompat /timestamp:0 /opt:ref /opt:icf "/map:$out/$name.map" "/out:$out/$name.EFI" @objects
 if($LASTEXITCODE -ne 0){throw 'EFI link failed'}
 & $Python verify_pe.py "$out/$name.EFI" "$out/$name.map" --output "$out/pe-verification.json"
 if($LASTEXITCODE -ne 0){throw 'PE verification failed'}
 [ordered]@{BuiltUtc=[DateTime]::UtcNow.ToString('o');TargetPci=$(if($GpuFamily -eq 'GA104' -and !$profileObj){'DISCOVER-NVIDIA-DISPLAY'}else{$targetPciHex.Replace('0x','').ToUpperInvariant()});Subsystem=$(if($profileObj){(Normalize-Hex -Value $profileObj.board.subsystem -FieldName 'board.subsystem').Replace('0x','').ToUpperInvariant()}elseif($GpuFamily -eq 'GA104'){'DISCOVERED-AT-BOOT'}elseif($BoardGGNC51518){'11401D05'}else{'88E5103C'});
  Mode=$(if($ExperimentalUnlock){'experimental-exact-card-manual-unlock'}else{'diagnostic-inventory-preflight-only'});
  CanArm=[bool]$ExperimentalUnlock;Defines=$defines;ManualConfirmation='U once; Esc or 30-second timeout cancels';
  StockProfile=$(if($ExperimentalUnlock){$StockProfile}else{$null});ColdChipExpected='from GU_EXPECTED_CHIP (pinned from preflight REPORT)';ColdSS0Expected=$(if($StockProfile -like 'entryLatchedSs1*'){'first fully validated cold entry; immutable'}elseif($ExperimentalUnlock){'n/a - entry latched profiles only'}else{'unknown'});
  ColdSS1Expected=$(if($StockProfile -like 'entryLatchedSs1*'){'first fully validated cold entry <= 0xf; immutable'}else{'unknown'});
  EntrySelectorPolicy='validated live entry; immutable within attempt; no cross-run selector equality';
  ReportEntrySelectors=$(if($profileObj){[ordered]@{SS0=$profileObj.cold_pins.ss0;SS1=$profileObj.cold_pins.ss1}}else{$null});
  SS0Target='0x88888888';SS1Target=$(if($StockProfile -eq 'entryLatchedSs1Preserve'){'preserve entry; no SS1 writes'}elseif($StockProfile -eq 'entryLatchedSs1Full'){'0x8; one guarded write'}elseif($ExperimentalUnlock){'0x8'}else{'no writes'});
  OriginalBaselineCapture='GA107M-PREFLIGHT/RUN00/REPORT.TXT';
  StockProfileSource=$(if($StockProfile -like 'entryLatchedSs1*'){'Explicit immutable validated entry latch; no fixed stock selector assumption'}else{'preflight has no selected stock profile'});
    PromSha256=$(if($profileObj){$profileObj.prom_sha256}elseif($ExperimentalUnlock){'pinned in port.h GU_CARD_PROFILE_PROM_SHA256 from this card RUN00'}else{'pending first preflight'});
    ProfilePath=$(if($Profile){$profilePath}else{$null});
    ProfileSha256=$(if($Profile){(Get-FileHash -LiteralPath $profilePath -Algorithm SHA256).Hash}else{$null});
  GpuFamily=$GpuFamily;DeviceMemorySize=$(if($profileObj){$profileObj.cold_pins.memory}else{'not measured'});HardwareTested=$false;
  EfiSha256=(Get-FileHash -LiteralPath "$out/$name.EFI" -Algorithm SHA256).Hash;
  Headers=@(Get-ChildItem -LiteralPath . -Recurse -File -Filter '*.h' | Where-Object {$_.FullName -notlike '*\build\*'} | Sort-Object FullName | ForEach-Object {[ordered]@{Path=$_.FullName.Substring($PSScriptRoot.Length+1);Sha256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash}});
  Sources=@($sources | ForEach-Object {[ordered]@{Path="$_.c";Sha256=(Get-FileHash -LiteralPath "$_.c" -Algorithm SHA256).Hash}})
  } | ConvertTo-Json -Depth 5 | Set-Content -Encoding UTF8 -LiteralPath "$out/build-manifest.json"
 "Built $name.EFI; ExperimentalUnlock=$([bool]$ExperimentalUnlock); hardware untested."
} finally {Pop-Location}
