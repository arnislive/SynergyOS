@{
    RootModule        = 'Synergy.Toggles.psm1'
    ModuleVersion     = '1.0.0'
    GUID              = '5e8d2b7a-1c94-4a6e-8f3b-9d0c4e7a2b51'
    Author            = 'SynergyOS'
    Description       = 'Synergy toggle engine: loads data-only toggle definitions, runs their machine and user work in the right context, records user setting state, and replays recorded toggles on upgrades and first sign-in.'
    PowerShellVersion = '5.1'
    FunctionsToExport = @(
        # Definitions
        'Get-SynergyToggleDefinition'
        'Test-SynergyToggleDefinition'
        'Get-SynergyToggleStateWork'
        # Engine
        'Invoke-SynergyToggle'
        # Machine work of one state, invoked from other privileged callers
        'Invoke-SynergyToggleMachineState'
        # State registry (HKLM\SOFTWARE\SynergyOS\Services, kept for compatibility)
        'Get-SynergyToggleState'
        'Get-SynergyToggleStateRecords'
        'Set-SynergyToggleState'
        # Checked native command invocation and BCD element removal for companion functions
        'Invoke-SynergyToggleNativeCommand'
        'Remove-SynergyToggleBcdValue'
        # State-store initialisation and replay
        'Initialize-SynergyToggleStateStore'
        'Invoke-SynergyToggleReapply'
        'Invoke-SynergyToggleUserReapply'
        # Verification of recorded states against the machine
        'Test-SynergyToggleState'
        'Test-SynergyToggleDrift'
    )
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
}
