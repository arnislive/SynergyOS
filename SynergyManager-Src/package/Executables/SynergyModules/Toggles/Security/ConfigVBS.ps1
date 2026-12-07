# Companion for the ConfigVBS toggle: shows the current Virtualisation-Based Security
# configuration. Show-SynergyVbsConfiguration runs in the launcher's own process, as you, when
# you run the launcher; nothing is recorded.

function Show-SynergyVbsConfiguration {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Security
    $report = Get-SynergyVbsConfiguration
    Write-SynergyNote -Text @(
        "VBS status: $($report.VbsStatus)"
        "Configured services: $($report.ConfiguredServices -join ', ')"
        "Running services: $($report.RunningServices -join ', ')"
        "Required security properties: $($report.RequiredProperties -join ', ')"
        "Available security properties: $($report.AvailableProperties -join ', ')"
    )
    [void]$Toggle
}
