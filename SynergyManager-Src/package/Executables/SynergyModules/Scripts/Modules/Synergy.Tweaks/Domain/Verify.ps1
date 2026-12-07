# Synergy.Tweaks domain: verification of applied tweaks.
#
# Test-SynergyTweak reads a tweak's Registry, Services and ScheduledTasks declarations back
# for one registry scope and reports what no longer holds. Run, RemovePaths, Toggle and
# companion scripts are imperative and are not verified here; Toggle entries are
# covered by the toggle engine's own verification.

function Test-SynergyTweak {
    <#
    .SYNOPSIS
        Returns the drift of one tweak's declarative entries, or nothing when the tweak
        does not apply to the given context.
    .OUTPUTS
        One object per drifted declaration: Tweak, Kind, Target, Reason.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Path,

        [ValidateSet('Machine', 'ProtectedCurrentUser', 'CurrentUser')]
        [string]$RegistryScope = 'Machine',

        [psobject]$Context,

        [System.Collections.IDictionary]$RecordedToggleStates = @{},

        [hashtable]$RegistryOwnership
    )

    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        throw "Tweak file not found: '$Path'."
    }
    $tweak = Import-SynergyDataFile -LiteralPath $Path
    $tweakName = [string]$tweak['Name']
    if (-not $PSBoundParameters.ContainsKey('Context')) {
        $Context = Get-SynergyContext
    }
    if ($null -ne (Get-SynergyTweakSkipReason -Tweak $tweak -Context $Context)) {
        return @()
    }

    $drift = @()
    if ($tweak.ContainsKey('Registry') -and $tweak['Registry']) {
        # Expect what an update applies: a recorded VerifyWithToggle choice replaces the
        # install default, and targets a recorded toggle owns are left to toggle
        # verification, since unlocked preferences have no fixed default. Current-user
        # entries are still read from the account being verified, never another hive.
        $verificationEntries = @(Get-SynergyUpgradeRegistryEntries -Entries @($tweak['Registry']) `
            -Records $RecordedToggleStates -IgnoreInvalidDefinitions -RegistryOwnership $RegistryOwnership)
        foreach ($item in @(Test-SynergyRegistryEntries -Entries @($verificationEntries) -Scope $RegistryScope -IsArm64 ([bool]$Context.IsArm64))) {
            $drift += [pscustomobject]@{ Tweak = $tweakName; Kind = 'Registry'; Target = "$($item.Path)\$($item.Name)"; Reason = $item.Reason }
        }
    }
    if ($RegistryScope -ceq 'Machine') {
        if ($tweak.ContainsKey('Services') -and $tweak['Services']) {
            foreach ($item in @(Test-SynergyServiceEntries -Entries $tweak['Services'])) {
                $drift += [pscustomobject]@{ Tweak = $tweakName; Kind = 'Service'; Target = $item.Service; Reason = "$($item.Reason) (expected $($item.Expected), found $($item.Actual))" }
            }
        }
        if ($tweak.ContainsKey('ScheduledTasks') -and $tweak['ScheduledTasks']) {
            foreach ($item in @(Test-SynergyScheduledTaskEntries -Entries $tweak['ScheduledTasks'])) {
                $drift += [pscustomobject]@{ Tweak = $tweakName; Kind = 'ScheduledTask'; Target = $item.Task; Reason = "$($item.Reason) (expected $($item.Expected), found $($item.Actual))" }
            }
        }
    }
    return $drift
}

function Test-SynergyTweakCategory {
    <#
    .SYNOPSIS
        Returns the drift of every enabled tweak in a manifest category.
    #>
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Name,

        [string]$TweaksRoot,

        [ValidateSet('Machine', 'ProtectedCurrentUser', 'CurrentUser')]
        [string]$RegistryScope = 'Machine',

        [psobject]$Context,

        [System.Collections.IDictionary]$RecordedToggleStates = @{},

        [hashtable]$RegistryOwnership
    )

    if ($null -eq $Context) {
        $Context = Get-SynergyContext
    }
    if (-not $TweaksRoot) {
        $TweaksRoot = Join-Path -Path $Context.SynergyModulesPath -ChildPath 'Scripts\Tweaks'
    }
    $manifest = Get-SynergyTweakManifest -Path (Join-Path -Path $TweaksRoot -ChildPath 'tweaks.manifest.psd1')
    $category = $manifest['Categories'] | Where-Object { [string]$_['Name'] -ceq $Name } | Select-Object -First 1
    if ($null -eq $category) {
        throw "Category '$Name' is not defined in the tweak manifest."
    }

    $drift = @()
    foreach ($tweakName in @($category['Tweaks'])) {
        $tweakFile = Join-Path -Path (Join-Path -Path $TweaksRoot -ChildPath $Name) -ChildPath (([string]$tweakName -replace '/', '\') + '.psd1')
        $drift += @(Test-SynergyTweak -Path $tweakFile -RegistryScope $RegistryScope -Context $Context `
            -RecordedToggleStates $RecordedToggleStates -RegistryOwnership $RegistryOwnership)
    }
    return $drift
}
