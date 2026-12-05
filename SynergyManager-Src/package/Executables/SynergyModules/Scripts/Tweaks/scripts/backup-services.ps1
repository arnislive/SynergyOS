# Companion of backup-services.psd1.
$ErrorActionPreference = 'Stop'

Import-SynergyModule -Name Synergy.Services
Export-SynergyServicesBackup -FilePath (Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyModules\Other\synergyServices.reg')
