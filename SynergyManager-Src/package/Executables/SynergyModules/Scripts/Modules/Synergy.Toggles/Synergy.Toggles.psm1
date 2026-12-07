# Synergy.Toggles: user-facing toggle engine.
Set-StrictMode -Version 3.0

# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
foreach ($dependencyManifest in @(
    '..\Synergy.Core\Synergy.Core.psd1'
    '..\Synergy.Registry\Synergy.Registry.psd1'
    '..\Synergy.Services\Synergy.Services.psd1'
    '..\Synergy.TasksProcs\Synergy.TasksProcs.psd1'
    '..\Synergy.State\Synergy.State.psd1'
)) {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath $dependencyManifest
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Required Synergy.Toggles dependency '$manifestPath' is missing."
    }
    Import-Module -Name $manifestPath -ErrorAction Stop
}

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'State.ps1'
    'LegacyState.ps1'
    'Interaction.ps1'
    'Native.ps1'
    'Definition.ps1'
    'Engine.ps1'
    'Reapply.ps1'
    'Verify.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required Synergy.Toggles domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Get-SynergyToggleDefinition', 'Test-SynergyToggleDefinition', 'Get-SynergyToggleStateWork',
    'Invoke-SynergyToggle', 'Invoke-SynergyToggleMachineState',
    'Get-SynergyToggleState', 'Get-SynergyToggleStateRecords', 'Set-SynergyToggleState',
    'Invoke-SynergyToggleNativeCommand', 'Remove-SynergyToggleBcdValue',
    'Initialize-SynergyToggleStateStore',
    'Invoke-SynergyToggleReapply', 'Invoke-SynergyToggleUserReapply',
    'Test-SynergyToggleState', 'Test-SynergyToggleDrift'
)
