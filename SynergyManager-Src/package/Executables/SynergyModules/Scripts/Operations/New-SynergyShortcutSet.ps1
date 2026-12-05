<#
.SYNOPSIS
    Creates the Synergy folder shortcut and the services restore shortcut.
.DESCRIPTION
    Puts the Synergy shortcut on the Default User profile's desktop, so new accounts get it,
    and in the common Start menu. It also links "Set services to defaults" into the
    Services folder of the Synergy desktop folder.

    The install's 'Create Shortcuts' tweak runs it with the call operator as
    TrustedInstaller. It throws on failure.
#>
$windir = [Environment]::GetFolderPath('Windows')
. (Join-Path -Path $windir -ChildPath 'SynergyModules\Scripts\Initialize-SynergyPowerShell.ps1')

Write-SynergyStep -Text 'Creating Desktop and Start Menu shortcuts...'

# Default user
$defaultShortcut = "$(Get-UserPath)\Synergy.lnk"
New-SynergyShortcut -Source "$windir\SynergyDesktop" -Destination $defaultShortcut -Icon "$windir\SynergyModules\Other\synergy-folder.ico,0"

# Do not enumerate or write loaded user profiles from TrustedInstaller. The installing
# user's setup runs separately in that user's own token; this script handles only the
# default profile and the common Start Menu.

# Start menu shortcut
Copy-Item $defaultShortcut -Destination "$([Environment]::GetFolderPath('CommonStartMenu'))\Programs" -Force

Write-SynergyStep -Text 'Creating the services restore shortcut...'
$desktop = "$windir\SynergyDesktop"
New-SynergyShortcut -Source "$desktop\9. Troubleshooting\Set services to defaults.cmd" -Destination "$desktop\6. Advanced Configuration\Services\Set services to defaults.lnk"
