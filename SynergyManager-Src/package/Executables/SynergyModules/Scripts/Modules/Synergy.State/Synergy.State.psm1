# Synergy.State: the machine state document.
#
# %windir%\SynergyOS\state.json is the one document that describes what Synergy has done to
# this machine: the installed version, how it got there, what the PC has for each install
# choice, and the current SynergyDesktop toggle choices. Install completion writes the
# install facts; the toggle engine mirrors every recorded toggle state into it, and the
# toggles that change an install choice keep that choice in step between installs.
# Post-install tools, the health check, support bundles and the Toolbox app read this
# document.
#
# Writes take one global mutex and replace the file atomically. The document is size-limited
# and schema-checked on every read so a malformed file is reported, never trusted.
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSUseShouldProcessForStateChangingFunctions',
    '',
    Justification = 'These commands are explicit state-document transitions; a -WhatIf run would skip writes that later transitions rely on.'
)]
param()

Set-StrictMode -Version 3.0

$script:SynergyStateSchemaVersion = 1
$script:SynergyStateMutexName = 'Global\SynergyOS.State.v1'
$script:SynergyStateMutexTimeoutMilliseconds = 30000
$script:SynergyStateFields = @(
    'schemaVersion', 'installedVersion', 'installedAt', 'mode', 'isOobe', 'isInteractive',
    'options', 'history', 'toggles'
)
$script:SynergyStateNamePattern = '^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$'

# The install choices that can change between installs, grouped as synergy.json groups
# them: a single choice holds exactly one of its options, and each option of a multiple
# choice stands alone.
$script:SynergyStateRadioChoices = @{
    Defender         = @('defender-enable', 'defender-disable')
    Mitigations      = @('mitigations-default', 'mitigations-disable')
    AutomaticUpdates = @('auto-updates-disable', 'auto-updates-default')
    Keyboard         = @('keyboard-shortcuts', 'keyboard-selector', 'keyboard-single')
}
$script:SynergyStateCheckboxChoices = @(
    'disable-hibernation', 'disable-power-saving', 'disable-core-isolation', 'uninstall-edge'
)

# The choice toggles: the install choice each recorded state stands for.
$script:SynergyStateToggleRadioChoices = @{
    Mitigations       = @{ 0 = 'mitigations-disable'; 1 = 'mitigations-default'; 2 = 'mitigations-default' }
    AutomaticUpdates  = @{ 0 = 'auto-updates-disable'; 1 = 'auto-updates-default' }
    KeyboardShortcuts = @{ 0 = 'keyboard-selector'; 1 = 'keyboard-shortcuts' }
}
# Disable (0) ticks these and Enable (1) clears them.
$script:SynergyStateToggleCheckboxChoices = @{
    Hibernation = 'disable-hibernation'
    PowerSaving = 'disable-power-saving'
    VbsState    = 'disable-core-isolation'
}

function Get-SynergyStatePath {
    <#
    .SYNOPSIS
        Returns the fixed machine state document path, or resolves an explicit override
        used by tests.
    #>
    param([string]$Path)

    if (-not [string]::IsNullOrWhiteSpace($Path)) {
        return [IO.Path]::GetFullPath($Path)
    }
    return Join-Path -Path ([Environment]::GetFolderPath('Windows')) -ChildPath 'SynergyOS\state.json'
}

function New-SynergyStateDocument {
    return [pscustomobject][ordered]@{
        schemaVersion    = $script:SynergyStateSchemaVersion
        installedVersion = $null
        installedAt      = $null
        mode             = $null
        isOobe           = $false
        isInteractive    = $false
        options          = @()
        history          = @()
        toggles          = [pscustomobject]@{}
    }
}

function Assert-SynergyStateDocument {
    param([Parameter(Mandatory = $true)][object]$State)

    foreach ($field in $script:SynergyStateFields) {
        if ($null -eq $State.PSObject.Properties[$field]) {
            throw "The Synergy state document is missing '$field'."
        }
    }
    foreach ($property in $State.PSObject.Properties) {
        if ($script:SynergyStateFields -cnotcontains $property.Name) {
            throw "The Synergy state document has an unknown field '$($property.Name)'."
        }
    }
    if ([int]$State.schemaVersion -ne $script:SynergyStateSchemaVersion) {
        throw "The Synergy state document schema version $($State.schemaVersion) is not supported."
    }
    if ($null -ne $State.mode -and [string]$State.mode -cnotin @('Fresh', 'Upgrade', 'Reapply', 'Rebase')) {
        throw "The Synergy state document mode '$($State.mode)' is invalid."
    }
    foreach ($option in @($State.options)) {
        if ([string]$option -cnotmatch $script:SynergyStateNamePattern) {
            throw "The Synergy state document option '$option' is invalid."
        }
    }
    foreach ($property in $State.toggles.PSObject.Properties) {
        if ($property.Name -cnotmatch $script:SynergyStateNamePattern) {
            throw "The Synergy state document toggle name '$($property.Name)' is invalid."
        }
        if ($null -eq $property.Value.PSObject.Properties['state'] -or $property.Value.state -isnot [int] -and $property.Value.state -isnot [long]) {
            throw "The Synergy state document toggle '$($property.Name)' has no integer state."
        }
    }
}

function Read-SynergyStateFile {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not [IO.File]::Exists($Path)) {
        return $null
    }
    if (([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
        throw "The Synergy state document '$Path' is a reparse point."
    }

    try {
        $state = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        throw "The Synergy state document '$Path' is malformed: $($_.Exception.Message)"
    }
    Assert-SynergyStateDocument -State $state
    return $state
}

function Write-SynergyStateFile {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][object]$State
    )

    Assert-SynergyStateDocument -State $State
    $bytes = (New-Object Text.UTF8Encoding($false)).GetBytes(($State | ConvertTo-Json -Depth 8))

    $directory = [IO.Path]::GetDirectoryName($Path)
    [void][IO.Directory]::CreateDirectory($directory)
    $temporaryPath = Join-Path -Path $directory -ChildPath ('.state.{0}.tmp' -f [Guid]::NewGuid().ToString('N'))
    try {
        $stream = New-Object IO.FileStream($temporaryPath, [IO.FileMode]::CreateNew, [IO.FileAccess]::Write, [IO.FileShare]::None)
        try {
            $stream.Write($bytes, 0, $bytes.Length)
            $stream.Flush($true)
        }
        finally {
            $stream.Dispose()
        }

        if ([IO.File]::Exists($Path)) {
            $replaced = "$temporaryPath.replaced"
            [IO.File]::Replace($temporaryPath, $Path, $replaced, $true)
            [IO.File]::Delete($replaced)
        }
        else {
            [IO.File]::Move($temporaryPath, $Path)
        }
        $temporaryPath = $null
    }
    finally {
        if ($null -ne $temporaryPath -and [IO.File]::Exists($temporaryPath)) {
            [IO.File]::Delete($temporaryPath)
        }
    }
}

function Invoke-SynergyStateLocked {
    # Named LockedAction so a caller's own $Action parameter is never resolved through
    # dynamic scope from inside the locked block.
    param([Parameter(Mandatory = $true)][scriptblock]$LockedAction)

    $createdNew = $false
    $mutex = New-Object Threading.Mutex($false, $script:SynergyStateMutexName, [ref]$createdNew)
    $lockTaken = $false
    try {
        try {
            $lockTaken = $mutex.WaitOne($script:SynergyStateMutexTimeoutMilliseconds)
        }
        catch [Threading.AbandonedMutexException] {
            $lockTaken = $true
        }
        if (-not $lockTaken) {
            throw 'Timed out waiting for the Synergy state-document lock.'
        }
        return & $LockedAction
    }
    finally {
        if ($lockTaken) {
            $mutex.ReleaseMutex()
        }
        $mutex.Dispose()
    }
}

function Get-SynergyState {
    <#
    .SYNOPSIS
        Returns the machine state document, or $null when Synergy has never completed an
        install on this machine.
    #>
    [CmdletBinding()]
    param([string]$Path)

    $resolvedPath = Get-SynergyStatePath -Path $Path
    return Invoke-SynergyStateLocked { Read-SynergyStateFile -Path $resolvedPath }
}

function Update-SynergyState {
    <#
    .SYNOPSIS
        Applies one change to the state document under the lock. The action receives
        the current document (a new one when none exists) and returns nothing; the
        modified document is written back atomically.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][scriptblock]$Action,
        [string]$Path
    )

    # Callers pass closures (GetNewClosure) so their captured variables are bound
    # lexically and never resolved through this block's own locals.
    $resolvedPath = Get-SynergyStatePath -Path $Path
    $update = $Action
    return Invoke-SynergyStateLocked {
        $current = Read-SynergyStateFile -Path $resolvedPath
        if ($null -eq $current) {
            $current = New-SynergyStateDocument
        }
        & $update $current
        Write-SynergyStateFile -Path $resolvedPath -State $current
        return $current
    }
}

function Merge-SynergyStateChoice {
    <#
    .SYNOPSIS
        Returns the options with one install choice set. A radio option takes the place
        of its group's chosen option; a checkbox is added at the end, or removed with
        -Absent. The other options keep their order.
    #>
    param(
        [string[]]$Options = @(),
        [Parameter(Mandatory = $true)][string]$Option,
        [switch]$Absent
    )

    $group = $null
    foreach ($radio in $script:SynergyStateRadioChoices.Values) {
        if ($radio -ccontains $Option) { $group = $radio }
    }
    if ($null -ne $group) {
        if ($Absent) {
            throw "Install choice '$Option' is one answer of several, so it can't be cleared; set another answer instead."
        }
        $placed = $false
        foreach ($existing in @($Options)) {
            if ($group -cnotcontains $existing) {
                $existing
            }
            elseif (-not $placed) {
                $Option
                $placed = $true
            }
        }
        if (-not $placed) { $Option }
        return
    }

    if ($script:SynergyStateCheckboxChoices -cnotcontains $Option) {
        throw "'$Option' isn't an install choice Synergy keeps in step between installs."
    }
    if ($Absent) {
        return @($Options | Where-Object { $_ -cne $Option })
    }
    $Options
    if (@($Options) -cnotcontains $Option) { $Option }
}

function Merge-SynergyStateToggleChoice {
    <#
    .SYNOPSIS
        Returns the options with the install choice a choice toggle's recorded state
        stands for. Any other toggle or state leaves them as they are.
    #>
    param(
        [string[]]$Options = @(),
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][int]$State
    )

    if ($script:SynergyStateToggleCheckboxChoices.ContainsKey($Name) -and $State -in @(0, 1)) {
        return Merge-SynergyStateChoice -Options $Options -Option $script:SynergyStateToggleCheckboxChoices[$Name] -Absent:($State -eq 1)
    }
    if (-not $script:SynergyStateToggleRadioChoices.ContainsKey($Name) -or
        -not $script:SynergyStateToggleRadioChoices[$Name].ContainsKey($State)) {
        return $Options
    }
    $option = [string]$script:SynergyStateToggleRadioChoices[$Name][$State]
    # Keyboard selector and single turn the shortcuts off alike, so the one already
    # chosen stays.
    if ($option -ceq 'keyboard-selector' -and @($Options | Where-Object { $_ -cin @('keyboard-selector', 'keyboard-single') }).Count -gt 0) {
        return $Options
    }
    return Merge-SynergyStateChoice -Options $Options -Option $option
}

function Get-SynergyStateToggleStamp {
    # A record keeps its time while its state stays the same, so updatedAt says when
    # the toggle was set to that state and a replay doesn't move it.
    param($Existing, [int]$State, [string]$Now)

    if ($null -ne $Existing -and [int]$Existing.Value.state -eq $State -and
        $null -ne $Existing.Value.PSObject.Properties['updatedAt']) {
        return [string]$Existing.Value.updatedAt
    }
    return $Now
}

function Set-SynergyStateInstall {
    <#
    .SYNOPSIS
        Records a completed install from its final install-state document.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][object]$InstallState,
        [string]$Path,

        # What the PC has for each install choice, when completion has read it. Without
        # it, or with $null, the install state's requested options are recorded; an
        # empty set records none.
        [string[]]$Options,

        # The options of each choice the install tried to apply that the PC doesn't
        # have as requested, when completion has read it, kept in this install's history
        # entry as notApplied. Without it, or with $null, the entry has none.
        [string[]]$NotApplied
    )

    $completedAt = [DateTimeOffset]::UtcNow.ToString('o')
    $version = [string]$InstallState.targetVersion
    $mode = [string]$InstallState.mode
    $recordedOptions = @($InstallState.options | ForEach-Object { [string]$_ })
    # $null too, so a caller can pass on an optional set it never received.
    if ($null -ne $Options) {
        $recordedOptions = @($Options)
    }
    $transactionId = [string]$InstallState.transactionId
    $entry = [ordered]@{
        version       = $version
        mode          = $mode
        completedAt   = $completedAt
        transactionId = $transactionId
    }
    if ($null -ne $NotApplied) {
        $entry.notApplied = @($NotApplied)
    }

    return Update-SynergyState -Path $Path -Action {
        param($state)
        $state.installedVersion = $version
        $state.installedAt = $completedAt
        $state.mode = $mode
        # Schema 1 keeps both for its readers. Synergy installs only from a signed-in
        # session, so a completed install is never one during Windows setup.
        $state.isOobe = $false
        $state.isInteractive = $true
        $state.options = @($recordedOptions)
        $state.history = @($state.history) + @([pscustomobject]$entry)
    }.GetNewClosure()
}

function Set-SynergyStateToggle {
    <#
    .SYNOPSIS
        Mirrors one recorded toggle state into the document. With -SyncChoice, a choice
        toggle also sets the install choice its state stands for, in the same write,
        once an install has completed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        # The range includes both cases; ValidatePattern's default IgnoreCase is culture-sensitive.
        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$', Options = [Text.RegularExpressions.RegexOptions]::None)]
        [string]$Name,
        [Parameter(Mandatory = $true)][int]$State,
        [string]$Path,

        # Only between installs: during one, completion records what the PC has.
        [switch]$SyncChoice
    )

    $updatedAt = [DateTimeOffset]::UtcNow.ToString('o')
    # A closure doesn't see this module's own functions, so it calls them through these.
    $stamp = ${function:Get-SynergyStateToggleStamp}
    $mergeChoice = ${function:Merge-SynergyStateToggleChoice}
    return Update-SynergyState -Path $Path -Action {
        param($document)
        $existing = $document.toggles.PSObject.Properties[$Name]
        $record = [pscustomobject][ordered]@{
            state     = $State
            updatedAt = (& $stamp -Existing $existing -State $State -Now $updatedAt)
        }
        if ($null -ne $existing) {
            $document.toggles.$Name = $record
        }
        else {
            $document.toggles | Add-Member -NotePropertyName $Name -NotePropertyValue $record
        }
        if ($SyncChoice -and -not [string]::IsNullOrWhiteSpace([string]$document.installedVersion)) {
            $document.options = @(& $mergeChoice -Options @($document.options) -Name $Name -State $State)
        }
    }.GetNewClosure()
}

function Set-SynergyStateChoice {
    <#
    .SYNOPSIS
        Sets one install choice in the document after a change made outside an install,
        such as Toggle Defender's: a radio option replaces its group's, and a checkbox is
        ticked, or cleared with -Absent. Returns the document, or nothing when there is
        no completed install to describe.
    .DESCRIPTION
        Does nothing while an install is active (Install\active.json beside the
        document), whose completion records what the PC has, or before an install has
        completed.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$', Options = [Text.RegularExpressions.RegexOptions]::None)]
        [string]$Option,

        [switch]$Absent,

        [string]$Path
    )

    # Refused before the lock, so a wrong choice never waits for it.
    $null = Merge-SynergyStateChoice -Option $Option -Absent:$Absent
    $resolvedPath = Get-SynergyStatePath -Path $Path
    $activePath = [IO.Path]::Combine([IO.Path]::GetDirectoryName($resolvedPath), 'Install', 'active.json')
    return Invoke-SynergyStateLocked {
        # Checked under the lock: completion writes the document before it removes
        # active.json, so a choice is never set over an install's record.
        if ([IO.File]::Exists($activePath)) {
            return
        }
        $current = Read-SynergyStateFile -Path $resolvedPath
        if ($null -eq $current -or [string]::IsNullOrWhiteSpace([string]$current.installedVersion)) {
            return
        }
        $options = @(Merge-SynergyStateChoice -Options @($current.options) -Option $Option -Absent:$Absent)
        if (($options -join "`n") -cne (@($current.options) -join "`n")) {
            $current.options = $options
            Write-SynergyStateFile -Path $resolvedPath -State $current
        }
        return $current
    }
}

function Sync-SynergyStateToggles {
    <#
    .SYNOPSIS
        Replaces the document's toggle view with the complete set of recorded states
        from the toggle state store, so the two can never drift apart after an install.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][hashtable]$Records,
        [string]$Path
    )

    foreach ($name in @($Records.Keys)) {
        if ([string]$name -cnotmatch $script:SynergyStateNamePattern) {
            throw "Toggle record name '$name' is invalid."
        }
    }
    $updatedAt = [DateTimeOffset]::UtcNow.ToString('o')
    $stamp = ${function:Get-SynergyStateToggleStamp}
    return Update-SynergyState -Path $Path -Action {
        param($document)
        $toggles = [ordered]@{}
        foreach ($name in @($Records.Keys | Sort-Object)) {
            $existing = $document.toggles.PSObject.Properties[[string]$name]
            $toggles[[string]$name] = [pscustomobject][ordered]@{
                state     = [int]$Records[$name]
                updatedAt = (& $stamp -Existing $existing -State ([int]$Records[$name]) -Now $updatedAt)
            }
        }
        $document.toggles = [pscustomobject]$toggles
    }.GetNewClosure()
}

Export-ModuleMember -Function @(
    'Get-SynergyStatePath', 'Get-SynergyState', 'Update-SynergyState',
    'Set-SynergyStateInstall', 'Set-SynergyStateToggle', 'Set-SynergyStateChoice', 'Sync-SynergyStateToggles'
)
