# Synergy.Tweaks: declarative tweak engine module.
Set-StrictMode -Version 3.0

# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
foreach ($dependencyManifest in @(
    '..\Synergy.Core\Synergy.Core.psd1'
    '..\Synergy.Registry\Synergy.Registry.psd1'
    '..\Synergy.Services\Synergy.Services.psd1'
    '..\Synergy.TasksProcs\Synergy.TasksProcs.psd1'
    '..\Synergy.Toggles\Synergy.Toggles.psd1'
)) {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath $dependencyManifest
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Required Synergy.Tweaks dependency '$manifestPath' is missing."
    }
    Import-Module -Name $manifestPath -ErrorAction Stop
}

$script:SynergyTweakPostUserRegistryRefreshOperations = @(
    'ShellRefresh'
    'ExplorerRefresh'
    'SearchShellRefresh'
    'StartMenuRefresh'
    'ExplorerAndSettingsRefresh'
)

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'Manifest.ps1'
    'Applicability.ps1'
    'Invoke.ps1'
    'Schema.ps1'
    'Verify.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required Synergy.Tweaks domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Get-SynergyTweakManifest', 'Test-SynergyTweakManifest', 'Test-SynergyTweakApplicable',
    'Get-SynergyToggleRegistryOwnership',
    'Get-SynergyTweakCategoryPostUserRegistryRefresh',
    'Invoke-SynergyTweak', 'Invoke-SynergyTweakCategory',
    'Test-SynergyTweakSchema',
    'Test-SynergyTweak', 'Test-SynergyTweakCategory'
)
