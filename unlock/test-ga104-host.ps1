param(
  [string]$Clang='clang',
  [string]$VcVars='C:\Program Files (x86)\Microsoft Visual Studio\2019\BuildTools\VC\Auxiliary\Build\vcvars64.bat'
)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'toolchain.ps1')
$tc=Resolve-EfiToolchain -Clang $Clang -ExplicitClang $PSBoundParameters.ContainsKey('Clang')
if(!(Test-Path -LiteralPath $VcVars)){throw 'Host C tests require a Visual Studio C++ toolchain; supply -VcVars.'}
$environment=& cmd.exe /d /c "call `"$VcVars`" >nul & set"
foreach($line in $environment){if($line -match '^([^=]+)=(.*)$'){[Environment]::SetEnvironmentVariable($matches[1],$matches[2],'Process')}}
Push-Location $PSScriptRoot
try {
  $out='build/tests/ga104-workflow'
  New-Item -ItemType Directory -Path $out -Force | Out-Null
  $flags=@('-std=c11','-O1','-ffunction-sections','-fdata-sections','-Wall','-Wextra','-Werror','-Wno-unused-parameter','-Wno-unused-function','-D_CRT_SECURE_NO_WARNINGS','-Icompat','-I../deps/edk2/MdePkg/Include','-I../deps/edk2/MdePkg/Include/X64')
  $jobs=@(
    @{Name='console-report';Sources=@('tests/test_console_report.c','format.c');Defines=@()},
    @{Name='adaptive-discovery';Sources=@('tests/test_adaptive_discovery.c','checks.c');Defines=@('-DGU_DISCOVER_NVIDIA','-DGU_PROBE_DECODE')},
    @{Name='adaptive-target';Sources=@('tests/test_adaptive_target.c','checks.c');Defines=@('-D__KERNEL__','-DGU_UEFI_PORT','-DGU_PROFILE_GA104','-DGU_DISCOVER_NVIDIA','-DGU_PROBE_DECODE')},
    @{Name='ga104-config';Sources=@('tests/test_ga104_config.c','checks.c');Defines=@('-DGU_BOARD_ID=0x249c10deU','-DGU_BOARD_SUBSYSTEM=0x22e117aaU','-DGU_GPU_SEGMENT=0U','-DGU_GPU_BUS=3U','-DGU_GPU_DEVICE=0U','-DGU_GPU_FUNCTION=0U')},
    @{Name='ga104-cold';Sources=@('tests/test_ga104_cold.c','vendor/gfw_eval.c');Defines=@('-D__KERNEL__','-DGU_UEFI_PORT','-DGU_EXPERIMENTAL_3090','-DGU_ENTRY_LATCHED_SS1_FULL','-DGU_PROFILE_GA104','-DGU_EXPECTED_CHIP=0xb74000a1U','-DGU_DEVICE_MEMORY_SIZE=0x4000U','-DGU_EXPECTED_ENTRY_SS0=0x61014100U','-DGU_EXPECTED_ENTRY_SS1=6U')},
    @{Name='ga104-cold-reported';Sources=@('tests/test_ga104_cold.c','vendor/gfw_eval.c');Defines=@('-D__KERNEL__','-DGU_UEFI_PORT','-DGU_EXPERIMENTAL_3090','-DGU_ENTRY_LATCHED_SS1_FULL','-DGU_PROFILE_GA104','-DGU_EXPECTED_CHIP=0xb74000a1U','-DGU_DEVICE_MEMORY_SIZE=0x4000U','-DGU_EXPECTED_ENTRY_SS0=0x01434040U','-DGU_EXPECTED_ENTRY_SS1=7U')},
    @{Name='preflight-lock';Sources=@('tests/test_preflight_lock.c','port.c');Defines=@()},
    @{Name='ss1-full-lock';Sources=@('tests/test_profile_lock.c','port.c');Defines=@('-DGU_EXPERIMENTAL_3090','-DGU_ENTRY_LATCHED_SS1_FULL')},
    @{Name='ss1-preserve-lock';Sources=@('tests/test_profile_lock.c','port.c');Defines=@('-DGU_EXPERIMENTAL_3090','-DGU_ENTRY_LATCHED_SS1_PRESERVE')}
  )
  foreach($job in $jobs){
    $exe="$out/$($job.Name).exe"
    & $tc.Clang @flags @($job.Defines) @($job.Sources) -o $exe '-Wl,/opt:ref'
    if($LASTEXITCODE -ne 0){throw "Host compile failed: $($job.Name)"}
    & "./$exe"
    if($LASTEXITCODE -ne 0){throw "Host test failed: $($job.Name)"}
  }
  foreach($forbidden in @(
    @('-DGU_DISCOVER_NVIDIA'),
    @('-DGU_DISCOVER_NVIDIA','-DGU_PROBE_DECODE','-DGU_EXPERIMENTAL_3090','-DGU_ENTRY_LATCHED_SS1_FULL'),
    @('-DGU_DISCOVER_NVIDIA','-DGU_PROBE_DECODE','-DGU_PROFILE_EXTERNAL')
  )) {
    $ErrorActionPreference='Continue'
    $diagnostic=& $tc.Clang @flags @forbidden -fsyntax-only tests/test_adaptive_mode_guard.c 2>&1
    $code=$LASTEXITCODE
    $ErrorActionPreference='Stop'
    if($code -eq 0 -or ($diagnostic -join ' ') -notmatch 'Adaptive discovery is permitted only'){throw 'Discovery/write-mode negative guard failed'}
  }
  Write-Host 'Compile-time discovery/write-mode incompatibility guards passed.'
  Write-Host 'GA104 config and shared one-shot selector/write-lock host tests passed. No hardware accessed.'
  # Expected negative compiler checks must not leak a failure exit code.
  $global:LASTEXITCODE=0
}finally{Pop-Location}