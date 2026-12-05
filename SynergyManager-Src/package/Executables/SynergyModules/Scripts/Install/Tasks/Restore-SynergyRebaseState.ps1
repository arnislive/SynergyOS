<#
.SYNOPSIS
    Brings back what a Windows that rebuilt itself during Synergy Manager's move to a
    newer release left behind: the service backups and the recorded choices.
.DESCRIPTION
    Runs in Rebase installs only, after Synergy's files are copied and before the
    recorded choices are read. Setup moves %windir%\SynergyModules to Windows.old, so
    the service backups made before Synergy first changed the services are copied back
    from there. The recorded choices come from Synergy Manager's record of the move
    when the registry that held them is gone; existing records are never replaced.
    Those of a Synergy before 0.6 are then read as Synergy 0.6 means them, as an
    update's Capture reads the records it finds.
#>
[CmdletBinding()]
param()

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'
Assert-SynergyPrivilege -TrustedInstaller
$scriptsRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $scriptsRoot 'Preparation\WindowsTransition.ps1')
Import-Module -Name (Join-Path $scriptsRoot 'Modules\Synergy.Toggles\Synergy.Toggles.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $scriptsRoot 'Modules\Synergy.InstallState\Synergy.InstallState.psd1') -Force -DisableNameChecking -ErrorAction Stop

$rebase = Get-SynergyWindowsTransitionRebase
if ($null -eq $rebase) {
    throw 'A Rebase install needs Synergy Manager''s record of the Windows move, which is gone or unreadable.'
}
foreach ($name in @('winServices.reg', 'synergyServices.reg')) {
    Write-SynergyLog -Message (Copy-SynergyRebaseServiceBackup -Name $name)
}
foreach ($line in @(Restore-SynergyRebaseChoice $rebase.Carry)) {
    Write-SynergyLog -Message ([string]$line)
}
