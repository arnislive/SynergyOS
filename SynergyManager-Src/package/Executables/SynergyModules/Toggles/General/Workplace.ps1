# Companion for the Workplace toggle: hides or shows the Access work or school page in
# Settings. Its functions run as Administrator when you run a launcher and when an update
# replays the recorded state.

function Hide-SynergyWorkplaceSettingsPage {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation hide -Page workplace
}

function Show-SynergyWorkplaceSettingsPage {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySettingsPageVisibility -Operation unhide -Page workplace

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Opening Settings > Accounts > Access work or school...'
        Start-Process 'ms-settings:workplace'
    }
}
