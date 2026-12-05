# Companion of set-power-settings.psd1.
$ErrorActionPreference = 'Stop'

$disablePowerSaving = [bool](Test-SynergyOption -Name 'disable-power-saving')
$disableHibernation = [bool](Test-SynergyOption -Name 'disable-hibernation')

# The toggles' machine states apply and record these choices, so the install and the
# SynergyDesktop launchers can't drift apart.
Import-SynergyModule -Name Synergy.Toggles
if ($disablePowerSaving) {
    Invoke-SynergyToggleMachineState -Name PowerSaving -State Disable
}

# Disabling hibernation also makes NTFS accessible outside Windows.
if ($disableHibernation) {
    Invoke-SynergyToggleMachineState -Name Hibernation -State Disable
}

# Keep the Balanced power scheme when power saving is retained. It's restored first
# when Windows doesn't have it; device power saving is left as it is.
if (-not $disablePowerSaving) {
    Import-SynergyModule -Name Synergy.Hardware
    Enable-SynergyBalancedPowerScheme
}
