# Synergy.Hardware domain: the Synergy power scheme and device power saving.
#
# 'Synergy' duplicates the Windows Balanced scheme under a fixed GUID, applies three
# AC settings and activates it, remembering the previously active scheme in
# the Synergy services state key. 'Default' reactivates that remembered scheme (or
# Balanced when it is gone) and deletes the Synergy scheme. Every powercfg call is
# exit-code checked and the final active scheme is verified.

# The Synergy scheme's GUID is fixed so Synergy can always find, replace and verify its own plan.
# 381b4222-f694-41f0-9685-ff5bb260df2e is the Windows Balanced scheme (SCHEME_BALANCED).
$script:SynergyPowerScheme = '11111111-1111-1111-1111-111111111111'
$script:BalancedPowerScheme = '381b4222-f694-41f0-9685-ff5bb260df2e'
$script:PowerStateSubKey = 'SOFTWARE\SynergyOS\Services\PowerSaving'
$script:PowerStateValue = 'PreviousPowerSchemeGuid'
$script:PowerTransactionMutexName = 'Global\SynergyOS.PowerSaving.Transaction.v1'

function ConvertTo-SynergyPowerSchemeGuid {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$Value
    )

    $guid = [guid]::Empty
    if (-not [guid]::TryParse($Value, [ref]$guid) -or $guid -eq [guid]::Empty) {
        throw "Invalid power-scheme GUID '$Value'."
    }
    return $guid.ToString('D').ToLowerInvariant()
}

function Invoke-SynergyPowerCfg {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateNotNullOrEmpty()]
        [string]$FilePath,

        [Parameter(Mandatory = $true)]
        [string[]]$ArgumentList
    )

    # Redirected stderr becomes an error record, which Stop would throw before the
    # exit code is read; keep it as output so the exit code decides.
    $previousErrorActionPreference = $ErrorActionPreference
    try {
        $ErrorActionPreference = 'Continue'
        $output = @(& $FilePath @ArgumentList 2>&1)
        $exitCode = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $previousErrorActionPreference
    }
    if ($null -eq $exitCode -or [int]$exitCode -ne 0) {
        $detail = (@($output | ForEach-Object { [string]$_ }) -join ' ').Trim()
        throw "powercfg.exe $($ArgumentList -join ' ') failed with exit code '$exitCode'. $detail"
    }
    return [string[]]@($output | ForEach-Object { [string]$_ })
}

function Get-SynergyPowerSchemeGuidFromOutput {
    param(
        [Parameter(Mandatory = $true)]
        [AllowEmptyCollection()]
        [AllowEmptyString()]
        [string[]]$Output,

        [switch]$RequireSingle,

        [switch]$AllowUnset
    )

    $text = $Output -join "`n"
    $guids = @([regex]::Matches(
            $text,
            '(?i)(?<![0-9a-f])[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}(?![0-9a-f])'
        ) | ForEach-Object { $_.Value.ToLowerInvariant() } | Sort-Object -Unique)
    $unset = [string][guid]::Empty
    if (-not $RequireSingle) {
        return [string[]]@($guids -cne $unset)
    }
    if ($guids.Count -ne 1) {
        throw "Expected one power-scheme GUID, found $($guids.Count)."
    }
    if ($AllowUnset -and $guids[0] -ceq $unset) {
        return
    }
    return ConvertTo-SynergyPowerSchemeGuid -Value $guids[0]
}

function Get-SynergyActivePowerScheme {
    param([Parameter(Mandatory = $true)][string]$PowerCfgPath, [switch]$AllowUnset)

    return Get-SynergyPowerSchemeGuidFromOutput `
            -Output (Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                -ArgumentList @('/getactivescheme')) `
            -RequireSingle -AllowUnset:$AllowUnset
}

function Get-SynergyPowerSchemeInventory {
    param([Parameter(Mandatory = $true)][string]$PowerCfgPath)

    return @(Get-SynergyPowerSchemeGuidFromOutput `
            -Output (Invoke-SynergyPowerCfg -FilePath $PowerCfgPath -ArgumentList @('/l')))
}

function Test-SynergyPowerSchemeStored {
    <#
    .SYNOPSIS
        Returns whether Windows stores a power plan with the given GUID, listed or not.
    .DESCRIPTION
        Modern Standby PCs list only Balanced and plans copied from it, but an unlisted
        plan, such as the Ultimate Performance copy older Synergy versions made, still
        holds its GUID: /duplicatescheme then refuses it. Windows keeps each plan as a
        key under User\PowerSchemes.
    #>
    param([Parameter(Mandatory = $true)][string]$SchemeGuid)

    $scheme = ConvertTo-SynergyPowerSchemeGuid -Value $SchemeGuid
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64
    )
    $key = $null
    try {
        $key = $baseKey.OpenSubKey("SYSTEM\CurrentControlSet\Control\Power\User\PowerSchemes\$scheme", $false)
        return $null -ne $key
    }
    finally {
        if ($null -ne $key) { $key.Dispose() }
        $baseKey.Dispose()
    }
}

function Get-SynergyPreviousPowerScheme {
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64
    )
    $key = $null
    try {
        $key = $baseKey.OpenSubKey($script:PowerStateSubKey, $false)
        if ($null -eq $key -or
            -not @($key.GetValueNames()).Contains($script:PowerStateValue)) {
            return $null
        }
        if ($key.GetValueKind($script:PowerStateValue) -ne
            [Microsoft.Win32.RegistryValueKind]::String) {
            throw 'The saved Synergy power scheme has an unexpected registry type.'
        }
        return ConvertTo-SynergyPowerSchemeGuid -Value ([string]$key.GetValue(
                $script:PowerStateValue,
                $null,
                [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames
            ))
    }
    finally {
        if ($null -ne $key) { $key.Dispose() }
        $baseKey.Dispose()
    }
}

function Save-SynergyPreviousPowerScheme {
    param(
        [Parameter(Mandatory = $true)]
        [string]$SchemeGuid
    )

    $existing = Get-SynergyPreviousPowerScheme
    if ($null -ne $existing) {
        return $existing
    }

    $scheme = ConvertTo-SynergyPowerSchemeGuid -Value $SchemeGuid
    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64
    )
    $key = $null
    try {
        $key = $baseKey.CreateSubKey($script:PowerStateSubKey)
        $key.SetValue(
            $script:PowerStateValue,
            $scheme,
            [Microsoft.Win32.RegistryValueKind]::String
        )
    }
    finally {
        if ($null -ne $key) { $key.Dispose() }
        $baseKey.Dispose()
    }

    $saved = Get-SynergyPreviousPowerScheme
    if ($saved -cne $scheme) {
        throw 'The previous power-scheme state was not saved.'
    }
    return $saved
}

function Clear-SynergyPreviousPowerScheme {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExpectedSchemeGuid
    )

    $expected = ConvertTo-SynergyPowerSchemeGuid -Value $ExpectedSchemeGuid
    $current = Get-SynergyPreviousPowerScheme
    if ($null -eq $current) {
        return
    }
    if ($current -cne $expected) {
        throw 'The saved power scheme changed before it could be cleared.'
    }

    $baseKey = [Microsoft.Win32.RegistryKey]::OpenBaseKey(
        [Microsoft.Win32.RegistryHive]::LocalMachine,
        [Microsoft.Win32.RegistryView]::Registry64
    )
    $key = $null
    try {
        $key = $baseKey.OpenSubKey($script:PowerStateSubKey, $true)
        if ($null -ne $key) {
            $key.DeleteValue($script:PowerStateValue, $false)
        }
    }
    finally {
        if ($null -ne $key) { $key.Dispose() }
        $baseKey.Dispose()
    }
}

function Restore-SynergyBalancedPowerScheme {
    Initialize-SynergyNativeType
    [Synergy.Native.PowerSchemes]::RestoreDefault([guid]$script:BalancedPowerScheme)
}

function Restore-SynergyMissingBalancedPowerScheme {
    <#
    .SYNOPSIS
        Restores the Windows Balanced plan that Windows doesn't store, checks that
        powercfg lists it, and returns the power-scheme inventory.
    #>
    param([Parameter(Mandatory = $true)][string]$PowerCfgPath)

    try {
        Restore-SynergyBalancedPowerScheme
    }
    catch {
        throw "The Windows Balanced power scheme is missing and could not be restored: $($_.Exception.Message)"
    }
    $installed = @(Get-SynergyPowerSchemeInventory -PowerCfgPath $PowerCfgPath)
    if ($installed -cnotcontains $script:BalancedPowerScheme) {
        throw 'Windows did not list the Balanced power scheme after restoring it.'
    }
    Write-SynergyLog -Message 'Restored the missing Windows Balanced power scheme.'
    return $installed
}

function Invoke-SynergyPowerTransaction {
    <#
    .SYNOPSIS
        Runs a power-plan change while holding the Synergy power mutex, so concurrent Synergy
        power operations are serialised.
    #>
    param([Parameter(Mandatory = $true)][scriptblock]$Operation)

    $mutex = New-Object Threading.Mutex($false, $script:PowerTransactionMutexName)
    $ownsMutex = $false
    try {
        try {
            $ownsMutex = $mutex.WaitOne([TimeSpan]::FromSeconds(30))
        }
        catch [Threading.AbandonedMutexException] {
            $ownsMutex = $true
        }
        if (-not $ownsMutex) {
            throw 'Timed out waiting for another Synergy power operation to finish.'
        }
        & $Operation
    }
    finally {
        if ($ownsMutex) {
            [void]$mutex.ReleaseMutex()
        }
        $mutex.Dispose()
    }
}

function Get-SynergyPowerCfgPath {
    $powerCfgPath = [IO.Path]::Combine([Environment]::SystemDirectory, 'powercfg.exe')
    if (-not [IO.File]::Exists($powerCfgPath)) {
        throw "Windows powercfg.exe was not found at '$powerCfgPath'."
    }
    return $powerCfgPath
}

function Enable-SynergyBalancedPowerScheme {
    <#
    .SYNOPSIS
        Makes the Windows Balanced power plan the active plan, restoring it first when
        Windows doesn't have it, and checks that it's active.
    .DESCRIPTION
        Tools outside Synergy can delete the Balanced plan, and powercfg then refuses to
        activate it with "Invalid Parameters". A plan Windows still stores but doesn't
        list is activated as it is. This leaves device power saving alone, unlike the
        PowerSaving toggle. Requires Administrator rights; concurrent Synergy power
        operations are serialised.
    #>
    [CmdletBinding()]
    param()

    Assert-SynergyPrivilege -Administrator
    $powerCfgPath = Get-SynergyPowerCfgPath
    Invoke-SynergyPowerTransaction -Operation {
        $installed = @(Get-SynergyPowerSchemeInventory -PowerCfgPath $powerCfgPath)
        if ($installed -cnotcontains $script:BalancedPowerScheme -and
            -not (Test-SynergyPowerSchemeStored -SchemeGuid $script:BalancedPowerScheme)) {
            [void](Restore-SynergyMissingBalancedPowerScheme -PowerCfgPath $powerCfgPath)
        }
        [void](Invoke-SynergyPowerCfg -FilePath $powerCfgPath `
                -ArgumentList @('/setactive', $script:BalancedPowerScheme))
        $active = Get-SynergyActivePowerScheme -PowerCfgPath $powerCfgPath
        if ($active -cne $script:BalancedPowerScheme) {
            throw "The Balanced power scheme did not become the active scheme (found '$active')."
        }
    }
    Write-SynergyLog -Message 'Activated the Windows Balanced power scheme.'
}

function Invoke-SynergyPowerSavingState {
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Synergy', 'Default')]
        [string]$RequestedMode,

        [Parameter(Mandatory = $true)]
        [string]$PowerCfgPath
    )

    $installed = @(Get-SynergyPowerSchemeInventory -PowerCfgPath $PowerCfgPath)
    $saved = $null
    $target = $null
    if ($RequestedMode -ceq 'Default') {
        $saved = Get-SynergyPreviousPowerScheme
        if ($null -ne $saved -and $saved -cne $script:SynergyPowerScheme -and $installed -ccontains $saved) {
            $target = $saved
        }
    }
    if ($null -eq $target -and $installed -cnotcontains $script:BalancedPowerScheme) {
        if (Test-SynergyPowerSchemeStored -SchemeGuid $script:BalancedPowerScheme) {
            throw 'Windows has a stored Balanced power scheme, but powercfg did not list it.'
        }
        $installed = @(Restore-SynergyMissingBalancedPowerScheme -PowerCfgPath $PowerCfgPath)
    }
    $synergyListed = $installed -ccontains $script:SynergyPowerScheme
    $synergyPresent = $synergyListed -or
        (Test-SynergyPowerSchemeStored -SchemeGuid $script:SynergyPowerScheme)

    $savedToClear = $null
    if ($RequestedMode -ceq 'Synergy') {
        $active = Get-SynergyActivePowerScheme -PowerCfgPath $PowerCfgPath -AllowUnset
        if ($null -eq $active) {
            [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                    -ArgumentList @('/setactive', $script:BalancedPowerScheme))
            $active = Get-SynergyActivePowerScheme -PowerCfgPath $PowerCfgPath
            if ($active -cne $script:BalancedPowerScheme) {
                throw "Windows reported no active power scheme, and Balanced did not become active (found '$active')."
            }
            Write-SynergyLog -Message 'Windows reported no active power scheme. Activated Balanced before creating the Synergy plan.'
        }
        if ($installed -cnotcontains $active) {
            throw "The active power scheme '$active' is not installed."
        }
        $previous = if ($active -ceq $script:SynergyPowerScheme) {
            $script:BalancedPowerScheme
        }
        else {
            $active
        }
        [void](Save-SynergyPreviousPowerScheme -SchemeGuid $previous)

        # powercfg /list says whether the fixed Synergy GUID is already there.
        # A listed plan is reused and renamed, never duplicated. A plan Windows
        # still stores but no longer lists is deleted once, then recreated.
        if ($synergyPresent -and -not $synergyListed) {
            if ($active -ceq $script:SynergyPowerScheme) {
                [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                        -ArgumentList @('/setactive', $script:BalancedPowerScheme))
            }
            [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                    -ArgumentList @('/delete', $script:SynergyPowerScheme))
            $synergyPresent = $false
        }
        if (-not $synergyListed) {
            [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                    -ArgumentList @('/duplicatescheme', $script:BalancedPowerScheme, $script:SynergyPowerScheme))
        }
        [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                -ArgumentList @(
                    '/changename',
                    $script:SynergyPowerScheme,
                    'Synergy Maximum Performance',
                    'Synergy Maximum Performance AC power policy with documented Windows settings.'
                ))

        # Subgroup GUID, setting GUID, AC value; docs/power-saving-policy.md lists each one:
        # Hard disk > NVMe NOPPME off; Processor power management > Allow Throttle States
        # off; Display > Turn off display after never.
        # The processor performance time check interval keeps Balanced's value: Windows
        # counts its performance, core-parking and hybrid-core decisions in these
        # intervals, so a longer one makes the CPU slower to respond to load.
        foreach ($setting in @(
                @('0012ee47-9041-4b5d-9b77-535fba8b1442', 'fc7372b6-ab2d-43ee-8797-15e9841f2cca', '0'),
                @('54533251-82be-4824-96c1-47b60b740d00', '3b04d4fd-1cc7-4f23-ab1c-d1337819c4bb', '0'),
                @('7516b95f-f776-4464-8c53-06167f40cc99', '3c0bc021-c8a8-4e07-a973-6b14cbcb2b7e', '0')
            )) {
            [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                    -ArgumentList @(
                        '/setacvalueindex',
                        $script:SynergyPowerScheme,
                        $setting[0],
                        $setting[1],
                        $setting[2]
                    ))
        }
        [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                -ArgumentList @('/setactive', $script:SynergyPowerScheme))
        $expectedActive = $script:SynergyPowerScheme
    }
    else {
        if ($null -eq $target) { $target = $script:BalancedPowerScheme }

        [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                -ArgumentList @('/setactive', $target))
        if ($synergyPresent) {
            [void](Invoke-SynergyPowerCfg -FilePath $PowerCfgPath `
                    -ArgumentList @('/delete', $script:SynergyPowerScheme))
        }
        if ($null -ne $saved) {
            $savedToClear = $saved
        }
        $expectedActive = $target
    }

    $activeAfter = Get-SynergyActivePowerScheme -PowerCfgPath $PowerCfgPath
    if ($activeAfter -cne $expectedActive) {
        throw "The active power scheme is '$activeAfter'; expected '$expectedActive'."
    }
    if ($null -ne $savedToClear) {
        Clear-SynergyPreviousPowerScheme -ExpectedSchemeGuid $savedToClear
    }
}

function Set-SynergyPowerSavingState {
    <#
    .SYNOPSIS
        Applies the Synergy AC power policy (Mode Synergy) or restores the previously
        active power plan and removes the Synergy plan (Mode Default). Requires
        Administrator rights; concurrent Synergy power operations are serialised.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('Synergy', 'Default')]
        [string]$Mode,

        [switch]$Silent
    )

    Assert-SynergyPrivilege -Administrator

    $powerCfgPath = Get-SynergyPowerCfgPath
    Invoke-SynergyPowerTransaction -Operation {
        if (-not $Silent) {
            Write-SynergyStep -Text $(if ($Mode -ceq 'Synergy') {
                    'Applying the Synergy AC power policy...'
                }
                else {
                    'Restoring the previous power plan...'
                })
        }
        Invoke-SynergyPowerSavingState -RequestedMode $Mode -PowerCfgPath $powerCfgPath
    }

    Write-SynergyLog -Message "Power-saving mode '$Mode' applied."
}

# Device Manager's "Allow the computer to turn off this device to save power" check box is
# the MSPower_DeviceEnable WMI class, which each driver that offers the setting implements.
function Get-SynergyDevicePowerManagement {
    return @(CimCmdlets\Get-CimInstance -Namespace 'root/wmi' -ClassName 'MSPower_DeviceEnable' -ErrorAction Stop)
}

function Set-SynergyDevicePowerManagementInstance {
    param(
        [Parameter(Mandatory = $true)]
        [object]$Instance,

        [Parameter(Mandatory = $true)]
        [bool]$Enable
    )

    CimCmdlets\Set-CimInstance -InputObject $Instance -Property @{ Enable = $Enable } -ErrorAction Stop | Out-Null
}

function Set-SynergyDevicePowerSaving {
    <#
    .SYNOPSIS
        Ticks (On) or clears (Off) "Allow the computer to turn off this device to save
        power" for every device whose driver offers it, and returns the instance names
        of the devices that refused. A device that refuses is logged and the rest still
        change; failing to read the devices at all is an error. Requires Administrator
        rights.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidateSet('On', 'Off')]
        [string]$State
    )

    Assert-SynergyPrivilege -Administrator

    $enable = $State -ceq 'On'
    $instances = @(Get-SynergyDevicePowerManagement)
    $changed = 0
    $refused = New-Object 'System.Collections.Generic.List[string]'
    foreach ($instance in $instances) {
        if ([bool]$instance.Enable -eq $enable) {
            continue
        }
        $name = [string]$instance.InstanceName
        try {
            Set-SynergyDevicePowerManagementInstance -Instance $instance -Enable $enable
            $changed++
        }
        catch {
            $refused.Add($name)
            Write-SynergyLog -Level Warning -ErrorRecord $_ -Message (
                "Device power saving couldn't be turned $($State.ToLowerInvariant()) for '$name': $($_.Exception.Message)")
        }
    }

    Write-SynergyLog -Message ("Device power saving {0}: changed {1} of {2} device(s), {3} refused." -f
        $State.ToLowerInvariant(), $changed, $instances.Count, $refused.Count)
    return [string[]]$refused.ToArray()
}
