@{
    RootModule        = 'Synergy.TasksProcs.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '1c9e7b34-2d5f-4a86-b0e1-6f4d8c2a9b73'
    Author            = 'SynergyOS'
    Description       = 'Synergy scheduled-task and process helpers with session-aware stopping and Explorer recovery.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        'Disable-SynergyScheduledTask'
        'Enable-SynergyScheduledTask'
        'Remove-SynergyScheduledTask'
        'Invoke-SynergyScheduledTaskEntries'
        'Test-SynergyScheduledTaskEntries'
        'Get-SynergyScheduledTaskState'
        'Stop-SynergyProcess'
        'Wait-SynergyExplorerShellRecovery'
        'Stop-SynergyProcessUnderRoot'
        'Stop-SynergyScheduledTaskUnderRoot'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
