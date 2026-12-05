@{
    RootModule        = 'Synergy.Registry.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '543dae25-b8af-44b3-8a92-a151695f97f0'
    Author            = 'SynergyOS'
    Description       = 'Synergy registry engine: token-bound HKCU operations, install-bound protected user policies, fixed default-user targeting and declarative registry entry application.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        # Path resolution and explicit identity binding
        'Resolve-SynergyRegistryPath'
        'Initialize-SynergyRegistryIdentityContext'
        # Values and keys
        'Set-SynergyRegistryValue'
        'Set-SynergyMachineDwordPolicy'
        'Remove-SynergyRegistryValue'
        'New-SynergyRegistryKey'
        'Remove-SynergyRegistryKey'
        # .reg import and declarative entries
        'Import-SynergyRegFile'
        'Invoke-SynergyRegistryEntries'
        'Test-SynergyRegistryEntries'
        'Get-SynergyRegistryValueState'
        # Entry gates shared with the tweak engine and its schema validation
        'Test-SynergyArchMatch'
        'Get-SynergyRegistryEntryTargetScope'
        # Windows PowerShell execution policy
        'Set-SynergyWindowsPowerShellExecutionPolicy'
        # Known-folder helper
        'Get-UserPath'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
