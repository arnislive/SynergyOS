# Companion for the VbsState toggle: turns Virtualisation-Based Security and Memory Integrity
# on or off. Set-SynergyVbsState runs as Administrator when you run a launcher and when an
# update replays the recorded state. Test-SynergyVbsStateReplayApplicable decides during update
# replay whether the recorded state still applies.

function Set-SynergyVbsState {
    param($Toggle)

    # The state name is the Set-SynergyVbsConfiguration -State value: Disable or Enable.
    Import-SynergyModule -Name Synergy.Security
    Set-SynergyVbsConfiguration -State $Toggle.State
}

function Test-SynergyVbsStateReplayApplicable {
    param($Toggle)

    # A choice that policy or a UEFI lock now refuses would fail every update that
    # replays it, so its record is cleared instead. The reason goes to the log.
    Import-SynergyModule -Name Synergy.Security
    $reason = Test-SynergyVbsChange -State $Toggle.State
    if ($null -ne $reason) {
        $change = if ($Toggle.State -ceq 'Disable') { 'turned off' } else { 'turned on' }
        Write-SynergyLog -Message "VBS can't be ${change}: $reason."
    }
    return $null -eq $reason
}
