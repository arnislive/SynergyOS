# Synergy.Themes: theme and lock screen image module.
Set-StrictMode -Version 3.0

# Synergy.Native types come from Synergy.Core, which owns Synergy's only C# compile.
$coreManifest = Join-Path -Path $PSScriptRoot -ChildPath '..\Synergy.Core\Synergy.Core.psd1'
if (-not (Test-Path -LiteralPath $coreManifest -PathType Leaf)) {
    throw "Required Synergy.Core manifest '$coreManifest' is missing."
}
# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
Import-Module -Name $coreManifest -ErrorAction Stop

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'ThemeApplication.ps1'
    'ThemeRegistry.ps1'
    'Personalization.ps1'
    'Lockscreen.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required theme domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function Set-SynergyTheme, Set-SynergyThemeMru, Set-SynergyPersonalization, Set-SynergyLockscreenImage
