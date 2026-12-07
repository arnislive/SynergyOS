# Companion for the DefaultSynergyNetwork toggle: resets the network adapter settings to the
# Synergy or Windows defaults. Set-SynergyNetworkDefaultState runs as Administrator when you run a
# launcher and when the install applies the Synergy defaults; nothing is recorded.

function Set-SynergyNetworkDefaultState {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Network
    $mode = if ($Toggle.State -ceq 'Enable') { 'Synergy' } else { 'Windows' }
    if (-not $Toggle.Silent) {
        if ($mode -ceq 'Synergy') {
            Write-SynergyStep -Text 'Applying the Synergy network adapter defaults...'
        }
        else {
            Write-SynergyStep -Text 'Resetting the network stack and adapters to the Windows defaults. This can take a minute...'
        }
    }
    [void](Set-SynergyNetworkDefaults -Mode $mode)
}
