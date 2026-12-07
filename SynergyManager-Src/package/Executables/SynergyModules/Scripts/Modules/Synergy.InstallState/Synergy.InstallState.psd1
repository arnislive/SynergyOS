@{
    RootModule        = 'Synergy.InstallState.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'f2e6d327-ce7f-4692-a1f6-64bf95d25088'
    Author            = 'SynergyOS'
    Description       = 'Compact persistent state for a Synergy installation run.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-SynergyInstallStatePath'
        'Get-SynergyInstallState'
        'Get-SynergyInstallWorkRoot'
        'Start-SynergyInstallState'
        'Set-SynergyInstallOptions'
        'Set-SynergyInstallUser'
        'Commit-SynergyInstallState'
        'Invoke-SynergyInstallStep'
        'Complete-SynergyInstallState'
        'Get-SynergyPackageManifest'
        'Get-SynergyPackageVersion'
        'Get-SynergyPackageChoice'
        'Get-SynergyPackageSupportedBuild'
        'Get-SynergyInstalledVersion'
        'Resolve-SynergyInstallMode'
        'Resolve-SynergyInstallChoices'
        'Compare-SynergyInstallOption'
        'Resolve-SynergyKeptOption'
        'Get-SynergyRecordedOption'
        'Repair-SynergyAppRecord'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
