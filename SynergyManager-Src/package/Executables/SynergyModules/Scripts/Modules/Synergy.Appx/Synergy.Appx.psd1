@{
    RootModule        = 'Synergy.Appx.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '9b4e1d73-3c8a-42f5-a6d0-7e2b5c9f1a36'
    Author            = 'SynergyOS'
    Description       = 'Synergy AppX support: installed and provisioned package removal, snapshot/deprovisioning, cache clearing, Phone Link removal and Xbox Game Bar installation.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Save-SynergyAppxSnapshot'
        'Set-SynergyAppxDeprovisioned'
        'Get-SynergyAppxRemovalDefinition'
        'Invoke-SynergyAppxRemovalPlan'
        'Get-SynergyAppxProvisionedFamily'
        'Clear-SynergyAppxCache'
        'Invoke-SynergyUserAppxCacheCleanup'
        'Remove-SynergyPhoneLinkAppx'
        'Install-SynergyGameBar'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
