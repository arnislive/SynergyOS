# Companion of config-oem-information.psd1: the logic lives in
# SynergyModules\Scripts\Install\Tasks\Set-OemInformation.ps1 because the build stamps the
# Synergy version into that file.
$ErrorActionPreference = 'Stop'

& (Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyModules\Scripts\Install\Tasks\Set-OemInformation.ps1')
