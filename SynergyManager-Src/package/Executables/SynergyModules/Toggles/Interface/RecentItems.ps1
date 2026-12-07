# Companion for the RecentItems toggle: hides or shows the General privacy page in Settings
# and explains the change. Set-SynergyRecentItemsSettingsPage runs as Administrator when you run
# a launcher, when the install applies Disable and when an update replays the recorded state.
# Show-SynergyRecentItemsMessage runs in your own unelevated process afterwards, and is replayed
# for each new account at first sign-in.

function Set-SynergyRecentItemsSettingsPage {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    switch -CaseSensitive ([string]$Toggle.State) {
        'Disable' {
            Set-SynergySettingsPageVisibility -Operation hide -Page privacy-general -NoProcessCleanup
        }
        'Enable' {
            Set-SynergySettingsPageVisibility -Operation unhide -Page privacy-general -NoProcessCleanup
        }
        default { throw "RecentItems: unsupported state '$($Toggle.State)'." }
    }
}

function Show-SynergyRecentItemsMessage {
    param($Toggle)

    if ($Toggle.Silent) {
        return
    }

    switch -CaseSensitive ([string]$Toggle.State) {
        'Disable' {
            Write-SynergyNote -Text 'App and document tracking features are disabled and their settings page is hidden.'
        }
        'Enable' {
            Write-SynergyNextStep -Text 'Configure app and document tracking in File Explorer options and in the Start and General privacy settings pages.'
        }
        default { throw "RecentItems: unsupported state '$($Toggle.State)'." }
    }
}
