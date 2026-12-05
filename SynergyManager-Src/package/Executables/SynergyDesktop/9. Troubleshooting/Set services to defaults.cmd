@echo off
verify other 2>nul
setlocal EnableExtensions DisableDelayedExpansion
if errorlevel 1 exit /b 1
cd /d "%__APPDIR__%"
if errorlevel 1 exit /b 1
for %%I in ("%__APPDIR__%..") do set "SynergyWindowsRoot=%%~fI"
set "launcherEnvironment=%SynergyWindowsRoot%\SynergyModules\Scripts\Entry\Initialize-PowerShellLauncherEnvironment.cmd"
if not exist "%launcherEnvironment%" (
    echo PowerShell launcher environment helper not found: "%launcherEnvironment%"
    exit /b 1
)
call "%launcherEnvironment%"
if errorlevel 1 exit /b 1

if not "%~2"=="" exit /b 87
set "SynergyResetSilent="
if "%~1"=="" goto SynergyResetRun
if /i "%~1"=="/silent" (
    set "SynergyResetSilent=-Silent"
    goto SynergyResetRun
)
exit /b 87

:SynergyResetRun
"%SynergyNativePowerShell%" -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%SynergyWindowsRoot%\SynergyModules\Scripts\Entry\Invoke-SynergyResetServices.ps1" %SynergyResetSilent%
if errorlevel 0 (
    if errorlevel 1 exit /b
) else (
    exit /b 1
)
exit /b 0
