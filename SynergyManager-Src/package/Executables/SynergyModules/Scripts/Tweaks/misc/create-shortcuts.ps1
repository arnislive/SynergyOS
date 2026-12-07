# Companion of create-shortcuts.psd1.
$ErrorActionPreference = 'Stop'
& (Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyModules\Scripts\Operations\New-SynergyShortcutSet.ps1')
