@{
    RootModule        = 'Synergy.Shortcuts.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '7f3d2a91-6c48-4b2e-9d15-8a0c4e2f6b73'
    Author            = 'SynergyOS'
    Description       = 'Shell shortcut (.lnk) creation, reading and removal helper.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'New-SynergyShortcut',
        'Get-SynergyShortcutTarget',
        'Remove-SynergyShortcut'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
