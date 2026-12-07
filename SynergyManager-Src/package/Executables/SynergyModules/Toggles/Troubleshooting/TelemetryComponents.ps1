# Companion for the TelemetryComponents toggle: adds or removes the Synergy NoTelemetry package.
# Select-SynergyTelemetryComponentsState runs first, in the administrator window: it shows the
# menu and picks an internal state. That state's function then runs in the silent
# TrustedInstaller broker. Nothing is recorded.

function Select-SynergyTelemetryComponentsState {
    param($Toggle)

    if ($Toggle.Silent) {
        throw 'Choosing whether to add or remove the NoTelemetry package needs an interactive window.'
    }
    Import-SynergyModule -Name Synergy.Privacy
    return Read-SynergyTelemetryPackageChoice
}

function Invoke-SynergyTelemetryComponentsMenu {
    param($Toggle)

    # Reached only by a direct silent request for the public state, which has no
    # choice to apply; the interactive path never runs this action.
    [void]$Toggle
    throw 'Telemetry Components needs an interactive window to choose between adding and removing the NoTelemetry package.'
}

function Add-SynergyTelemetryPackageToggle {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Privacy
    Set-SynergyTelemetryPackageState -State Installed -Silent:$Toggle.Silent
}

function Remove-SynergyTelemetryPackageToggle {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Privacy
    Set-SynergyTelemetryPackageState -State Removed -Silent:$Toggle.Silent
}
