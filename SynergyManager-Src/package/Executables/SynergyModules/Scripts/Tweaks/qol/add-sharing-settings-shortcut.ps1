# Companion of add-sharing-settings-shortcut.psd1: creates the 'Sharing Settings'
# shortcut in the Synergy File Sharing folder.
$ErrorActionPreference = 'Stop'

Import-SynergyModule -Name Synergy.Shortcuts

$destination = Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyDesktop\3. General Configuration\File Sharing\Sharing Settings.lnk'
$controlPanel = Join-Path -Path ([Environment]::GetFolderPath('System')) -ChildPath 'control.exe'
New-SynergyShortcut -Source $controlPanel -Destination $destination -Arguments '/name Microsoft.NetworkAndSharingCenter /page Advanced'
