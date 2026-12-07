# Features phase.
# Windows optional-feature work via DISM: enable DirectPlay, remove the Steps Recorder
# capability (fresh installs only, repairing the component store once when it's missing a
# manifest the removal needs), clean the component store while that is safe (a failure
# there only warns), and keep the Synergy packages' repair source. Runs as TrustedInstaller
# and requires online component sources.
Assert-SynergyPrivilege -TrustedInstaller

$context = Get-SynergyContext
$dism = Join-Path -Path $context.WinDir -ChildPath 'System32\dism.exe'

function Get-SynergyDismExitDisposition {
    param(
        [Parameter(Mandatory = $true)][int]$ExitCode,
        [int[]]$DeferredExitCode = @()
    )

    if ($ExitCode -eq 0 -or $ExitCode -eq 3010) {
        return 'Success'
    }
    if ($DeferredExitCode -contains $ExitCode) {
        return 'Deferred'
    }
    return 'Failure'
}

function Get-SynergyDismOutputDetail {
    # What DISM said, without its banner and progress bars: the bars differ on every
    # run, so the same failure would never read the same twice.
    param([object[]]$Output = @())

    $lines = foreach ($line in @($Output)) {
        $text = ([string]$line).Trim()
        if ($text -eq '' -or $text -match '^\[[=\s\d.%]*\]$' -or
            $text -match '^(Deployment Image Servicing and Management tool|Version:|Image Version:)') { continue }
        $text
    }
    return (@($lines) -join ' ')
}

function Invoke-SynergyDism {
    param(
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [Parameter(Mandatory = $true)][string]$Description,
        [int[]]$DeferredExitCode = @(),
        # Failures the caller handles: the exit code is returned instead of thrown.
        [int[]]$ReturnExitCode = @(),
        # Work the install can do without: a failure is a warning instead of a stop.
        [switch]$Optional
    )

    Write-SynergyLog -Message "DISM: $Description"
    $output = & $dism @Arguments 2>&1
    $exitCode = $LASTEXITCODE
    $disposition = Get-SynergyDismExitDisposition `
        -ExitCode $exitCode -DeferredExitCode $DeferredExitCode
    if ($disposition -ceq 'Deferred') {
        Write-SynergyLog -Level Warning -Message (
            "DISM '$Description' was deferred because Windows has pending operations " +
            "(exit code $exitCode). Component cleanup can complete after reboot."
        )
        return
    }
    if ($disposition -ceq 'Failure') {
        $detail = Get-SynergyDismOutputDetail -Output $output
        if ($ReturnExitCode -contains $exitCode) {
            Write-SynergyLog -Message "DISM '$Description' ended with exit code $exitCode. $detail"
            return $exitCode
        }
        if ($Optional) {
            Write-SynergyLog -Level Warning -Message "DISM '$Description' failed with exit code $exitCode; continuing without it. $detail"
            return
        }
        throw "DISM '$Description' failed with exit code $exitCode. $detail"
    }
}

function Remove-SynergyStepsRecorder {
    # Enumerate instead of querying a hard-coded name: Windows can remove the
    # capability from its catalog altogether, making that name an error (87).
    $capabilities = @(Dism\Get-WindowsCapability -Online -ErrorAction Stop | Where-Object {
        $_.Name -like 'App.StepsRecorder~~~~*'
    })
    if ($capabilities.Count -eq 0) {
        Write-SynergyLog -Message 'Steps Recorder is not listed as a Windows capability; skipping removal.'
        return
    }
    # 0x800F0831 (CBS_E_STORE_CORRUPTION): the component store is missing a manifest the
    # removal needs, such as a Feature on Demand's. RestoreHealth can bring it back from
    # Windows Update, so the store is repaired once and the removal tried again.
    $storeCorruption = -2146498511
    $damagedText = 'Repair-install Windows, or back up your files and reinstall Windows with a Synergy ISO, then try again.'
    $repaired = $false
    foreach ($capability in $capabilities) {
        if ([string]$capability.State -eq 'NotPresent') {
            Write-SynergyLog -Message "Steps Recorder capability '$($capability.Name)' is already absent; skipping removal."
            continue
        }
        if ([string]$capability.State -ne 'Installed') {
            throw "Steps Recorder capability '$($capability.Name)' has unexpected state '$($capability.State)'. Complete pending Windows servicing and restart before retrying."
        }
        $removal = @('/Online', '/Remove-Capability', "/CapabilityName:$($capability.Name)", '/NoRestart')
        $exitCode = Invoke-SynergyDism -Description 'Removing the Steps Recorder capability' `
            -Arguments $removal -ReturnExitCode $storeCorruption
        if (@($exitCode) -notcontains $storeCorruption) { continue }

        if (-not $repaired) {
            $repaired = $true
            Write-SynergyLog -Level Warning -Message (
                'Removing the Steps Recorder capability failed with 0x800F0831: the Windows component store ' +
                'is missing a manifest it needs. Repairing the component store with DISM RestoreHealth, ' +
                'then removing it again.'
            )
            try {
                Invoke-SynergyDism -Description 'Repairing the component store' -Arguments @(
                    '/Online', '/Cleanup-Image', '/RestoreHealth', '/NoRestart'
                )
            }
            catch {
                throw ("Steps Recorder can't be removed because the Windows component store is damaged " +
                    "(0x800F0831), and DISM couldn't repair it: $($_.Exception.Message) $damagedText")
            }
            $exitCode = Invoke-SynergyDism -Description 'Removing the Steps Recorder capability again' `
                -Arguments $removal -ReturnExitCode $storeCorruption
            if (@($exitCode) -notcontains $storeCorruption) { continue }
        }
        throw ("Steps Recorder can't be removed because the Windows component store is damaged (0x800F0831), " +
            "even after DISM RestoreHealth. $damagedText")
    }
}

function Enable-SynergyDirectPlay {
    # Enumerate instead of querying the name: a Windows image without the feature reports
    # it as unknown (0x800F080C) rather than as an object with a state.
    $features = @(Dism\Get-WindowsOptionalFeature -Online -ErrorAction Stop | Where-Object {
            [string]$_.FeatureName -eq 'DirectPlay'
        })
    if ($features.Count -eq 0) {
        throw ("Windows doesn't list the DirectPlay optional feature, so Synergy can't enable it: the " +
            'Windows component is missing from this installation. Repair-install Windows, or back up ' +
            'your files and reinstall Windows with a Synergy ISO, then try again.')
    }
    $feature = $features[0]
    if ([string]$feature.State -eq 'Enabled') {
        Write-SynergyLog -Message 'DirectPlay is already enabled; skipping change.'
        return
    }
    Invoke-SynergyDism -Description 'Enabling DirectPlay' -Arguments @(
        '/Online', '/Enable-Feature', '/FeatureName:DirectPlay', '/NoRestart', '/All'
    )
}

Enable-SynergyDirectPlay

# A Rebase repeats it: a rebuilt Windows brings Steps Recorder back.
if (-not $context.IsUpgrade -or $context.IsRebase) {
    Remove-SynergyStepsRecorder
}

$scriptsRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $scriptsRoot 'Preparation\WindowsTransition.ps1')
Import-Module -Name (Join-Path $scriptsRoot 'Modules\Synergy.Software\Synergy.Software.psd1') -Force -ErrorAction Stop
$synergyPackages = @(Get-SynergyInstalledSynergyPackage)

# A fresh install cleans the store here, before the Components phase installs the
# Synergy packages. It must never run after them: see Get-SynergyComponentCleanupBlocker.
# The cleanup only frees space, and Windows can refuse it on PCs whose servicing has
# been changed, so a failure is a warning and the install carries on.
$cleanupBlocker = Get-SynergyComponentCleanupBlocker -IsUpgrade ([bool]$context.IsUpgrade) -SynergyPackages $synergyPackages
if ($cleanupBlocker) {
    Write-SynergyLog -Message "Skipped cleaning the component store: $cleanupBlocker."
}
else {
    Invoke-SynergyDism -Description 'Cleaning the component store' -Arguments @(
        '/Online', '/Cleanup-Image', '/StartComponentCleanup'
    ) -DeferredExitCode @(-2146498554) -Optional # 0x800f0806: pending operations
}

Write-SynergyLog -Message "Synergy packages' repair source: $(Update-SynergyCbsRepairSource -SynergyPackages $synergyPackages)."
