@echo off
rem Shared body for every generated SynergyDesktop and Toolbox toggle launcher.
rem
rem A generated launcher is a two-line stub that calls this file with the toggle
rem name, the requested state (or - for a menu toggle), its own path, and any user
rem flags:
rem
rem     call "%__APPDIR__%..\SynergyModules\Scripts\Entry\Invoke-SynergyToggleLauncher.cmd" ^
rem         <Name> <State|-> "<launcher path>" [flags]
rem
rem The stub deliberately has no exit line: cmd.exe returns the last errorlevel from
rem this file as the process exit code, including negative values.
rem
rem Accepted flags are /silent, /quiet, /justcontext and /noaction, with either a
rem / or - prefix, case-insensitive. Anything else exits 87 before Windows PowerShell
rem starts, so no unvalidated token ever reaches PowerShell.
verify other 2>nul
setlocal EnableExtensions DisableDelayedExpansion
if errorlevel 1 exit /b 1
cd /d "%__APPDIR__%"
if errorlevel 1 exit /b 1
for %%I in ("%__APPDIR__%..") do set "SynergyWindowsRoot=%%~fI"
set "SynergyLauncherEnvironment=%SynergyWindowsRoot%\SynergyModules\Scripts\Entry\Initialize-PowerShellLauncherEnvironment.cmd"
if not exist "%SynergyLauncherEnvironment%" (
    echo PowerShell launcher environment helper not found: "%SynergyLauncherEnvironment%"
    exit /b 1
)
call "%SynergyLauncherEnvironment%"
if errorlevel 1 exit /b 1

set "SynergyToggleName=%~1"
set "SynergyToggleState=%~2"
set "SynergyLauncherPath=%~3"
if not defined SynergyToggleName exit /b 87
if not defined SynergyToggleState exit /b 87
if not defined SynergyLauncherPath exit /b 87
shift /1
shift /1
shift /1

set "SynergyLauncherSilent="
set "SynergyLauncherJustContext="
set "SynergyLauncherNoAction="
:parseArguments
if "%~1"=="" goto run
if /i "%~1"=="/silent" goto flagSilent
if /i "%~1"=="-silent" goto flagSilent
if /i "%~1"=="/quiet" goto flagSilent
if /i "%~1"=="-quiet" goto flagSilent
if /i "%~1"=="/justcontext" goto flagJustContext
if /i "%~1"=="-justcontext" goto flagJustContext
if /i "%~1"=="/noaction" goto flagNoAction
if /i "%~1"=="-noaction" goto flagNoAction
exit /b 87
:flagSilent
set "SynergyLauncherSilent=/silent"
shift /1
goto parseArguments
:flagJustContext
set "SynergyLauncherJustContext=/justcontext"
shift /1
goto parseArguments
:flagNoAction
set "SynergyLauncherNoAction=/noaction"
shift /1
goto parseArguments

:run
set "SynergyStateArgument="
if not "%SynergyToggleState%"=="-" set "SynergyStateArgument=-State "%SynergyToggleState%""
"%SynergyNativePowerShell%" -NoProfile -NoLogo -ExecutionPolicy Bypass -File "%SynergyWindowsRoot%\SynergyModules\Scripts\Entry\Invoke-Toggle.ps1" -Name "%SynergyToggleName%" %SynergyStateArgument% -LauncherPath "%SynergyLauncherPath%" %SynergyLauncherSilent% %SynergyLauncherJustContext% %SynergyLauncherNoAction%
rem The code is named: a bare exit /b reports 0 when this file is run directly by
rem cmd /c rather than called, as Synergy Manager and the Toolbox do.
if errorlevel 0 (
    if errorlevel 1 exit /b %errorlevel%
) else (
    exit /b 1
)
exit /b 0
