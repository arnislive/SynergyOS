# Companion for the Location toggle: turns location services and Find My Device on or off.
# Disable-SynergyLocation and Enable-SynergyLocation run as Administrator when you run a launcher,
# when the install applies the toggle and when an update replays the recorded state.
# Show-SynergyLocationSettings runs in your own unelevated process after Enable, and is replayed
# for each new account at first sign-in.

function Disable-SynergyLocation {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Privacy
    Set-SynergyLocationMachineState -State Disable
}

function Enable-SynergyLocation {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Privacy
    Set-SynergyLocationMachineState -State Enable

    # The Find My Device question is asked only in interactive runs, so a silent run or
    # update replay never waits for an answer; silent runs leave Find My Device as it is.
    if (-not $Toggle.Silent) {
        Import-SynergyModule -Name Synergy.Shell
        $findMyDevice = 'HKLM:\SOFTWARE\Policies\Microsoft\FindMyDevice'
        if (Read-SynergyYesNo -Question 'Also allow Find My Device, which lets your Microsoft account locate this PC?') {
            foreach ($name in @('AllowFindMyDevice', 'LocationSyncEnabled')) {
                Remove-SynergyRegistryValue -Path $findMyDevice -Name $name
            }
            Set-SynergySettingsPageVisibility -Operation unhide -Page findmydevice
        }
    }
}

function Show-SynergyLocationSettings {
    param($Toggle)
    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Opening Settings > Privacy & security > Location...'
        Start-Process 'ms-settings:privacy-location' -ErrorAction Stop
        Write-SynergyManualStep -Text 'In Settings, turn on Location services, then choose which apps may use your location.'
    }
}
