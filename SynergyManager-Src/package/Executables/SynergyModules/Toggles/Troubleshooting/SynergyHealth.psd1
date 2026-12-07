@{
    Name          = 'SynergyHealth'
    Description   = 'Reports what Synergy installed and which recorded toggle states or install tweaks have changed since. It changes nothing.'
    Elevation     = 'Admin'
    NoStateRecord = $true
    Script        = 'SynergyHealth.ps1'
    States        = @(
        @{
            Name          = 'Run'
            Launcher      = '9. Troubleshooting\Check Synergy Health.cmd'
            Reboot        = 'None'
            MachineAction = 'Show-SynergyHealthReport'
        }
    )
}
