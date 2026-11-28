@echo off
setlocal

set "ROOT=%~dp0"
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if "%~1"=="" goto :interactive

"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" %*
exit /b %ERRORLEVEL%

:interactive
echo.
echo GA107M New Machine Wizard
echo ========================
echo 1. Step 1 - Build PROBE USB package
echo 2. Step 2 - Build FINAL unlock USB package from REPORT.TXT
echo.
set /p CHOICE=Choose 1 or 2: 
if "%CHOICE%"=="1" goto :step1
if "%CHOICE%"=="2" goto :step2

echo Invalid choice.
exit /b 1

:step1
set "USB="
set /p USB=USB drive letter (optional, e.g. E ; leave blank for stage-only): 
if not defined USB goto :step1stage
if "%USB:~-1%"==":" set "USB=%USB:~0,-1%"
if not defined USB goto :step1stage
set "CLEAR="
set /p CLEAR=Clear existing USB files? (Y/N): 
if /I "%CLEAR%"=="Y" goto :step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step1Probe -UsbDriveLetter "%USB%"
exit /b %ERRORLEVEL%

:step1clear
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step1Probe -UsbDriveLetter "%USB%" -UsbClearExisting
exit /b %ERRORLEVEL%

:step1stage
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step1Probe
exit /b %ERRORLEVEL%

:step2
set "USB="
set "REPORT="
set "HOLD="
set /p USB=USB drive letter (optional, e.g. E ; enables auto REPORT discovery): 
if not defined USB goto :step2prompts
if "%USB:~-1%"==":" set "USB=%USB:~0,-1%"
:step2prompts
set /p REPORT=REPORT.TXT path from Step 1 (optional if USB is set): 
set /p HOLD=Configure GPU hold startup task now? (Y/N): 
set "HOLDARG=-SkipConfigureHoldPrompt"
if /I "%HOLD%"=="Y" set "HOLDARG=-ConfigureHoldTaskNow -SkipConfigureHoldPrompt"
if not defined USB goto :step2stage
set "CLEAR="
set "CLEARARG="
set /p CLEAR=Clear existing USB files? (Y/N): 
if /I "%CLEAR%"=="Y" set "CLEARARG=-UsbClearExisting"
if not defined REPORT goto :step2discover
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step2Finalize -ReportPath "%REPORT%" -UsbDriveLetter "%USB%" %CLEARARG% %HOLDARG%
exit /b %ERRORLEVEL%

:step2discover
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step2Finalize -UsbDriveLetter "%USB%" %CLEARARG% %HOLDARG%
exit /b %ERRORLEVEL%

:step2stage
if defined REPORT goto :step2report
echo REPORT.TXT path is required when USB drive letter is not provided.
exit /b 1

:step2report
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%ROOT%new-machine-wizard.ps1" -Mode Step2Finalize -ReportPath "%REPORT%" %HOLDARG%
exit /b %ERRORLEVEL%
