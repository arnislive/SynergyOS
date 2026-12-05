@{
    RootModule        = 'Synergy.Shell.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = 'c4e7a2d9-5b16-4f83-a9d0-6e1c8b3f7a52'
    Author            = 'SynergyOS'
    Description       = 'Synergy shell configuration: Settings page visibility, current-user file associations, Send To context-menu items, shell context-menu handler helpers, Start layout, taskbar pins and File Explorer Home pins.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Set-SynergySettingsPageVisibility'
        'Set-SynergyFileAssociations'
        'Set-SynergySendToContextMenu'
        'ConvertTo-SynergyShellWindowsArgument'
        'Get-SynergyTakeOwnershipArgumentPlan'
        'Assert-SynergyTakeOwnershipTree'
        'Set-SynergyStartLayout'
        'Set-SynergyTaskbarPins'
        'Add-SynergyMusicVideosToHome'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
