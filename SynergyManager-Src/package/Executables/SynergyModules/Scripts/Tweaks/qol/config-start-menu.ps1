# Companion of config-start-menu.psd1.
$ErrorActionPreference = 'Stop'

# Set the Start Menu layout for every user.
Import-SynergyModule -Name Synergy.Shell
Set-SynergyStartLayout

# Clear the Start Menu experience host cache so the new layout takes effect.
Import-SynergyModule -Name Synergy.Appx
Invoke-SynergyUserAppxCacheCleanup -Mode StartMenu
