$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'toolchain.ps1')
$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('llvm-test-' + [guid]::NewGuid())
$savedPath = $env:PATH
$savedConda = $env:CONDA_PREFIX
$savedLocalAppData = $env:LOCALAPPDATA
$savedProgramFiles = $env:ProgramFiles
$savedProgramFilesX86 = ${env:ProgramFiles(x86)}

function Assert-True([bool]$Condition, [string]$Message) {
 if (!$Condition) { throw $Message }
}

try {
 $bin = Join-Path $temp 'conda with spaces\Library\bin'
 $otherBin = Join-Path $temp 'other\bin'
 New-Item -ItemType Directory -Path $bin,$otherBin -Force | Out-Null
 foreach ($path in @((Join-Path $bin 'clang.exe'),(Join-Path $bin 'lld-link.exe'),(Join-Path $otherBin 'lld-link.exe'))) {
  [System.IO.File]::WriteAllBytes($path, [byte[]]@())
 }
 $env:PATH = $otherBin
 $env:CONDA_PREFIX = Join-Path $temp 'conda with spaces'
 $env:LOCALAPPDATA = $temp
 $env:ProgramFiles = $temp
 ${env:ProgramFiles(x86)} = $temp

 $tools = Resolve-EfiToolchain
 Assert-True ($tools.Clang -eq (Join-Path $bin 'clang.exe')) 'Did not find clang in conda.'
 Assert-True ($tools.LldLink -eq (Join-Path $bin 'lld-link.exe')) 'Did not prefer the linker beside clang over PATH.'

 $tools = Resolve-EfiToolchain -Clang (Join-Path $bin 'clang.exe') -ExplicitClang $true -LldLink (Join-Path $otherBin 'lld-link.exe') -ExplicitLldLink $true
 Assert-True ($tools.LldLink -eq (Join-Path $otherBin 'lld-link.exe')) 'Did not honor the explicit linker.'

 $failed = $false
 try { Resolve-EfiToolchain -LldLink (Join-Path $temp 'missing.exe') -ExplicitLldLink $true | Out-Null }
 catch { $failed = $_.Exception.Message -match 'LLVM linker not found' -and $_.Exception.Message -match 'lld-link' }
 Assert-True $failed 'A missing explicit linker should fail with actionable guidance.'

 $failed = $false
 try { Resolve-EfiToolchain -Clang (Join-Path $temp 'missing.exe') -ExplicitClang $true | Out-Null }
 catch { $failed = $_.Exception.Message -match 'LLVM compiler not found' }
 Assert-True $failed 'A missing explicit compiler should fail with actionable guidance.'

 Write-Host 'LLVM toolchain tests passed.'
} finally {
 $env:PATH = $savedPath
 $env:CONDA_PREFIX = $savedConda
 $env:LOCALAPPDATA = $savedLocalAppData
 $env:ProgramFiles = $savedProgramFiles
 ${env:ProgramFiles(x86)} = $savedProgramFilesX86
 Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}