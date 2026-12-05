# Synergy.Core domain: active install state and post-install machine state context.
#
# While installation is active, mode, identity, and the options chosen for the
# package's choices come from Synergy.InstallState. After successful completion
# archives that state, the machine state document (%windir%\SynergyOS\state.json,
# Synergy.State) carries the installed version, mode and options. The Upgrade and
# option flags remain only as a fallback for machines installed before the document
# existed.

$script:SynergyContext = $null

function Read-SynergyActiveInstallState {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WindowsPath
    )

    $statePath = Join-Path -Path $WindowsPath -ChildPath 'SynergyOS\Install\active.json'
    if (-not (Test-Path -LiteralPath $statePath -ErrorAction Stop)) {
        return $null
    }
    if (-not (Test-Path -LiteralPath $statePath -PathType Leaf -ErrorAction Stop)) {
        throw "The Synergy install-state path is not a regular file: '$statePath'."
    }

    $stateManifest = [IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot `
        -ChildPath '..\..\Synergy.InstallState\Synergy.InstallState.psd1'))
    if (-not (Test-Path -LiteralPath $stateManifest -PathType Leaf)) {
        throw "The active Synergy install state exists, but its reader module is missing: '$stateManifest'."
    }

    Import-Module -Name $stateManifest -DisableNameChecking -ErrorAction Stop
    return Get-SynergyInstallState -StatePath $statePath
}

function Read-SynergyStateDocument {
    param(
        [Parameter(Mandatory = $true)]
        [string]$WindowsPath
    )

    $documentPath = Join-Path -Path $WindowsPath -ChildPath 'SynergyOS\state.json'
    if (-not (Test-Path -LiteralPath $documentPath -PathType Leaf -ErrorAction Stop)) {
        return $null
    }

    $stateManifest = [IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot `
        -ChildPath '..\..\Synergy.State\Synergy.State.psd1'))
    if (-not (Test-Path -LiteralPath $stateManifest -PathType Leaf)) {
        throw "The Synergy state document exists, but its reader module is missing: '$stateManifest'."
    }

    Import-Module -Name $stateManifest -ErrorAction Stop
    return Get-SynergyState -Path $documentPath
}

function Get-SynergyContext {
    <#
    .SYNOPSIS
        Returns cached information about the machine and the current install run.
    .OUTPUTS
        PSCustomObject with filesystem paths, Windows facts and the recorded install
        mode, option set, update path (Choices, IsChoosingAgain), target version, the
        version an update starts from and interactive-user identity.
    #>
    param(
        [switch]$Refresh,

        # Read-only stand-ins keep context behaviour deterministic in Pester without
        # touching the host registry or canonical Windows transaction store.
        [string]$WindowsPath,
        [scriptblock]$StateReader,
        [scriptblock]$DocumentReader,
        [scriptblock]$WindowsBuildReader
    )

    $usingReadSeam = $PSBoundParameters.ContainsKey('WindowsPath') -or
        $PSBoundParameters.ContainsKey('StateReader') -or
        $PSBoundParameters.ContainsKey('DocumentReader') -or
        $PSBoundParameters.ContainsKey('WindowsBuildReader')
    if ($script:SynergyContext -and -not $Refresh -and -not $usingReadSeam) {
        return $script:SynergyContext
    }

    $winDir = if ([string]::IsNullOrWhiteSpace($WindowsPath)) {
        [Environment]::GetFolderPath('Windows')
    }
    else {
        [IO.Path]::GetFullPath($WindowsPath)
    }
    $synergyModulesPath = Join-Path -Path $winDir -ChildPath 'SynergyModules'
    $flagsPath = Join-Path -Path $synergyModulesPath -ChildPath 'Flags'

    $windowsBuild = 0
    try {
        $buildNumber = if ($null -ne $WindowsBuildReader) {
            & $WindowsBuildReader
        }
        else {
            (Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' `
                -Name CurrentBuildNumber -ErrorAction Stop).CurrentBuildNumber
        }
        $windowsBuild = [int]$buildNumber
    }
    catch {
        Write-Warning "Couldn't read the Windows build number: $($_.Exception.Message)"
    }

    $statePath = Join-Path -Path $winDir -ChildPath 'SynergyOS\Install\active.json'
    $installState = if ($null -ne $StateReader) {
        & $StateReader $statePath
    }
    else {
        Read-SynergyActiveInstallState -WindowsPath $winDir
    }

    $isInstallStateBacked = $null -ne $installState
    $documentPath = Join-Path -Path $winDir -ChildPath 'SynergyOS\state.json'
    $document = $null
    if (-not $isInstallStateBacked) {
        $document = if ($null -ne $DocumentReader) {
            & $DocumentReader $documentPath
        }
        else {
            Read-SynergyStateDocument -WindowsPath $winDir
        }
    }
    $isDocumentBacked = $null -ne $document
    $installedVersion = $null
    $mode = $null
    $targetVersion = $null
    $fromVersion = $null
    $interactiveUserSid = $null
    $interactiveUserSessionId = $null
    $transactionId = $null
    $options = @()
    # How this install treats the choices the PC has. An install state written before
    # the update path existed, and every context outside an install, keeps them.
    $choices = 'Keep'
    if ($isInstallStateBacked) {
        $mode = [string]$installState.mode
        if ($mode -cnotin @('Fresh', 'Upgrade', 'Reapply', 'Rebase')) {
            throw "The Synergy install-state mode '$mode' is invalid."
        }
        $storedChoices = $installState.PSObject.Properties['choices']
        if ($null -ne $storedChoices) {
            $choices = [string]$storedChoices.Value
            if ($choices -cnotin @('Keep', 'ChooseAgain')) {
                throw "The Synergy install-state choices value '$choices' is invalid."
            }
        }
        $targetVersion = [string]$installState.targetVersion
        # The Synergy version an update starts from, recorded when the install began.
        $storedFrom = $installState.PSObject.Properties['fromVersion']
        if ($null -ne $storedFrom -and -not [string]::IsNullOrWhiteSpace([string]$storedFrom.Value)) {
            $fromVersion = [string]$storedFrom.Value
        }
        $interactiveUserSid = if ([string]::IsNullOrWhiteSpace([string]$installState.userSid)) {
            $null
        }
        else {
            [string]$installState.userSid
        }
        if ($null -ne $installState.userSessionId) {
            $interactiveUserSessionId = [long]$installState.userSessionId
        }
        $transactionId = [string]$installState.transactionId
        $options = @($installState.options | ForEach-Object { [string]$_ })
    }
    elseif ($isDocumentBacked) {
        $installedVersion = [string]$document.installedVersion
        # Recording a toggle can create the document before an install records a mode.
        if (-not [string]::IsNullOrWhiteSpace([string]$document.mode)) {
            $mode = [string]$document.mode
        }
        $options = @($document.options | ForEach-Object { [string]$_ })
    }

    # Rebase is an upgrade that also repeats the fresh-install work a rebuilt
    # Windows undid; IsRebase tells the steps that differ.
    $isUpgrade = if ($isInstallStateBacked) {
        $mode -cin @('Upgrade', 'Reapply', 'Rebase')
    }
    elseif ($isDocumentBacked) {
        # A Reapply records its own mode, but the fresh-install work an earlier
        # update skipped is still not on this PC.
        $history = $document.PSObject.Properties['history']
        $updated = $null -ne $history -and @(@($history.Value) | Where-Object {
                $null -ne $_ -and $null -ne $_.PSObject.Properties['mode'] -and [string]$_.mode -cin @('Upgrade', 'Rebase')
            }).Count -gt 0
        [string]$document.mode -cin @('Upgrade', 'Rebase') -or $updated
    }
    else {
        Test-Path -LiteralPath (Join-Path -Path $flagsPath -ChildPath 'Upgrade.flag') -PathType Leaf
    }

    $script:SynergyContext = [pscustomobject]@{
        WinDir             = $winDir
        SynergyModulesPath   = $synergyModulesPath
        FlagsPath          = $flagsPath
        LogsPath           = Join-Path -Path $synergyModulesPath -ChildPath 'Logs'
        IsArm64            = ($env:PROCESSOR_ARCHITECTURE -eq 'ARM64')
        WindowsBuild       = $windowsBuild
        IsUpgrade          = $isUpgrade
        IsRebase           = $isInstallStateBacked -and $mode -ceq 'Rebase'
        IsInstallStateBacked     = $isInstallStateBacked
        IsStateDocumentBacked    = $isDocumentBacked
        StateDocumentPath        = $documentPath
        InstalledVersion         = $installedVersion
        Mode                     = if ($null -ne $mode) { $mode } else { 'Legacy' }
        TargetVersion            = $targetVersion
        # The Synergy version an update or reinstall starts from; $null on a fresh install
        # and outside an install.
        FromVersion              = $fromVersion
        InteractiveUserSid       = $interactiveUserSid
        InteractiveUserSessionId = $interactiveUserSessionId
        TransactionId            = $transactionId
        Options                  = $options
        Choices                  = $choices
        # Only an update applies changed choices: a first installation applies every
        # choice anyway, and a Rebase keeps the ones it had.
        IsChoosingAgain          = $isInstallStateBacked -and $choices -ceq 'ChooseAgain' -and $mode -cin @('Upgrade', 'Reapply')
    }

    return $script:SynergyContext
}

function Test-SynergyOption {
    <#
    .SYNOPSIS
        Returns whether the active install state contains an option, by the id the
        package manifest gives it. After completion, reads the machine state document,
        or the published option flag on a machine installed before the document existed.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Name
    )

    $context = Get-SynergyContext
    if ($context.IsInstallStateBacked -or $context.IsStateDocumentBacked) {
        return @($context.Options) -ccontains $Name
    }

    $flagsPath = $context.FlagsPath
    return Test-Path -LiteralPath (Join-Path -Path $flagsPath -ChildPath "option-$Name.flag") -PathType Leaf
}
