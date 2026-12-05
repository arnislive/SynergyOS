# Companion for the NetworkDiscovery toggle: turns on SMB and then the network discovery
# services for Enable. Enable-SynergyNetworkDiscoveryServices runs as Administrator when you run
# Enable, when File Sharing applies it and when an update replays the recorded state.

function Enable-SynergyNetworkDiscoveryServices {
    param($Toggle)

    # Lanman Workstation (SMB) is a machine dependency. The closed service-defaults
    # reset already applies it immediately before NetworkDiscovery.
    if (-not $Toggle.ResetServices) {
        Invoke-SynergyToggleMachineState -Name 'LanmanWorkstation' -State 'Enable' -StateRoot $Toggle.StateRoot
    }

    Set-SynergyServiceStartup -Name 'eventlog' -StartupType 2
    foreach ($serviceName in @('fdPHost', 'FDResPub', 'lmhosts', 'netman', 'NlaSvc', 'SSDPSRV')) {
        Set-SynergyServiceStartup -Name $serviceName -StartupType 3
    }
}
