# Synergy.Security: security configuration module.
Set-StrictMode -Version 3.0

# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
foreach ($dependencyManifest in @(
    '..\Synergy.Core\Synergy.Core.psd1'
    '..\Synergy.Registry\Synergy.Registry.psd1'
    '..\Synergy.TasksProcs\Synergy.TasksProcs.psd1'
)) {
    $manifestPath = Join-Path -Path $PSScriptRoot -ChildPath $dependencyManifest
    if (-not (Test-Path -LiteralPath $manifestPath -PathType Leaf)) {
        throw "Required Synergy.Security dependency '$manifestPath' is missing."
    }
    Import-Module -Name $manifestPath -ErrorAction Stop
}

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'Defender.ps1'
    'Vbs.ps1'
    'Permissions.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required Synergy.Security domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Get-SynergyDefenderState', 'Set-SynergyDefenderState', 'Read-SynergyDefenderStateChoice',
    'Set-SynergyDefenderCoreService', 'Test-SynergyDefenderCoreServiceRemoved',
    'Test-SynergyDefenderPackagePermanent', 'Get-SynergyDefenderPermanentMessage',
    'Get-SynergyDefenderCoreServiceSnapshot', 'Restore-SynergyDefenderCoreServiceSnapshot',
    'Get-SynergyVbsConfiguration', 'Set-SynergyVbsConfiguration', 'Test-SynergyVbsChange',
    'Repair-SynergyWindowsTempPermissions'
)
