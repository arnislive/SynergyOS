[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ExpectedUserSid
)

$ErrorActionPreference = 'Stop'

$windowsRoot = [Environment]::GetFolderPath('Windows')
Import-Module -Name (Join-Path -Path $windowsRoot -ChildPath 'SynergyModules\Scripts\Modules\Synergy.Shell\Synergy.Shell.psd1') -ErrorAction Stop

Set-SynergyFileAssociations -ExpectedUserSid $ExpectedUserSid
