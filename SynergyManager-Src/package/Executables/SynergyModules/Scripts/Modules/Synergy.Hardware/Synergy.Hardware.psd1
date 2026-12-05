@{
    RootModule        = 'Synergy.Hardware.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'b6d41f8e-2c7a-4e59-9a3b-5f0d8c2e7b14'
    Author            = 'SynergyOS'
    Description       = 'Synergy hardware configuration: the documented Synergy AC power policy with rollback to the prior plan, device power saving, and Plug and Play device enable/disable by friendly name.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Set-SynergyPowerSavingState'
        'Enable-SynergyBalancedPowerScheme'
        'Set-SynergyDevicePowerSaving'
        'Set-SynergyDeviceState'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
