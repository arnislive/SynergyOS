# Companion for the FileSharing toggle: applies file sharing through the Synergy.Network
# functions the fresh install uses. Set-SynergyFileSharingMachineState runs as Administrator
# when you run a launcher, when the install applies the toggle and when an update replays the
# recorded state. Add-SynergyFileSharingNetworkNavigationPane runs in your own unelevated
# process after Enable, and is replayed for each new account at first sign-in. The engine owns
# the closing line and the restart prompt, and records the state only after the machine part
# completes.

function Set-SynergyFileSharingMachineState {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Network
    $enable = $Toggle.State -ceq 'Enable'
    $parameters = @{ Silent = [bool]$Toggle.Silent }
    if ($enable) {
        if (-not [string]::IsNullOrWhiteSpace([string]$Toggle.StateRoot)) {
            $parameters['StateRoot'] = [string]$Toggle.StateRoot
        }
        Enable-SynergyFileSharing @parameters
    }
    else {
        Disable-SynergyFileSharing @parameters
    }
}

function Add-SynergyFileSharingNetworkNavigationPane {
    param($Toggle)

    # NetworkNavigationPane owns this independent choice and its first sign-in replay.
    # Replaying FileSharing must not replace it or ask the question again.
    if ($Toggle.Silent -or
        -not (Read-SynergyYesNo -Question 'Add Network to the File Explorer navigation pane?')) {
        return
    }
    Invoke-SynergyToggle -Name 'NetworkNavigationPane' -State 'Enable' -StateRoot $Toggle.StateRoot `
        -NoExplorerRestart -DeferPostAction
}
