<#
.SYNOPSIS
    Applies upgraded user settings without resetting the user's desktop layout.
#>
[CmdletBinding()]
param([string]$ExpectedUserSid)

$scriptsRoot = [IO.Path]::GetFullPath([IO.Path]::GetDirectoryName($PSScriptRoot))
$bootstrap = [IO.Path]::Combine($scriptsRoot, 'Initialize-SynergyPowerShell.ps1')
if (-not [IO.File]::Exists($bootstrap)) { throw "The PowerShell bootstrap is missing at '$bootstrap'." }
. $bootstrap
Set-StrictMode -Version 3.0
$ErrorActionPreference = 'Stop'

function Get-SynergyPreviousMachineVersion {
    <#
    .SYNOPSIS
        The Synergy version the PC had before Version, from the machine state document's
        install history, or $null when the history doesn't show one.
    #>
    param($Context, [string]$Version)

    $pathProperty = $Context.PSObject.Properties['StateDocumentPath']
    if ($null -eq $pathProperty -or -not [IO.File]::Exists([string]$pathProperty.Value)) { return $null }
    try { $document = [IO.File]::ReadAllText([string]$pathProperty.Value) | ConvertFrom-Json -ErrorAction Stop }
    catch { return $null }
    $history = $document.PSObject.Properties['history']
    if ($null -eq $history) { return $null }
    $entries = @($history.Value)
    for ($index = $entries.Count - 1; $index -ge 0; $index--) {
        if ($null -eq $entries[$index]) { continue }
        $entryVersion = $entries[$index].PSObject.Properties['version']
        if ($null -ne $entryVersion -and -not [string]::IsNullOrWhiteSpace([string]$entryVersion.Value) -and
            [string]$entryVersion.Value -cne $Version) {
            return [string]$entryVersion.Value
        }
    }
    return $null
}

$actualSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
# The install that last changed Synergy stamped this account (Set-SynergyUpgradeUserStamp).
$eligible = Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\SynergyOS\UpgradeUsers' -Name $actualSid -ErrorAction SilentlyContinue
if (-not $ExpectedUserSid -and $null -eq $eligible) { return }
if ($ExpectedUserSid -and $actualSid -cne $ExpectedUserSid) { throw 'Upgrade user token does not match the installing user.' }
foreach ($module in 'Synergy.Core', 'Synergy.Registry', 'Synergy.Tweaks', 'Synergy.Toggles', 'Synergy.Themes', 'Synergy.Shortcuts') {
    Import-Module (Join-Path $scriptsRoot "Modules\$module\$module.psd1") -ErrorAction Stop
}
if ((Test-SynergySystem) -or (Test-SynergyAdmin)) { throw 'User upgrade requires the affected non-elevated user.' }
$context = Get-SynergyContext -Refresh
$context.IsUpgrade = $true
$version = if ($context.IsInstallStateBacked) { [string]$context.TargetVersion } else { [string]$context.InstalledVersion }
if ([string]::IsNullOrWhiteSpace($version)) { throw 'Installed version is unavailable for user migration.' }
# An account runs once for each stamp: an update's is its version, and a reinstall of
# the same version adds its transaction. The installing user's own pass records the
# stamp as well, so its next sign-in doesn't run again.
$stamp = $version
if ($null -ne $eligible -and $eligible.$actualSid -is [string] -and -not [string]::IsNullOrWhiteSpace($eligible.$actualSid)) {
    $stamp = [string]$eligible.$actualSid
}
$markerPath = 'HKCU:\SOFTWARE\SynergyOS\UserSetup'
$markerName = 'UpgradeVersion'
$completed = Get-ItemProperty -LiteralPath $markerPath -Name $markerName -ErrorAction SilentlyContinue
if (-not $ExpectedUserSid -and $null -ne $completed -and $completed.$markerName -ceq $stamp) { return }
$logRoot = Join-Path $env:LOCALAPPDATA 'SynergyOS\Logs'
$null = New-Item -Path $logRoot -ItemType Directory -Force
Start-Transcript -Path (Join-Path $logRoot ('{0:yyyyMMdd-HHmmss}-upgrade-user-{1}.log' -f (Get-Date), $PID)) | Out-Null
try {
    $null = Initialize-SynergyRegistryIdentityContext -CurrentToken -ExpectedUserSid $actualSid

    # An upgrade keeps the user's desktop layout, but the SynergyOS Default theme
    # and wallpaper are part of its identity and must follow the new build.
    try {
        Set-SynergyTheme -Path (Join-Path ([Environment]::GetFolderPath('Windows')) 'Resources\Themes\SynergyOS Default.theme')
        Set-SynergyThemeMru | Out-Null
        Set-SynergyPersonalization
    }
    catch { Write-Warning "Failed to apply the Synergy theme and wallpaper: $($_.Exception.Message)" }

    # 1.0.6 names the controls-folder shortcut Synergy Desktop. Remove an old
    # Synergy.lnk only when it opens SynergyDesktop, so a Synergy shortcut that
    # belongs to another program is left alone, then create the new name.
    $synergyDesktop = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyDesktop'
    $desktopPath = [Environment]::GetFolderPath('DesktopDirectory')
    if ([string]::IsNullOrWhiteSpace($desktopPath) -or
        -not (Test-Path -LiteralPath $desktopPath -PathType Container)) {
        throw "The current user's Desktop directory is unavailable."
    }
    [void](Remove-SynergyShortcut -Path (Join-Path $desktopPath 'Synergy.lnk') -TargetPath $synergyDesktop)
    $synergyFolderIcon = Join-Path $context.SynergyModulesPath 'Other\synergy-folder.ico'
    New-SynergyShortcut -Source $synergyDesktop `
        -Destination (Join-Path $desktopPath 'Synergy Desktop.lnk') `
        -Icon "$synergyFolderIcon,0"

    # Each Tweaks/<category> install step already applied the installing user's HKCU
    # entries, protected policy roots included. This pass is for other accounts
    # migrating at their next logon, under their own token, for every category in the
    # manifest Invoke-SynergyTweakCategory reads.
    if (-not $ExpectedUserSid) {
        # Preference tweaks apply once, on the update that first includes them, so this
        # account's own starting point decides them: the stamp its last update recorded,
        # or, for an account no update has reached yet, the version the PC had before.
        $fromVersion = $null
        if ($null -ne $completed -and $completed.$markerName -is [string]) {
            $fromVersion = ([string]$completed.$markerName).Split('+')[0]
        }
        if ([string]::IsNullOrWhiteSpace($fromVersion)) {
            $fromVersion = Get-SynergyPreviousMachineVersion -Context $context -Version $version
        }
        $context | Add-Member -NotePropertyName FromVersion -NotePropertyValue $fromVersion -Force
        $manifest = Get-SynergyTweakManifest -Path (Join-Path $context.SynergyModulesPath 'Scripts\Tweaks\tweaks.manifest.psd1')
        foreach ($category in @($manifest['Categories'] | ForEach-Object { [string]$_['Name'] })) {
            Invoke-SynergyTweakCategory -Name $category -RegistryScope CurrentUser -RegistryOnly -Context $context
        }
    }
    # As in Initialize-NewUser: a choice whose user part fails stays recorded and shows
    # in the health check, without failing the upgrade after its machine work.
    try { Invoke-SynergyToggleUserReapply }
    catch { Write-Warning "Some recorded choices were not applied for this user: $($_.Exception.Message)" }
    # New-Item -Force would recreate an existing key empty, losing Initialize-NewUser's markers.
    if (-not (Test-Path -LiteralPath $markerPath)) { $null = New-Item -Path $markerPath -Force }
    New-ItemProperty -LiteralPath $markerPath -Name $markerName -Value $stamp -PropertyType String -Force | Out-Null
}
finally { Stop-Transcript | Out-Null }
