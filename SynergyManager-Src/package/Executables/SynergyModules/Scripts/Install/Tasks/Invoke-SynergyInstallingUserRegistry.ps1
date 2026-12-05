<#
.SYNOPSIS
    Applies one tweak category's HKCU entries as the exact installing user.
.DESCRIPTION
    The tweaks phase runs it in the installing user's own process, without
    elevation, for each tweak category after the protected policy pass.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('networking', 'performance', 'privacy', 'qol', 'security', 'debloat', 'scripts', 'misc')]
    [string]$Category,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [string]$ExpectedUserSid,

    [Parameter(Mandatory = $true)]
    [ValidateNotNullOrEmpty()]
    [ValidateLength(1, 65536)]
    [string]$OptionsBase64,

    [Parameter(Mandatory = $true)]
    [ValidateRange(0, [int]::MaxValue)]
    [int]$WindowsBuild,

    [switch]$IsUpgrade,

    [switch]$IsRebase,

    [switch]$IsArm64
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$scriptsRoot = Split-Path -Path (Split-Path -Path $PSScriptRoot -Parent) -Parent
$synergyModulesRoot = Split-Path -Path $scriptsRoot -Parent
$modulesRoot = Join-Path -Path $scriptsRoot -ChildPath 'Modules'
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Registry\Synergy.Registry.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Tweaks\Synergy.Tweaks.psd1') -Force -ErrorAction Stop

if ((Test-SynergySystem) -or (Test-SynergyAdmin)) {
    throw 'Installing-user registry work requires a non-elevated user token.'
}

# Synergy.Registry performs the canonical SID comparison again whenever HKCU is resolved.
$null = Initialize-SynergyRegistryIdentityContext -CurrentToken `
    -ExpectedUserSid $ExpectedUserSid

try {
    $optionsJson = [Text.Encoding]::UTF8.GetString(
        [Convert]::FromBase64String($OptionsBase64)
    )
    $decodedOptions = ConvertFrom-Json -InputObject $optionsJson -ErrorAction Stop
    [string[]]$options = @()
    if ($null -ne $decodedOptions) {
        $options = [string[]]$decodedOptions
    }
}
catch {
    throw "The installing-user option snapshot is invalid: $($_.Exception.Message)"
}

$context = [pscustomobject]@{
    WinDir               = [Environment]::GetFolderPath('Windows')
    SynergyModulesPath     = $synergyModulesRoot
    IsArm64              = [bool]$IsArm64
    WindowsBuild         = $WindowsBuild
    IsUpgrade            = [bool]$IsUpgrade
    IsRebase             = [bool]$IsRebase
    IsInstallStateBacked = $true
    Options              = $options
}
try {
    Invoke-SynergyTweakCategory -Name $Category -RegistryScope CurrentUser `
    -RegistryOnly -Context $context

}
catch {
    Write-SynergyLog -Message "Installing-user category '$Category' failed: $($_.Exception.Message)" -Level Error -ErrorRecord $_
    throw
}
