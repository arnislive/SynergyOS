<#
.SYNOPSIS
    Turns toast notifications off while Synergy installs, then puts the policy back as it was.
.DESCRIPTION
    The install plan's NotificationDisable and NotificationRestore checkpoints run it as
    TrustedInstaller, at the start and the end of every install attempt.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [ValidateSet('Disable', 'Enable')]
    [string]$Mode
)

Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

$scriptsRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$installStateModule = Join-Path -Path $scriptsRoot -ChildPath `
    'Modules\Synergy.InstallState\Synergy.InstallState.psd1'
Import-Module -Name $installStateModule -Force -DisableNameChecking -ErrorAction Stop

$installState = Get-SynergyInstallState
if ($null -eq $installState -or [string]$installState.status -cne 'Running') {
    throw 'Notification changes require committed Synergy install state.'
}

$script:SynergyNotificationPolicyPath =
    'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft\Windows\CurrentVersion\PushNotifications'
$script:SynergyNotificationPolicyName = 'NoToastApplicationNotification'

function Get-SynergyNotificationPolicyState {
    if (-not (Test-Path -LiteralPath $script:SynergyNotificationPolicyPath)) {
        return [pscustomobject][ordered]@{ existed = $false; value = $null }
    }

    $key = Get-Item -LiteralPath $script:SynergyNotificationPolicyPath -ErrorAction Stop
    if (@($key.GetValueNames()) -cnotcontains $script:SynergyNotificationPolicyName) {
        return [pscustomobject][ordered]@{ existed = $false; value = $null }
    }

    $kind = $key.GetValueKind($script:SynergyNotificationPolicyName)
    if ($kind -ne [Microsoft.Win32.RegistryValueKind]::DWord) {
        throw "Notification policy '$script:SynergyNotificationPolicyName' must be a DWORD."
    }

    $value = $key.GetValue(
        $script:SynergyNotificationPolicyName,
        $null,
        [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
    )
    if ($null -eq $value -or $value -isnot [int]) {
        throw "Notification policy '$script:SynergyNotificationPolicyName' has an invalid DWORD value."
    }

    return [pscustomobject][ordered]@{ existed = $true; value = [int]$value }
}

function Write-SynergyNotificationPolicyState {
    param([Parameter(Mandatory = $true)]$State)

    if ($State.existed) {
        # New-Item -Force recreates an existing key empty, which would drop the other
        # notification policies set beside this one.
        if (-not (Test-Path -LiteralPath $script:SynergyNotificationPolicyPath)) {
            [void](New-Item -Path $script:SynergyNotificationPolicyPath -Force -ErrorAction Stop)
        }
        [void](New-ItemProperty -LiteralPath $script:SynergyNotificationPolicyPath `
                -Name $script:SynergyNotificationPolicyName -PropertyType DWord `
                -Value ([int]$State.value) -Force -ErrorAction Stop)
    }
    elseif (Test-Path -LiteralPath $script:SynergyNotificationPolicyPath) {
        Remove-ItemProperty -LiteralPath $script:SynergyNotificationPolicyPath `
            -Name $script:SynergyNotificationPolicyName -ErrorAction SilentlyContinue
    }

    $actual = Get-SynergyNotificationPolicyState
    if ([bool]$actual.existed -ne [bool]$State.existed -or
        ($State.existed -and [int]$actual.value -ne [int]$State.value)) {
        throw 'Notification policy did not match the requested state after writeback.'
    }
}

function Read-SynergyNotificationSnapshot {
    param([Parameter(Mandatory = $true)][string]$Path)

    try {
        $snapshot = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "Notification snapshot '$Path' is invalid: $($_.Exception.Message)"
    }

    $properties = @($snapshot.PSObject.Properties.Name)
    if ($properties.Count -ne 2 -or
        $properties -cnotcontains 'existed' -or
        $properties -cnotcontains 'value' -or
        $snapshot.existed -isnot [bool]) {
        throw "Notification snapshot '$Path' has an unsupported shape."
    }
    if ($snapshot.existed) {
        if ($null -eq $snapshot.value) {
            throw "Notification snapshot '$Path' is missing its DWORD value."
        }
        try {
            $value = [int]$snapshot.value
        }
        catch {
            throw "Notification snapshot '$Path' has an invalid DWORD value."
        }
        if ([long]$value -ne [long]$snapshot.value) {
            throw "Notification snapshot '$Path' has an invalid DWORD value."
        }
        $snapshot.value = $value
    }
    elseif ($null -ne $snapshot.value) {
        throw "Notification snapshot '$Path' contains a value for an absent policy."
    }

    return $snapshot
}

function Write-SynergyNotificationSnapshot {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)]$State
    )

    $temporaryPath = '{0}.{1}.tmp' -f $Path, [Guid]::NewGuid().ToString('N')
    try {
        $json = $State | ConvertTo-Json -Compress
        [IO.File]::WriteAllText($temporaryPath, $json, (New-Object Text.UTF8Encoding($false)))
        [IO.File]::Move($temporaryPath, $Path)
    }
    finally {
        if ([IO.File]::Exists($temporaryPath)) {
            [IO.File]::Delete($temporaryPath)
        }
    }
}

$workRoot = Get-SynergyInstallWorkRoot
if (-not [IO.Directory]::Exists($workRoot)) {
    throw "Synergy install work directory '$workRoot' does not exist."
}
$snapshotPath = Join-Path -Path $workRoot -ChildPath 'notification.json'

if ($Mode -eq 'Disable') {
    if (-not [IO.File]::Exists($snapshotPath)) {
        Write-SynergyNotificationSnapshot -Path $snapshotPath `
            -State (Get-SynergyNotificationPolicyState)
    }
    else {
        [void](Read-SynergyNotificationSnapshot -Path $snapshotPath)
    }

    Write-SynergyNotificationPolicyState -State (
        [pscustomobject][ordered]@{ existed = $true; value = 1 }
    )
    return
}

if (-not [IO.File]::Exists($snapshotPath)) {
    return
}

$previous = Read-SynergyNotificationSnapshot -Path $snapshotPath
Write-SynergyNotificationPolicyState -State $previous
[IO.File]::Delete($snapshotPath)
