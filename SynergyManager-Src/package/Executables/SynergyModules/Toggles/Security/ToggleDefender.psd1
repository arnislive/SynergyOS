@{
    Name          = 'ToggleDefender'
    # The menu runs in the administrator window, and its choice reaches the silent TrustedInstaller
    # broker as a fixed internal state.
    Description   = 'Removes or restores Windows Defender through the Synergy NoDefender package.'
    Elevation     = 'TrustedInstaller'
    NoStateRecord = $true
    Script        = 'ToggleDefender.ps1'
    States        = @(
        @{
            Name             = 'Run'
            Launcher         = '7. Security\Defender\Toggle Defender.cmd'
            ToolboxLauncher  = 'Scripts\toggleDefender.cmd'
            Reboot           = 'Prompt'
            MachineAction    = 'Invoke-SynergyDefenderToggle'
            InteractiveState = 'Select-SynergyDefenderToggleState'
        }
        @{
            Name          = 'Disable'
            Internal      = $true
            NoStateRecord = $true
            MachineAction = 'Disable-SynergyDefenderToggle'
        }
        @{
            Name          = 'Enable'
            Internal      = $true
            NoStateRecord = $true
            MachineAction = 'Enable-SynergyDefenderToggle'
        }
    )
}
