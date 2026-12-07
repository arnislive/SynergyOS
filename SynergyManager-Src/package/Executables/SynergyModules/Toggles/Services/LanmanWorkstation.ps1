# Companion for the LanmanWorkstation toggle: turns the SMB Direct Windows feature off or on.
# Its functions run as Administrator when you run a launcher and when an update replays the
# recorded state.

function Get-SynergySmbDirectFeature {
    $feature = @(Dism\Get-WindowsOptionalFeature -Online -ErrorAction Stop |
        Where-Object { $_.FeatureName -ceq 'SmbDirect' })
    if ($feature.Count -gt 1) {
        throw 'More than one SmbDirect feature was returned.'
    }
    return $feature
}

function Disable-SynergySmbDirectFeature {
    param($Toggle)

    if (@(Get-SynergySmbDirectFeature).Count -ne 1) {
        return
    }
    Dism\Disable-WindowsOptionalFeature -Online -FeatureName 'SmbDirect' -NoRestart -ErrorAction Stop | Out-Null
    $feature = @(Dism\Get-WindowsOptionalFeature -Online -FeatureName 'SmbDirect' -ErrorAction Stop)
    if ($feature.Count -ne 1 -or
        [string]$feature[0].State -notin @('Disabled', 'DisablePending', 'DisabledWithPayloadRemoved')) {
        throw 'SmbDirect did not reach a disabled state.'
    }
}

function Enable-SynergySmbDirectFeature {
    param($Toggle)

    if (@(Get-SynergySmbDirectFeature).Count -ne 1) {
        return
    }
    Dism\Enable-WindowsOptionalFeature -Online -FeatureName 'SmbDirect' -NoRestart -ErrorAction Stop | Out-Null
    $feature = @(Dism\Get-WindowsOptionalFeature -Online -FeatureName 'SmbDirect' -ErrorAction Stop)
    if ($feature.Count -ne 1 -or [string]$feature[0].State -notin @('Enabled', 'EnablePending')) {
        throw 'SmbDirect did not reach an enabled state.'
    }
}
