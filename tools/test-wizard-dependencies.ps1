$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'wizard-dependencies.ps1')
$temp = Join-Path ([System.IO.Path]::GetTempPath()) ('wizard-conda-test-' + [guid]::NewGuid())
$oldPath = $env:PATH
$script:toolchainAvailable = $false
$script:condaAvailable = $true
$script:omitLinker = $false
$script:calls = @()

function Assert-True([bool]$Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function Find-WizardPython([string]$Name) {
  if ($Name -eq 'working-python') { return $Name }
  if ($Name -like '*python.exe' -and (Test-Path -LiteralPath $Name -PathType Leaf)) { return $Name }
  return $null
}
function Get-WizardToolchain {
  if ($script:toolchainAvailable) { return [pscustomobject]@{ Clang = 'existing-clang'; LldLink = 'existing-linker' } }
  return $null
}
function Find-WizardConda { if ($script:condaAvailable) { return 'mock-conda' }; return $null }
function Invoke-WizardConda([string]$Conda, [string[]]$Arguments) {
  $script:calls += ,$Arguments
  $prefix = $Arguments[3]
  New-Item -ItemType Directory -Path (Join-Path $prefix 'Library\bin'),(Join-Path $prefix 'conda-meta') -Force | Out-Null
  foreach ($file in @('python.exe','Library\bin\clang.exe','conda-meta\history')) {
    Set-Content -LiteralPath (Join-Path $prefix $file) -Value 'mock'
  }
  if (!$script:omitLinker) { Set-Content -LiteralPath (Join-Path $prefix 'Library\bin\lld-link.exe') -Value 'mock' }
}

try {
  $prefix = Join-Path $temp 'conda environment'
  $script:toolchainAvailable = $true
  $result = Ensure-WizardDependencies -Python 'working-python' -ExplicitPython $false -EnvPrefix $prefix
  Assert-True ($result.LldLink -eq 'existing-linker' -and $script:calls.Count -eq 0) 'Installed dependencies should not trigger conda.'

  $script:toolchainAvailable = $false
  $result = Ensure-WizardDependencies -Python 'working-python' -ExplicitPython $false -EnvPrefix $prefix
  Assert-True ($script:calls.Count -eq 1 -and $script:calls[0][0] -eq 'create') 'Missing linker should create an isolated conda environment.'
  Assert-True (($script:calls[0] -contains 'lld=20.1.8') -and ($script:calls[0] -contains 'clang=20.1.8') -and ($script:calls[0] -contains 'conda-forge')) 'Conda packages or channel are incorrect.'
  Assert-True ($result.LldLink -eq (Join-Path $prefix 'Library\bin\lld-link.exe')) 'Did not select the installed linker.'

  $result = Ensure-WizardDependencies -Python 'missing-python' -ExplicitPython $false -EnvPrefix $prefix
  Assert-True ($script:calls.Count -eq 1 -and $result.Python -eq (Join-Path $prefix 'python.exe')) 'Existing isolated environment was not reused.'

  Remove-Item -LiteralPath (Join-Path $prefix 'Library\bin\lld-link.exe')
  $result = Ensure-WizardDependencies -Python 'working-python' -ExplicitPython $false -EnvPrefix $prefix
  Assert-True ($script:calls.Count -eq 2 -and $script:calls[1][0] -eq 'install') 'Incomplete isolated environment should be repaired with conda install.'

  Remove-Item -LiteralPath (Join-Path $prefix 'Library\bin\lld-link.exe')
  $script:omitLinker = $true
  $failed = $false
  try { Ensure-WizardDependencies -Python 'working-python' -ExplicitPython $false -EnvPrefix $prefix | Out-Null }
  catch { $failed = $_.Exception.Message -match 'still missing' }
  Assert-True $failed 'A conda installation that omits the linker must fail.'

  $script:condaAvailable = $false
  $failed = $false
  try { Ensure-WizardDependencies -Python 'working-python' -ExplicitPython $false -EnvPrefix $prefix | Out-Null }
  catch { $failed = $_.Exception.Message -match 'conda was not found' }
  Assert-True $failed 'Missing conda must produce actionable guidance.'

  $failed = $false
  try { Ensure-WizardDependencies -Python 'missing-python' -ExplicitPython $true -EnvPrefix $prefix | Out-Null }
  catch { $failed = $_.Exception.Message -match 'specified Python' }
  Assert-True $failed 'An invalid explicit Python must not be silently replaced.'
  Write-Host 'Wizard dependency tests passed.'
} finally {
  $env:PATH = $oldPath
  Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
}