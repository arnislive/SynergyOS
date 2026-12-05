# Companion for the Indexing toggle: sets Windows Search indexing to off, minimal or full
# through the installed indexing helper. Its machine functions run in the silent
# TrustedInstaller broker when you run a launcher, when the install applies the toggle and
# when an update replays the recorded state. Select-SynergyFullIndexingState runs first, in the
# administrator window, and picks the internal state that carries your power mode choice to
# the broker.

function Disable-SynergySearchIndexing {
    param($Toggle)

    [void]$Toggle
    Import-SynergyModule -Name Synergy.Search
    Set-SynergyIndexingMachineState -State Disable
}

function Set-SynergyMinimalSearchIndexing {
    param($Toggle)

    [void]$Toggle
    Import-SynergyModule -Name Synergy.Search
    Set-SynergyIndexingMachineState -State Minimal
}

function Enable-SynergySearchIndexing {
    param($Toggle)

    # TrustedInstaller work always runs silently, so the interactive power-mode
    # question is Select-SynergyFullIndexingState.
    [void]$Toggle
    Import-SynergyModule -Name Synergy.Search
    Set-SynergyIndexingMachineState -State Full -PreservePowerModes
}

function Select-SynergyFullIndexingState {
    param($Toggle)

    if ($Toggle.Silent) { throw 'Interactive indexing selection cannot run silently.' }
    if (Read-SynergyYesNo -Question 'Pause indexing while on battery power or gaming?') {
        return 'EnableRespectPowerModes'
    }
    return 'EnableIgnorePowerModes'
}

function Set-SynergySelectedFullIndexing {
    param($Toggle)

    $value = switch -CaseSensitive ($Toggle.State) {
        'EnableRespectPowerModes' { 1 }
        'EnableIgnorePowerModes' { 0 }
        default { throw "Unexpected full indexing choice '$($Toggle.State)'." }
    }
    Import-SynergyModule -Name Synergy.Search
    Set-SynergyIndexingMachineState -State Full -RespectPowerModes $value
    # Both interactive variants become the existing replayable Full choice. Only
    # record after the preset and its selected power-mode setting both succeed.
    Set-SynergyToggleState -Name Indexing -State 2 -StateRoot $Toggle.StateRoot
}
