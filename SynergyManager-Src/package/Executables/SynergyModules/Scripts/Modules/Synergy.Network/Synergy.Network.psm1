# Synergy.Network: network adapter defaults and File Sharing configuration module.
Set-StrictMode -Version 3.0

# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
foreach ($dependencyManifest in @(
    '..\Synergy.Core\Synergy.Core.psd1'
    '..\Synergy.Registry\Synergy.Registry.psd1'
    '..\Synergy.Services\Synergy.Services.psd1'
    '..\Synergy.Toggles\Synergy.Toggles.psd1'
)) {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath $dependencyManifest
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Required Synergy.Network dependency '$manifestPath' is missing."
    }
    Import-Module -Name $manifestPath -ErrorAction Stop
}

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'Defaults.ps1'
    'FileSharing.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required Synergy.Network domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Set-SynergyNetworkDefaults', 'Enable-SynergyFileSharing', 'Disable-SynergyFileSharing'
)
