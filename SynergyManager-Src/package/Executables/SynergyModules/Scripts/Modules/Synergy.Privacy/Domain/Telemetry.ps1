# Synergy.Privacy domain: DiagTrack log cleanup during install and the interactive
# NoTelemetry package menu behind the Telemetry Components troubleshooting toggle.

$script:SynergyTelemetryPackagePattern = '*Z-Atlas-NoTelemetry-Package*'

function Clear-SynergyTelemetryLogFiles {
    <#
    .SYNOPSIS
        Removes Synergy's two fixed DiagTrack log-file sets (AutoLogger and
        ShutdownLogger) during an active install. Requires TrustedInstaller and
        refuses reparse points.
    #>
    param(
        # Tests can supply an isolated common application-data root.
        [string]$ProgramDataPath = [Environment]::GetFolderPath('CommonApplicationData')
    )

    Assert-SynergyPrivilege -TrustedInstaller
    $context = Get-SynergyContext -Refresh
    if (-not $context.IsInstallStateBacked) {
        throw 'Telemetry-log cleanup requires active Synergy install state.'
    }

    if ([string]::IsNullOrWhiteSpace($ProgramDataPath) -or
        -not [IO.Path]::IsPathRooted($ProgramDataPath)) {
        throw 'Windows did not return a rooted common application-data directory.'
    }

    $etlLogsRoot = [IO.Path]::Combine(
        [IO.Path]::GetFullPath($ProgramDataPath),
        'Microsoft\Diagnosis\ETLLogs'
    )
    $logDirectories = @(
        [IO.Path]::Combine($etlLogsRoot, 'AutoLogger')
        [IO.Path]::Combine($etlLogsRoot, 'ShutdownLogger')
    )

    $removed = 0
    foreach ($directoryPath in $logDirectories) {
        try {
            $directory = Get-Item -LiteralPath $directoryPath -Force -ErrorAction Stop
            if (($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Telemetry-log directory '$directoryPath' is a reparse point."
            }

            $files = @(Get-ChildItem -LiteralPath $directoryPath `
                    -Filter 'DiagTrack*' -File -Force -ErrorAction Stop)
        }
        catch [System.Management.Automation.ItemNotFoundException] {
            continue
        }
        catch {
            if ($_.CategoryInfo.Category -ne [System.Management.Automation.ErrorCategory]::PermissionDenied) {
                throw
            }
            # Cleanup of existing logs is optional. Do not change Windows' ACLs to remove them.
            Write-SynergyLog -Level Warning -Message "Skipped DiagTrack log cleanup in '$directoryPath': $($_.Exception.Message)"
            continue
        }
        foreach ($file in $files) {
            if (($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw "Telemetry-log file '$($file.FullName)' is a reparse point."
            }

            try {
                Remove-Item -LiteralPath $file.FullName -Force -ErrorAction Stop
                $removed++
            }
            catch {
                if ($_.CategoryInfo.Category -ne [System.Management.Automation.ErrorCategory]::PermissionDenied) {
                    throw
                }
                Write-SynergyLog -Level Warning -Message "Could not remove DiagTrack log '$($file.FullName)': $($_.Exception.Message)"
            }
        }
    }
    Write-SynergyLog -Message "Removed $removed DiagTrack log file(s)."
}

function Get-SynergyTelemetryPackageInstalled {
    <#
    .SYNOPSIS
        Reports whether the Synergy NoTelemetry CBS package is present online.
    #>
    try {
        $packages = @(Get-WindowsPackage -Online -ErrorAction Stop |
                Where-Object { $_.PackageName -like $script:SynergyTelemetryPackagePattern })
    }
    catch {
        throw "Failed to get packages! $($_.Exception.Message)"
    }
    return $packages.Count -ne 0
}

function Invoke-SynergyTelemetryPackageOperation {
    <#
    .SYNOPSIS
        Adds or removes the NoTelemetry package through the fixed package entry
        script under a checked Windows PowerShell child.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Install', 'Uninstall')]
        [string]$Action,

        # The package installer asks about restarting on its own; the Synergy run that
        # owns the console asks instead.
        [switch]$NoInteraction
    )

    $windir = [Environment]::GetFolderPath('Windows')
    $packageInstall = Join-Path -Path $windir -ChildPath 'SynergyModules\Scripts\Entry\Install-SynergyPackage.ps1'
    if (-not (Test-Path -LiteralPath $packageInstall -PathType Leaf)) {
        throw "Missing package install script '$packageInstall', can't continue."
    }
    $packagePowerShell = Join-Path -Path ([Environment]::GetFolderPath('System')) `
        -ChildPath 'WindowsPowerShell\v1.0\powershell.exe'

    $parameterName = if ($Action -eq 'Install') { '-InstallPackages' } else { '-UninstallPackages' }
    $arguments = @(
        '-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', $packageInstall,
        $parameterName, $script:SynergyTelemetryPackagePattern
    )
    if ($NoInteraction) {
        $arguments += '-NoInteraction'
    }
    & $packagePowerShell @arguments
    $packageExitCode = $LASTEXITCODE
    if ($packageExitCode -ne 0) {
        $verb = if ($Action -eq 'Install') { 'installation' } else { 'removal' }
        throw "Package $verb failed with exit code $packageExitCode."
    }
}

function Read-SynergyTelemetryPackageChoice {
    <#
    .SYNOPSIS
        Explains the NoTelemetry package and asks whether to add or remove it. The
        currently applied choice is shown as '(current)' and cannot be re-selected.
        Returns 'Add' or 'Remove'.
    #>
    [CmdletBinding()]
    param()

    $telemetryDisabled = Get-SynergyTelemetryPackageInstalled
    Write-SynergyNote -Text @(
        'The Synergy NoTelemetry package removes some Windows telemetry components.'
        '  - Removing the package restores those components, which can help with'
        '    troubleshooting. If that fixes a problem, please report it to Synergy.'
        '  - Synergy keeps policies that disable telemetry even without the package.'
        '    Those policies do not apply on Windows Home.'
        '  - The package is not needed on Education or Enterprise editions.'
    )
    Write-SynergyBlankLine
    $choice = Read-SynergyChoice -Question 'What would you like to do?' `
        -Option @('Add the NoTelemetry package', 'Remove the NoTelemetry package') `
        -CurrentIndex $(if ($telemetryDisabled) { 1 } else { 2 })
    if ($choice -eq 1) { return 'Add' }
    return 'Remove'
}

function Set-SynergyTelemetryPackageState {
    <#
    .SYNOPSIS
        Adds (Installed) or removes (Removed) the NoTelemetry package without asking
        anything; the caller has already chosen.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Installed', 'Removed')]
        [string]$State,

        [switch]$Silent
    )

    if ($State -ceq 'Installed') {
        if (-not $Silent) {
            Write-SynergyStep -Text 'Adding the NoTelemetry package. This can take a few minutes...'
        }
        Invoke-SynergyTelemetryPackageOperation -Action Install -NoInteraction:$Silent
        Write-SynergyLog -Message 'Added the NoTelemetry package.'
    }
    else {
        if (-not $Silent) {
            Write-SynergyStep -Text 'Removing the NoTelemetry package. This can take a few minutes...'
        }
        Invoke-SynergyTelemetryPackageOperation -Action Uninstall -NoInteraction:$Silent
        Write-SynergyLog -Message 'Removed the NoTelemetry package.'
    }
}
