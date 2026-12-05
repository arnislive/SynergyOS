# Synergy.Core: core framework module.
$domainRoot = Join-Path -Path $PSScriptRoot -ChildPath 'Domain'

foreach ($domainModule in @(
    'Data.ps1'
    'Context.ps1'
    'Logging.ps1'
    'Native.ps1'
    'TrustedInstallerProcess.ps1'
    'Privilege.ps1'
    'Process.ps1'
    'Ui.ps1'
    'RunAsUser.ps1'
)) {
    $domainPath = Join-Path -Path $domainRoot -ChildPath $domainModule
    if (-not (Test-Path -LiteralPath $domainPath -PathType Leaf)) {
        throw "Required Synergy.Core domain module '$domainPath' is missing."
    }

    . $domainPath
}

Export-ModuleMember -Function @(
    'Import-SynergyDataFile', 'Import-SynergyModule',
    'Initialize-SynergyNativeType',
    'Get-SynergyContext', 'Test-SynergyOption',
    'Write-SynergyLog', 'Start-SynergyPhase', 'Stop-SynergyPhase',
    'Set-SynergyLogConsoleStyle', 'Get-SynergyLogConsoleStyle', 'Get-SynergyInstallLogPath', 'Invoke-SynergyInstallLogRetention',
    'Test-SynergyAdmin', 'Test-SynergySystem', 'Test-SynergyTrustedInstaller', 'Assert-SynergyPrivilege', 'Invoke-SynergyTrustedInstaller', 'Invoke-SynergyAsUser', 'Get-SynergyUserSessionHelperStage', 'Get-SynergyUserProcessCommandLine',
    'ConvertTo-SynergyWindowsArgumentString', 'Invoke-SynergyHiddenProcess',
    'Write-SynergyTitle', 'Write-SynergyBlankLine', 'Write-SynergyNote', 'Write-SynergyStep', 'Write-SynergyWarning',
    'Write-SynergySuccess', 'Write-SynergyFailure', 'Write-SynergyPartial', 'Write-SynergyNextStep',
    'Write-SynergyManualStep', 'Write-SynergyRestartNotice', 'Write-SynergyNotApplied',
    'Write-SynergyCompletion', 'Reset-SynergyRunOutcome', 'Get-SynergyRunOutcome', 'Set-SynergyRunOutcome',
    'Read-SynergyYesNo', 'Read-SynergyChoice', 'Wait-SynergyContinue', 'Wait-SynergyExit',
    'Read-MessageBox'
)
