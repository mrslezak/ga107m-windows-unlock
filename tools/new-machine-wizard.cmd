@echo off
setlocal

set "ROOT=%~dp0"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if "%~1"=="" goto :interactive

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" %*
exit /b %ERRORLEVEL%

:interactive
echo.
echo New Machine Wizard
echo =================
echo 1. GA107M Step 1 - Build PROBE USB package
echo 2. GA107M Step 2 - Build FINAL unlock USB package from REPORT.TXT
echo 3. GA104 Step 1 - Build PROBE USB package
echo 4. GA104 Step 2 - Build FINAL unlock USB package from REPORT.TXT
echo.
set /p "CHOICE=Choose 1, 2, 3 or 4: "
if "%CHOICE%"=="1" goto :ga107m_step1
if "%CHOICE%"=="2" goto :ga107m_step2
if "%CHOICE%"=="3" goto :ga104_step1
if "%CHOICE%"=="4" goto :ga104_step2

echo Invalid choice.
exit /b 1

:ga107m_step1
set "USB="
set /p USB=USB drive letter (optional, e.g. E ; leave blank for stage-only): 
if not defined USB goto :ga107m_step1stage
if "%USB:~-1%"==":" set "USB=%USB:~0,-1%"
set "CLEAR="
set /p CLEAR=Clear existing USB files? (Y/N): 
if /I "%CLEAR%"=="Y" goto :ga107m_step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA107M -Mode Step1Probe -UsbDriveLetter "%USB%"
exit /b %ERRORLEVEL%

:ga107m_step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA107M -Mode Step1Probe -UsbDriveLetter "%USB%" -UsbClearExisting
exit /b %ERRORLEVEL%

:ga107m_step1stage
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA107M -Mode Step1Probe
exit /b %ERRORLEVEL%

:ga107m_step2
set "FAMILY=GA107M"
goto :step2_ga107m

:ga104_step1
set "USB="
set /p "USB=USB drive letter (optional, e.g. E ; leave blank for stage-only): "
if not defined USB goto :ga104_step1stage
if "%USB:~-1%"==":" set "USB=%USB:~0,-1%"
set "CLEAR="
set /p "CLEAR=Clear existing USB files? (Y/N): "
if /I "%CLEAR%"=="Y" goto :ga104_step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA104 -Mode Step1Probe -UsbDriveLetter "%USB%"
exit /b %ERRORLEVEL%

:ga104_step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA104 -Mode Step1Probe -UsbDriveLetter "%USB%" -UsbClearExisting
exit /b %ERRORLEVEL%

:ga104_step1stage
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily GA104 -Mode Step1Probe
exit /b %ERRORLEVEL%

:ga104_step2
set "FAMILY=GA104"
goto :step2_ga107m

:step2_ga107m
set "USB="
set "REPORT="
set "HOLD="
set /p USB=USB drive letter (optional, e.g. E ; enables auto REPORT discovery): 
if not defined USB goto :step2_ga107m_prompts
if "%USB:~-1%"==":" set "USB=%USB:~0,-1%"
:step2_ga107m_prompts
set /p REPORT=REPORT.TXT path from Step 1 (optional if USB is set): 
set /p HOLD=Configure GPU hold startup task now? (Y/N): 
set "HOLDARG=-SkipConfigureHoldPrompt"
if /I "%HOLD%"=="Y" set "HOLDARG=-ConfigureHoldTaskNow -SkipConfigureHoldPrompt"
if not defined USB goto :step2_ga107m_report
set "CLEAR="
set "CLEARARG="
set /p CLEAR=Clear existing USB files? (Y/N): 
if /I "%CLEAR%"=="Y" set "CLEARARG=-UsbClearExisting"
if defined REPORT (
  "%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily %FAMILY% -Mode Step2Finalize -ReportPath "%REPORT%" -UsbDriveLetter "%USB%" %CLEARARG% %HOLDARG%
) else (
  "%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily %FAMILY% -Mode Step2Finalize -UsbDriveLetter "%USB%" %CLEARARG% %HOLDARG%
)
exit /b %ERRORLEVEL%

:step2_ga107m_report
if defined REPORT (
  "%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -GpuFamily %FAMILY% -Mode Step2Finalize -ReportPath "%REPORT%" %HOLDARG%
) else (
  echo REPORT.TXT path is required when USB drive letter is not provided.
  exit /b 1
)
exit /b %ERRORLEVEL%
