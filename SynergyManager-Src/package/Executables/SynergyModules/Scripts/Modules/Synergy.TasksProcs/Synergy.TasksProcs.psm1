# Synergy.TasksProcs: scheduled task and process helper module.
Set-StrictMode -Version 3.0

$coreManifestPath = Join-Path $PSScriptRoot '..\Synergy.Core\Synergy.Core.psd1'
if (-not [IO.File]::Exists($coreManifestPath)) {
    throw "Required Synergy.Core manifest is missing: '$coreManifestPath'."
}
# No -Force: a nested forced import unloads the caller's copy in Windows PowerShell 5.1.
Import-Module -Name $coreManifestPath -ErrorAction Stop

$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'ScheduledTasks.ps1'
    'Processes.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not [IO.File]::Exists($domainPath)) {
        throw "Required Synergy.TasksProcs domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Disable-SynergyScheduledTask', 'Enable-SynergyScheduledTask', 'Remove-SynergyScheduledTask',
    'Invoke-SynergyScheduledTaskEntries', 'Test-SynergyScheduledTaskEntries', 'Get-SynergyScheduledTaskState',
    'Stop-SynergyProcess', 'Wait-SynergyExplorerShellRecovery',
    'Stop-SynergyProcessUnderRoot', 'Stop-SynergyScheduledTaskUnderRoot'
)
