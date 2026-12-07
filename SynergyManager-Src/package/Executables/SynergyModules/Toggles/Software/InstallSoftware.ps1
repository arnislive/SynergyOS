# Companion for the InstallSoftware toggle: opens the Synergy software picker.
# Invoke-SynergySoftwarePicker runs in the launcher's own process, as you, when you run the
# launcher; nothing is recorded.

function Invoke-SynergySoftwarePicker {
    param($Toggle)

    [void]$Toggle
    Import-SynergyModule -Name Synergy.Software
    if (-not (Show-SynergySoftwarePicker)) {
        throw 'WinGet is not available, so no software was installed. Install App Installer from the Microsoft Store, then try again.'
    }
}
