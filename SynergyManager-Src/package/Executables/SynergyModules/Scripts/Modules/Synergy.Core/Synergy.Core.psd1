@{
    RootModule        = 'Synergy.Core.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '0b7c9f3e-8a41-4f7e-b6a2-3d5c1e9f2a84'
    Author            = 'SynergyOS'
    Description       = 'Core Synergy framework: install context, option flags, logging, privilege checks and shared UI helpers.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        # Context
        'Import-SynergyDataFile'
        'Import-SynergyModule'
        'Get-SynergyContext'
        'Test-SynergyOption'
        # Native
        'Initialize-SynergyNativeType'
        # Logging
        'Write-SynergyLog'
        'Start-SynergyPhase'
        'Stop-SynergyPhase'
        'Set-SynergyLogConsoleStyle'
        'Get-SynergyLogConsoleStyle'
        'Get-SynergyInstallLogPath'
        'Invoke-SynergyInstallLogRetention'
        # Privilege
        'Test-SynergyAdmin'
        'Test-SynergySystem'
        'Test-SynergyTrustedInstaller'
        'Assert-SynergyPrivilege'
        'Invoke-SynergyTrustedInstaller'
        'Invoke-SynergyAsUser'
        'Get-SynergyUserSessionHelperStage'
        'Get-SynergyUserProcessCommandLine'
        # Process
        'ConvertTo-SynergyWindowsArgumentString'
        'Invoke-SynergyHiddenProcess'
        # Console presentation (docs/console-presentation.md)
        'Write-SynergyTitle'
        'Write-SynergyBlankLine'
        'Write-SynergyNote'
        'Write-SynergyStep'
        'Write-SynergyWarning'
        'Write-SynergySuccess'
        'Write-SynergyFailure'
        'Write-SynergyPartial'
        'Write-SynergyNextStep'
        'Write-SynergyManualStep'
        'Write-SynergyRestartNotice'
        'Write-SynergyNotApplied'
        'Write-SynergyCompletion'
        'Reset-SynergyRunOutcome'
        'Get-SynergyRunOutcome'
        'Set-SynergyRunOutcome'
        'Read-SynergyYesNo'
        'Read-SynergyChoice'
        'Wait-SynergyContinue'
        'Wait-SynergyExit'
        'Read-MessageBox'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
