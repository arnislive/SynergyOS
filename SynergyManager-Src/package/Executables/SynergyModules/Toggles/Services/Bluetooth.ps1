# Companion for the Bluetooth toggle: disables or enables every Bluetooth device and removes
# or restores the Bluetooth Send to entry. The device functions run as Administrator when you
# run a launcher and when an update replays the recorded state. The Send to functions run in
# your own unelevated process afterwards, and is replayed for each new account at first
# sign-in.

function Disable-SynergyBluetoothDevices {
    param($Toggle)

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Disabling Bluetooth devices. This can take a minute...'
    }
    Import-SynergyModule -Name Synergy.Hardware
    Set-SynergyDeviceState -State Disable -Devices '*Bluetooth*' -AllowNoMatch -Silent
}

function Enable-SynergyBluetoothDevices {
    param($Toggle)

    if (-not $Toggle.Silent) {
        Write-SynergyStep -Text 'Enabling Bluetooth devices...'
    }
    Import-SynergyModule -Name Synergy.Hardware
    Set-SynergyDeviceState -State Enable -Devices '*Bluetooth*' -AllowNoMatch -Silent
}

function Remove-SynergyBluetoothSendTo {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    Set-SynergySendToContextMenu -Disable @('Bluetooth')
}

function Set-SynergyBluetoothSendTo {
    param($Toggle)

    Import-SynergyModule -Name Synergy.Shell
    $enableSendTo = $false
    if (-not $Toggle.Silent) {
        $enableSendTo = Read-SynergyYesNo -Question "Add 'Bluetooth File Transfer' to the Send To context menu?"
    }
    if ($enableSendTo) {
        Set-SynergySendToContextMenu -Enable @('Bluetooth')
    }
    else {
        Set-SynergySendToContextMenu -Disable @('Bluetooth')
    }
}
