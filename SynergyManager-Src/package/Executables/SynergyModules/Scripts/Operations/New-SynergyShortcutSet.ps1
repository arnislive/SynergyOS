<#
.SYNOPSIS
    Creates the Synergy Desktop folder shortcut and the services restore shortcut.
.DESCRIPTION
    Puts the Synergy Desktop shortcut on the Default User profile's desktop, so new
    accounts get it, and the Synergy shortcut in the common Start menu. It also links
    "Set services to defaults" into the Services folder of the Synergy desktop folder.

    The install's 'Create Shortcuts' tweak runs it with the call operator as
    TrustedInstaller. It throws on failure.
#>
$windir = [Environment]::GetFolderPath('Windows')
. (Join-Path -Path $windir -ChildPath 'SynergyModules\Scripts\Initialize-SynergyPowerShell.ps1')

Write-SynergyStep -Text 'Creating Desktop and Start Menu shortcuts...'

$synergyDesktop = "$windir\SynergyDesktop"
$shortcutIcon = "$windir\SynergyModules\Other\synergy-folder.ico,0"
$defaultDesktop = Get-UserPath

# 1.0.5 and earlier named the folder shortcut Synergy.lnk. Remove that copy only
# when it opens SynergyDesktop, so a Synergy shortcut that belongs to another
# program is left alone.
[void](Remove-SynergyShortcut -Path (Join-Path -Path $defaultDesktop -ChildPath 'Synergy.lnk') -TargetPath $synergyDesktop)

# Default user
$defaultShortcut = Join-Path -Path $defaultDesktop -ChildPath 'Synergy Desktop.lnk'
New-SynergyShortcut -Source $synergyDesktop -Destination $defaultShortcut -Icon $shortcutIcon

# Do not enumerate or write loaded user profiles from TrustedInstaller. The installing
# user's setup runs separately in that user's own token; this script handles only the
# default profile and the common Start Menu.

# Start menu shortcut keeps the short Synergy name.
$startMenuPrograms = Join-Path -Path ([Environment]::GetFolderPath('CommonStartMenu')) -ChildPath 'Programs'
New-SynergyShortcut -Source $synergyDesktop -Destination (Join-Path -Path $startMenuPrograms -ChildPath 'Synergy.lnk') -Icon $shortcutIcon

Write-SynergyStep -Text 'Creating the services restore shortcut...'
$desktop = "$windir\SynergyDesktop"
New-SynergyShortcut -Source "$desktop\9. Troubleshooting\Set services to defaults.cmd" -Destination "$desktop\6. Advanced Configuration\Services\Set services to defaults.lnk"
