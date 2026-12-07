[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSUseShouldProcessForStateChangingFunctions',
    '',
    Justification = 'These commands are explicit install-state transitions; a -WhatIf run would skip writes that later transitions rely on.'
)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSUseApprovedVerbs',
    '',
    Justification = 'Commit is the precise public transition from captured to immutable run state.'
)]
param()

Set-StrictMode -Version 3.0

# Mode resolution reads Synergy Manager's record of a Windows move.
. (Join-Path -Path $PSScriptRoot -ChildPath '..\..\Preparation\WindowsTransition.ps1')

# Completion publishes the install facts into the machine state document.
$stateDocumentManifest = Join-Path -Path $PSScriptRoot -ChildPath '..\Synergy.State\Synergy.State.psd1'
if (-not (Test-Path -LiteralPath $stateDocumentManifest -PathType Leaf)) {
    throw "Required Synergy.State manifest '$stateDocumentManifest' is missing."
}
Import-Module -Name $stateDocumentManifest -ErrorAction Stop

$script:SynergyInstallStateSchemaVersion = 1
$script:SynergyInstallStateMutexName = 'Global\SynergyOS.InstallState.v1'
$script:SynergyInstallStateMutexTimeoutMilliseconds = 30000
$script:SynergyInstallStateFields = @(
    'schemaVersion'
    'targetVersion'
    'transactionId'
    'status'
    'mode'
    'options'
    'userSid'
    'userSessionId'
    'captureNonce'
    'completedSteps'
    'lastError'
)
# How an update treats the choices the PC has. Kept out of the required fields, so
# an install state written before the update path existed still loads; it keeps.
$script:SynergyInstallChoices = @('Keep', 'ChooseAgain')

function Get-SynergyInstallStatePath {
    <#
    .SYNOPSIS
        Returns the path of active.json, the install state, under RootPath or
        %windir%\SynergyOS\Install.
    #>
    [CmdletBinding()]
    param([string]$RootPath)

    if ([string]::IsNullOrWhiteSpace($RootPath)) {
        $RootPath = Join-Path -Path ([Environment]::GetFolderPath('Windows')) `
            -ChildPath 'SynergyOS\Install'
    }

    return Join-Path -Path ([IO.Path]::GetFullPath($RootPath)) -ChildPath 'active.json'
}

function Get-SynergyInstallWorkRoot {
    <#
    .SYNOPSIS
        Returns the install's work folder under RootPath or %windir%\SynergyOS\Install,
        which holds files for one install and is removed when it completes.
    #>
    [CmdletBinding()]
    param([string]$RootPath)

    if ([string]::IsNullOrWhiteSpace($RootPath)) {
        $RootPath = Join-Path -Path ([Environment]::GetFolderPath('Windows')) `
            -ChildPath 'SynergyOS\Install'
    }

    return Join-Path -Path ([IO.Path]::GetFullPath($RootPath)) -ChildPath 'work'
}

function Resolve-SynergyInstallStatePath {
    param([string]$StatePath)

    if ([string]::IsNullOrWhiteSpace($StatePath)) {
        return Get-SynergyInstallStatePath
    }

    return [IO.Path]::GetFullPath($StatePath)
}

function Assert-SynergyInstallName {
    param(
        [Parameter(Mandatory = $true)][string]$Value,
        [Parameter(Mandatory = $true)][string]$Label
    )

    if ([string]::IsNullOrWhiteSpace($Value) -or
        $Value.Length -gt 128 -or
        $Value -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._:/-]*$') {
        throw "Invalid $Label '$Value'."
    }
}

function Assert-SynergyInstallStateDocument {
    param([Parameter(Mandatory = $true)][object]$State)

    $propertyNames = @($State.PSObject.Properties.Name)
    foreach ($field in $script:SynergyInstallStateFields) {
        if ($propertyNames -notcontains $field) {
            throw "Install state is missing required field '$field'."
        }
    }
    if ($State.schemaVersion -ne $script:SynergyInstallStateSchemaVersion) {
        throw "Unsupported install-state schema version '$($State.schemaVersion)'."
    }
    if ($State.targetVersion -isnot [string] -or
        [string]::IsNullOrWhiteSpace($State.targetVersion) -or
        $State.targetVersion.Length -gt 128) {
        throw 'Install state has an invalid targetVersion.'
    }

    $transactionId = [Guid]::Empty
    if ($State.transactionId -isnot [string] -or
        -not [Guid]::TryParse($State.transactionId, [ref]$transactionId)) {
        throw 'Install state has an invalid transactionId.'
    }
    if (@('Capturing', 'Running', 'Completed') -notcontains $State.status) {
        throw "Install state has an invalid status '$($State.status)'."
    }
    if (@('Fresh', 'Upgrade', 'Reapply', 'Rebase') -notcontains $State.mode) {
        throw "Install state has an invalid mode '$($State.mode)'."
    }
    if ($State.options -isnot [Array]) {
        throw 'Install state options must be an array.'
    }
    foreach ($option in @($State.options)) {
        if ($option -isnot [string]) {
            throw 'Install state options must contain strings.'
        }
        Assert-SynergyInstallName -Value $option -Label 'option name'
    }
    if ($null -ne $State.userSid -and
        ($State.userSid -isnot [string] -or
            $State.userSid -notmatch '^S-\d-\d+(?:-\d+)+$')) {
        throw 'Install state has an invalid userSid.'
    }
    if ($null -ne $State.userSessionId -and
        (($State.userSessionId -isnot [int] -and $State.userSessionId -isnot [long]) -or
            [long]$State.userSessionId -lt 0)) {
        throw 'Install state has an invalid userSessionId.'
    }
    if ($State.captureNonce -isnot [string] -or
        [string]::IsNullOrWhiteSpace($State.captureNonce) -or
        $State.captureNonce.Length -gt 256) {
        throw 'Install state has an invalid captureNonce.'
    }
    if ($State.completedSteps -isnot [Array]) {
        throw 'Install state completedSteps must be an array.'
    }
    foreach ($step in @($State.completedSteps)) {
        if ($step -isnot [string]) {
            throw 'Install state completedSteps must contain strings.'
        }
        Assert-SynergyInstallName -Value $step -Label 'step name'
    }
    if ($null -ne $State.lastError -and
        ($State.lastError -isnot [string] -or $State.lastError.Length -gt 4096)) {
        throw 'Install state has an invalid lastError.'
    }
    $choices = $State.PSObject.Properties['choices']
    if ($null -ne $choices -and
        ($choices.Value -isnot [string] -or $script:SynergyInstallChoices -cnotcontains $choices.Value)) {
        throw "Install state has an invalid choices value '$($choices.Value)'."
    }
    # The Synergy version an update or reinstall starts from. Optional, so an install
    # state written before it existed still loads.
    $fromVersion = $State.PSObject.Properties['fromVersion']
    if ($null -ne $fromVersion -and $null -ne $fromVersion.Value -and
        ($fromVersion.Value -isnot [string] -or
            [string]::IsNullOrWhiteSpace($fromVersion.Value) -or
            $fromVersion.Value.Length -gt 128)) {
        throw 'Install state has an invalid fromVersion.'
    }
    # Only last.json has it: what the PC had for each choice when the run completed.
    $recorded = $State.PSObject.Properties['recordedOptions']
    if ($null -ne $recorded) {
        if ($recorded.Value -isnot [Array]) {
            throw 'Install state recordedOptions must be an array.'
        }
        foreach ($option in @($recorded.Value)) {
            if ($option -isnot [string]) {
                throw 'Install state recordedOptions must contain strings.'
            }
            Assert-SynergyInstallName -Value $option -Label 'option name'
        }
    }
}

function Read-SynergyInstallStateFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not [IO.File]::Exists($Path)) {
        return $null
    }

    try {
        $state = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
    } catch {
        throw "Install state '$Path' is malformed: $($_.Exception.Message)"
    }

    # Install states that older Synergy releases wrote carry isOobe. Nothing reads it,
    # so it goes here and the next write leaves it out.
    if ($null -ne $state -and $null -ne $state.PSObject.Properties['isOobe']) {
        $state.PSObject.Properties.Remove('isOobe')
    }
    Assert-SynergyInstallStateDocument -State $state
    return $state
}

function Write-SynergyInstallStateFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][object]$State,
        [switch]$CreateBackup
    )

    Assert-SynergyInstallStateDocument -State $State
    $json = $State | ConvertTo-Json -Depth 12 -Compress
    $encoding = New-Object Text.UTF8Encoding($false)
    $bytes = $encoding.GetBytes($json)

    $directory = [IO.Path]::GetDirectoryName($Path)
    if (-not [IO.Directory]::Exists($directory)) {
        [void][IO.Directory]::CreateDirectory($directory)
    }
    $temporaryPath = Join-Path -Path $directory -ChildPath `
        ('.{0}.{1}.tmp' -f [IO.Path]::GetFileName($Path), [Guid]::NewGuid().ToString('N'))
    $discardedBackupPath = $null

    try {
        $stream = New-Object IO.FileStream(
            $temporaryPath,
            [IO.FileMode]::CreateNew,
            [IO.FileAccess]::Write,
            [IO.FileShare]::None
        )
        try {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        } finally {
            $stream.Dispose()
        }

        if ([IO.File]::Exists($Path)) {
            if ($CreateBackup) {
                $backupPath = "$Path.bak"
            } else {
                $discardedBackupPath = "$temporaryPath.replaced"
                $backupPath = $discardedBackupPath
            }
            [IO.File]::Replace($temporaryPath, $Path, $backupPath, $true)
            if ($null -ne $discardedBackupPath) {
                [IO.File]::Delete($discardedBackupPath)
                $discardedBackupPath = $null
            }
        } else {
            [IO.File]::Move($temporaryPath, $Path)
        }
        $temporaryPath = $null
    } finally {
        if ($null -ne $temporaryPath -and [IO.File]::Exists($temporaryPath)) {
            [IO.File]::Delete($temporaryPath)
        }
        if ($null -ne $discardedBackupPath -and [IO.File]::Exists($discardedBackupPath)) {
            [IO.File]::Delete($discardedBackupPath)
        }
    }
}

function Invoke-SynergyInstallStateLocked {
    param([Parameter(Mandatory = $true)][scriptblock]$Action)

    $createdNew = $false
    $mutex = New-Object Threading.Mutex($false, $script:SynergyInstallStateMutexName, [ref]$createdNew)
    $lockTaken = $false
    try {
        try {
            $lockTaken = $mutex.WaitOne($script:SynergyInstallStateMutexTimeoutMilliseconds)
        } catch [Threading.AbandonedMutexException] {
            $lockTaken = $true
        }
        if (-not $lockTaken) {
            throw 'Timed out waiting for the Synergy install-state lock.'
        }
        return & $Action
    } finally {
        if ($lockTaken) {
            $mutex.ReleaseMutex()
        }
        $mutex.Dispose()
    }
}

function Get-SynergyInstallStateUnlocked {
    param([Parameter(Mandatory = $true)][string]$StatePath)

    $backupPath = "$StatePath.bak"
    $primaryFailure = $null
    try {
        $state = Read-SynergyInstallStateFile -Path $StatePath
        if ($null -ne $state) {
            return $state
        }
    } catch {
        $primaryFailure = $_
    }

    try {
        $backup = Read-SynergyInstallStateFile -Path $backupPath
    } catch {
        if ($null -ne $primaryFailure) {
            throw "$($primaryFailure.Exception.Message) Backup recovery also failed: $($_.Exception.Message)"
        }
        throw
    }

    if ($null -eq $backup) {
        if ($null -ne $primaryFailure) {
            throw $primaryFailure
        }
        return $null
    }

    Write-SynergyInstallStateFile -Path $StatePath -State $backup
    return $backup
}

function Get-SynergyInstallState {
    <#
    .SYNOPSIS
        Returns the active install state, restoring it from its backup when the main
        file is missing or damaged, or $null when no install is active.
    #>
    [CmdletBinding()]
    param([string]$StatePath)

    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
    }
}

function Start-SynergyInstallState {
    <#
    .SYNOPSIS
        Begins capturing an install of TargetVersion, or returns the unfinished install
        of that version so a retry resumes it. Refuses an unfinished install of another
        version, or of another mode that hasn't failed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TargetVersion,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Fresh', 'Upgrade', 'Reapply', 'Rebase')]
        [string]$Mode,
        # How an update treats the choices the PC has (Resolve-SynergyInstallChoices).
        [ValidateSet('Keep', 'ChooseAgain')]
        [string]$Choices = 'Keep',
        # The Synergy version on the PC before this install (Get-SynergyInstalledVersion),
        # which decides the preference tweaks an update applies. Unused on a fresh install.
        [string]$FromVersion,
        [string]$CaptureNonce = ([Guid]::NewGuid().ToString('D')),
        [string]$StatePath
    )

    if ([string]::IsNullOrWhiteSpace($TargetVersion) -or $TargetVersion.Length -gt 128) {
        throw 'TargetVersion must be a non-empty string of at most 128 characters.'
    }
    if (-not [string]::IsNullOrWhiteSpace($FromVersion) -and $FromVersion.Length -gt 128) {
        throw 'FromVersion must be at most 128 characters.'
    }
    $installFrom = if ($Mode -cne 'Fresh' -and -not [string]::IsNullOrWhiteSpace($FromVersion)) { $FromVersion } else { $null }
    if ([string]::IsNullOrWhiteSpace($CaptureNonce) -or $CaptureNonce.Length -gt 256) {
        throw 'CaptureNonce must be a non-empty string of at most 256 characters.'
    }
    $installMode = $Mode
    $installChoices = $Choices
    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        $directory = [IO.Path]::GetDirectoryName($resolvedPath)
        $abandonedPath = Join-Path -Path $directory -ChildPath 'abandoned.json'

        # Completion removes the transient work folder. A retry, or the recovery of a run
        # an older release candidate archived, recreates it before option capture or the
        # Always checkpoints use it.
        [void][IO.Directory]::CreateDirectory((Join-Path -Path $directory -ChildPath 'work'))

        # An older release candidate could archive a failed Fresh run as abandoned.json
        # once the partly changed PC read as a Reapply. It becomes the active state
        # again, so the recovery below resumes that Fresh run where it stopped and its
        # remaining Fresh-only steps still run.
        if (-not [IO.File]::Exists($resolvedPath) -and
            $installMode -ceq 'Reapply' -and
            [IO.File]::Exists($abandonedPath)) {
            $abandoned = Read-SynergyInstallStateFile -Path $abandonedPath
            if ($abandoned.targetVersion -ceq $TargetVersion -and
                $abandoned.status -ceq 'Running' -and
                $abandoned.mode -ceq 'Fresh' -and
                -not [string]::IsNullOrWhiteSpace([string]$abandoned.lastError)) {
                Write-SynergyInstallStateFile -Path $resolvedPath -State $abandoned
                [IO.File]::Delete($abandonedPath)
            }
        }
        $existing = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -ne $existing) {
            if (-not [string]::Equals(
                    $existing.targetVersion,
                    $TargetVersion,
                    [StringComparison]::Ordinal
                )) {
                throw "An install state for target '$($existing.targetVersion)' is already active."
            }
            $changed = $false
            if ($existing.mode -cne $installMode) {
                # A capture with completed steps is a recovered run whose capture was
                # interrupted before Commit, so the next retry recovers it again.
                $canRecoverFailedRun = (
                    $existing.status -ceq 'Running' -and
                    -not [string]::IsNullOrWhiteSpace([string]$existing.lastError)
                ) -or (
                    $existing.status -ceq 'Capturing' -and
                    @($existing.completedSteps).Count -gt 0
                )
                if (-not $canRecoverFailedRun) {
                    $article = if ($installMode -cmatch '^[AEIOU]') { 'an' } else { 'a' }
                    throw ("An unfinished Synergy $($existing.mode) installation of $($existing.targetVersion) is waiting to finish, " +
                        "so $article $installMode installation can't start. Finish it first: in Synergy Manager, choose " +
                        "Finish installing Synergy $($existing.targetVersion), or run Install-Synergy.ps1 again with the options it started with.")
                }

                # A retry can read as another mode once a partial install has changed
                # the PC, as when a restored Fresh run meets a Reapply. It resumes the
                # original plan and completed steps; only the installing user is bound
                # again.
                $existing.status = 'Capturing'
                $existing.userSid = $null
                $existing.userSessionId = $null
                $existing.captureNonce = $CaptureNonce
                $existing.lastError = $null
                $changed = $true
            }
            # A capture that starts again records its own options, never adding to an
            # interrupted capture's. Completed steps hold a run to its original options.
            if ($existing.status -ceq 'Capturing' -and
                @($existing.completedSteps).Count -eq 0 -and
                @($existing.options).Count -gt 0) {
                $existing.options = @()
                $changed = $true
            }
            # The update path goes with the options: a capture that starts again takes
            # this run's, and a run whose steps began keeps the one it began with.
            if ($existing.status -ceq 'Capturing' -and @($existing.completedSteps).Count -eq 0) {
                $stored = $existing.PSObject.Properties['choices']
                if ($null -eq $stored) {
                    $existing | Add-Member -NotePropertyName choices -NotePropertyValue $installChoices
                    $changed = $true
                }
                elseif ([string]$stored.Value -cne $installChoices) {
                    $existing.choices = $installChoices
                    $changed = $true
                }
            }
            # The PC keeps its installed version until a run completes, so a resumed run
            # that never recorded where it started can still take it.
            if ($null -ne $installFrom -and $null -eq $existing.PSObject.Properties['fromVersion']) {
                $existing | Add-Member -NotePropertyName fromVersion -NotePropertyValue $installFrom
                $changed = $true
            }
            if ($changed) {
                Write-SynergyInstallStateFile -Path $resolvedPath -State $existing -CreateBackup
            }
            if (@('Capturing', 'Running') -contains $existing.status) {
                return $existing
            }
            throw "Install state '$resolvedPath' is not active."
        }

        $state = [pscustomobject][ordered]@{
            schemaVersion  = $script:SynergyInstallStateSchemaVersion
            targetVersion = $TargetVersion
            transactionId = [Guid]::NewGuid().ToString('D')
            status         = 'Capturing'
            mode           = $installMode
            options        = @()
            choices        = $installChoices
            userSid        = $null
            userSessionId  = $null
            captureNonce   = $CaptureNonce
            completedSteps = @()
            lastError      = $null
        }
        if ($null -ne $installFrom) {
            $state | Add-Member -NotePropertyName fromVersion -NotePropertyValue $installFrom
        }
        Write-SynergyInstallStateFile -Path $resolvedPath -State $state
        return $state
    }
}

function Get-SynergyInstallOptionLockMessage {
    # A resume must use the options its finished steps used, so the refusal names them.
    param([Parameter(Mandatory = $true)][object]$State)

    $began = @($State.options | ForEach-Object { [string]$_ })
    $list = if ($began.Count -gt 0) { $began -join ', ' } else { 'none' }
    return "This installation already started with other choices, and the steps it finished won't run again. Run it again with the choices it started with: $list."
}

function Set-SynergyInstallOptions {
    <#
    .SYNOPSIS
        Records the install's options while it's being captured. Once it runs, or any
        step has completed, only the options it started with are accepted.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Options, [string]$StatePath)

    foreach ($option in $Options) { Assert-SynergyInstallName -Value $option -Label 'option name' }
    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state) { throw 'No Synergy install state is active.' }
        if ($state.status -ceq 'Running' -or @($state.completedSteps).Count -gt 0) {
            if ((@($state.options | Sort-Object) -join "`n") -cne (@($Options | Sort-Object) -join "`n")) {
                throw (Get-SynergyInstallOptionLockMessage -State $state)
            }
            return $state
        }
        if ($state.status -cne 'Capturing') { throw "Options cannot be set while install state is '$($state.status)'." }
        $state.options = @($Options)
        Write-SynergyInstallStateFile -Path $resolvedPath -State $state -CreateBackup
        return $state
    }
}

function Set-SynergyInstallUser {
    <#
    .SYNOPSIS
        Binds the install to the installing user's account SID and Windows session.
        Refuses another account once one is bound.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^S-\d-\d+(?:-\d+)+$')]
        [string]$UserSid,
        [Parameter(Mandatory = $true)]
        [ValidateRange(0, [int]::MaxValue)]
        [int]$UserSessionId,
        [string]$StatePath
    )

    $installUserSid = $UserSid
    $installUserSessionId = $UserSessionId
    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state) {
            throw 'No Synergy install state is active.'
        }
        if (@('Capturing', 'Running') -notcontains $state.status) {
            throw "The install user cannot be changed while install state is '$($state.status)'."
        }
        if ($null -ne $state.userSid -and
            -not [string]::Equals(
                $state.userSid,
                $installUserSid,
                [StringComparison]::OrdinalIgnoreCase
            )) {
            throw "Install state is already bound to user '$($state.userSid)'."
        }
        if ($state.status -eq 'Running' -and $null -eq $state.userSid) {
            throw 'The install user cannot be bound after capture has been committed.'
        }

        if ($null -eq $state.userSid -or $state.userSessionId -ne $installUserSessionId) {
            $state.userSid = $installUserSid
            $state.userSessionId = $installUserSessionId
            Write-SynergyInstallStateFile -Path $resolvedPath -State $state -CreateBackup
        }
        return $state
    }
}

function Commit-SynergyInstallState {
    <#
    .SYNOPSIS
        Ends the capture and marks the install Running, so its plan can start. An
        install that's already Running is returned as it is.
    #>
    [CmdletBinding()]
    param([string]$StatePath)

    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state) {
            throw 'No Synergy install state is active.'
        }
        if ($state.status -eq 'Running') {
            return $state
        }
        if ($state.status -ne 'Capturing') {
            throw "Install state cannot be committed from '$($state.status)'."
        }

        $state.status = 'Running'
        $state.lastError = $null
        Write-SynergyInstallStateFile -Path $resolvedPath -State $state -CreateBackup
        return $state
    }
}

function Invoke-SynergyInstallStep {
    <#
    .SYNOPSIS
        Runs one install plan step and records it in completedSteps. A Once step that
        already completed is skipped; a failure is recorded as lastError and rethrown.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [ValidateSet('Always', 'Once')][string]$Mode = 'Once',
        [Parameter(Mandatory = $true)]
        [Alias('ScriptBlock')]
        [scriptblock]$Action,
        [string]$StatePath
    )

    Assert-SynergyInstallName -Value $Name -Label 'step name'
    $stepMode = $Mode
    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    $decision = Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state) {
            throw 'No Synergy install state is active.'
        }
        if ($state.status -ne 'Running') {
            throw "Install steps cannot run while install state is '$($state.status)'."
        }

        $alreadyCompleted = @($state.completedSteps) -icontains $Name
        return [pscustomobject]@{
            transactionId = $state.transactionId
            shouldRun     = ($stepMode -eq 'Always' -or -not $alreadyCompleted)
        }
    }
    if (-not $decision.shouldRun) {
        return [pscustomobject]@{ Skipped = $true; Result = $null }
    }

    # Actions can launch a user process that reads this state. Never hold the
    # named state mutex while an action runs, so the parent and child cannot
    # deadlock while waiting on each other.
    try {
        $result = & $Action
    } catch {
        $actionFailure = $_
        $message = $_.Exception.Message
        if ($message.Length -gt 4096) {
            $message = $message.Substring(0, 4096)
        }
        # The action failure is what gets reported; recording lastError is best
        # effort once the state or its transaction has moved on.
        try {
            Invoke-SynergyInstallStateLocked {
                $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
                if ($null -eq $state -or
                    $state.status -ne 'Running' -or
                    -not [string]::Equals(
                        $state.transactionId,
                        $decision.transactionId,
                        [StringComparison]::Ordinal
                    )) {
                    throw "Install state changed while step '$Name' was running."
                }
                $state.lastError = $message
                Write-SynergyInstallStateFile -Path $resolvedPath -State $state -CreateBackup
            } | Out-Null
        } catch {
            Write-Warning ("Install step '$Name' failed and its lastError could not " +
                "be recorded: $($_.Exception.Message)")
        }
        throw $actionFailure
    }

    Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state -or
            $state.status -ne 'Running' -or
            -not [string]::Equals(
                $state.transactionId,
                $decision.transactionId,
                [StringComparison]::Ordinal
            )) {
            throw "Install state changed while step '$Name' was running."
        }
        if (@($state.completedSteps) -inotcontains $Name) {
            $state.completedSteps = @($state.completedSteps) + $Name
        }
        $state.lastError = $null
        Write-SynergyInstallStateFile -Path $resolvedPath -State $state -CreateBackup
    } | Out-Null
    return [pscustomobject]@{ Skipped = $false; Result = $result }
}

function Publish-SynergyInstallFlagSet {
    param(
        [Parameter(Mandatory = $true)][object]$State,
        [Parameter(Mandatory = $true)][string]$FlagsPath,
        # What the PC has for each choice, when completion read it; otherwise the
        # state's own options.
        [string[]]$Options
    )

    $names = @()
    if (@('Upgrade', 'Rebase') -ccontains [string]$State.mode) {
        $names += 'Upgrade.flag'
    }
    $names += 'Interactive.flag'
    $published = if ($null -ne $Options) { @($Options) } else { @($State.options) }
    foreach ($option in $published) {
        if ([string]$option -cnotmatch '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$') {
            throw "Install option '$option' cannot be published as a compatibility flag."
        }
        $names += "option-$option.flag"
    }

    $path = [IO.Path]::GetFullPath($FlagsPath)
    [void][IO.Directory]::CreateDirectory($path)
    foreach ($oldFlag in [IO.Directory]::GetFiles($path, '*.flag')) {
        [IO.File]::Delete($oldFlag)
    }
    foreach ($name in $names) {
        $stream = [IO.File]::Create((Join-Path $path $name))
        $stream.Dispose()
    }
}

function Complete-SynergyInstallState {
    <#
    .SYNOPSIS
        Finishes a Running install once its required steps have completed: publishes
        the compatibility flags and the state document, keeps the record as last.json
        and removes the active state.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$RequiredSteps = @(),
        [Parameter(Mandatory = $true)][string]$FlagsPath,
        [string]$StatePath,
        [string]$StateDocumentPath,

        # What the PC has for each install choice now the plan has run
        # (Get-SynergyRecordedOption). The flags and the state document record it, so
        # neither names a choice that wasn't applied; last.json keeps the request
        # beside it. Without it, the request is recorded.
        [string[]]$RecordedOptions,

        # The options of each choice the plan tried to apply that the PC doesn't have
        # as requested (Get-SynergyRecordedOption), for the state document's record of
        # this install, which Synergy Manager names when it says the install finished.
        # Without it, that record says nothing of them.
        [string[]]$NotApplied
    )

    foreach ($requiredStep in $RequiredSteps) {
        Assert-SynergyInstallName -Value $requiredStep -Label 'required step name'
    }
    foreach ($set in @($RecordedOptions, $NotApplied)) {
        foreach ($option in @($set | Where-Object { $null -ne $_ })) {
            Assert-SynergyInstallName -Value $option -Label 'option name'
        }
    }

    $installFlagsPath = $FlagsPath
    $recordedSet = $RecordedOptions
    $notAppliedSet = $NotApplied
    $resolvedPath = Resolve-SynergyInstallStatePath -StatePath $StatePath
    return Invoke-SynergyInstallStateLocked {
        $state = Get-SynergyInstallStateUnlocked -StatePath $resolvedPath
        if ($null -eq $state) {
            throw 'No Synergy install state is active.'
        }
        if ($state.status -ne 'Running') {
            throw "Install state cannot be completed from '$($state.status)'."
        }

        $missingSteps = @()
        foreach ($requiredStep in $RequiredSteps) {
            if (@($state.completedSteps) -inotcontains $requiredStep) {
                $missingSteps += $requiredStep
            }
        }
        if ($missingSteps.Count -gt 0) {
            throw "Install state is missing required steps: $($missingSteps -join ', ')."
        }

        # The state document is what post-install tools read; the flag set remains
        # only for machines and tools that predate it.
        Publish-SynergyInstallFlagSet -State $state -FlagsPath $installFlagsPath -Options $recordedSet
        $documentPath = $StateDocumentPath
        if ([string]::IsNullOrWhiteSpace($documentPath)) {
            # state.json lives in SynergyOS, one level above Install\active.json.
            $documentPath = Join-Path -Path (Split-Path -Path (Split-Path -Path $resolvedPath -Parent) -Parent) -ChildPath 'state.json'
        }
        $null = Set-SynergyStateInstall -InstallState $state -Path $documentPath -Options $recordedSet -NotApplied $notAppliedSet
        $state.status = 'Completed'
        $state.lastError = $null
        if ($null -ne $recordedSet) {
            $state | Add-Member -NotePropertyName recordedOptions -NotePropertyValue @($recordedSet) -Force
        }
        $directory = [IO.Path]::GetDirectoryName($resolvedPath)
        $lastPath = Join-Path -Path $directory -ChildPath 'last.json'
        Write-SynergyInstallStateFile -Path $lastPath -State $state

        $workRoot = Join-Path -Path $directory -ChildPath 'work'
        if ([IO.Directory]::Exists($workRoot)) {
            [IO.Directory]::Delete($workRoot, $true)
        }
        if ([IO.File]::Exists("$resolvedPath.bak")) {
            [IO.File]::Delete("$resolvedPath.bak")
        }
        if ([IO.File]::Exists($resolvedPath)) {
            [IO.File]::Delete($resolvedPath)
        }
        return $state
    }
}

function Get-SynergyPackageManifest {
    <#
    .SYNOPSIS
        Loads synergy.json, the package manifest, from an explicit path or from the package
        this module is part of, and checks that it's a JSON object of schema version 1.
        The readers below check the fields they return. Only Synergy Manager compares
        minimumManagerVersion, so this checks just its major.minor.patch shape.
    #>
    param([string]$ManifestPath)

    if ([string]::IsNullOrWhiteSpace($ManifestPath)) {
        # Modules\Synergy.InstallState -> Modules -> Scripts -> SynergyModules -> Executables -> package root
        $ManifestPath = [IO.Path]::GetFullPath((Join-Path -Path $PSScriptRoot -ChildPath '..\..\..\..\..\synergy.json'))
    }
    if (-not [IO.File]::Exists($ManifestPath)) {
        throw "The Synergy package manifest (synergy.json) was not found at '$ManifestPath'."
    }
    $text = [IO.File]::ReadAllText($ManifestPath)
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw "The Synergy package manifest '$ManifestPath' is empty."
    }
    try {
        # Windows PowerShell 5.1 returns a top-level JSON list as one array, which the
        # object check below refuses.
        $manifest = ConvertFrom-Json -InputObject $text -ErrorAction Stop
    }
    catch {
        throw "The Synergy package manifest '$ManifestPath' isn't valid JSON: $($_.Exception.Message)"
    }
    if ($manifest -isnot [Management.Automation.PSCustomObject]) {
        throw "The Synergy package manifest '$ManifestPath' must be a JSON object."
    }
    $schema = $manifest.PSObject.Properties['schemaVersion']
    if ($null -eq $schema -or -not (Test-SynergyManifestInteger -Value $schema.Value) -or $schema.Value -ne 1) {
        $found = if ($null -eq $schema) { 'none' } else { "'$($schema.Value)'" }
        throw "The Synergy package manifest '$ManifestPath' has schema version $found; this installer reads version 1."
    }
    $managerVersion = $manifest.PSObject.Properties['minimumManagerVersion']
    if ($null -ne $managerVersion -and
        ($managerVersion.Value -isnot [string] -or $managerVersion.Value -cnotmatch '^[0-9]+\.[0-9]+\.[0-9]+\z')) {
        throw "The Synergy package manifest '$ManifestPath' gives minimumManagerVersion $(ConvertTo-Json -InputObject $managerVersion.Value -Compress), which isn't major.minor.patch."
    }
    return $manifest
}

function Test-SynergyManifestInteger {
    <#
    .SYNOPSIS
        Whether a value ConvertFrom-Json returned is a JSON whole number. Windows
        PowerShell 5.1 gives [int], or [long] beyond its range; a fraction is [decimal].
    #>
    param([AllowNull()]$Value)
    return ($Value -is [int] -or $Value -is [long])
}

function Get-SynergyPackageVersion {
    <#
    .SYNOPSIS
        Returns the package's own version, validated as a semantic version string.
    #>
    param([string]$ManifestPath)

    $property = (Get-SynergyPackageManifest -ManifestPath $ManifestPath).PSObject.Properties['version']
    $version = if ($null -ne $property -and $property.Value -is [string]) { $property.Value } else { '' }
    if ($version -cnotmatch '^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$') {
        throw "The Synergy package version '$version' is invalid."
    }
    return $version
}

function Get-SynergyPackageChoice {
    <#
    .SYNOPSIS
        Returns the choices synergy.json declares, in order, one object for each: Id, its
        option ids (Options), whether exactly one of them must be chosen (ExactlyOne, for
        kind single), Default, and the option it depends on (DependsOn), or $null.
    .DESCRIPTION
        Refuses a manifest that breaks the format: a choice without an id or a known
        kind, an option id repeated or outside the letters, digits and dashes the front
        door accepts, a single choice whose default isn't one of its options, or a
        dependsOn that names no option of another choice.
    #>
    param([string]$ManifestPath)

    $manifest = Get-SynergyPackageManifest -ManifestPath $ManifestPath
    $property = $manifest.PSObject.Properties['choices']
    if ($null -eq $property -or $property.Value -isnot [array]) {
        throw "The package manifest's 'choices' must be a list."
    }
    $choiceIds = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $optionIds = New-Object 'Collections.Generic.HashSet[string]' ([StringComparer]::Ordinal)
    $choices = @()
    foreach ($entry in @($property.Value)) {
        if ($entry -isnot [Management.Automation.PSCustomObject]) {
            throw "Each of the package manifest's choices must be an object."
        }
        $fields = $entry.PSObject.Properties
        $id = if ($null -ne $fields['id'] -and $fields['id'].Value -is [string]) { $fields['id'].Value } else { '' }
        if ([string]::IsNullOrWhiteSpace($id)) {
            throw "A choice in the package manifest has no id."
        }
        if (-not $choiceIds.Add($id)) {
            throw "The package manifest declares the choice '$id' twice."
        }
        $kind = if ($null -ne $fields['kind']) { [string]$fields['kind'].Value } else { '' }
        if ($kind -cnotin @('single', 'multiple')) {
            throw "The choice '$id' has kind '$kind'; it must be 'single' or 'multiple'."
        }
        if ($null -eq $fields['options'] -or $fields['options'].Value -isnot [array] -or @($fields['options'].Value).Count -eq 0) {
            throw "The choice '$id' declares no options."
        }
        $options = @(foreach ($option in @($fields['options'].Value)) {
                $optionId = if ($option -is [Management.Automation.PSCustomObject] -and $null -ne $option.PSObject.Properties['id']) {
                    [string]$option.PSObject.Properties['id'].Value
                }
                else { '' }
                if ($optionId -cnotmatch '^[a-z0-9-]+$') {
                    throw "The choice '$id' has an option whose id '$optionId' isn't made of lowercase letters, digits and dashes."
                }
                if (-not $optionIds.Add($optionId)) {
                    throw "The package manifest declares the option '$optionId' twice."
                }
                $optionId
            })
        $default = $null
        if ($kind -ceq 'single') {
            $default = if ($null -ne $fields['default'] -and $fields['default'].Value -is [string]) { $fields['default'].Value } else { $null }
            if ($null -eq $default -or $options -cnotcontains $default) {
                throw "The single choice '$id' needs a default that is one of its options, not '$default'."
            }
        }
        $dependsOn = $null
        if ($null -ne $fields['dependsOn']) {
            $dependsOn = $fields['dependsOn'].Value
            if ($dependsOn -isnot [string] -or [string]::IsNullOrWhiteSpace($dependsOn) -or $options -ccontains $dependsOn) {
                throw "The choice '$id' must depend on an option of another choice, not '$dependsOn'."
            }
        }
        $choices += [pscustomobject][ordered]@{
            Id         = $id
            Options    = $options
            ExactlyOne = $kind -ceq 'single'
            Default    = $default
            DependsOn  = $dependsOn
        }
    }
    foreach ($choice in $choices) {
        if ($null -ne $choice.DependsOn -and -not $optionIds.Contains($choice.DependsOn)) {
            throw "The choice '$($choice.Id)' depends on '$($choice.DependsOn)', which no choice in the package manifest offers."
        }
    }
    return $choices
}

function Get-SynergyPackageSupportedBuild {
    <#
    .SYNOPSIS
        Returns the Windows build numbers synergy.json declares as supported.
    #>
    param([string]$ManifestPath)

    $manifest = Get-SynergyPackageManifest -ManifestPath $ManifestPath
    $property = $manifest.PSObject.Properties['supportedBuilds']
    if ($null -eq $property -or $property.Value -isnot [array] -or @($property.Value).Count -eq 0) {
        throw "The package manifest declares no supported Windows builds."
    }
    return @(foreach ($entry in @($property.Value)) {
            $build = if ($entry -is [Management.Automation.PSCustomObject]) { $entry.PSObject.Properties['build'] } else { $null }
            if ($null -eq $build -or -not (Test-SynergyManifestInteger -Value $build.Value) -or $build.Value -le 0 -or $build.Value -gt [int]::MaxValue) {
                throw "Each supported build in the package manifest needs a whole-number 'build', not $(ConvertTo-Json -InputObject $entry -Compress)."
            }
            [int]$build.Value
        })
}

function Get-SynergyPackageUpdatableFrom {
    <#
    .SYNOPSIS
        Returns the Synergy versions synergy.json says this package can update in place.
    #>
    param([string]$ManifestPath)

    $manifest = Get-SynergyPackageManifest -ManifestPath $ManifestPath
    $property = $manifest.PSObject.Properties['updatableFrom']
    if ($null -eq $property) { return @() }
    if ($property.Value -isnot [array] -or @($property.Value | Where-Object { $_ -isnot [string] }).Count -gt 0) {
        throw "The package manifest's 'updatableFrom' must be a list of Synergy versions."
    }
    return @($property.Value)
}

function Get-SynergyInstalledVersion {
    <#
    .SYNOPSIS
        The Synergy version on this PC: the machine state document's, else the one the
        legacy OEM version markers name, else, after Windows rebuilt itself while
        Synergy Manager moved it, the one that move's record kept. $null when nothing
        names one.
    .PARAMETER Rebase
        That move's record (Get-SynergyWindowsTransitionRebase), when the caller has
        read it already.
    #>
    param(
        [string]$WindowsPath,
        [AllowNull()]$Rebase
    )

    if ([string]::IsNullOrWhiteSpace($WindowsPath)) {
        $WindowsPath = [Environment]::GetFolderPath('Windows')
    }
    if (-not $PSBoundParameters.ContainsKey('Rebase')) {
        $Rebase = Get-SynergyWindowsTransitionRebase
    }
    $document = Get-SynergyState -Path (Join-Path -Path $WindowsPath -ChildPath 'SynergyOS\state.json')
    $installedVersion = if ($null -ne $document) { [string]$document.installedVersion } else { '' }
    if ([string]::IsNullOrWhiteSpace($installedVersion)) {
        $legacyVersions = @(foreach ($marker in @(
                @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation'; Name = 'Model' }
                @{ Path = 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'; Name = 'RegisteredOrganization' }
            )) {
            $value = Get-ItemProperty -LiteralPath $marker.Path -Name $marker.Name -ErrorAction SilentlyContinue
            if ($null -ne $value) { ConvertFrom-SynergyVersionMarker -Value ([string]$value.($marker.Name)) }
        }) | Sort-Object -Unique
        if (@($legacyVersions).Count -gt 1) { throw 'Installed Synergy version markers disagree.' }
        if (@($legacyVersions).Count -eq 1) { $installedVersion = [string]@($legacyVersions)[0] }
    }
    if ([string]::IsNullOrWhiteSpace($installedVersion) -and $null -ne $Rebase) {
        $installedVersion = [string]$Rebase.SynergyVersion
    }
    if ([string]::IsNullOrWhiteSpace($installedVersion)) {
        return $null
    }
    return $installedVersion
}

function Resolve-SynergyInstallMode {
    <#
    .SYNOPSIS
        Decides whether an install of the target version is Fresh, an Upgrade, or a
        Reapply of the same version, from active install state, the machine state
        document or legacy OEM version markers. A 1.x install upgrades in place to
        any 1.x package; other updates need the installed version in the manifest's
        updatableFrom. Synergy files without a version stamp are an existing 1.0.0
        baseline and upgrade in place too.
        Rebase puts an installed Synergy back on a Windows that rebuilt itself while
        Synergy Manager moved it to a newer release; the version can then come from
        that move's record when the markers are gone.
    #>
    param(
        [Parameter(Mandatory = $true)][string]$TargetVersion,
        [string]$WindowsPath,
        [string]$ManifestPath
    )

    if ([string]::IsNullOrWhiteSpace($WindowsPath)) {
        $WindowsPath = [Environment]::GetFolderPath('Windows')
    }
    $active = Get-SynergyInstallState -StatePath (Join-Path $WindowsPath 'SynergyOS\Install\active.json')
    if ($null -ne $active) {
        if ([string]$active.targetVersion -cne $TargetVersion) {
            throw "An install state for target '$($active.targetVersion)' is already active."
        }
        # An interrupted Fresh run can already have copied Synergy's files without
        # publishing a version. Its saved transaction retains the original mode.
        return [string]$active.mode
    }
    $rebase = Get-SynergyWindowsTransitionRebase
    $installedVersion = Get-SynergyInstalledVersion -WindowsPath $WindowsPath -Rebase $rebase
    if ($null -ne $installedVersion) {
        if ($installedVersion -ceq $TargetVersion) {
            if ($null -ne $rebase) { return 'Rebase' }
            return 'Reapply'
        }
        # 1.x is the in-place upgrade line. Any 1.x install can apply any 1.x
        # package over itself; older 0.x installs keep the declared-source gate.
        $installedMajor = ($installedVersion -split '\.')[0]
        $targetMajor = ($TargetVersion -split '\.')[0]
        if ($installedMajor -eq '1' -and $targetMajor -eq '1') {
            if ($null -ne $rebase) { return 'Rebase' }
            return 'Upgrade'
        }
        if (@(Get-SynergyPackageUpdatableFrom -ManifestPath $ManifestPath) -cnotcontains $installedVersion) {
            throw "Synergy $installedVersion is not a declared upgrade source for $TargetVersion. A fresh Windows installation is required."
        }
        if ($null -ne $rebase) { return 'Rebase' }
        return 'Upgrade'
    }

    # Files without a version are an existing install from before the stamp was
    # written. Treat them as the 1.0.0 baseline and upgrade in place rather than
    # refusing the user's already-modified PC.
    if ([IO.Directory]::Exists((Join-Path -Path $WindowsPath -ChildPath 'SynergyModules\Scripts')) -or
        [IO.Directory]::Exists((Join-Path -Path $WindowsPath -ChildPath 'SynergyDesktop'))) {
        if ($null -ne $rebase) { return 'Rebase' }
        return 'Upgrade'
    }
    return 'Fresh'
}

function Resolve-SynergyInstallChoices {
    <#
    .SYNOPSIS
        How an install of this mode treats the choices the PC has: Keep, or
        ChooseAgain when the request asked for it. An unfinished install keeps the
        way it began, because the steps it finished won't run again. A first
        installation applies every choice, so it keeps. A Rebase first puts back
        the choices the PC had before Windows rebuilt itself, so it refuses to
        choose again.
    .OUTPUTS
        Choices, the way to store; Summary, the mode and that way in words; Note,
        why it isn't the way requested, or $null; and ResumedOptions, the options
        an unfinished install began with, which its resume must give as
        Set-SynergyInstallOptions requires, or $null when nothing holds this one.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$TargetVersion,
        [Parameter(Mandatory = $true)]
        [ValidateSet('Fresh', 'Upgrade', 'Reapply', 'Rebase')]
        [string]$Mode,
        [ValidateSet('Keep', 'ChooseAgain')]
        [string]$Requested = 'Keep',
        [string]$StatePath
    )

    $describe = {
        param([string]$Choices)
        if ($Mode -ceq 'Fresh') { return $Mode }
        if ($Choices -ceq 'ChooseAgain') { return "$Mode, choosing again" }
        return "$Mode, keeping your choices"
    }
    $choices = $Requested
    $note = $null
    $active = Get-SynergyInstallState -StatePath $StatePath
    $held = $null -ne $active -and [string]$active.targetVersion -ceq $TargetVersion -and
        ([string]$active.status -ceq 'Running' -or @($active.completedSteps).Count -gt 0)
    $resumed = $null
    if ($held) { $resumed = @($active.options | ForEach-Object { [string]$_ }) }
    if ($Mode -ceq 'Fresh') {
        $choices = 'Keep'
        if ($Requested -ceq 'ChooseAgain') {
            $note = 'A first installation applies every choice, so -ChooseAgain changes nothing.'
        }
    }
    elseif ($held) {
        $stored = $active.PSObject.Properties['choices']
        $choices = if ($null -ne $stored) { [string]$stored.Value } else { 'Keep' }
        if ($choices -cne $Requested) {
            $way = if ($choices -ceq 'ChooseAgain') { 'choosing again' } else { 'keeping your choices' }
            $note = "Continuing the unfinished installation as it began, $way; its choices can't change now."
        }
    }
    elseif ($Mode -ceq 'Rebase' -and $Requested -ceq 'ChooseAgain') {
        throw ('Windows reinstalled itself while Synergy Manager moved it to a newer version, so this installation first ' +
            'puts back the choices you had. Run it again without -ChooseAgain; once it has finished, you can reinstall ' +
            'Synergy and choose again.')
    }
    return [pscustomobject]@{ Choices = $choices; Summary = (& $describe $choices); Note = $note; ResumedOptions = $resumed }
}

# What Synergy Manager calls each choice the PC can show (the groups of
# Get-SynergyTransitionChoiceGroup), for the lines that say which choices were taken
# from the PC instead of the request.
$script:SynergyChoiceLabels = @{
    defender      = 'Microsoft Defender'
    mitigations   = 'Processor protections'
    autoUpdates   = 'Windows Update'
    hibernation   = 'Turn off hibernation'
    powerSaving   = 'Turn off power saving'
    edge          = 'Remove Microsoft Edge'
    snippingTool  = 'Remove Snipping Tool'
    coreIsolation = 'Turn off virtualisation-based security (VBS)'
    toolbox       = 'Install Synergy Optimizer'
    browser       = 'Browser'
    keyboard      = 'Keyboard languages'
}

function Compare-SynergyInstallOption {
    <#
    .SYNOPSIS
        The install choices whose options differ between two sets, one for each
        choice the PC can show: its Group, its Label as Synergy Manager names it, and
        the options each set has for it, Requested and Options.
    #>
    [CmdletBinding()]
    param(
        [AllowEmptyCollection()][string[]]$Requested = @(),
        [AllowEmptyCollection()][string[]]$Recorded = @()
    )

    $groups = Get-SynergyTransitionChoiceGroup
    foreach ($name in $groups.Keys) {
        $patterns = @($groups[$name])
        $inGroup = {
            param([string[]]$Options)
            @($Options | Where-Object { $option = $_; @($patterns | Where-Object { $option -like $_ }).Count -gt 0 } | Sort-Object)
        }
        $before = @(& $inGroup $Requested)
        $after = @(& $inGroup $Recorded)
        if (($before -join ',') -cne ($after -join ',')) {
            [pscustomobject]@{ Group = $name; Label = $script:SynergyChoiceLabels[$name]; Requested = $before; Options = $after }
        }
    }
}

function Get-SynergyObservedOptionReason {
    # What the PC shows for one choice, worded for the line that says why its options
    # were taken from the PC. It follows the evidence Get-SynergyTransitionChoiceEvidence reads.
    param([string]$Group, $Facts, [string[]]$SynergyPackages = @(), [string[]]$Options = @())

    $record = {
        param([string]$Name)
        $found = @(Get-SynergyTransitionFactValue $Facts 'Toggles' | Where-Object { $null -ne $_ -and [string]$_.name -ceq $Name })
        if ($found.Count -gt 0) { return "the $Name toggle records state $([int64]$found[0].state)" }
        return $null
    }
    $has = { param([string]$Option) @($Options) -ccontains $Option }
    switch ($Group) {
        'defender' {
            $package = [string](Get-SynergyTransitionFactValue $Facts 'DefenderPackage')
            if (& $has 'defender-disable') {
                if ($package -ceq 'InstallPending') { return "Synergy's NoDefender package goes on at the restart" }
                return "Synergy's NoDefender package is installed"
            }
            if ($package -ceq 'UninstallPending') { return "Synergy's NoDefender package comes off at the restart" }
            if ($true -eq (Get-SynergyTransitionFactValue $Facts 'Defender')) { return 'Microsoft Defender is on this PC' }
            return "Synergy's packages are installed, and none of them removes Microsoft Defender"
        }
        'mitigations' { return & $record 'Mitigations' }
        'autoUpdates' { return & $record 'AutomaticUpdates' }
        'hibernation' { return & $record 'Hibernation' }
        'powerSaving' { return & $record 'PowerSaving' }
        'edge' { if (& $has 'uninstall-edge') { return "Microsoft Edge isn't installed" }; return 'Microsoft Edge is installed' }
        'snippingTool' { if (& $has 'remove-snipping-tool') { return 'no account has Snipping Tool' }; return 'Snipping Tool is installed' }
        'coreIsolation' { if (& $has 'disable-core-isolation') { return 'VBS is off' }; return 'VBS is on' }
        'toolbox' { if (& $has 'install-synergy') { return 'Synergy Optimizer is installed' }; return "Synergy Optimizer isn't installed" }
        'browser' {
            $browser = @($Options | Where-Object { $_ -like 'browser-*' })
            if ($browser.Count -eq 0) { return "the chosen browser isn't installed" }
            if (@(Get-SynergyTransitionFactValue $Facts 'Browsers') -ccontains $browser[0]) { return "$($browser[0]) is installed" }
            return "Synergy's taskbar pin record names $(Get-SynergyTransitionFactValue $Facts 'Browser')"
        }
        'keyboard' {
            $shortcuts = & $record 'KeyboardShortcuts'
            if ($shortcuts) { return $shortcuts }
            if ([string](Get-SynergyTransitionFactValue $Facts 'LanguageHotkey') -ceq '3') { return "Alt+Shift doesn't switch keyboard languages" }
            return 'Alt+Shift switches keyboard languages'
        }
    }
    return $null
}

function Format-SynergyOptionChange {
    # The line for one choice taken from the PC instead of the request: -Kept at
    # Capture, which keeps the PC's choices, otherwise at completion, which records them.
    param([Parameter(Mandatory = $true)]$Change, [switch]$Kept)

    $quote = { param([string[]]$Names) "'" + ($Names -join "', '") + "'" }
    $taken = @($Change.Options)
    $asked = @($Change.Requested)
    $verb = if ($Kept) { 'Kept' } else { 'Recorded' }
    $line = if ($taken.Count -gt 0 -and $asked.Count -gt 0) {
        "$verb $(& $quote $taken) for $($Change.Label) instead of the requested $(& $quote $asked)"
    }
    elseif ($taken.Count -gt 0) {
        "$verb $(& $quote $taken) for $($Change.Label), which the request left out"
    }
    else {
        "$(if ($Kept) { 'Left out' } else { "Didn't record" }) the requested $(& $quote $asked) for $($Change.Label)"
    }
    if ($Change.Reason) { $line += ": $($Change.Reason)" }
    $line += '.'
    if ($Kept) { $line += ' Run again with -ChooseAgain to change it.' }
    return $line
}

function Get-SynergyObservedOptionChange {
    param(
        [AllowEmptyCollection()][string[]]$Requested = @(),
        [AllowEmptyCollection()][string[]]$Options = @(),
        $Facts,
        [AllowEmptyCollection()][string[]]$SynergyPackages = @(),
        [switch]$Kept
    )

    foreach ($change in @(Compare-SynergyInstallOption -Requested $Requested -Recorded $Options)) {
        $reason = Get-SynergyObservedOptionReason -Group $change.Group -Facts $Facts -SynergyPackages $SynergyPackages -Options $change.Options
        $change | Add-Member -NotePropertyName Reason -NotePropertyValue $reason
        $change | Add-Member -NotePropertyName Message -NotePropertyValue (Format-SynergyOptionChange -Change $change -Kept:$Kept)
        $change
    }
}

function Get-SynergyAttemptedChoiceGroup {
    <#
    .SYNOPSIS
        The install choices (the groups of Get-SynergyTransitionChoiceGroup) an install's
        plan tries to apply, from its mode, its update path and its options. A first
        installation and a Rebase apply every answer and every ticked box. An update
        that chooses again does too, and its Choices step also undoes Synergy's own answer
        to a box left clear, except for an app it can't put back. One that keeps the
        choices took them from the PC at Capture, so it only installs a ticked Toolbox
        or browser, as every install does; none uninstalls them.
    #>
    param(
        [string]$Mode,
        [string]$Choices = 'Keep',
        [AllowEmptyCollection()][string[]]$Options = @()
    )

    $groups = Get-SynergyTransitionChoiceGroup
    $choosingAgain = $Choices -ceq 'ChooseAgain' -and $Mode -cin @('Upgrade', 'Reapply')
    $applies = $choosingAgain -or $Mode -cin @('Fresh', 'Rebase')
    foreach ($name in $groups.Keys) {
        $patterns = @($groups[$name])
        $ticked = @($Options | Where-Object { $option = $_; @($patterns | Where-Object { $option -like $_ }).Count -gt 0 }).Count -gt 0
        if ($name -cin @('toolbox', 'browser')) {
            if ($ticked) { $name }
        }
        elseif ($applies -and ($ticked -or $name -cin @('defender', 'mitigations', 'autoUpdates', 'keyboard') -or
                ($choosingAgain -and $name -cin @('hibernation', 'powerSaving', 'coreIsolation')))) {
            $name
        }
    }
}

function Resolve-SynergyKeptOption {
    <#
    .SYNOPSIS
        The options an update that keeps the choices installs with: the request, with
        each choice the PC shows taken from the PC, so the record can't name a choice
        this PC doesn't have. Capture has no installing user yet and little time, so
        only machine evidence counts: Synergy's packages, the Defender service, the
        toggle records, the VBS settings, Edge, the Toolbox and the browsers. No app
        list and no account's keyboard settings are read, so Snipping Tool, the
        language hotkey and Synergy Optimizer keep the request.
    .OUTPUTS
        Options; Changes, one for each choice taken from the PC, with its Group,
        Label, Requested, Options, Reason and log Message; and Warnings.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Requested)

    try {
        $facts = Get-SynergyTransitionMachineFact -MachineOnly
        $packages = @(Get-SynergyInstalledSynergyPackage)
    }
    catch {
        return [pscustomobject]@{
            Options  = @($Requested)
            Changes  = @()
            Warnings = @("Couldn't read what this PC shows, so the requested choices are kept: $($_.Exception.Message)")
        }
    }
    $options = @(Merge-SynergyObservedOption $Requested $facts $packages)
    return [pscustomobject]@{
        Options  = $options
        Changes  = @(Get-SynergyObservedOptionChange -Requested $Requested -Options $options -Facts $facts -SynergyPackages $packages -Kept)
        Warnings = @()
    }
}

function Get-SynergyRecordedOption {
    <#
    .SYNOPSIS
        The options a completed install records: its request, with each choice the PC
        shows taken from the PC, read once the plan has run, so a choice that wasn't
        applied is never recorded. The installing user's keyboard settings and the
        apps installed for every account count. A Defender package Windows adds or
        takes off at the restart this install asks for already counts. A reader that
        fails leaves the request for the choices it shows, with a warning.
    .OUTPUTS
        Options; Changes (as Resolve-SynergyKeptOption gives them); NotApplied, the
        options that differ of each choice the plan tried to apply
        (Get-SynergyAttemptedChoiceGroup) and the PC doesn't have as requested, so a
        choice recorded otherwise only because nothing in the plan changes it, such
        as VBS already off on a first installation that left the box clear, isn't
        among them, or $null when nothing on the PC could be read; and Warnings.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][object]$State)

    $requested = @($State.options | ForEach-Object { [string]$_ })
    $userSid = [string]$State.userSid
    # An install state written before the update path existed keeps the choices.
    $plan = @{ Options = $requested }
    foreach ($field in @('mode', 'choices')) {
        $property = $State.PSObject.Properties[$field]
        if ($null -ne $property -and $null -ne $property.Value) { $plan[$field] = [string]$property.Value }
    }
    $attempted = @(Get-SynergyAttemptedChoiceGroup @plan)
    $warnings = @()
    try {
        $packages = @(Get-SynergyInstalledSynergyPackage)
        $facts = Get-SynergyTransitionMachineFact -UserSid $userSid
        # Without an installing user, this process's own keyboard settings are
        # nobody's choice.
        if (-not $userSid) {
            $facts.LanguageHotkey = $null
            $facts.KeyboardLayouts = $null
        }
        # Windows always has apps, so an empty list means they couldn't be listed.
        if (@($facts.Appx).Count -eq 0) {
            $warnings += "Couldn't list this PC's apps, so the requested choice is recorded for $($script:SynergyChoiceLabels['snippingTool'])."
        }
    }
    catch {
        $failure = $_.Exception.Message
        try {
            $packages = @(Get-SynergyInstalledSynergyPackage)
            $facts = Get-SynergyTransitionMachineFact -MachineOnly
            $warnings += ("Couldn't read what this PC shows for $($script:SynergyChoiceLabels['keyboard']) and " +
                "$($script:SynergyChoiceLabels['snippingTool']), so the requested choices are recorded: $failure")
        }
        catch {
            # Nothing read says what took effect, so this install's record says
            # nothing of it either.
            return [pscustomobject]@{
                Options    = $requested
                Changes    = @()
                NotApplied = $null
                Warnings   = @("Couldn't read what this PC shows, so the requested choices are recorded: $($_.Exception.Message)")
            }
        }
    }
    $options = @(Merge-SynergyObservedOption $requested $facts $packages -AfterInstall)
    $changes = @(Get-SynergyObservedOptionChange -Requested $requested -Options $options -Facts $facts -SynergyPackages $packages)
    $notApplied = foreach ($change in @($changes | Where-Object { $attempted -ccontains $_.Group })) {
        foreach ($option in @($change.Requested) + @($change.Options)) {
            if (@($change.Requested) -cnotcontains $option -or @($change.Options) -cnotcontains $option) { $option }
        }
    }
    return [pscustomobject]@{
        Options    = $options
        Changes    = $changes
        NotApplied = @($notApplied | Sort-Object -Unique)
        Warnings   = $warnings
    }
}

# Synergy 0.1.x and the Synergy 0.5.0 launchers both wrote choices under
# HKLM\SOFTWARE\SynergyOS\Services, not always as Synergy 0.6 reads them. A launcher
# always wrote its file name as 'path' beside the state; the Toolbox's
# multi-option pages never did, and they merged their choice from a folder no
# Synergy install has, so it never reached the PC, and wrote a value of their own
# when the Toolbox started without one. A few Toolbox records also use a name
# 0.6 spells differently.

function Get-SynergyAppServiceStart {
    param([string]$ServicesRoot, [string]$Name)

    $service = Get-ItemProperty -LiteralPath (Join-Path -Path $ServicesRoot -ChildPath $Name) -Name Start -ErrorAction SilentlyContinue
    if ($null -eq $service) { return $null }
    return [int]$service.Start
}

function Get-SynergyBcdHighestMode {
    # 1 when {globalsettings} has highestmode on, 0 without it, $null when it can't
    # be read. Element names read the same in every language; a yes or no worded in
    # another one leaves the value unread.
    $bcdEdit = [IO.Path]::Combine([Environment]::SystemDirectory, 'bcdedit.exe')
    $output = @(& $bcdEdit /enum '{globalsettings}' 2>$null)
    if ($LASTEXITCODE -ne 0) { return $null }
    foreach ($line in $output) {
        if ([string]$line -match '^\s*highestmode\s+(\S+)\s*$') {
            if ($Matches[1] -match '^(?i:yes|true|on)$') { return 1 }
            if ($Matches[1] -match '^(?i:no|false|off)$') { return 0 }
            return $null
        }
    }
    return 0
}

function Get-SynergyLoadedUserDword {
    # A DWORD every signed-in account's loaded hive that has it agrees on, or $null.
    # Capture has no installing user yet, so no one account's value may decide.
    param([Parameter(Mandatory = $true)][string]$SubKey, [Parameter(Mandatory = $true)][string]$Name)

    $users = [Microsoft.Win32.Registry]::Users
    $values = @(foreach ($sid in @($users.GetSubKeyNames() | Where-Object { $_ -match '^S-1-5-21-(?:\d+-){3}\d+$' })) {
            $key = $users.OpenSubKey("$sid\$SubKey", $false)
            if ($null -eq $key) { continue }
            try {
                if (@($key.GetValueNames()) -contains $Name -and $key.GetValueKind($Name) -eq [Microsoft.Win32.RegistryValueKind]::DWord) {
                    [int]$key.GetValue($Name)
                }
            }
            finally { $key.Dispose() }
        }) | Sort-Object -Unique
    if (@($values).Count -eq 1) { return [int]@($values)[0] }
    return $null
}

function Set-SynergyAppRecordState {
    param([string]$StateRoot, [string]$Name, [int]$State)

    $keyPath = Join-Path -Path $StateRoot -ChildPath $Name
    if (-not (Test-Path -LiteralPath $keyPath)) {
        New-Item -Path $keyPath -Force -ErrorAction Stop | Out-Null
    }
    New-ItemProperty -LiteralPath $keyPath -Name 'state' -Value $State -PropertyType DWord -Force -ErrorAction Stop | Out-Null
}

function Remove-SynergyAppRecord {
    # The state and its launcher path go; the key too, once nothing else is in it.
    param([string]$KeyPath)

    $key = Get-Item -LiteralPath $KeyPath -ErrorAction Stop
    foreach ($name in @('state', 'path')) {
        if (@($key.GetValueNames()) -contains $name) {
            Remove-ItemProperty -LiteralPath $KeyPath -Name $name -Force -ErrorAction Stop
        }
    }
    $key = Get-Item -LiteralPath $KeyPath -ErrorAction Stop
    if (@($key.GetValueNames()).Count -eq 0 -and $key.SubKeyCount -eq 0) {
        Remove-Item -LiteralPath $KeyPath -Force -ErrorAction Stop
    }
}

function Repair-SynergyAppRecord {
    <#
    .SYNOPSIS
        Turns the toggle records a Synergy older than 0.6, and the Synergy
        beside it, left into what Synergy 0.6 means by them, and removes the ones that
        hold no choice this PC has, before anything reads the records. On 0.6
        and later, only an active Synergy power plan can repair its stale record.
    .PARAMETER InstalledVersion
        The Synergy version the update starts from (Get-SynergyInstalledVersion).
    .OUTPUTS
        One line for each record changed, for the install log.
    #>
    [CmdletBinding()]
    param(
        [string]$InstalledVersion,
        [string]$StateRoot = 'HKLM:\SOFTWARE\SynergyOS\Services',
        [string]$ClassesRoot = 'HKLM:\SOFTWARE\Classes',
        [string]$ServicesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Services',
        [string]$PowerSchemesRoot = 'HKLM:\SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes'
    )

    # This also affects early 0.6 candidates: replaying a stale Enable record
    # removes the active Synergy plan. Repair it before options are captured or any
    # toggle is replayed. Never infer a default from a custom or unreadable plan.
    $active = Get-ItemProperty -LiteralPath $PowerSchemesRoot -Name ActivePowerScheme -ErrorAction SilentlyContinue
    if ($null -ne $active -and [string]$active.ActivePowerScheme -ieq '11111111-1111-1111-1111-111111111111') {
        $powerKey = Join-Path $StateRoot 'PowerSaving'
        $power = Get-ItemProperty -LiteralPath $powerKey -Name state -ErrorAction SilentlyContinue
        if ($null -eq $power -or $power.state -ne 0) {
            Set-SynergyAppRecordState -StateRoot $StateRoot -Name PowerSaving -State 0
            "Set the 'PowerSaving' record to 0: the Synergy power plan is active."
        }
    }
    if (-not (Test-SynergyVersionBefore06 $InstalledVersion)) {
        return
    }
    if (-not (Test-Path -LiteralPath $StateRoot)) {
        return
    }
    # Keyed without regard to case, as the registry names them.
    $records = @{}
    foreach ($key in @(Get-ChildItem -LiteralPath $StateRoot -ErrorAction Stop)) {
        $names = @($key.GetValueNames())
        $path = if ($names -contains 'path') { $key.GetValue('path', $null) } else { $null }
        $records[[string]$key.PSChildName] = [pscustomobject]@{
            Name    = [string]$key.PSChildName
            KeyPath = [string]$key.PSPath
            State   = if ($names -contains 'state' -and $key.GetValueKind('state') -eq [Microsoft.Win32.RegistryValueKind]::DWord) { [int]$key.GetValue('state') } else { $null }
            File    = if ($path -is [string]) { ($path -split '[\\/]')[-1] } else { $null }
        }
    }
    $record = { param([string]$Name) if ($records.ContainsKey($Name) -and $null -ne $records[$Name].State) { $records[$Name] } }
    $neverApplied = "only the old Synergy wrote it, and its choices never reached this PC"

    # A launcher's file name says which choice it applied, whatever the Toolbox
    # wrote over its state since. Without one, only the Toolbox wrote the record,
    # in its own numbering: it goes, and the PC stays as it is. Never translate it.
    # The record of a Windows move reads the records by the same table.
    foreach ($rule in @(Get-SynergyAppLauncherRule)) {
        $found = & $record $rule.Name
        if ($null -eq $found) { continue }
        if ($null -eq $found.File) {
            Remove-SynergyAppRecord -KeyPath $found.KeyPath
            "Removed the '$($found.Name)' record (state $($found.State)): $neverApplied."
        }
        elseif ($rule.Launchers.ContainsKey($found.File) -and $rule.Launchers[$found.File] -ne $found.State) {
            Set-SynergyAppRecordState -StateRoot $StateRoot -Name $found.Name -State $rule.Launchers[$found.File]
            "Set the '$($found.Name)' record from $($found.State) to $($rule.Launchers[$found.File]), the choice its launcher '$($found.File)' applied."
        }
    }

    # The Toolbox numbers the terminal menu's choices differently, so a record it
    # wrote alone takes the menu this PC has. One with a launcher's path is
    # corrected later, from the same menu, by the legacy choices step. Both read
    # it as Get-SynergyLegacyToggleObservedState (Synergy.Toggles) does, so keep the
    # two in step.
    $terminals = & $record 'ContextMenuTerminals'
    if ($null -ne $terminals -and $null -eq $terminals.File) {
        $menu = Join-Path -Path $ClassesRoot -ChildPath 'Directory\shell\SynergyTerminals'
        $observed = $null
        try {
            if (-not (Test-Path -LiteralPath $menu)) { $observed = 0 }
            else {
                # Opened, because Test-Path also finds a key it can't read.
                $menuKey = Get-Item -LiteralPath $menu -ErrorAction Stop
                try {
                    $terminal = $menuKey.OpenSubKey('shell\Item1', $false)
                    if ($null -ne $terminal) { $terminal.Dispose(); $observed = 1 }
                    else { $observed = 2 }
                }
                finally { $menuKey.Dispose() }
            }
        }
        catch { $observed = $null }
        if ($null -eq $observed) {
            Remove-SynergyAppRecord -KeyPath $terminals.KeyPath
            "Removed the 'ContextMenuTerminals' record (state $($terminals.State)): only the old Synergy wrote it, in its own numbering, and the terminal menu this PC has couldn't be read."
        }
        elseif ($observed -ne $terminals.State) {
            Set-SynergyAppRecordState -StateRoot $StateRoot -Name $terminals.Name -State $observed
            "Set the 'ContextMenuTerminals' record from $($terminals.State) to $observed, the terminal menu this PC has: the old Synergy numbered it differently."
        }
    }

    # The Toolbox's Enable File Sharing wrote 0, the same as Disable, and neither
    # ever ran; replaying it would turn off the file sharing that was asked for.
    $fileSharing = & $record 'FileSharing'
    if ($null -ne $fileSharing -and $fileSharing.State -eq 0 -and $fileSharing.File -ceq 'Enable File Sharing.cmd') {
        Remove-SynergyAppRecord -KeyPath $fileSharing.KeyPath
        "Removed the 'FileSharing' record (state 0): the old Synergy wrote it for Enable File Sharing, and never changed this PC."
    }

    # Every Synergy 0.5.0 install recorded Printing 0 when it only took the print verbs
    # off the context menu. Only a Print Spooler that is off shows a full Disable.
    $printing = & $record 'Printing'
    if ($null -ne $printing -and $printing.State -eq 0 -and $printing.File -ceq 'Disable Printing.cmd' -and
        (Get-SynergyAppServiceStart -ServicesRoot $ServicesRoot -Name 'Spooler') -ne 4) {
        Remove-SynergyAppRecord -KeyPath $printing.KeyPath
        "Removed the 'Printing' record (state 0): the Print Spooler is on, so it only took printing off the context menu."
    }

    # The Toolbox's search indexing record contradicts its own labels, so only a
    # search service it turned off counts, and its raw value is never copied.
    $searchIndexing = $records['SearchIndexing']
    if ($null -ne $searchIndexing) {
        if ($searchIndexing.State -eq 1 -and (Get-SynergyAppServiceStart -ServicesRoot $ServicesRoot -Name 'WSearch') -eq 4) {
            Set-SynergyAppRecordState -StateRoot $StateRoot -Name 'Indexing' -State 0
            "Set the 'Indexing' record to 0: the old Synergy turned search indexing off."
        }
        Remove-Item -LiteralPath $searchIndexing.KeyPath -Recurse -Force -ErrorAction Stop
        "Removed the old Synergy's 'SearchIndexing' record."
    }

    # Records the Toolbox kept under a name Synergy 0.6 spells otherwise. Both writers
    # applied these, so with both records the PC shows which ran last.
    foreach ($rule in @(
            @{ From = 'AppIconsThumbnail'; To = 'AppIconThumbnail'; Live = { Get-SynergyLoadedUserDword -SubKey 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ShowTypeOverlay' } }
            @{ From = 'HightestMode'; To = 'HighestMode'; Live = { Get-SynergyBcdHighestMode } }
        )) {
        $from = $records[$rule.From]
        if ($null -eq $from) { continue }
        $to = & $record $rule.To
        if ($from.State -in @(0, 1)) {
            $state = $from.State
            if ($null -ne $to -and $to.State -ne $from.State) {
                $state = & $rule.Live
                if ($state -notin @(0, 1)) { $state = $to.State }
            }
            if ($null -eq $to -or $to.State -ne $state) {
                Set-SynergyAppRecordState -StateRoot $StateRoot -Name $rule.To -State $state
                "Set the '$($rule.To)' record to $state from the old Synergy's '$($rule.From)'."
            }
        }
        Remove-Item -LiteralPath $from.KeyPath -Recurse -Force -ErrorAction Stop
        "Removed the old Synergy's '$($rule.From)' record."
    }

    # Registry names ignore case, but Synergy 0.6 matches its definitions' names
    # exactly, so a record named in other letter case would be removed as stale.
    # The key can only take the exact name by being made again.
    $recall = $records['Recall']
    if ($null -ne $recall -and $recall.Name -cne 'Recall') {
        Remove-Item -LiteralPath $recall.KeyPath -Recurse -Force -ErrorAction Stop
        if ($null -ne $recall.State) {
            Set-SynergyAppRecordState -StateRoot $StateRoot -Name 'Recall' -State $recall.State
            "Renamed the old Synergy's '$($recall.Name)' record to 'Recall'."
        }
        else { "Removed the old Synergy's '$($recall.Name)' record." }
    }

    # The Toolbox's CPU Idle menu is its own key, whose commands run powercfg
    # directly. It goes, and a record lets the update add Synergy's menu instead.
    $idleMenu = Join-Path -Path $ClassesRoot -ChildPath 'DesktopBackground\Shell\Idle'
    $idleVerb = Get-ItemProperty -LiteralPath $idleMenu -Name MUIVerb -ErrorAction SilentlyContinue
    $toolboxMenu = $null -ne $idleVerb -and [string]$idleVerb.MUIVerb -ceq 'CPU Idle'
    $idle = $records['CpuIdleContextMenu']
    $synergyIdle = $null -ne $idle -and $idle.Name -ceq 'CpuIdleContextMenu' -and $null -ne $idle.State
    if ($toolboxMenu) {
        Remove-Item -LiteralPath $idleMenu -Recurse -Force -ErrorAction Stop
        "Removed the old Synergy's CPU Idle desktop menu."
    }
    if ($null -ne $idle -and $idle.Name -cne 'CpuIdleContextMenu') {
        Remove-Item -LiteralPath $idle.KeyPath -Recurse -Force -ErrorAction Stop
        "Removed the old Synergy's '$($idle.Name)' record."
    }
    if ($toolboxMenu -and -not $synergyIdle) {
        Set-SynergyAppRecordState -StateRoot $StateRoot -Name 'CpuIdleContextMenu' -State 1
        "Set the 'CpuIdleContextMenu' record to 1, so the update adds Synergy's CPU Idle menu in its place."
    }
}

Export-ModuleMember -Function @(
    'Get-SynergyInstallStatePath'
    'Get-SynergyInstallState'
    'Get-SynergyInstallWorkRoot'
    'Start-SynergyInstallState'
    'Set-SynergyInstallOptions'
    'Set-SynergyInstallUser'
    'Commit-SynergyInstallState'
    'Invoke-SynergyInstallStep'
    'Complete-SynergyInstallState'
    'Get-SynergyPackageManifest'
    'Get-SynergyPackageVersion'
    'Get-SynergyPackageChoice'
    'Get-SynergyPackageSupportedBuild'
    'Get-SynergyInstalledVersion'
    'Resolve-SynergyInstallMode'
    'Resolve-SynergyInstallChoices'
    'Compare-SynergyInstallOption'
    'Resolve-SynergyKeptOption'
    'Get-SynergyRecordedOption'
    'Repair-SynergyAppRecord'
)
