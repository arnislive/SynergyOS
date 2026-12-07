<#
.SYNOPSIS
    Replaces the installed Synergy files with those from the extracted package.
.DESCRIPTION
    The install plan's Checkpoint/PayloadReplacement step runs it as TrustedInstaller from
    the extracted package, on every attempt in every install mode.

    The committed install state decides whether an existing installation must be
    stopped and removed. Replacement is blocked while a CBS retry is armed, so the
    recovery command can't be deleted underneath Safe Mode. A retry that was never
    armed, and the Safe Mode package list Synergy 0.5 left in System32, are given up first.
#>

[CmdletBinding()]
param(
    [switch]$LibraryOnly
)

$trustBootstrap = [IO.Path]::GetFullPath([IO.Path]::Combine(
        $PSScriptRoot, '..', '..', 'Initialize-SynergyPowerShell.ps1'
    ))
if (-not [IO.File]::Exists($trustBootstrap)) {
    throw "The PowerShell trust bootstrap is missing at '$trustBootstrap'."
}
. $trustBootstrap

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Resolve-SynergyPackageReplacementPlan {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][psobject]$InstallState)

    foreach ($property in @('status', 'mode')) {
        if ($null -eq $InstallState.PSObject.Properties[$property]) {
            throw "Install state is missing required '$property' field."
        }
    }
    if ([string]$InstallState.status -cne 'Running') {
        throw "Replacing Synergy's files requires a Running install state, not '$($InstallState.status)'."
    }
    if (@('Fresh', 'Upgrade', 'Reapply', 'Rebase') -cnotcontains [string]$InstallState.mode) {
        throw "Replacing Synergy's files does not support install mode '$($InstallState.mode)'."
    }

    $hasInstalledPackage = [string]$InstallState.mode -cne 'Fresh'
    $completedSteps = @()
    if ($null -ne $InstallState.PSObject.Properties['completedSteps']) {
        $completedSteps = @($InstallState.completedSteps)
    }
    return [pscustomobject][ordered]@{
        Mode                   = [string]$InstallState.mode
        StopInstalledPackage   = $hasInstalledPackage
        RemoveInstalledPackage = $hasInstalledPackage
        ChoicesReplayed        = $completedSteps -icontains 'Defaults'
    }
}

function Assert-SynergyPackageReplacementAllowed {
    Remove-SynergyLegacyCbsRetryList
    Clear-SynergyUnarmedCbsRetry
    $retryState = Read-SynergyCbsRetryState
    if ($null -ne $retryState) {
        throw "Replacing Synergy's files is blocked while the CBS retry state is '$($retryState.Phase)' ('$(Get-SynergyCbsRetryStatePath)'). $(Get-SynergyCbsRetryInstruction -Phase ([string]$retryState.Phase))"
    }
}

function Invoke-SynergyInstalledPackageStop {
    & $script:SynergyStopInstalledPackageScript
}

function Invoke-SynergyProcessExplorerStop {
    & $script:SynergyStopProcessExplorerScript
}

function Invoke-SynergyInstalledPackageRemove {
    & $script:SynergyRemoveInstalledPackageScript
}

function Invoke-SynergyExtractedPackageCopy {
    & $script:SynergyCopyPackageScript
}

function Test-SynergyProcessExplorerChoiceEnabled {
    $statePath = 'HKLM:\SOFTWARE\SynergyOS\Services\ProcessExplorer'
    if (-not (Test-Path -LiteralPath $statePath)) {
        return $false
    }
    $stateKey = Get-Item -LiteralPath $statePath -ErrorAction Stop
    return @($stateKey.GetValueNames()) -contains 'state' -and
        $stateKey.GetValueKind('state') -eq [Microsoft.Win32.RegistryValueKind]::DWord -and
        [int]$stateKey.GetValue('state') -eq 1
}

function Invoke-SynergyProcessExplorerRestore {
    # The same package operation the Defaults replay runs, which leaves pcw as it is.
    try {
        . ([IO.Path]::Combine($script:SynergyWindowsPath, 'SynergyModules', 'Scripts', 'Operations', 'ProcessExplorer-Package.ps1'))
        Install-SynergyProcessExplorerPackage
    }
    catch {
        throw "Reinstalling Process Explorer for the recorded ProcessExplorer choice failed: $($_.Exception.Message)"
    }
    Write-Output 'Reinstalled Process Explorer for the recorded ProcessExplorer choice.'
}

function Assert-SynergyPackageInstalled {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$ExtractedExecutablesRoot,
        [Parameter(Mandatory = $true)][string]$WindowsPath
    )

    $sourceRoot = [IO.Path]::GetFullPath($ExtractedExecutablesRoot)
    $destinationRoot = [IO.Path]::GetFullPath($WindowsPath)
    foreach ($directory in @('SynergyModules', 'SynergyDesktop')) {
        $source = Join-Path -Path $sourceRoot -ChildPath $directory
        $destination = Join-Path -Path $destinationRoot -ChildPath $directory
        if (-not [IO.Directory]::Exists($source)) {
            throw "Required extracted directory '$source' is missing."
        }
        if (-not [IO.Directory]::Exists($destination)) {
            throw "Installed Synergy directory '$destination' is missing."
        }
    }

    $installedBootstrap = Join-Path -Path $destinationRoot -ChildPath 'SynergyModules\Scripts\Initialize-SynergyPowerShell.ps1'
    if (-not [IO.File]::Exists($installedBootstrap)) {
        throw "Installed Synergy bootstrap '$installedBootstrap' is missing."
    }

    $themesSource = Join-Path -Path $sourceRoot -ChildPath 'Themes'
    if (-not [IO.Directory]::Exists($themesSource)) {
        throw "Required extracted Themes directory '$themesSource' is missing."
    }
    $themesDestination = Join-Path -Path $destinationRoot -ChildPath 'Resources\Themes'
    foreach ($theme in @(Get-ChildItem -LiteralPath $themesSource -Force -ErrorAction Stop)) {
        $installedTheme = Join-Path -Path $themesDestination -ChildPath $theme.Name
        $installedItem = Get-Item -LiteralPath $installedTheme -Force -ErrorAction SilentlyContinue
        if ($null -eq $installedItem -or $installedItem.PSIsContainer -ne $theme.PSIsContainer) {
            throw "Installed Synergy theme '$installedTheme' is missing."
        }
    }
}

function Invoke-SynergyPackageReplacementCore {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][psobject]$Plan)

    Assert-SynergyPackageReplacementAllowed
    $restoreProcessExplorer = $false
    if ([bool]$Plan.StopInstalledPackage) {
        # The teardown below removes an enabled Process Explorer and Defaults puts it
        # back, but a resumed install skips Defaults once it has completed.
        $restoreProcessExplorer = [bool]$Plan.ChoicesReplayed -and (Test-SynergyProcessExplorerChoiceEnabled)
        Invoke-SynergyInstalledPackageStop
        Invoke-SynergyProcessExplorerStop
    }
    if ([bool]$Plan.RemoveInstalledPackage) {
        Invoke-SynergyInstalledPackageRemove
    }
    Invoke-SynergyExtractedPackageCopy
    Assert-SynergyPackageInstalled -ExtractedExecutablesRoot $script:SynergyExtractedExecutablesRoot `
        -WindowsPath $script:SynergyWindowsPath
    if ($restoreProcessExplorer) {
        Invoke-SynergyProcessExplorerRestore
    }
}

if ($LibraryOnly) {
    return
}

$scriptsRoot = [IO.Path]::GetFullPath([IO.Path]::Combine($PSScriptRoot, '..', '..'))
$script:SynergyExtractedExecutablesRoot = [IO.Path]::GetFullPath([IO.Path]::Combine(
        $scriptsRoot, '..', '..'
    ))
$script:SynergyWindowsPath = [Environment]::GetFolderPath('Windows')
if ([string]::IsNullOrWhiteSpace($script:SynergyWindowsPath) -or
    -not [IO.Directory]::Exists($script:SynergyWindowsPath)) {
    throw "Windows directory '$($script:SynergyWindowsPath)' is not available."
}

$script:SynergyStopInstalledPackageScript = Join-Path -Path $PSScriptRoot `
    -ChildPath 'Stop-SynergyFolderProcess.ps1'
$script:SynergyStopProcessExplorerScript = Join-Path -Path $PSScriptRoot `
    -ChildPath 'Stop-ProcessExplorerUpgrade.ps1'
$script:SynergyRemoveInstalledPackageScript = Join-Path -Path $PSScriptRoot `
    -ChildPath 'Remove-PreviousSynergyInstall.ps1'
$script:SynergyCopyPackageScript = Join-Path -Path $PSScriptRoot -ChildPath 'Copy-SynergyPackage.ps1'
$cbsRetryScript = Join-Path -Path $scriptsRoot -ChildPath 'Operations\CbsRetry.ps1'
$installStateManifest = Join-Path -Path $scriptsRoot `
    -ChildPath 'Modules\Synergy.InstallState\Synergy.InstallState.psd1'

foreach ($requiredFile in @(
        $script:SynergyStopInstalledPackageScript,
        $script:SynergyStopProcessExplorerScript,
        $script:SynergyRemoveInstalledPackageScript,
        $script:SynergyCopyPackageScript,
        $cbsRetryScript,
        $installStateManifest
    )) {
    if (-not [IO.File]::Exists($requiredFile)) {
        throw "Required extracted file is missing at '$requiredFile'."
    }
}

. $cbsRetryScript -LibraryOnly
Import-Module -Name $installStateManifest -Force -DisableNameChecking -ErrorAction Stop

$installState = Get-SynergyInstallState
if ($null -eq $installState) {
    throw 'No Synergy install state is active.'
}
$plan = Resolve-SynergyPackageReplacementPlan -InstallState $installState
Invoke-SynergyPackageReplacementCore -Plan $plan

# Removing the previous files took the Synergy packages' repair source with them. The
# Features phase recreates it but runs once, so a retried install recreates it here,
# and Windows never names a repair source that is gone.
if ([bool]$plan.RemoveInstalledPackage) {
    try {
        $installedScripts = [IO.Path]::Combine($script:SynergyWindowsPath, 'SynergyModules', 'Scripts')
        . ([IO.Path]::Combine($installedScripts, 'Preparation', 'WindowsTransition.ps1'))
        Import-Module -Name ([IO.Path]::Combine($installedScripts, 'Modules', 'Synergy.Software', 'Synergy.Software.psd1')) -ErrorAction Stop
        Write-Output "Synergy packages' repair source: $(Update-SynergyCbsRepairSource -SynergyPackages @(Get-SynergyInstalledSynergyPackage))."
    }
    catch {
        Write-Warning "The Synergy packages' repair source was not checked after replacing Synergy's files: $($_.Exception.Message)"
    }
}
