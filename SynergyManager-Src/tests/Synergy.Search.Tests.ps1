[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidGlobalVars',
    '',
    Justification = 'Module-scoped mock bodies cannot see test-file variables, so shared fixture state is staged as global variables.'
)]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    # A bare Windows PowerShell 5.1 host has not loaded the service controller types.
    Add-Type -AssemblyName System.ServiceProcess
    Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Search\Synergy.Search.psd1') -Force

    $script:testRoot = 'HKCU:\Software\SynergyRewriteTest'
    $script:entryPath = Join-Path $script:SynergyTestScriptsRoot 'Entry\Set-IndexConfiguration.ps1'
    $script:launcherPath = Join-Path $script:SynergyTestScriptsRoot 'Entry\Set-IndexConfiguration.cmd'
}

AfterAll {
    Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Variable -Name SynergySearchTestCalls, SynergySearchTestService, SynergySearchTestUsersRoot `
        -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Index path behavior' {
    BeforeAll {
        # Point the module's fixed HKLM roots at the scratch hive for the duration
        # of this block so policy lists run against a real registry.
        $script:savedRoots = InModuleScope Synergy.Search {
            [pscustomobject]@{
                Paths    = $script:SynergyIndexPathRoots
                Policies = $script:SynergyIndexPolicyRoots
            }
        }
        InModuleScope Synergy.Search {
            $script:SynergyIndexPathRoots = @{
                Include = 'HKCU:\Software\SynergyRewriteTest\Search\Paths'
                Exclude = 'HKCU:\Software\SynergyRewriteTest\Search\Exclusions'
            }
            # The other policy lists the module clears move under the scratch key too,
            # so CleanPolicies walks the real list without touching HKLM.
            $machinePrefix = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\'
            $script:SynergyIndexPolicyRoots = @(
                $script:SynergyIndexPathRoots.Include
                $script:SynergyIndexPathRoots.Exclude
                foreach ($policyRoot in @($saved.Policies | Where-Object { @($saved.Paths.Values) -notcontains $_ })) {
                    if (-not $policyRoot.StartsWith($machinePrefix, [StringComparison]::OrdinalIgnoreCase)) {
                        throw "Policy root '$policyRoot' cannot be moved into the scratch hive."
                    }
                    'Registry::HKEY_CURRENT_USER\Software\SynergyRewriteTest\' + $policyRoot.Substring($machinePrefix.Length)
                }
            )
        } -Parameters @{ saved = $script:savedRoots }
    }

    AfterAll {
        InModuleScope Synergy.Search {
            $script:SynergyIndexPathRoots = $saved.Paths
            $script:SynergyIndexPolicyRoots = $saved.Policies
        } -Parameters @{ saved = $script:savedRoots }
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Search
        Mock Test-SynergyAdmin -ModuleName Synergy.Search { $true }
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'preserves literal path data and accepts drive and UNC absolute paths' {
        $drivePath = Join-Path $TestDrive 'Index %SYNERGY_PERCENT% & !SYNERGY_BANG! Folder'
        InModuleScope Synergy.Search { ConvertTo-SynergyIndexPath -Candidate $candidate } -Parameters @{ candidate = $drivePath } |
            Should -BeExactly ([IO.Path]::GetFullPath($drivePath))

        $uncPath = '\\server\share\Index %SYNERGY_PERCENT% & !SYNERGY_BANG! Folder'
        InModuleScope Synergy.Search { ConvertTo-SynergyIndexPath -Candidate $candidate } -Parameters @{ candidate = $uncPath } |
            Should -BeExactly ([IO.Path]::GetFullPath($uncPath))
    }

    It 'rejects relative, root-relative, incomplete UNC, and wildcard paths' {
        foreach ($candidate in @(
                '.\relative',
                '\root-relative',
                'C:drive-relative',
                '\\server-only',
                (Join-Path $TestDrive 'wild*card'),
                (Join-Path $TestDrive 'wild?card')
            )) {
            { InModuleScope Synergy.Search { ConvertTo-SynergyIndexPath -Candidate $candidate } -Parameters @{ candidate = $candidate } } |
                Should -Throw
        }
    }

    It 'writes policy URLs as REG_SZ value names and data without creating Gather-style children' {
        $includeRoot = 'HKCU:\Software\SynergyRewriteTest\Search\Paths'
        Set-SynergyIndexConfiguration -Operation Include -IndexPath 'C:\Wanted\..\Wanted\'
        $url = 'file:///C:\Wanted\'
        $entry = Get-Item -LiteralPath $includeRoot
        $entry.GetValueNames() | Should -Be @($url)
        $entry.GetValue($url) | Should -BeExactly $url
        $entry.GetValueKind($url) | Should -Be ([Microsoft.Win32.RegistryValueKind]::String)
        @(Get-ChildItem -LiteralPath $includeRoot).Count | Should -Be 0
    }

    It 'reuses a case-insensitive matching entry without allocating another key' {
        $excludeRoot = 'HKCU:\Software\SynergyRewriteTest\Search\Exclusions'
        Set-SynergyIndexConfiguration -Operation Exclude -IndexPath 'c:\wanted\'
        Set-SynergyIndexConfiguration -Operation Exclude -IndexPath 'C:\Wanted'
        $entry = Get-Item -LiteralPath $excludeRoot
        @($entry.GetValueNames()).Count | Should -Be 1
        $entry.GetValue('file:///C:\Wanted\*') | Should -BeExactly 'file:///C:\Wanted\*'
        @(Get-ChildItem -LiteralPath $excludeRoot).Count | Should -Be 0
    }

    It 'preserves literal characters and formats UNC exclusions' {
        $path = '\\server\share\Index %SYNERGY_PERCENT% & !SYNERGY_BANG! Folder'
        Set-SynergyIndexConfiguration -Operation Exclude -IndexPath $path
        $url = 'file://server\share\Index %SYNERGY_PERCENT% & !SYNERGY_BANG! Folder\*'
        $entry = Get-Item -LiteralPath 'HKCU:\Software\SynergyRewriteTest\Search\Exclusions'
        $entry.GetValue($url) | Should -BeExactly $url
    }

    It 'clears every policy list, including the two earlier RCs wrote, and keeps Search-owned scope and caches' {
        $internalRoot = 'HKCU:\Software\SynergyRewriteTest\Search\Gather'
        $cacheRoot = 'HKCU:\Software\SynergyRewriteTest\Search\CurrentPolicies'
        foreach ($root in @($internalRoot, $cacheRoot)) {
            New-Item -Path "$root\Stale" -Force | Out-Null
            Set-ItemProperty -LiteralPath $root -Name Included -Value 1 -Type DWord
        }
        New-Item -Path 'HKCU:\Software\SynergyRewriteTest\Search\Paths\0' -Force | Out-Null
        # Written out rather than derived from the module's list, so dropping either
        # entry from that list leaves these seeded and fails the test.
        $legacyRoots = @(
            'HKCU:\Software\SynergyRewriteTest\Policies\Microsoft\Windows\Windows Search\DefaultIndexedPaths'
            'HKCU:\Software\SynergyRewriteTest\Policies\Microsoft\Windows\Windows Search\DefaultExcludedPaths'
        )
        foreach ($root in $legacyRoots) {
            New-Item -Path "$root\Stale" -Force | Out-Null
            Set-ItemProperty -LiteralPath $root -Name 'C:\Stale' -Value 'C:\Stale' -Type String
        }

        Set-SynergyIndexConfiguration -Operation CleanPolicies

        foreach ($root in @(
                'HKCU:\Software\SynergyRewriteTest\Search\Paths'
                'HKCU:\Software\SynergyRewriteTest\Search\Exclusions'
                $legacyRoots
            )) {
            Test-Path -LiteralPath $root | Should -BeTrue
            @(Get-ChildItem -LiteralPath $root).Count | Should -Be 0
            @((Get-Item -LiteralPath $root).GetValueNames()).Count | Should -Be 0
        }
        foreach ($root in @($internalRoot, $cacheRoot)) {
            Test-Path -LiteralPath "$root\Stale" | Should -BeTrue
            (Get-Item -LiteralPath $root).GetValue('Included') | Should -Be 1
        }
    }

    It 'commits the complete staged preset and propagates effective-scope verification failure' {
        Set-SynergyIndexConfiguration -Operation Include -IndexPath 'C:\Windows\SynergyDesktop'
        Set-SynergyIndexConfiguration -Operation Exclude -IndexPath 'C:\Users'
        Mock Invoke-SynergySearchScopeNative -ModuleName Synergy.Search { throw 'effective scope differs' }
        { InModuleScope Synergy.Search { Complete-SynergyIndexScope } } | Should -Throw '*effective scope differs*'
        Should -Invoke Invoke-SynergySearchScopeNative -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $Includes.Count -eq 1 -and $Includes[0] -ceq 'file:///C:\Windows\SynergyDesktop\' -and
            $Excludes.Count -eq 1 -and $Excludes[0] -ceq 'file:///C:\Users\*'
        }
    }

    It 'does not reset the current scope when there is no staged preset' {
        Mock Invoke-SynergySearchScopeNative -ModuleName Synergy.Search { throw 'must not reset' }
        InModuleScope Synergy.Search { Complete-SynergyIndexScope }
        Should -Invoke Invoke-SynergySearchScopeNative -ModuleName Synergy.Search -Times 0
    }

    It 'rejects corrupt staged rules before native scope changes' {
        $root = 'HKCU:\Software\SynergyRewriteTest\Search\Paths'
        New-Item -Path $root -Force | Out-Null
        Set-ItemProperty -LiteralPath $root -Name bad -Value 'relative-path' -Type String
        Mock Invoke-SynergySearchScopeNative -ModuleName Synergy.Search { throw 'must not apply' }
        { InModuleScope Synergy.Search { Complete-SynergyIndexScope } } | Should -Throw '*Invalid staged*'
        Should -Invoke Invoke-SynergySearchScopeNative -ModuleName Synergy.Search -Times 0
    }
}

Describe 'Set-SynergyIndexConfiguration' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Search
        Mock Test-SynergyAdmin -ModuleName Synergy.Search { $true }
        $global:SynergySearchTestCalls = New-Object 'System.Collections.Generic.List[string]'
        Mock Get-SynergyIndexNativePaths -ModuleName Synergy.Search {
            [pscustomobject]@{ Sc = 'C:\Windows\System32\sc.exe' }
        }
    }

    It 'configures and moves WSearch to the requested runtime state' {
        $service = [pscustomobject]@{
            Status = [ServiceProcess.ServiceControllerStatus]::Stopped
        }
        $service | Add-Member -MemberType ScriptMethod -Name Refresh -Value {}
        $service | Add-Member -MemberType ScriptMethod -Name Start -Value {
            [void]$global:SynergySearchTestCalls.Add('Start')
            $this.Status = [ServiceProcess.ServiceControllerStatus]::Running
        }
        $service | Add-Member -MemberType ScriptMethod -Name Stop -Value {
            [void]$global:SynergySearchTestCalls.Add('Stop')
            $this.Status = [ServiceProcess.ServiceControllerStatus]::Stopped
        }
        $service | Add-Member -MemberType ScriptMethod -Name Continue -Value {
            [void]$global:SynergySearchTestCalls.Add('Continue')
            $this.Status = [ServiceProcess.ServiceControllerStatus]::Running
        }
        $service | Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {
            param($RequestedStatus, $Timeout)
            [void]$Timeout
            [void]$global:SynergySearchTestCalls.Add("Wait:$RequestedStatus")
            $this.Status = $RequestedStatus
        }
        $service | Add-Member -MemberType ScriptMethod -Name Dispose -Value {
            [void]$global:SynergySearchTestCalls.Add('Dispose')
        }
        $global:SynergySearchTestService = $service
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("native:$($ArgumentList -join ',')")
        }
        Mock Get-Service -ModuleName Synergy.Search { $global:SynergySearchTestService }

        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running }
        $global:SynergySearchTestService.Status = [ServiceProcess.ServiceControllerStatus]::Running
        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Stopped }

        @($global:SynergySearchTestCalls) | Should -Be @(
            'native:config,WSearch,start=,delayed-auto'
            'Start'
            'Dispose'
            'native:config,WSearch,start=,disabled'
            'Stop'
            'Wait:Stopped'
            'Dispose'
        )
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Search -Times 2 -Exactly `
            -ParameterFilter { $Wait -and $FilePath -eq 'C:\Windows\System32\sc.exe' }
    }

    It 'starts WSearch, commits and verifies the scope, then reveals settings' {
        Mock Set-SynergySearchServiceState -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("service:$State")
        }
        Mock Set-SynergyIndexSettingsVisibility -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("hidden:$Hidden")
        }
        Mock Complete-SynergyIndexScope -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add('scope:verified')
        }
        # Start runs no native command of its own; any that appeared would break the
        # exact sequence below.
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("native:$([IO.Path]::GetFileName($FilePath))")
        }

        Set-SynergyIndexConfiguration -Operation Start

        @($global:SynergySearchTestCalls) | Should -Be @(
            'service:Running'
            'scope:verified'
            'hidden:False'
        )
    }

    It 'hides settings before stopping WSearch' {
        Mock Set-SynergyIndexSettingsVisibility -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("hidden:$Hidden")
        }
        Mock Set-SynergySearchServiceState -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("service:$State")
        }

        Set-SynergyIndexConfiguration -Operation Stop

        @($global:SynergySearchTestCalls) | Should -Be @(
            'hidden:True'
            'service:Stopped'
        )
    }

    It 'writes the two supported DWORD settings with their product values' {
        Mock Set-SynergyIndexDword -ModuleName Synergy.Search {}

        Set-SynergyIndexConfiguration -Operation SetRespectPowerModes -SettingValue 1
        Set-SynergyIndexConfiguration -Operation ResetSetupCompleted

        Should -Invoke Set-SynergyIndexDword -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $KeyPath -eq 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows Search\Gather\Windows\SystemIndex' -and
            $Name -eq 'RespectPowerModes' -and $Value -eq 1
        }
        Should -Invoke Set-SynergyIndexDword -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $KeyPath -eq 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows Search' -and
            $Name -eq 'SetupCompletedSuccessfully' -and $Value -eq 0
        }
    }

    It 'rejects operation-specific arguments before checking administrator rights' {
        Mock Test-SynergyAdmin -ModuleName Synergy.Search { throw 'administrator check should not run' }

        { Set-SynergyIndexConfiguration -Operation Include } |
            Should -Throw '*requires a fully qualified index path*'
        { Set-SynergyIndexConfiguration -Operation Stop -IndexPath 'C:\Unexpected' } |
            Should -Throw '*does not accept an index path*'
        { Set-SynergyIndexConfiguration -Operation SetRespectPowerModes } |
            Should -Throw '*requires an explicit setting value*'
        { Set-SynergyIndexConfiguration -Operation Start -SettingValue 1 } |
            Should -Throw '*does not accept a setting value*'

        Should -Invoke Test-SynergyAdmin -ModuleName Synergy.Search -Times 0 -Exactly
    }

    It 'requires administrator rights before mutating anything' {
        Mock Test-SynergyAdmin -ModuleName Synergy.Search { $false }
        Mock Set-SynergyIndexDword -ModuleName Synergy.Search { throw 'must not write' }

        { Set-SynergyIndexConfiguration -Operation ResetSetupCompleted } |
            Should -Throw '*Administrator privileges are required*'
        Should -Invoke Set-SynergyIndexDword -ModuleName Synergy.Search -Times 0
    }
}

Describe 'Starting a Windows Search service that does not reach Running' {
    BeforeAll {
        # Each Start() takes the next status from its queue, and each Refresh() after the first
        # Start() from another, so a test can play out how the service manager reports it.
        function New-TestSearchService {
            $service = [pscustomobject]@{ Status = [ServiceProcess.ServiceControllerStatus]::Stopped }
            $service | Add-Member -MemberType ScriptMethod -Name Refresh -Value {
                if ($global:SynergySearchTestCalls -contains 'Start' -and $global:SynergySearchTestRefreshes.Count -gt 0) {
                    $this.Status = $global:SynergySearchTestRefreshes.Dequeue()
                }
            }
            $service | Add-Member -MemberType ScriptMethod -Name Start -Value {
                [void]$global:SynergySearchTestCalls.Add('Start')
                $next = $global:SynergySearchTestStarts.Dequeue()
                # The recovery actions started it first.
                if ($next -is [string] -and $next -ceq 'AlreadyRunning') {
                    $this.Status = [ServiceProcess.ServiceControllerStatus]::Running
                    throw 'An instance of the service is already running.'
                }
                $this.Status = $next
            }
            $service | Add-Member -MemberType ScriptMethod -Name Stop -Value {
                [void]$global:SynergySearchTestCalls.Add('Stop')
                if ($global:SynergySearchTestStopRefused) { throw 'The service cannot accept control messages at this time.' }
                $this.Status = [ServiceProcess.ServiceControllerStatus]::Stopped
            }
            $service | Add-Member -MemberType ScriptMethod -Name WaitForStatus -Value {
                param($RequestedStatus, $Timeout)
                [void]$Timeout
                [void]$global:SynergySearchTestCalls.Add("Wait:$RequestedStatus")
                $this.Status = $RequestedStatus
            }
            $service | Add-Member -MemberType ScriptMethod -Name Dispose -Value {}
            return $service
        }
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Search
        Mock Test-SynergyAdmin -ModuleName Synergy.Search { $true }
        Mock Start-Sleep -ModuleName Synergy.Search
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Search {}
        Mock Get-SynergyIndexNativePaths -ModuleName Synergy.Search { [pscustomobject]@{ Sc = 'C:\Windows\System32\sc.exe' } }
        Mock Set-SynergyIndexDword -ModuleName Synergy.Search { [void]$global:SynergySearchTestCalls.Add("dword:$Name=$Value") }
        Mock Stop-Process -ModuleName Synergy.Search { [void]$global:SynergySearchTestCalls.Add("kill:$Id") }
        $global:SynergySearchTestCalls = New-Object 'System.Collections.Generic.List[string]'
        $global:SynergySearchTestStarts = New-Object 'System.Collections.Generic.Queue[object]'
        $global:SynergySearchTestRefreshes = New-Object 'System.Collections.Generic.Queue[object]'
        $global:SynergySearchTestStopRefused = $false
        $global:SynergySearchTestExit = [pscustomobject]@{ Win32ExitCode = 1066; ServiceSpecificExitCode = 2147749126; ProcessId = 4321 }
        Mock Get-SynergySearchServiceExitState -ModuleName Synergy.Search { $global:SynergySearchTestExit }
        $global:SynergySearchTestProcessPath = [IO.Path]::Combine([Environment]::SystemDirectory, 'SearchIndexer.exe')
        Mock Get-SynergySearchServiceProcessPath -ModuleName Synergy.Search {
            [void]$global:SynergySearchTestCalls.Add("path:$ProcessId")
            $global:SynergySearchTestProcessPath
        }
        $global:SynergySearchTestService = New-TestSearchService
        Mock Get-Service -ModuleName Synergy.Search { $global:SynergySearchTestService }
        # A start that stays pending runs out of time at once.
        InModuleScope Synergy.Search {
            $script:SynergySearchStartTimeout = [TimeSpan]::Zero
            $script:SynergySearchRetryTimeout = [TimeSpan]::Zero
        }
    }

    AfterEach {
        InModuleScope Synergy.Search {
            $script:SynergySearchStartTimeout = [TimeSpan]::FromMinutes(2)
            $script:SynergySearchRetryTimeout = [TimeSpan]::FromMinutes(5)
        }
    }

    AfterAll {
        Remove-Variable -Name SynergySearchTestStarts, SynergySearchTestRefreshes, SynergySearchTestStopRefused,
            SynergySearchTestExit, SynergySearchTestService, SynergySearchTestProcessPath -Scope Global -ErrorAction SilentlyContinue
    }

    It 'fails at once with the exit codes when the service stops while starting' {
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::Stopped)
        InModuleScope Synergy.Search {
            $script:SynergySearchStartTimeout = [TimeSpan]::FromMinutes(2)
        }

        { InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running } } |
            Should -Throw '*WSearch) stopped while starting, with Win32 exit code 1066 (*), service-specific exit code 0x80040D06*Repair Windows*'

        @($global:SynergySearchTestCalls) | Should -Be @('Start')
        Should -Invoke Start-Sleep -ModuleName Synergy.Search -Times 0
    }

    It 'waits for the recovery restart of a service whose process ended unexpectedly' {
        $global:SynergySearchTestExit = [pscustomobject]@{ Win32ExitCode = 1067; ServiceSpecificExitCode = 0; ProcessId = 0 }
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::Stopped)
        $global:SynergySearchTestRefreshes.Enqueue([ServiceProcess.ServiceControllerStatus]::Stopped)
        $global:SynergySearchTestRefreshes.Enqueue([ServiceProcess.ServiceControllerStatus]::Stopped)
        $global:SynergySearchTestRefreshes.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)
        $global:SynergySearchTestRefreshes.Enqueue([ServiceProcess.ServiceControllerStatus]::Running)
        InModuleScope Synergy.Search {
            $script:SynergySearchStartTimeout = [TimeSpan]::FromMinutes(2)
        }

        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running }

        @($global:SynergySearchTestCalls) | Should -Be @('Start')
        Should -Invoke Start-Sleep -ModuleName Synergy.Search -Times 3 -Exactly
    }

    It 'resets the index and starts the service again when it stays pending' {
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::Running)

        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running }

        @($global:SynergySearchTestCalls) | Should -Be @(
            'Start'
            'dword:SetupCompletedSuccessfully=0'
            'Stop'
            'Wait:Stopped'
            'Start'
        )
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $Level -ceq 'Warning' -and $Message -like "*still 'StartPending'*Resetting its index*"
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $Message -ceq 'Windows Search started after its index was reset.'
        }
    }

    It 'ends the process of a service that cannot take a stop request while starting' {
        $global:SynergySearchTestStopRefused = $true
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::Running)

        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running }

        @($global:SynergySearchTestCalls) | Should -Be @(
            'Start'
            'dword:SetupCompletedSuccessfully=0'
            'Stop'
            'path:4321'
            'kill:4321'
            'Wait:Stopped'
            'Start'
        )
    }

    It 'never ends a process whose image is not SearchIndexer.exe' -TestCases @(
        @{ Case = 'a shared service host'; Path = 'C:\Windows\System32\svchost.exe' }
        @{ Case = 'a process Windows does not describe'; Path = '' }
    ) {
        param($Case, $Path)
        $global:SynergySearchTestProcessPath = $Path
        $global:SynergySearchTestStopRefused = $true
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)

        { InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running } } |
            Should -Throw "*couldn't take a stop request (*cannot accept control messages*), and its process 4321 runs '$Path', not '*SearchIndexer.exe', so Synergy doesn't end it.*" -Because $Case

        Should -Invoke Stop-Process -ModuleName Synergy.Search -Times 0
        @($global:SynergySearchTestCalls) | Should -Not -Contain 'kill:4321'
    }

    It 'accepts a service its recovery actions started before the restart did' {
        $global:SynergySearchTestStopRefused = $true
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)
        $global:SynergySearchTestStarts.Enqueue('AlreadyRunning')

        InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running }

        @($global:SynergySearchTestCalls) | Should -Be @(
            'Start'
            'dword:SetupCompletedSuccessfully=0'
            'Stop'
            'path:4321'
            'kill:4321'
            'Wait:Stopped'
            'Start'
        )
    }

    It 'fails with the exit codes when the service is still pending after the reset' {
        $global:SynergySearchTestExit = [pscustomobject]@{ Win32ExitCode = 0; ServiceSpecificExitCode = 0; ProcessId = 4321 }
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)
        $global:SynergySearchTestStarts.Enqueue([ServiceProcess.ServiceControllerStatus]::StartPending)

        { InModuleScope Synergy.Search { Set-SynergySearchServiceState -State Running } } |
            Should -Throw "*WSearch) is still 'StartPending' after its index was reset and it was started again, with Win32 exit code 0*"

        Should -Invoke Set-SynergyIndexDword -ModuleName Synergy.Search -Times 1 -Exactly
    }
}

Describe 'Set-SynergyIndexingMachineState' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Search
        $global:SynergySearchTestCalls = New-Object 'System.Collections.Generic.List[object]'
        Mock Set-SynergyIndexConfiguration -ModuleName Synergy.Search {
            $global:SynergySearchTestCalls.Add([pscustomobject]@{
                    Operation         = $Operation
                    IndexPath         = $IndexPath
                    SettingValue      = $SettingValue
                    SettingValueBound = $PesterBoundParameters.ContainsKey('SettingValue')
                })
        }
    }

    It 'stops indexing only for the Disable state' {
        Set-SynergyIndexingMachineState -State Disable

        @($global:SynergySearchTestCalls.Operation) | Should -Be @('Stop')
    }

    It 'rejects RespectPowerModes outside the Full state' {
        { Set-SynergyIndexingMachineState -State Minimal -RespectPowerModes 1 } |
            Should -Throw '*does not accept RespectPowerModes*'
        $global:SynergySearchTestCalls.Count | Should -Be 0
    }

    It 'preserves an independent power-mode preference when replaying full indexing' {
        Mock Get-ChildItem -ModuleName Synergy.Search { @() }
        Set-SynergyIndexingMachineState -State Full -PreservePowerModes
        @($global:SynergySearchTestCalls.Operation) | Should -Contain 'Start'
        @($global:SynergySearchTestCalls.Operation) | Should -Not -Contain 'SetRespectPowerModes'
    }

    It 'rejects contradictory power-mode requests before touching indexing' {
        { Set-SynergyIndexingMachineState -State Full -RespectPowerModes 0 -PreservePowerModes } | Should -Throw '*PreservePowerModes requires*'
        $global:SynergySearchTestCalls.Count | Should -Be 0
    }

    It 'emits the minimal-indexing plan with forced power-mode respect' {
        Set-SynergyIndexingMachineState -State Minimal
        $operations = $global:SynergySearchTestCalls.ToArray()
        $windows = [IO.Path]::GetFullPath([Environment]::GetFolderPath('Windows'))

        @($operations.Operation) | Should -Be @(
            'Stop',
            'CleanPolicies',
            'Include',
            'Include',
            'Exclude',
            'Start',
            'SetRespectPowerModes'
        )
        $operations[2].IndexPath | Should -BeExactly ([IO.Path]::Combine(
                [IO.Path]::GetFullPath([Environment]::GetFolderPath('CommonApplicationData')),
                'Microsoft', 'Windows', 'Start Menu', 'Programs'))
        $operations[3].IndexPath | Should -BeExactly ([IO.Path]::Combine($windows, 'SynergyDesktop'))
        $operations[4].IndexPath | Should -BeExactly ([IO.Path]::Combine([IO.Path]::GetPathRoot($windows), 'Users'))
        $operations[-1].SettingValueBound | Should -BeTrue
        $operations[-1].SettingValue | Should -Be 1
    }

    It 'emits the full-indexing plan, excludes each profile AppData and passes the requested power mode' {
        $usersRoot = Join-Path $TestDrive 'Users'
        New-Item -Path (Join-Path $usersRoot 'alice\AppData') -ItemType Directory -Force | Out-Null
        New-Item -Path (Join-Path $usersRoot 'bob\MicrosoftEdgeBackups') -ItemType Directory -Force | Out-Null
        New-Item -Path (Join-Path $usersRoot 'carol') -ItemType Directory -Force | Out-Null
        $global:SynergySearchTestUsersRoot = $usersRoot
        Mock Get-ChildItem -ModuleName Synergy.Search -ParameterFilter { $Directory -and $LiteralPath -like '*\Users' } {
            [IO.DirectoryInfo[]]@(
                [IO.DirectoryInfo]::new((Join-Path $global:SynergySearchTestUsersRoot 'alice'))
                [IO.DirectoryInfo]::new((Join-Path $global:SynergySearchTestUsersRoot 'bob'))
                [IO.DirectoryInfo]::new((Join-Path $global:SynergySearchTestUsersRoot 'carol'))
            )
        }

        Set-SynergyIndexingMachineState -State Full -RespectPowerModes 0
        $operations = $global:SynergySearchTestCalls.ToArray()

        @($operations.Operation) | Should -Be @(
            'Stop',
            'CleanPolicies',
            'Include',
            'Include',
            'Include',
            'Exclude',
            'Exclude',
            'Start',
            'SetRespectPowerModes'
        )
        $operations[5].IndexPath | Should -BeExactly (Join-Path $usersRoot 'alice\AppData')
        $operations[6].IndexPath | Should -BeExactly (Join-Path $usersRoot 'bob\MicrosoftEdgeBackups')
        $operations[-1].SettingValueBound | Should -BeTrue
        $operations[-1].SettingValue | Should -Be 0
    }

    It 'stops at the first failed index operation' {
        Mock Set-SynergyIndexConfiguration -ModuleName Synergy.Search {
            $global:SynergySearchTestCalls.Add([pscustomobject]@{ Operation = $Operation })
            if ($Operation -eq 'CleanPolicies') {
                throw 'policy reset failed'
            }
        }

        { Set-SynergyIndexingMachineState -State Minimal } | Should -Throw '*policy reset failed*'
        @($global:SynergySearchTestCalls.Operation) | Should -Be @('Stop', 'CleanPolicies')
    }
}

Describe 'Disable-SynergyStoreSearchRecommendations' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Search
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Search {}
    }

    It 'creates the Store search database and denies Everyone access through icacls' {
        $localAppData = Join-Path $TestDrive 'Local'
        $expectedDb = Join-Path $localAppData 'Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db'

        Disable-SynergyStoreSearchRecommendations -LocalAppDataPath $localAppData

        Test-Path -LiteralPath $expectedDb -PathType Leaf | Should -BeTrue
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Search -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq (Join-Path ([Environment]::SystemDirectory) 'icacls.exe') -and
            $Wait -and
            @($ArgumentList).Count -eq 3 -and
            $ArgumentList[0] -eq $expectedDb -and
            $ArgumentList[1] -eq '/deny' -and
            $ArgumentList[2] -eq '*S-1-1-0:F'
        }
    }

    It 'keeps an existing database file and still applies the deny rule' {
        $localAppData = Join-Path $TestDrive 'Local'
        $expectedDb = Join-Path $localAppData 'Packages\Microsoft.WindowsStore_8wekyb3d8bbwe\LocalState\store.db'
        New-Item -Path (Split-Path $expectedDb -Parent) -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath $expectedDb -Value 'existing' -Encoding ASCII

        Disable-SynergyStoreSearchRecommendations -LocalAppDataPath $localAppData

        (Get-Content -LiteralPath $expectedDb -Raw).Trim() | Should -BeExactly 'existing'
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Search -Times 1 -Exactly
    }

    It 'fails without a local application-data directory' {
        { Disable-SynergyStoreSearchRecommendations -LocalAppDataPath '' } |
            Should -Throw '*LocalApplicationData is not available*'
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Search -Times 0
    }
}

Describe 'Index configuration process contracts' {
    It 'returns a checked standalone failure from the compatibility entry script' {
        $hostPath = Join-Path $PSHOME 'powershell.exe'
        $savedErrorPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = & $hostPath -NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass `
                -File $script:entryPath -Operation SetRespectPowerModes 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $savedErrorPreference
        }

        $exitCode | Should -Be 1
        ($output | Out-String) | Should -Match 'requires an explicit setting value'
    }

    It 'hands <Argument> from the compatibility launcher as one path the engine accepts' -ForEach @(
        @{ Argument = 'D:\Data\'; Expected = 'D:\Data' }
        @{ Argument = 'D:\'; Expected = 'D:\' }
        @{ Argument = 'D:\Data'; Expected = 'D:\Data' }
        @{ Argument = '\\server\share\'; Expected = '\\server\share' }
    ) {
        # The launcher runs only from the installed Windows directory, so run its
        # path-forwarding lines against a probe that reports what -File bound.
        $lines = @([IO.File]::ReadAllLines($script:launcherPath))
        $start = [Array]::IndexOf($lines, ':invokeWithPath')
        $start | Should -BeGreaterThan -1
        $end = $start + 1
        while ($end -lt $lines.Count -and $lines[$end] -notmatch ' -IndexPath ') {
            $end++
        }
        $end | Should -BeLessThan $lines.Count

        $probe = Join-Path $TestDrive 'Show-IndexPath.ps1'
        Set-Content -LiteralPath $probe -Encoding Ascii -Value @'
param([string]$Operation, [string]$IndexPath)
[Console]::Out.WriteLine($IndexPath)
'@
        $harness = Join-Path $TestDrive 'invoke-with-path.cmd'
        $harnessLines = @(
            '@echo off'
            'setlocal EnableExtensions DisableDelayedExpansion'
            'set "operation=Include"'
            'set "indexPath=%~1"'
            "set `"script=$probe`""
            'set "SynergyNativePowerShell=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"'
        ) + $lines[($start + 1)..$end]
        [IO.File]::WriteAllLines($harness, [string[]]$harnessLines, [Text.Encoding]::ASCII)

        $startInfo = [Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
        $startInfo.Arguments = "/d /c call `"$harness`" `"$Argument`""
        $startInfo.UseShellExecute = $false
        $startInfo.CreateNoWindow = $true
        $startInfo.RedirectStandardOutput = $true
        $process = [Diagnostics.Process]::Start($startInfo)
        try {
            $bound = $process.StandardOutput.ReadToEnd().Trim()
            $process.WaitForExit()
        }
        finally {
            $process.Dispose()
        }

        InModuleScope Synergy.Search -Parameters @{ Bound = $bound } {
            param($Bound)
            ConvertTo-SynergyIndexPath -Candidate $Bound
        } | Should -BeExactly $Expected
    }

    It 'rejects unsupported compatibility-launcher arguments with code 2' {
        $cmdPath = Join-Path ([Environment]::GetFolderPath('System')) 'cmd.exe'
        & $cmdPath /d /c "call `"$script:launcherPath`" /unsupported" *> $null
        $LASTEXITCODE | Should -Be 2

        & $cmdPath /d /c "call `"$script:launcherPath`" /include" *> $null
        $LASTEXITCODE | Should -Be 2
    }
}
