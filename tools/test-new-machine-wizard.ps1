$ErrorActionPreference = 'Stop'
$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('wizard-test-' + [guid]::NewGuid())
$oldCapture = $env:WIZARD_TEST_CAPTURE

function Assert-True([bool]$Condition, [string]$Message) {
  if (!$Condition) { throw $Message }
}

try {
  $batchTools = Join-Path $temp 'batch\tools'
  New-Item -ItemType Directory -Path $batchTools -Force | Out-Null
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'new-machine-wizard.cmd') -Destination $batchTools
  @'
param([string]$Mode, [string]$GpuFamily='GA107M', [string]$UsbDriveLetter, [string]$ReportPath,
      [switch]$UsbClearExisting, [switch]$ConfigureHoldTaskNow, [switch]$SkipConfigureHoldPrompt)
@{ Mode = $Mode; GpuFamily = $GpuFamily; UsbDriveLetter = $UsbDriveLetter; ReportPath = $ReportPath;
   Clear = [bool]$UsbClearExisting; Hold = [bool]$ConfigureHoldTaskNow } |
  ConvertTo-Json | Set-Content -LiteralPath $env:WIZARD_TEST_CAPTURE
'@ | Set-Content -LiteralPath (Join-Path $batchTools 'new-machine-wizard.ps1')
  $env:WIZARD_TEST_CAPTURE = Join-Path $temp 'capture.json'
  $wizard = Join-Path $batchTools 'new-machine-wizard.cmd'

  function Test-Batch([string[]]$InputLines) {
    Remove-Item -LiteralPath $env:WIZARD_TEST_CAPTURE -ErrorAction SilentlyContinue
    $inputFile = Join-Path $temp 'input.txt'
    [System.IO.File]::WriteAllLines($inputFile, $InputLines)
    $ErrorActionPreference = 'Continue'
    $output = & $env:ComSpec /d /c "`"`"$wizard`" < `"$inputFile`"`"" 2>&1
    $exitCode = $LASTEXITCODE
    $ErrorActionPreference = 'Stop'
    Assert-True ($exitCode -eq 0) "Wizard failed for [$($InputLines -join ', ')]: $output"
    Assert-True (Test-Path -LiteralPath $env:WIZARD_TEST_CAPTURE) "Wizard did not invoke PowerShell: $output"
    return (Get-Content -LiteralPath $env:WIZARD_TEST_CAPTURE -Raw | ConvertFrom-Json)
  }

  $result = Test-Batch @('1', 'E:', 'Y')
  Assert-True ($result.Mode -eq 'Step1Probe' -and $result.GpuFamily -eq 'GA107M' -and $result.UsbDriveLetter -eq 'E' -and $result.Clear) 'GA107M Step 1 did not pass the USB and clear choices.'
  $result = Test-Batch @('1', '', '')
  Assert-True ($result.Mode -eq 'Step1Probe' -and $result.GpuFamily -eq 'GA107M' -and !$result.UsbDriveLetter -and !$result.Clear) 'GA107M Step 1 stage-only choice failed.'
  $result = Test-Batch @('2', 'F', '', 'Y', 'Y')
  Assert-True ($result.Mode -eq 'Step2Finalize' -and $result.GpuFamily -eq 'GA107M' -and $result.UsbDriveLetter -eq 'F' -and $result.Clear -and $result.Hold) 'GA107M Step 2 discovery choices failed.'
  $result = Test-Batch @('2', 'G:', 'C:\my report.txt', 'N', 'N')
  Assert-True ($result.Mode -eq 'Step2Finalize' -and $result.GpuFamily -eq 'GA107M' -and $result.ReportPath -eq 'C:\my report.txt' -and $result.UsbDriveLetter -eq 'G' -and !$result.Clear -and !$result.Hold) 'GA107M Step 2 report choices failed.'
  $result = Test-Batch @('3', 'E:', 'Y')
  Assert-True ($result.Mode -eq 'Step1Probe' -and $result.GpuFamily -eq 'GA104' -and $result.UsbDriveLetter -eq 'E' -and $result.Clear) 'GA104 Step 1 did not pass its family, USB and clear choices.'
  $result = Test-Batch @('4', 'G:', 'C:\my report.txt', 'N', 'Y')
  Assert-True ($result.Mode -eq 'Step2Finalize' -and $result.GpuFamily -eq 'GA104' -and $result.ReportPath -eq 'C:\my report.txt' -and $result.UsbDriveLetter -eq 'G' -and $result.Clear) 'GA104 Step 2 did not pass report/family/USB choices.'
  $result = Test-Batch @('4', '', 'C:\my report.txt', 'N')
  Assert-True ($result.Mode -eq 'Step2Finalize' -and $result.GpuFamily -eq 'GA104' -and !$result.UsbDriveLetter) 'GA104 stage-only Step 2 failed.'

  $fixture = Join-Path $temp 'asset fixture'
  $fixtureTools = Join-Path $fixture 'tools'
  $firmware = Join-Path $fixtureTools 'firmware'
  $unlock = Join-Path $fixture 'unlock'
  New-Item -ItemType Directory -Path $firmware,$unlock -Force | Out-Null
  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'new-machine-wizard.ps1') -Destination $fixtureTools
  Set-Content -LiteralPath (Join-Path $unlock 'toolchain.ps1') -Value '# Toolchain discovery is mocked in this fixture.'
  @'
function Ensure-WizardDependencies([string]$Python, [bool]$ExplicitPython, [string]$EnvPrefix) {
  return [pscustomobject]@{ Python = $Python; Clang = 'clang'; LldLink = 'lld-link' }
}
'@ | Set-Content -LiteralPath (Join-Path $fixtureTools 'wizard-dependencies.ps1')
  $sample = Join-Path $temp 'sample.bin'
  [System.IO.File]::WriteAllText($sample, 'fixture')
  $hash = (Get-FileHash -LiteralPath $sample -Algorithm SHA256).Hash.ToLowerInvariant()
  ConvertTo-Json -InputObject @(@{ Name = 'test.bin'; Bytes = 7; Sha256 = $hash }) |
    Set-Content -LiteralPath (Join-Path $unlock 'assets.json')
  @'
@echo off
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -File "%~dp0fake-builder.ps1" %*
exit /b %ERRORLEVEL%
'@ | Set-Content -LiteralPath (Join-Path $firmware 'build-assets.cmd')
  @'
param([string]$Python, [string]$OutputDir)
New-Item -ItemType Directory -Path $OutputDir -Force | Out-Null
[System.IO.File]::WriteAllText((Join-Path $OutputDir 'test.bin'), 'fixture')
Add-Content -LiteralPath (Join-Path $PSScriptRoot 'builder-runs.txt') -Value 'built'
'@ | Set-Content -LiteralPath (Join-Path $firmware 'fake-builder.ps1')
  @'
param([switch]$Probe, [string]$Python, [string]$Clang, [string]$LldLink, [string]$GpuFamily='GA107M')
if ($Clang -ne 'clang' -or $LldLink -ne 'lld-link' -or !$Python) { throw 'Wizard did not pass the build tools.' }
$out = Join-Path $PSScriptRoot 'build\probe'
New-Item -ItemType Directory -Path $out -Force | Out-Null
Set-Content -LiteralPath (Join-Path $out 'GA107M-PROBE.EFI') -Value 'test'
'@ | Set-Content -LiteralPath (Join-Path $unlock 'build.ps1')

  $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  $fixtureWizard = Join-Path $fixtureTools 'new-machine-wizard.ps1'
  $marker = Join-Path $firmware 'builder-runs.txt'
  $asset = Join-Path $fixture 'assets\test.bin'
  foreach ($expectedRuns in 1,1,2) {
    if ($expectedRuns -eq 2) { [System.IO.File]::WriteAllText($asset, 'corrupt') }
    $output = & $ps -NoProfile -ExecutionPolicy Bypass -File $fixtureWizard -Mode Step1Probe 2>&1
    Assert-True ($LASTEXITCODE -eq 0) "Asset fixture failed: $output"
    Assert-True ((Get-Content -LiteralPath $marker).Count -eq $expectedRuns) 'Asset builder did not run exactly when needed.'
    Assert-True ((Get-FileHash -LiteralPath $asset -Algorithm SHA256).Hash.ToLowerInvariant() -eq $hash) 'Asset was not verified or rebuilt.'
  }
  $probeStage = Get-ChildItem -LiteralPath (Join-Path $fixture 'staging') -Directory | Select-Object -First 1
  Assert-True (Test-Path -LiteralPath (Join-Path $probeStage.FullName 'GA107M-PROBE\ASSETS\test.bin')) 'Probe package is missing its EFI working directory.'

  @'
param([string]$ReportPath, [string]$AssetsDir, [string]$Python, [string]$Clang, [string]$LldLink, [string]$StockProfile, [string]$GpuFamily='GA107M',
      [string]$StageRoot, [string]$UsbVolumeLabel)
if ($Clang -ne 'clang' -or $LldLink -ne 'lld-link' -or !$Python) { throw 'Wizard did not pass the build tools.' }
Set-Content -LiteralPath (Join-Path $PSScriptRoot 'finalized.txt') -Value $AssetsDir
'@ | Set-Content -LiteralPath (Join-Path $fixtureTools 'setup-new-machine.ps1')
  $report = Join-Path $temp 'report.txt'
  Set-Content -LiteralPath $report -Value 'test report'
  $customAssets = Join-Path $temp 'custom assets'
  $output = & $ps -NoProfile -ExecutionPolicy Bypass -File $fixtureWizard -Mode Step2Finalize -ReportPath $report -AssetsDir $customAssets -SkipConfigureHoldPrompt 2>&1
  Assert-True ($LASTEXITCODE -eq 0) "Step 2 asset fixture failed: $output"
  Assert-True (Test-Path -LiteralPath (Join-Path $customAssets 'test.bin')) 'Step 2 did not build assets into the requested directory.'
  Assert-True (Test-Path -LiteralPath (Join-Path $fixtureTools 'finalized.txt')) 'Step 2 did not continue after asset generation.'
  $output = & $ps -NoProfile -ExecutionPolicy Bypass -File $fixtureWizard -GpuFamily GA104 -Mode Step2Finalize -ReportPath $report -AssetsDir $customAssets -SkipConfigureHoldPrompt 2>&1
  Assert-True ($LASTEXITCODE -eq 0) "GA104 Step 2 did not reach shared finalizer: $output"

  Remove-Item -LiteralPath (Join-Path $fixtureTools 'finalized.txt')
  "@echo off`r`nexit /b 17" | Set-Content -LiteralPath (Join-Path $firmware 'build-assets.cmd')
  $ErrorActionPreference = 'Continue'
  $output = & $ps -NoProfile -ExecutionPolicy Bypass -File $fixtureWizard -Mode Step2Finalize -ReportPath $report -AssetsDir (Join-Path $temp 'failed assets') -SkipConfigureHoldPrompt 2>&1
  $exitCode = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  Assert-True ($exitCode -ne 0) 'A failed asset builder did not fail the wizard.'
  Assert-True (!(Test-Path -LiteralPath (Join-Path $fixtureTools 'finalized.txt'))) 'Finalization ran after the asset builder failed.'

  Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'setup-new-machine.ps1') -Destination $fixtureTools -Force
  '@echo off' , 'echo {}> "%~5"' | Set-Content -LiteralPath (Join-Path $fixtureTools 'fake-python.cmd')
  @'
param([switch]$Probe, [switch]$ExperimentalUnlock, [string]$Profile, [string]$Python, [string]$StockProfile, [string]$GpuFamily='GA107M')
$exp = if ($GpuFamily -eq 'GA104') { 'ga104-experimental' } else { 'experimental' }
$probeDir = if ($GpuFamily -eq 'GA104') { 'ga104-probe' } else { 'probe' }
$out = if ($ExperimentalUnlock) { Join-Path $PSScriptRoot "build\$exp\$StockProfile" } else { Join-Path $PSScriptRoot "build\$probeDir" }
New-Item -ItemType Directory -Path $out -Force | Out-Null
Set-Content -LiteralPath (Join-Path $out 'build-manifest.json') -Value '{}'
if ($ExperimentalUnlock) { Set-Content -LiteralPath (Join-Path $out "$GpuFamily-EXPERIMENTAL-$StockProfile.EFI") -Value 'test' }
'@ | Set-Content -LiteralPath (Join-Path $unlock 'build.ps1')
  foreach ($file in @('hold_gpu_cuda.py','setup-hold-task-at-boot.ps1')) { Set-Content -LiteralPath (Join-Path $fixtureTools $file) -Value 'fixture' }
  $finalStage = Join-Path $temp 'final-stage'
  $output = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixtureTools 'setup-new-machine.ps1') -ReportPath $report -AssetsDir $customAssets -Python (Join-Path $fixtureTools 'fake-python.cmd') -StageRoot $finalStage 2>&1
  Assert-True ($LASTEXITCODE -eq 0) "Final package fixture failed: $output"
  Assert-True (Test-Path -LiteralPath (Join-Path $finalStage 'GA107M-UNLOCK\ASSETS\test.bin')) 'Final package is missing the EFI working directory and assets.'
  $ga104Stage = Join-Path $temp 'ga104-final-stage'
  $output = & $ps -NoProfile -ExecutionPolicy Bypass -File (Join-Path $fixtureTools 'setup-new-machine.ps1') -GpuFamily GA104 -ReportPath $report -AssetsDir $customAssets -Python (Join-Path $fixtureTools 'fake-python.cmd') -StageRoot $ga104Stage 2>&1
  Assert-True ($LASTEXITCODE -eq 0) "GA104 shared final package fixture failed: $output"
  Assert-True (Test-Path -LiteralPath (Join-Path $ga104Stage 'GA104-UNLOCK\ASSETS\test.bin')) 'GA104 final package missing runtime asset directory.'

  $source = Join-Path $temp 'source [literal]'
  $dest = Join-Path $temp 'mock-drive'
  New-Item -ItemType Directory -Path (Join-Path $source 'EFI\BOOT'),(Join-Path $source 'GA107M-PROBE\ASSETS'),$dest -Force | Out-Null
  Set-Content -LiteralPath (Join-Path $source 'EFI\BOOT\BOOTX64.EFI') -Value 'test'
  Set-Content -LiteralPath (Join-Path $source 'GA107M-PROBE\ASSETS\test.bin') -Value 'test'
  $drive = @('Q','R','S','T','U','V','W','X','Y','Z') | Where-Object { !(Get-PSDrive -Name $_ -ErrorAction SilentlyContinue) } | Select-Object -First 1
  Assert-True ([bool]$drive) 'No free drive letter for mock USB test.'
  New-PSDrive -Name $drive -PSProvider FileSystem -Root $dest | Out-Null
  $global:WizardTestFilesystem = 'FAT32'
  $global:WizardTestBusType = 'USB'
  function Get-Volume { param($DriveLetter) return @{ DriveLetter = $DriveLetter; FileSystem = $global:WizardTestFilesystem } }
  function Get-Partition { param($DriveLetter) return @{ DiskNumber = 123 } }
  function Get-Disk { param($Number) return @{ Number = $Number; BusType = $global:WizardTestBusType } }
  try {
    & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $source | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $dest 'EFI\BOOT\BOOTX64.EFI')) 'USB writer did not copy the EFI payload.'
    Assert-True (Test-Path -LiteralPath (Join-Path $dest 'GA107M-PROBE\ASSETS\test.bin')) 'USB writer did not copy the probe assets.'
    & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $finalStage | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $dest 'GA107M-UNLOCK\ASSETS\test.bin')) 'USB writer did not copy the final assets.'
    & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $ga104Stage | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $dest 'GA104-UNLOCK\ASSETS\test.bin')) 'USB writer did not copy GA104 final assets.'
    $discovery = Join-Path $temp 'discovery-stage'
    New-Item -ItemType Directory -Path (Join-Path $discovery 'EFI\BOOT'),(Join-Path $discovery 'GA104-DISCOVERY') -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $discovery 'EFI\BOOT\BOOTX64.EFI') -Value 'discovery'
    & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $discovery | Out-Null
    Assert-True (Test-Path -LiteralPath (Join-Path $dest 'GA104-DISCOVERY') -PathType Container) 'USB writer did not copy the GA104 discovery directory.'
    $global:WizardTestFilesystem = 'NTFS'
    $failed = $false
    try { & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $source -ClearExisting | Out-Null }
    catch { $failed = $_.Exception.Message -match 'not FAT32' }
    Assert-True ($failed -and (Test-Path -LiteralPath (Join-Path $dest 'EFI\BOOT\BOOTX64.EFI'))) 'A non-FAT32 target was not rejected before clearing files.'
    $global:WizardTestFilesystem = 'FAT32'
    $global:WizardTestBusType = 'NVMe'
    $failed = $false
    try { & (Join-Path $PSScriptRoot 'write-usb-fat32.ps1') -DriveLetter $drive -SourceDir $source -ClearExisting | Out-Null }
    catch { $failed = $_.Exception.Message -match 'non-USB' }
    Assert-True ($failed -and (Test-Path -LiteralPath (Join-Path $dest 'EFI\BOOT\BOOTX64.EFI'))) 'A non-USB target was not rejected before clearing files.'
  } finally {
    Remove-PSDrive -Name $drive
    Remove-Variable -Name WizardTestFilesystem,WizardTestBusType -Scope Global -ErrorAction SilentlyContinue
  }

  Write-Host 'Wizard regression tests passed.'
} finally {
  $env:WIZARD_TEST_CAPTURE = $oldCapture
  Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}