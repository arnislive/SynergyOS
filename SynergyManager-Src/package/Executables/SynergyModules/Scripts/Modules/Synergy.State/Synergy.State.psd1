@{
    RootModule        = 'Synergy.State.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '8c1f6d2e-4b7a-4e39-9d5c-1a2f3b4c5d6e'
    Author            = 'SynergyOS'
    Description       = 'The Synergy machine state document: installed version, install history, what the PC has for each install choice and the recorded SynergyDesktop toggle states.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Get-SynergyStatePath'
        'Get-SynergyState'
        'Update-SynergyState'
        'Set-SynergyStateInstall'
        'Set-SynergyStateToggle'
        'Set-SynergyStateChoice'
        'Sync-SynergyStateToggles'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
