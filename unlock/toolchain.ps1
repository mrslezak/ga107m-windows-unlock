function Resolve-EfiToolchain {
 param(
  [string]$Clang = 'clang',
  [string]$LldLink = 'lld-link',
  [bool]$ExplicitClang = $false,
  [bool]$ExplicitLldLink = $false
 )

 function Find-Tool([string]$Name) {
  $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command) { return $command.Source }
  return $null
 }

 $directories = @()
 if ($env:CONDA_PREFIX) { $directories += Join-Path $env:CONDA_PREFIX 'Library\bin' }
 if ($env:LOCALAPPDATA) {
  foreach ($distribution in @('miniforge3','miniconda3','anaconda3')) {
   $directories += Join-Path $env:LOCALAPPDATA "$distribution\Library\bin"
  }
 }
 if ($env:ProgramFiles) { $directories += Join-Path $env:ProgramFiles 'LLVM\bin' }
 if (${env:ProgramFiles(x86)}) { $directories += Join-Path ${env:ProgramFiles(x86)} 'LLVM\bin' }
 $directories += 'C:\TOOLS\LLVM20\bin'

 if (${env:ProgramFiles(x86)}) {
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
  if (Test-Path -LiteralPath $vswhere -PathType Leaf) {
   $installations = & $vswhere -all -products '*' -property installationPath
   foreach ($installation in $installations) {
    $directories += Join-Path $installation 'VC\Tools\Llvm\x64\bin'
    $directories += Join-Path $installation 'VC\Tools\Llvm\bin'
   }
  }
 }

 $clangPath = Find-Tool $Clang
 if (!$clangPath -and !$ExplicitClang) {
  foreach ($dir in $directories) {
   $candidate = Join-Path $dir 'clang.exe'
   if (Test-Path -LiteralPath $candidate -PathType Leaf) { $clangPath = $candidate; break }
  }
 }
 if (!$clangPath) {
  throw "LLVM compiler not found: '$Clang'. Install LLVM with clang and lld-link (the project used LLVM 20.1.8: https://github.com/llvm/llvm-project/releases/tag/llvmorg-20.1.8), add its bin directory to PATH, or pass -Clang with the full path to clang.exe."
 }

 $linkerPath = $null
 if (!$ExplicitLldLink) {
  $sibling = Join-Path (Split-Path -Parent $clangPath) 'lld-link.exe'
  if (Test-Path -LiteralPath $sibling -PathType Leaf) { $linkerPath = $sibling }
 }
 if (!$linkerPath) { $linkerPath = Find-Tool $LldLink }
 if (!$linkerPath -and !$ExplicitLldLink) {
  foreach ($dir in $directories) {
   $candidate = Join-Path $dir 'lld-link.exe'
   if (Test-Path -LiteralPath $candidate -PathType Leaf) { $linkerPath = $candidate; break }
  }
 }
 if (!$linkerPath) {
  throw "LLVM linker not found: '$LldLink' (clang: '$clangPath'). Install LLVM with lld-link (the project used LLVM 20.1.8: https://github.com/llvm/llvm-project/releases/tag/llvmorg-20.1.8), add its bin directory to PATH, or pass -LldLink with the full path to lld-link.exe."
 }
 return [pscustomobject]@{ Clang = $clangPath; LldLink = $linkerPath }
}