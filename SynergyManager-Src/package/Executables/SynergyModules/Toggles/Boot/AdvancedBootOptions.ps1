# Companion for the AdvancedBootOptions toggle: sets or removes advancedoptions in the boot
# configuration. Its functions run as Administrator when you choose a state from the menu and
# when an update replays the recorded state.

function Disable-SynergyAdvancedBootOptions {
    param($Toggle)

    Remove-SynergyToggleBcdValue -WinDir $Toggle.WinDir -Identifier '{globalsettings}' -Element 'advancedoptions'
}

function Enable-SynergyAdvancedBootOptions {
    param($Toggle)

    $bcdEditPath = [IO.Path]::Combine($Toggle.WinDir, 'System32', 'bcdedit.exe')
    Invoke-SynergyToggleNativeCommand -FilePath $bcdEditPath `
        -ArgumentList ([string[]]@('/set', '{globalsettings}', 'advancedoptions', 'true')) `
        -AllowedExitCodes ([int[]]@(0)) | Out-Null
}
