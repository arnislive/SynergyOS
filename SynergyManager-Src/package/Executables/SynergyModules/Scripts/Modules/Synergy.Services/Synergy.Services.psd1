@{
    RootModule        = 'Synergy.Services.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '7a1f4c92-6e3b-4d18-9c5a-2f8e0b7d4a61'
    Author            = 'SynergyOS'
    Description       = 'Synergy service and driver configuration: checked startup changes, service stopping, strict default-services backup validation, and typed restoration.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Set-SynergyServiceStartup'
        'Stop-SynergyService'
        'Invoke-SynergyServiceEntries'
        'Test-SynergyServiceEntries'
        'Restore-SynergyServicesBackup'
        'Export-SynergyServicesBackup'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
