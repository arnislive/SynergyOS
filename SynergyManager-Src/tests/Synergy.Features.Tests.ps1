BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:featuresPhase = Join-Path $script:SynergyTestScriptsRoot 'Install\Phases\Invoke-FeaturesPhase.ps1'
    $tokens = $null
    $errors = $null
    $script:featuresAst = [Management.Automation.Language.Parser]::ParseFile(
        $script:featuresPhase, [ref]$tokens, [ref]$errors
    )
    @($errors).Count | Should -Be 0

    $definition = $script:featuresAst.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
            $node.Name -eq 'Get-SynergyDismExitDisposition'
        }, $true)
    $definition | Should -Not -BeNullOrEmpty
    Set-Item Function:\global:Get-SynergyDismExitDisposition `
        -Value $definition.Body.GetScriptBlock()

    Import-Module (Join-Path $PSHOME 'Modules\Dism\Dism.psd1') -ErrorAction Stop
    foreach ($name in @('Get-SynergyDismOutputDetail', 'Invoke-SynergyDism', 'Remove-SynergyStepsRecorder', 'Enable-SynergyDirectPlay')) {
        $function = $script:featuresAst.Find({
            param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $true)
        Set-Item "Function:\global:$name" -Value $function.Body.GetScriptBlock()
    }
    function Write-SynergyLog { param($Message, $Level) $null = @($Message, $Level) }
    # The phase reads installed Synergy packages and keeps the repair source; the
    # tests stand in for both, so no test reads servicing state or writes policy.
    . (Join-Path $script:SynergyTestScriptsRoot 'Preparation\WindowsTransition.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Software\Synergy.Software.psd1') -Force

    function Invoke-FeaturesPhase([bool]$IsUpgrade, [bool]$IsRebase = $false) {
        $script:PhaseUpgrade = $IsUpgrade
        $script:PhaseRebase = $IsRebase
        & {
            function Assert-SynergyPrivilege {}
            function Get-SynergyContext {
                [pscustomobject]@{ WinDir = $TestDrive; IsUpgrade = $script:PhaseUpgrade; IsRebase = $script:PhaseRebase }
            }
            . $script:featuresPhase
        }
    }
}

AfterAll {
    Remove-Item Function:\Get-SynergyDismExitDisposition -ErrorAction SilentlyContinue
    Remove-Item Function:\Get-SynergyDismOutputDetail,Function:\Invoke-SynergyDism,Function:\Remove-SynergyStepsRecorder -ErrorAction SilentlyContinue
    Remove-Item Function:\Enable-SynergyDirectPlay -ErrorAction SilentlyContinue
}

Describe 'DirectPlay feature enablement' {
    BeforeEach {
        Mock Write-SynergyLog {}
        Mock Invoke-SynergyDism {}
    }

    It 'does not service an already enabled feature' {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Enabled' } }
        Enable-SynergyDirectPlay
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }

    It 'enables a disabled feature with its dependencies' {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Disabled' } }
        Enable-SynergyDirectPlay
        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly -ParameterFilter {
            $Arguments -contains '/Enable-Feature' -and $Arguments -contains '/FeatureName:DirectPlay' -and $Arguments -contains '/All'
        }
    }

    It 'finds DirectPlay among the listed features instead of querying its name' {
        Mock Dism\Get-WindowsOptionalFeature {
            [pscustomobject]@{ FeatureName = 'LegacyComponents'; State = 'Enabled' }
            [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Disabled' }
        }
        Enable-SynergyDirectPlay
        Should -Invoke Dism\Get-WindowsOptionalFeature -Times 1 -Exactly -ParameterFilter {
            $Online -and -not $PesterBoundParameters.ContainsKey('FeatureName')
        }
        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly
    }

    # Servicing reports the name as unknown (0x800F080C) when the Windows image lacks it.
    It 'stops with the repair steps when Windows does not list DirectPlay' {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'LegacyComponents'; State = 'Enabled' } }
        { Enable-SynergyDirectPlay } | Should -Throw "*doesn't list the DirectPlay optional feature*component is missing*Repair-install Windows*Synergy ISO*"
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }

    It 'does not mistake a failed feature query for absence' {
        Mock Dism\Get-WindowsOptionalFeature { Write-Error 'servicing query failed' }
        { Enable-SynergyDirectPlay } | Should -Throw '*servicing query failed*'
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }
}

Describe 'Steps Recorder capability removal' {
    BeforeEach {
        Mock Write-SynergyLog {}
        Mock Invoke-SynergyDism {}
    }

    It 'skips a capability that is no longer in the Windows catalog' {
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'Other.Capability~~~~0.0.1.0'; State = 'Installed' } }
        Remove-SynergyStepsRecorder
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
        Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter { $Message -like '*not listed*skipping*' }
    }

    It 'skips Steps Recorder when it is already uninstalled' {
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'NotPresent' } }
        Remove-SynergyStepsRecorder
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }

    It 'removes the installed capability using its discovered identity' {
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.2.0'; State = 'Installed' } }
        Remove-SynergyStepsRecorder
        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly -ParameterFilter {
            $Arguments -contains '/Remove-Capability' -and $Arguments -contains '/CapabilityName:App.StepsRecorder~~~~0.0.2.0' -and $Arguments -contains '/NoRestart'
        }
    }

    It 'does not mistake a failed capability query for absence' {
        Mock Dism\Get-WindowsCapability { Write-Error 'servicing query failed' }
        { Remove-SynergyStepsRecorder } | Should -Throw '*servicing query failed*'
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }

    It 'rejects pending or unknown servicing states' -ForEach @('InstallPending', 'UninstallPending', 'Unknown') {
        $script:capabilityState = $_
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = $script:capabilityState } }
        { Remove-SynergyStepsRecorder } | Should -Throw '*unexpected state*'
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly
    }
}

Describe 'Steps Recorder removal on a damaged component store' {
    BeforeEach {
        Mock Write-SynergyLog {}
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'Installed' } }
        $script:dismCalls = New-Object 'Collections.Generic.List[string]'
        # 0x800F0831 until RestoreHealth has run, as when the store is missing a manifest.
        $script:storeRepairs = 1
        Mock Invoke-SynergyDism {
            $script:dismCalls.Add($Arguments[1])
            if ($Arguments -contains '/RestoreHealth') {
                $script:storeRepairs--
                return
            }
            if ($script:storeRepairs -gt 0) {
                if ($ReturnExitCode -notcontains -2146498511) { throw 'The removal must hand 0x800F0831 back.' }
                return -2146498511
            }
        }
    }

    It 'repairs the store once and removes Steps Recorder again' {
        Remove-SynergyStepsRecorder

        @($script:dismCalls) | Should -Be @('/Remove-Capability', '/Cleanup-Image', '/Remove-Capability')
        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly -ParameterFilter {
            $Arguments -contains '/RestoreHealth' -and $Arguments -contains '/Online' -and
            -not $Optional -and -not $PesterBoundParameters.ContainsKey('ReturnExitCode')
        }
        Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter { $Level -ceq 'Warning' -and $Message -like '*0x800F0831*RestoreHealth*' }
    }

    It 'stops with the repair-install steps when the removal still fails after the repair' {
        $script:storeRepairs = 2

        { Remove-SynergyStepsRecorder } | Should -Throw '*component store is damaged (0x800F0831), even after DISM RestoreHealth*Repair-install Windows*Synergy ISO*'

        @($script:dismCalls) | Should -Be @('/Remove-Capability', '/Cleanup-Image', '/Remove-Capability')
    }

    It 'stops with the repair-install steps when RestoreHealth fails' {
        Mock Invoke-SynergyDism {
            if ($Arguments -contains '/RestoreHealth') { throw "DISM 'Repairing the component store' failed with exit code -2146498529. Error: 0x800f081f" }
            return -2146498511
        }

        { Remove-SynergyStepsRecorder } | Should -Throw "*damaged (0x800F0831), and DISM couldn't repair it: DISM 'Repairing the component store' failed*Repair-install Windows*Synergy ISO*"

        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly -ParameterFilter { $Arguments -contains '/Remove-Capability' }
    }

    It 'does not repair the store for other removal failures' {
        Mock Invoke-SynergyDism { throw "DISM 'Removing the Steps Recorder capability' failed with exit code 5." }

        { Remove-SynergyStepsRecorder } | Should -Throw '*exit code 5*'

        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly -ParameterFilter { $Arguments -contains '/RestoreHealth' }
    }

    It 'repairs the store only once for several Steps Recorder capabilities' {
        Mock Dism\Get-WindowsCapability {
            [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'Installed' }
            [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.2.0'; State = 'Installed' }
        }
        # The repair fixes the first capability's manifest but not the second's.
        Mock Invoke-SynergyDism {
            $script:dismCalls.Add($Arguments[1])
            if ($Arguments -contains '/RestoreHealth') { $script:storeRepairs--; return }
            if ($Arguments -contains '/CapabilityName:App.StepsRecorder~~~~0.0.2.0' -or $script:storeRepairs -gt 0) {
                return -2146498511
            }
        }

        { Remove-SynergyStepsRecorder } | Should -Throw '*even after DISM RestoreHealth*'

        @($script:dismCalls) | Should -Be @('/Remove-Capability', '/Cleanup-Image', '/Remove-Capability', '/Remove-Capability')
    }
}

Describe 'Features DISM outcomes' {
    It 'accepts success and reboot-required success' {
        Get-SynergyDismExitDisposition -ExitCode 0 | Should -BeExactly 'Success'
        Get-SynergyDismExitDisposition -ExitCode 3010 | Should -BeExactly 'Success'
    }

    It 'defers only explicitly reviewed failures' {
        Get-SynergyDismExitDisposition -ExitCode -2146498554 `
            -DeferredExitCode @(-2146498554) | Should -BeExactly 'Deferred'
        Get-SynergyDismExitDisposition -ExitCode 5 `
            -DeferredExitCode @(-2146498554) | Should -BeExactly 'Failure'
        # 87 is what Windows returns for a capability name it no longer lists.
        Get-SynergyDismExitDisposition -ExitCode 87 | Should -BeExactly 'Failure'
    }

    It 'defers pending operations, and lets a failure pass, only for component-store cleanup' {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Disabled' } }
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'Installed' } }
        Mock Invoke-SynergyDism {}
        Mock Get-SynergyInstalledSynergyPackage {}
        Mock Update-SynergyCbsRepairSource { 'unchanged' }

        # Run the real phase. The mock outranks the phase's own Invoke-SynergyDism, and
        # WinDir points at TestDrive, so dism.exe can never run.
        Invoke-FeaturesPhase -IsUpgrade $false

        Should -Invoke Invoke-SynergyDism -Times 3 -Exactly
        Should -Invoke Invoke-SynergyDism -Times 1 -Exactly -ParameterFilter {
            $Description -ceq 'Cleaning the component store' -and "$DeferredExitCode" -ceq '-2146498554' -and
            $Arguments -contains '/StartComponentCleanup' -and [bool]$Optional
        }
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly -ParameterFilter {
            $Description -cne 'Cleaning the component store' -and ($null -ne $DeferredExitCode -or [bool]$Optional)
        }
    }
}

Describe 'A failed DISM run' {
    BeforeAll {
        # Stands in for dism.exe: its banner, progress bars and an access-denied error.
        $script:fakeDism = Join-Path $TestDrive 'dism.cmd'
        Set-Content -LiteralPath $script:fakeDism -Encoding Ascii -Value @(
            '@echo off'
            'echo.'
            'echo Deployment Image Servicing and Management tool'
            'echo Version: 10.0.26100.9549'
            'echo.'
            'echo Image Version: 10.0.26300.9974'
            'echo.'
            'echo [==                         4.9%%                           ]'
            'echo [===========================93.2%%======================    ]'
            'echo Error: 5'
            'echo.'
            'echo Access is denied.'
            'exit /b 5'
        )
        # Invoke-SynergyDism reads the phase's $dism, which these tests point at the stand-in.
        $script:dism = $script:fakeDism
    }

    AfterAll {
        Remove-Variable -Name dism -Scope Script -ErrorAction SilentlyContinue
    }

    BeforeEach {
        Mock Write-SynergyLog {}
    }

    It 'stops the install with what DISM said, without its banner or progress' {
        { Invoke-SynergyDism -Description 'Enabling DirectPlay' -Arguments @('/Online') } |
            Should -Throw -ExpectedMessage "DISM 'Enabling DirectPlay' failed with exit code 5. Error: 5 Access is denied."
    }

    It 'hands back an exit code the caller handles, without stopping' {
        Invoke-SynergyDism -Description 'Removing the Steps Recorder capability' -Arguments @('/Online') `
            -ReturnExitCode @(5) | Should -Be 5
        Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
            $null -eq $Level -and
            $Message -ceq "DISM 'Removing the Steps Recorder capability' ended with exit code 5. Error: 5 Access is denied."
        }
    }

    It 'warns and carries on when the work is optional' {
        Invoke-SynergyDism -Description 'Cleaning the component store' -Arguments @('/Online') -Optional
        Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter {
            $Level -ceq 'Warning' -and
            $Message -ceq "DISM 'Cleaning the component store' failed with exit code 5; continuing without it. Error: 5 Access is denied."
        }
    }
}

Describe 'Component store cleanup with the Synergy packages' {
    BeforeEach {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Enabled' } }
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'NotPresent' } }
        Mock Invoke-SynergyDism {}
        Mock Write-SynergyLog {}
        Mock Update-SynergyCbsRepairSource { 'recreated' }
    }

    It 'never cleans it once a Synergy package is installed, or on an update, and says why' -TestCases @(
        @{ Case = 'an update'; Upgrade = $true; Packages = @() }
        @{ Case = 'an installed NoTelemetry package'; Upgrade = $false; Packages = @('Z-Atlas-NoTelemetry-Package~31bf3856ad364e35~amd64~~5.0.0.0') }
    ) {
        param($Case, $Upgrade, $Packages)
        $script:InstalledPackages = $Packages
        Mock Get-SynergyInstalledSynergyPackage { $script:InstalledPackages }
        Invoke-FeaturesPhase -IsUpgrade $Upgrade
        Should -Invoke Invoke-SynergyDism -Times 0 -Exactly -ParameterFilter { $Arguments -contains '/StartComponentCleanup' } -Because $Case
        Should -Invoke Write-SynergyLog -Times 1 -Exactly -ParameterFilter { $Message -like 'Skipped cleaning the component store: *' }
        Should -Invoke Update-SynergyCbsRepairSource -Times 1 -Exactly
    }
}

Describe 'Features work by install mode' {
    BeforeEach {
        Mock Dism\Get-WindowsOptionalFeature { [pscustomobject]@{ FeatureName = 'DirectPlay'; State = 'Enabled' } }
        Mock Dism\Get-WindowsCapability { [pscustomobject]@{ Name = 'App.StepsRecorder~~~~0.0.1.0'; State = 'Installed' } }
        Mock Invoke-SynergyDism {}
        Mock Write-SynergyLog {}
        Mock Get-SynergyInstalledSynergyPackage {}
        Mock Update-SynergyCbsRepairSource { 'unchanged' }
    }

    It 'removes Steps Recorder <Removals> time(s) and cleans the store <Cleanups> time(s) on <Case>' -TestCases @(
        @{ Case = 'a fresh install'; Upgrade = $false; Rebase = $false; Removals = 1; Cleanups = 1 }
        # A rebuilt Windows brings Steps Recorder back; it is still an update for the store.
        @{ Case = 'a Rebase'; Upgrade = $true; Rebase = $true; Removals = 1; Cleanups = 0 }
        @{ Case = 'a plain update'; Upgrade = $true; Rebase = $false; Removals = 0; Cleanups = 0 }
    ) {
        param($Case, $Upgrade, $Rebase, $Removals, $Cleanups)
        Invoke-FeaturesPhase -IsUpgrade $Upgrade -IsRebase $Rebase
        Should -Invoke Invoke-SynergyDism -Times $Removals -Exactly -ParameterFilter { $Arguments -contains '/Remove-Capability' } -Because $Case
        Should -Invoke Invoke-SynergyDism -Times $Cleanups -Exactly -ParameterFilter { $Arguments -contains '/StartComponentCleanup' } -Because $Case
    }
}

Describe 'The Synergy packages'' repair source' {
    It 'is recreated while the packages are installed' {
        InModuleScope Synergy.Software {
            Mock New-SynergyCbsRepairSource { $true }
            Mock Remove-SynergyCbsRepairSourcePolicy { throw 'must not remove a source that is recreated' }
            Update-SynergyCbsRepairSource -SynergyPackages @('Z-Atlas-NoTelemetry-Package~31bf3856ad364e35~amd64~~5.0.0.0') | Should -BeExactly 'recreated'
        }
    }

    It 'stops naming a folder that is gone, and leaves any other source alone' {
        InModuleScope Synergy.Software {
            Mock New-SynergyCbsRepairSource { $false }
            Mock Remove-SynergyCbsRepairSourcePolicy {}
            Mock Test-Path { $false } -ParameterFilter { $LiteralPath -like '*SynergyModules\Packages\WinSxS' }
            Mock Get-SynergyCbsRepairSourcePolicy { '%SystemRoot%\SynergyModules\Packages\WinSxS' }
            Update-SynergyCbsRepairSource -SynergyPackages @() | Should -BeExactly 'removed'
            Should -Invoke Remove-SynergyCbsRepairSourcePolicy -Times 1 -Exactly
            # As Windows reads it back, with %SystemRoot% expanded.
            Mock Get-SynergyCbsRepairSourcePolicy { "$env:SystemRoot\SynergyModules\Packages\WinSxS" }
            Update-SynergyCbsRepairSource -SynergyPackages @() | Should -BeExactly 'removed'
            Should -Invoke Remove-SynergyCbsRepairSourcePolicy -Times 2 -Exactly
            Mock Get-SynergyCbsRepairSourcePolicy { 'D:\Sources\WinSxS' }
            Update-SynergyCbsRepairSource -SynergyPackages @() | Should -BeExactly 'unchanged'
            Mock Get-SynergyCbsRepairSourcePolicy { $null }
            Update-SynergyCbsRepairSource -SynergyPackages @() | Should -BeExactly 'unchanged'
            Should -Invoke Remove-SynergyCbsRepairSourcePolicy -Times 2 -Exactly
        }
    }
}
