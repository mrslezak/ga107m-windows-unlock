function Find-WizardPython([string]$Name) {
  $command = Get-Command $Name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (!$command -or $command.Source -match '\\Microsoft\\WindowsApps\\') { return $null }
  try {
    & $command.Source -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>$null
    if ($LASTEXITCODE -eq 0) { return $command.Source }
  } catch { }
  return $null
}

function Find-WizardConda {
  $candidates = @()
  if ($env:CONDA_EXE) { $candidates += $env:CONDA_EXE }
  $command = Get-Command conda -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($command) { $candidates += $command.Source }
  foreach ($root in @($env:LOCALAPPDATA, $env:USERPROFILE, $env:ProgramData)) {
    if (!$root) { continue }
    foreach ($distribution in @('miniforge3','miniconda3','anaconda3')) {
      $candidates += Join-Path $root "$distribution\Scripts\conda.exe"
      $candidates += Join-Path $root "$distribution\condabin\conda.bat"
    }
  }
  foreach ($candidate in $candidates) {
    if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
  }
  return $null
}

function Get-WizardToolchain {
  try { return (Resolve-EfiToolchain) } catch { return $null }
}

function Invoke-WizardConda([string]$Conda, [string[]]$Arguments) {
  & $Conda @Arguments | Out-Host
  if ($LASTEXITCODE -ne 0) { throw "Conda dependency installation failed (exit code $LASTEXITCODE). Review the conda output and retry." }
}

function Ensure-WizardDependencies([string]$Python, [bool]$ExplicitPython, [string]$EnvPrefix) {
  $pythonPath = Find-WizardPython $Python
  if (!$pythonPath -and $ExplicitPython) { throw "The specified Python is unavailable or older than 3.9: $Python" }
  $toolchain = Get-WizardToolchain
  if ($pythonPath -and $toolchain) {
    return [pscustomobject]@{ Python = $pythonPath; Clang = $toolchain.Clang; LldLink = $toolchain.LldLink }
  }

  if (!$EnvPrefix) {
    if (!$env:LOCALAPPDATA) { throw 'LOCALAPPDATA is required for the isolated wizard conda environment.' }
    $EnvPrefix = Join-Path $env:LOCALAPPDATA 'ga107m-wizard\conda-env'
  }
  $clang = Join-Path $EnvPrefix 'Library\bin\clang.exe'
  $linker = Join-Path $EnvPrefix 'Library\bin\lld-link.exe'
  $oldPath = $env:PATH
  $env:PATH = "$EnvPrefix;$EnvPrefix\Library\bin;$EnvPrefix\Scripts;$oldPath"
  $envPython = Find-WizardPython (Join-Path $EnvPrefix 'python.exe')
  if ($envPython -and (Test-Path -LiteralPath $clang -PathType Leaf) -and (Test-Path -LiteralPath $linker -PathType Leaf)) {
    if (!$pythonPath) { $pythonPath = $envPython }
    return [pscustomobject]@{ Python = $pythonPath; Clang = $clang; LldLink = $linker }
  }
  $env:PATH = $oldPath
  $conda = Find-WizardConda
  if (!$conda) {
    throw 'Python 3.9+, clang, or lld-link is missing and conda was not found. Install Miniforge (https://github.com/conda-forge/miniforge), then rerun the wizard.'
  }
  $action = if (Test-Path -LiteralPath (Join-Path $EnvPrefix 'conda-meta\history') -PathType Leaf) { 'install' } else { 'create' }
  Write-Host "Missing build dependencies; using conda-forge to $action an isolated environment at $EnvPrefix (python, clang and lld)." -ForegroundColor Yellow
  Invoke-WizardConda -Conda $conda -Arguments @($action,'--yes','--prefix',$EnvPrefix,'--override-channels','-c','conda-forge','python=3.12','clang=20.1.8','lld=20.1.8')

  $env:PATH = "$EnvPrefix;$EnvPrefix\Library\bin;$EnvPrefix\Scripts;$env:PATH"
  if (!$pythonPath) { $pythonPath = Find-WizardPython (Join-Path $EnvPrefix 'python.exe') }
  if (!$pythonPath -or !(Test-Path -LiteralPath $clang -PathType Leaf) -or !(Test-Path -LiteralPath $linker -PathType Leaf)) {
    throw "Conda completed but Python, clang, or lld-link is still missing or unusable in $EnvPrefix."
  }
  return [pscustomobject]@{ Python = $pythonPath; Clang = $clang; LldLink = $linker }
}