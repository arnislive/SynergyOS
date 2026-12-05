# Components phase, on a first installation and a Rebase.
# Removes Windows components: the Security Center startup item, Smart App Control,
# Microsoft Edge (option gated), OneDrive, the Teams chat auto-install policy and the
# CBS component packages (option gated). Runs as TrustedInstaller. Child-script and
# CBS package failures throw to the install plan, which fails the Run phase with a
# single nonzero exit code.
#
# Not handled here: Edge's installed/provisioned package-family removal (the AppxSupport phase).

Assert-SynergyPrivilege -TrustedInstaller

$scriptsRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$modulesRoot = Join-Path -Path $scriptsRoot -ChildPath 'Modules'
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Services\Synergy.Services.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.TasksProcs\Synergy.TasksProcs.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Software\Synergy.Software.psd1') -Force -ErrorAction Stop
Import-Module -Name (Join-Path $modulesRoot 'Synergy.Security\Synergy.Security.psd1') -Force -ErrorAction Stop
# Shared with the Choices phase, which applies the same choices on a Choose again update.
. (Join-Path $scriptsRoot 'Install\Tasks\Set-SynergyDefenderChoice.ps1')
. (Join-Path $scriptsRoot 'Install\Tasks\Invoke-SynergyEdgeRemoval.ps1')

$powerShellExe = [IO.Path]::Combine(
    [Environment]::SystemDirectory,
    'WindowsPowerShell',
    'v1.0',
    'powershell.exe'
)

# A Rebase leaves Edge and OneDrive when they were installed before Windows moved:
# someone, on any account, kept or put them back and may use them. Without the
# record, both are left.
$keepEdge = $false
$keepOneDrive = $false
if ((Get-SynergyContext).IsRebase) {
    . (Join-Path $scriptsRoot 'Preparation\WindowsTransition.ps1')
    $rebase = Get-SynergyWindowsTransitionRebase
    $keepEdge = $null -eq $rebase -or [bool]$rebase.Carry.edge
    $keepOneDrive = $null -eq $rebase -or [bool]$rebase.Carry.oneDrive
    if ($keepEdge -and (Test-SynergyOption -Name 'uninstall-edge')) { Write-SynergyLog -Message 'Left Edge: it was installed before Windows moved.' }
    if ($keepOneDrive) { Write-SynergyLog -Message 'Left OneDrive: it was installed before Windows moved.' }
}
$removeEdge = (Test-SynergyOption -Name 'uninstall-edge') -and -not $keepEdge

if ($removeEdge) {
    Invoke-SynergyEdgeRemoval -ScriptsRoot $scriptsRoot -Context (Get-SynergyContext)
}

Remove-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Run' -Name 'SecurityHealth' -Force -ErrorAction SilentlyContinue

# Turn off Smart App Control: it slows app loading and sends data to Microsoft.
$ciPolicyKey = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy'
if (-not (Test-Path -LiteralPath $ciPolicyKey)) {
    New-Item -Path $ciPolicyKey -Force | Out-Null
}
Set-ItemProperty -LiteralPath $ciPolicyKey -Name 'VerifiedAndReputablePolicyState' -Value 0 -Type DWord -Force

# Windows keeps the inbox OneDriveSetup.exe; Synergy doesn't strip it at component level.
# Uninstall and machine cleanup run here as TrustedInstaller; HKCU and profile leftovers
# are cleaned only in the installing user's own token.
try {
    if (-not $keepOneDrive) { Remove-SynergyOneDrive }
}
catch {
    $containmentUnconfirmed = $false
    for ($exception = $_.Exception; $null -ne $exception; $exception = $exception.InnerException) {
        if ($exception.Data.Contains('SynergyProcessMayStillBeRunning') -and
            [bool]$exception.Data['SynergyProcessMayStillBeRunning']) {
            $containmentUnconfirmed = $true
            break
        }
    }
    if ($containmentUnconfirmed) {
        throw
    }
    Write-SynergyLog -Level Warning -Message "Removing OneDrive failed: $($_.Exception.Message)"
}

$oneDriveContext = Get-SynergyContext
if (-not $keepOneDrive) {
    $interactiveUserSid = [string]$oneDriveContext.InteractiveUserSid
    if ([string]::IsNullOrWhiteSpace($interactiveUserSid)) {
        throw 'OneDrive current-user cleanup requires the install-state user SID.'
    }
    $oneDriveUserScript = Join-Path -Path $scriptsRoot `
        -ChildPath 'Operations\Remove-OneDriveCurrentUserData.ps1'
    $oneDriveUserArguments = ConvertTo-SynergyWindowsArgumentString -ArgumentList ([string[]]@(
        '-NoLogo', '-NoProfile', '-NonInteractive', '-ExecutionPolicy', 'Bypass',
        '-File', $oneDriveUserScript,
        '-ExpectedUserSid', $interactiveUserSid, '-DeferFileCleanup'
    ))
    $oneDriveCleanupStarted = [datetime]::UtcNow
    $oneDriveUserExitCode = Invoke-SynergyAsUser -FilePath $powerShellExe `
        -Arguments $oneDriveUserArguments
    if ($oneDriveUserExitCode -ne 0) {
        # OneDrive can leave locked cache files or profile-specific state that its
        # own uninstaller cannot remove. Machine removal is already complete here;
        # optional user-owned leftovers must not make the Synergy install fail.
        . (Join-Path $scriptsRoot 'Install\Tasks\Get-SynergyUserFailureDetail.ps1')
        $failureDetail = Get-SynergyUserFailureDetail -UserSid $interactiveUserSid `
            -TranscriptPattern '*-onedrive-cleanup-*.log' -NotBefore $oneDriveCleanupStarted
        Write-SynergyLog -Level Warning -Message `
            "Exact-user OneDrive leftover cleanup exited with code $oneDriveUserExitCode; continuing because only user-owned cleanup remains.$failureDetail"
    }
}

# Windows components and Telemetry (CBS packages)
# Install-SynergyCbsPackage throws on failure, after registering the Safe Mode retry
# fallback where Safe Mode can help, making this ordered step fail so the orchestrator
# returns nonzero. A Rebase is a first installation too: the Windows that rebuilt
# itself lost Synergy's packages, so both choices put NoTelemetry back as a Fresh
# install does.
if (Test-SynergyOption -Name 'defender-disable') {
    $null = Set-SynergyDefenderChoice -State Disable -Fresh
}
if (Test-SynergyOption -Name 'defender-enable') {
    $null = Set-SynergyDefenderChoice -State Enable -Fresh
}

# Prevent Teams chat from being reinstalled. This key is TrustedInstaller-protected,
# which is why the write belongs in this phase rather than the AppX snapshot phase.
$communicationsKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Communications'
if (-not (Test-Path -LiteralPath $communicationsKey)) {
    New-Item -Path $communicationsKey -Force | Out-Null
}
Set-ItemProperty -LiteralPath $communicationsKey -Name 'ConfigureChatAutoInstall' -Value 0 -Type DWord -Force
