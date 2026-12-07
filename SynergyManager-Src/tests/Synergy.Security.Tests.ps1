BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Registry\Synergy.Registry.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Security\Synergy.Security.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force

    $script:testRoot = 'HKCU:\Software\SynergyRewriteTest'
    $script:deviceGuardPath = "$script:testRoot\DeviceGuard"
    $script:hvciPath = "$script:deviceGuardPath\Scenarios\HypervisorEnforcedCodeIntegrity"
    $script:policyPath = "$script:testRoot\Policies\DeviceGuard"

    $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    $script:ToggleDefender = Get-SynergyToggleDefinition -Name ToggleDefender -TogglesRoot $togglesRoot
    $script:FixErrors2502and2503 = Get-SynergyToggleDefinition -Name FixErrors2502and2503 -TogglesRoot $togglesRoot
    $script:VbsState = Get-SynergyToggleDefinition -Name VbsState -TogglesRoot $togglesRoot
    $script:ShippedTogglesRoot = $togglesRoot
    $script:TweakPath = Join-Path $script:SynergyTestScriptsRoot 'Tweaks\scripts\disable-core-isolation.psd1'

    function Set-TestDword {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [Parameter(Mandatory = $true)][string]$Name,
            [Parameter(Mandatory = $true)][int]$Value
        )

        New-Item -Path $Path -Force | Out-Null
        Set-ItemProperty -LiteralPath $Path -Name $Name -Value $Value -Type DWord
    }

    function Get-TestValueState {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [Parameter(Mandatory = $true)][string]$Name
        )

        if (-not (Test-Path -LiteralPath $Path)) {
            return $null
        }
        $key = Get-Item -LiteralPath $Path
        if (@($key.GetValueNames()) -notcontains $Name) {
            return $null
        }
        return [pscustomobject]@{
            Kind  = $key.GetValueKind($Name)
            Value = $key.GetValue($Name)
        }
    }

    function New-ToggleContext {
        param(
            [Parameter(Mandatory = $true)][string]$Name,
            [Parameter(Mandatory = $true)][string]$State,
            [bool]$Silent = $true
        )

        return [pscustomobject]@{
            Name           = $Name
            State          = $State
            StateValue     = $null
            Silent         = $Silent
            OperationsPath = Join-Path $TestDrive 'Operations'
        }
    }

    # Runs one companion function exactly as the engine does (dot-sourced into the
    # module scope under strict mode), so module-scoped mocks apply to it.
    function Invoke-CompanionFunction {
        param(
            [Parameter(Mandatory = $true)]$Definition,
            [Parameter(Mandatory = $true)][string]$FunctionName,
            [Parameter(Mandatory = $true)]$Toggle
        )

        InModuleScope Synergy.Toggles {
            Invoke-SynergyToggleFunction -Definition $d -FunctionName $f -Toggle $t -Label 'test'
        } -Parameters @{ d = $Definition; f = $FunctionName; t = $Toggle }
    }
}

AfterAll {
    Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Set-SynergyVbsConfiguration' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        Mock Write-SynergySuccess -ModuleName Synergy.Security
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Security
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $script:testRoot -Force | Out-Null
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'disables by writing only the two documented runtime values' {
        Set-SynergyVbsConfiguration -State Disable `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        $enabled = Get-TestValueState -Path $script:hvciPath -Name 'Enabled'
        $enabled.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord)
        $enabled.Value | Should -Be 0
        $vbs = Get-TestValueState -Path $script:deviceGuardPath -Name 'EnableVirtualizationBasedSecurity'
        $vbs.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord)
        $vbs.Value | Should -Be 0
        @((Get-Item -LiteralPath $script:deviceGuardPath).GetValueNames()) |
            Should -Be @('EnableVirtualizationBasedSecurity')
        @((Get-Item -LiteralPath $script:hvciPath).GetValueNames()) | Should -Be @('Enabled')
        Should -Invoke Assert-SynergyPrivilege -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter { $Administrator }
        Should -Invoke Write-SynergySuccess -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Text -like '*configured to disable*'
        }
    }

    It 'enables with platform security features and preserves existing lock values' {
        Set-TestDword -Path $script:deviceGuardPath -Name 'Locked' -Value 1

        Set-SynergyVbsConfiguration -State Enable `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        (Get-TestValueState -Path $script:deviceGuardPath -Name 'RequirePlatformSecurityFeatures').Value | Should -Be 1
        (Get-TestValueState -Path $script:deviceGuardPath -Name 'Locked').Value | Should -Be 1
        (Get-TestValueState -Path $script:deviceGuardPath -Name 'EnableVirtualizationBasedSecurity').Value | Should -Be 1
        (Get-TestValueState -Path $script:hvciPath -Name 'Locked').Value | Should -Be 0
        (Get-TestValueState -Path $script:hvciPath -Name 'Enabled').Value | Should -Be 1
        foreach ($name in @('RequirePlatformSecurityFeatures', 'Locked', 'EnableVirtualizationBasedSecurity')) {
            (Get-TestValueState -Path $script:deviceGuardPath -Name $name).Kind |
                Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord) -Because $name
        }
    }

    It 'refuses to disable when a UEFI lock protects the current state' {
        Set-TestDword -Path $script:hvciPath -Name 'Locked' -Value 1

        { Set-SynergyVbsConfiguration -State Disable `
                -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath } |
            Should -Throw '*UEFI lock*'

        Get-TestValueState -Path $script:hvciPath -Name 'Enabled' | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:deviceGuardPath | Should -BeTrue
        @((Get-Item -LiteralPath $script:deviceGuardPath).GetValueNames()) | Should -BeNullOrEmpty
    }

    It 'still enables under a UEFI lock and keeps the lock' {
        Set-TestDword -Path $script:hvciPath -Name 'Locked' -Value 1

        Set-SynergyVbsConfiguration -State Enable `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        (Get-TestValueState -Path $script:hvciPath -Name 'Locked').Value | Should -Be 1
        (Get-TestValueState -Path $script:hvciPath -Name 'Enabled').Value | Should -Be 1
    }

    It 'disables when policy already turns VBS off, as guides for disabling VBS leave it' {
        # The values such a guide leaves.
        Set-TestDword -Path $script:policyPath -Name 'EnableVirtualizationBasedSecurity' -Value 0
        Set-TestDword -Path $script:policyPath -Name 'HVCIMATRequired' -Value 0
        Set-TestDword -Path $script:policyPath -Name 'LsaCfgFlags' -Value 0

        Set-SynergyVbsConfiguration -State Disable `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        (Get-TestValueState -Path $script:deviceGuardPath -Name 'EnableVirtualizationBasedSecurity').Value | Should -Be 0
        (Get-TestValueState -Path $script:hvciPath -Name 'Enabled').Value | Should -Be 0
    }

    It 'refuses to <State> over policy value <Name> = <Value> and writes nothing' -TestCases @(
        @{ State = 'Disable'; Name = 'EnableVirtualizationBasedSecurity'; Value = 1 }
        @{ State = 'Disable'; Name = 'LsaCfgFlags'; Value = 2 }
        @{ State = 'Disable'; Name = 'ConfigureSystemGuardLaunch'; Value = 1 }
        @{ State = 'Disable'; Name = 'ConfigureKernelShadowStacksLaunch'; Value = 1 }
        @{ State = 'Disable'; Name = 'EnableVirtualizationBasedSecurity'; Value = 7 }
        @{ State = 'Enable'; Name = 'EnableVirtualizationBasedSecurity'; Value = 0 }
        @{ State = 'Enable'; Name = 'HypervisorEnforcedCodeIntegrity'; Value = 0 }
    ) {
        Set-TestDword -Path $script:policyPath -Name $Name -Value $Value

        { Set-SynergyVbsConfiguration -State $State `
                -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath } |
            Should -Throw "*($Name = $Value)*"

        Test-Path -LiteralPath $script:deviceGuardPath | Should -BeFalse
    }

    It 'enables when policy only configures Credential Guard' {
        Set-TestDword -Path $script:policyPath -Name 'LsaCfgFlags' -Value 2

        Set-SynergyVbsConfiguration -State Enable `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        (Get-TestValueState -Path $script:hvciPath -Name 'Enabled').Value | Should -Be 1
    }

    It 'logs a warning and writes nothing over conflicting policy when asked to skip' {
        Set-TestDword -Path $script:policyPath -Name 'EnableVirtualizationBasedSecurity' -Value 1

        Set-SynergyVbsConfiguration -State Disable -SkipWhenPolicyConflicts `
            -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath

        Test-Path -LiteralPath $script:deviceGuardPath | Should -BeFalse
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*EnableVirtualizationBasedSecurity = 1*'
        }
    }

    It 'logs a warning and writes nothing under a UEFI lock when asked to skip, so a locked PC can still install' {
        Set-TestDword -Path $script:deviceGuardPath -Name 'Locked' -Value 1

        { Set-SynergyVbsConfiguration -State Disable -SkipWhenPolicyConflicts `
                -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath } | Should -Not -Throw

        @((Get-Item -LiteralPath $script:deviceGuardPath).GetValueNames()) | Should -Be @('Locked')
        Test-Path -LiteralPath $script:hvciPath | Should -BeFalse
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*not configured to disable*UEFI lock*'
        }
        Should -Invoke Write-SynergySuccess -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'refuses a <Kind> lock value it cannot interpret before writing anything' -TestCases @(
        @{ Kind = 'DWord'; Value = 2; State = 'Enable'; Message = '*unsupported value*' }
        @{ Kind = 'String'; Value = '1'; State = 'Disable'; Message = '*not REG_DWORD*' }
    ) {
        New-Item -Path $script:deviceGuardPath -Force | Out-Null
        Set-ItemProperty -LiteralPath $script:deviceGuardPath -Name 'Locked' -Value $Value -Type $Kind

        { Set-SynergyVbsConfiguration -State $State `
                -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath } |
            Should -Throw $Message

        Get-TestValueState -Path $script:deviceGuardPath -Name 'EnableVirtualizationBasedSecurity' |
            Should -BeNullOrEmpty
    }

    It 'requires Administrator rights before reading or writing anything' {
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Security { throw '[privilege] This operation requires Administrator rights.' }

        { Set-SynergyVbsConfiguration -State Disable `
                -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath } |
            Should -Throw '*requires Administrator*'

        Test-Path -LiteralPath $script:deviceGuardPath | Should -BeFalse
    }
}

Describe 'Test-SynergyVbsChange' {
    BeforeEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
        New-Item -Path $script:testRoot -Force | Out-Null
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'allows <State> when nothing stands in the way' -ForEach @(
        @{ State = 'Enable' }
        @{ State = 'Disable' }
    ) {
        Test-SynergyVbsChange -State $State -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeNullOrEmpty
    }

    It 'names the policy that controls VBS for <State> (<Name> = <Value>)' -ForEach @(
        @{ State = 'Disable'; Name = 'EnableVirtualizationBasedSecurity'; Value = 1 }
        @{ State = 'Disable'; Name = 'LsaCfgFlags'; Value = 2 }
        @{ State = 'Enable'; Name = 'EnableVirtualizationBasedSecurity'; Value = 0 }
        @{ State = 'Enable'; Name = 'HypervisorEnforcedCodeIntegrity'; Value = 0 }
    ) {
        Set-TestDword -Path $script:policyPath -Name $Name -Value $Value

        Test-SynergyVbsChange -State $State -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeExactly "policy under '$script:policyPath' controls it ($Name = $Value)"
    }

    It 'refuses Disable under a UEFI lock on <Key>, but not Enable, which keeps the lock' -ForEach @(
        @{ Key = 'VBS'; Relative = '' }
        @{ Key = 'memory integrity'; Relative = 'Scenarios\HypervisorEnforcedCodeIntegrity' }
    ) {
        $lockPath = if ($Relative) { Join-Path $script:deviceGuardPath $Relative } else { $script:deviceGuardPath }
        Set-TestDword -Path $lockPath -Name 'Locked' -Value 1

        Test-SynergyVbsChange -State Disable -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeExactly "a UEFI lock protects it, and a registry change can't turn it off"
        Test-SynergyVbsChange -State Enable -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeNullOrEmpty
    }

    It 'gives a reason instead of failing when a lock value can''t be read safely' {
        Set-TestDword -Path $script:deviceGuardPath -Name 'Locked' -Value 2

        Test-SynergyVbsChange -State Enable -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeLike "one of its settings can't be read safely (A VBS lock value has an unsupported value*)"
    }

    It 'names the policy first when a lock is set too, as the change itself does' {
        Set-TestDword -Path $script:policyPath -Name 'EnableVirtualizationBasedSecurity' -Value 1
        Set-TestDword -Path $script:deviceGuardPath -Name 'Locked' -Value 1

        Test-SynergyVbsChange -State Disable -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath |
            Should -BeLike 'policy under*'
    }

    It 'only reads' {
        Test-SynergyVbsChange -State Disable -DeviceGuardPath $script:deviceGuardPath -PolicyPath $script:policyPath | Out-Null

        Test-Path -LiteralPath $script:deviceGuardPath | Should -BeFalse
        Test-Path -LiteralPath $script:policyPath | Should -BeFalse
    }
}

Describe 'Get-SynergyVbsConfiguration' {
    It 'reports the current provider state with readable names' {
        Mock Get-CimInstance -ModuleName Synergy.Security -MockWith {
            [pscustomobject]@{
                VirtualizationBasedSecurityStatus = 2
                SecurityServicesConfigured        = @(1, 2, 7)
                SecurityServicesRunning           = @(2)
                RequiredSecurityProperties        = @(0)
                AvailableSecurityProperties       = @(1, 2, 8, 99)
            }
        }

        $report = Get-SynergyVbsConfiguration
        $report.VbsStatus | Should -BeExactly 'Enabled and running'
        @($report.ConfiguredServices) | Should -Be @(
            'Credential Guard'
            'Memory integrity (HVCI)'
            'Hypervisor-Enforced Paging Translation'
        )
        @($report.RunningServices) | Should -Be @('Memory integrity (HVCI)')
        @($report.RequiredProperties) | Should -Be @('None')
        @($report.AvailableProperties) | Should -Be @(
            'Base virtualization support'
            'Secure Boot'
            'APIC virtualization'
            'Unknown (99)'
        )
        Should -Invoke Get-CimInstance -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $ClassName -ceq 'Win32_DeviceGuard' -and $Namespace -ceq 'root\Microsoft\Windows\DeviceGuard'
        }
    }

    It 'fails when the provider does not return exactly one instance' {
        Mock Get-CimInstance -ModuleName Synergy.Security -MockWith { @() }

        { Get-SynergyVbsConfiguration } | Should -Throw '*exactly one Win32_DeviceGuard*'
    }
}

Describe 'Windows Defender state' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        Mock Write-SynergyStep -ModuleName Synergy.Security
        Mock Write-SynergyNote -ModuleName Synergy.Security
        Mock Write-SynergyWarning -ModuleName Synergy.Security
        Mock Wait-SynergyContinue -ModuleName Synergy.Security
        Mock Get-SynergyDefenderPackageInstaller -ModuleName Synergy.Security {
            [pscustomobject]@{ ScriptPath = 'C:\Windows\SynergyModules\Scripts\Entry\Install-SynergyPackage.ps1'; PowerShellPath = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' }
        }
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { 0 }
        Mock Read-SynergyDefenderMenuChoice -ModuleName Synergy.Security { throw 'the menu must not be shown' }
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @() }
        # The core service has its own tests; here it must never reach the PC.
        Mock Set-SynergyDefenderCoreService -ModuleName Synergy.Security
        Mock Test-SynergyDefenderPackagePermanent -ModuleName Synergy.Security { $false }
        Mock Get-SynergyDefenderCoreServiceSnapshot -ModuleName Synergy.Security {
            [pscustomobject]@{ ServicePath = 'HKCU:\Software\SynergyRewriteTest\MDCoreSvc'; Start = 4; TaskEnabled = $false }
        }
        Mock Restore-SynergyDefenderCoreServiceSnapshot -ModuleName Synergy.Security
    }

    It 'refuses to enable Defender before changing anything when Windows keeps the package permanently' {
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }
        Mock Test-SynergyDefenderPackagePermanent -ModuleName Synergy.Security { $true }

        { Set-SynergyDefenderState -State Enable } |
            Should -Throw "Microsoft Defender can't be restored on this Windows installation*Keep Microsoft Defender off, or repair-install Windows*"

        Should -Invoke Wait-SynergyContinue -ModuleName Synergy.Security -Times 0 -Exactly
        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 0 -Exactly
        Should -Invoke Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'puts the core service back as it was when servicing refuses to remove a permanent package' {
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }
        # CBS_E_CANNOT_UNINSTALL, the exit code of a removal refused this way.
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { -2146498523 }

        { Set-SynergyDefenderState -State Enable -Silent } |
            Should -Throw "Microsoft Defender can't be restored on this Windows installation*"

        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter { $State -ceq 'Restored' }
        Should -Invoke Restore-SynergyDefenderCoreServiceSnapshot -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Snapshot.Start -eq 4
        }
    }

    It 'keeps the core service restored for any other failed removal' {
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { 1 }

        { Set-SynergyDefenderState -State Enable -Silent } | Should -Throw '*Package removal failed with exit code 1*'

        Should -Invoke Restore-SynergyDefenderCoreServiceSnapshot -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'reports Enabled without the NoDefender package and Disabled with it' {
        Get-SynergyDefenderState | Should -BeExactly 'Enabled'

        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }
        Get-SynergyDefenderState | Should -BeExactly 'Disabled'
    }

    It 'installs the NoDefender package silently to disable Defender' {
        Set-SynergyDefenderState -State Disable -Silent

        Should -Invoke Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Operation -ceq 'Install' -and $NoInteraction
        }
        Should -Invoke Wait-SynergyContinue -ModuleName Synergy.Security -Times 0 -Exactly
        Should -Invoke Read-SynergyDefenderMenuChoice -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'confirms interactively and removes the package to enable Defender' {
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }

        Set-SynergyDefenderState -State Enable

        Should -Invoke Wait-SynergyContinue -ModuleName Synergy.Security -Times 1 -Exactly
        Should -Invoke Write-SynergyWarning -ModuleName Synergy.Security -Times 0 -Exactly
        Should -Invoke Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Operation -ceq 'Uninstall' -and -not $NoInteraction
        }
    }

    It 'shows the menu for the current state and the warning, then returns the choice without changing anything' {
        Mock Read-SynergyDefenderMenuChoice -ModuleName Synergy.Security { 'Disable' }

        Read-SynergyDefenderStateChoice | Should -BeExactly 'Disable'

        Should -Invoke Read-SynergyDefenderMenuChoice -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $CurrentState -ceq 'Enabled'
        }
        Should -Invoke Write-SynergyWarning -ModuleName Synergy.Security -Times 1 -Exactly
        Should -Invoke Wait-SynergyContinue -ModuleName Synergy.Security -Times 1 -Exactly
        Should -Invoke Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'changes nothing when Defender is already in the requested state' {
        Set-SynergyDefenderState -State Enable -Silent

        Should -Invoke Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security -Times 0 -Exactly
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Message -like '*already enabled*'
        }
    }

    It 'propagates a failing package installer exit code' {
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { 7 }

        { Set-SynergyDefenderState -State Disable -Silent } | Should -Throw '*Package installation failed with exit code 7*'
        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'turns the core service off only after the package removed Defender' {
        $script:defenderOrder = [Collections.Generic.List[string]]::new()
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { $script:defenderOrder.Add("package:$Operation"); 0 }
        Mock Set-SynergyDefenderCoreService -ModuleName Synergy.Security { $script:defenderOrder.Add("core:$State") }

        Set-SynergyDefenderState -State Disable -Silent

        @($script:defenderOrder) | Should -Be @('package:Install', 'core:Removed')
    }

    It 'puts the core service back before the package comes off, while Defender is still removed' {
        $script:defenderOrder = [Collections.Generic.List[string]]::new()
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @('Z-Atlas-NoDefender-Package~amd64~~1.0.0.0') }
        Mock Invoke-SynergyDefenderPackageInstaller -ModuleName Synergy.Security { $script:defenderOrder.Add("package:$Operation"); 0 }
        Mock Set-SynergyDefenderCoreService -ModuleName Synergy.Security { $script:defenderOrder.Add("core:$State") }

        Set-SynergyDefenderState -State Enable -Silent

        @($script:defenderOrder) | Should -Be @('core:Restored', 'package:Uninstall')
    }

    It 'leaves the core service alone when Defender is already in the requested state' {
        Set-SynergyDefenderState -State Enable -Silent

        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 0 -Exactly
    }
}

Describe 'Set-SynergyDefenderCoreService' {
    BeforeAll {
        $script:coreServicePath = "$script:testRoot\MDCoreSvc"
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        # The New-ScheduledTask* constructors only build the task's objects; registering
        # it is the one call that would reach the scheduler.
        $script:registeredTasks = [Collections.Generic.List[object]]::new()
        Mock Register-ScheduledTask -ModuleName Synergy.Security {
            $script:registeredTasks.Add([pscustomobject]@{
                    TaskName = $TaskName; Principal = $Principal; Action = $Action; Trigger = $Trigger; Force = $Force
                })
        }
        Mock Remove-SynergyScheduledTask -ModuleName Synergy.Security
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'defers MDCoreSvc disable to a SYSTEM task that records state before self-deleting' {
        Set-SynergyDefenderCoreService -State Removed -ServicePath $script:coreServicePath

        @($script:registeredTasks).Count | Should -Be 1
        $script:registered = $script:registeredTasks[0]
        $script:registered.TaskName | Should -BeExactly 'SynergyDisableMDCoreSvc'
        $script:registered.Force | Should -BeTrue
        $script:registered.Principal.UserId | Should -BeExactly 'SYSTEM'
        @($script:registered.Trigger)[0].CimClass.CimClassName | Should -BeExactly 'MSFT_TaskBootTrigger'
        $script:registered.Action.Execute | Should -BeExactly 'cmd'

        $argument = [string]$script:registered.Action.Arguments
        $regAddIndex = $argument.IndexOf(
            'reg add "HKLM\SYSTEM\CurrentControlSet\Services\MDCoreSvc"',
            [StringComparison]::Ordinal
        )
        $deleteIndex = $argument.IndexOf(
            "schtasks /delete /tn `"$($script:registered.TaskName)`"",
            [StringComparison]::Ordinal
        )
        $regAddIndex | Should -BeGreaterThan -1
        $deleteIndex | Should -BeGreaterThan $regAddIndex
        $argument.Substring($regAddIndex, $deleteIndex - $regAddIndex) | Should -Match '&&'
        Should -Invoke Remove-SynergyScheduledTask -ModuleName Synergy.Security -Times 0 -Exactly
        Test-Path -LiteralPath $script:coreServicePath | Should -BeFalse
    }

    It 'drops a pending removal task and puts back the automatic start a removal turned off' {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value 4

        Set-SynergyDefenderCoreService -State Restored -ServicePath $script:coreServicePath

        Should -Invoke Remove-SynergyScheduledTask -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\SynergyDisableMDCoreSvc' -and $IgnoreMissing
        }
        $start = Get-TestValueState -Path $script:coreServicePath -Name 'Start'
        $start.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord)
        $start.Value | Should -Be 2
        @($script:registeredTasks).Count | Should -Be 0
    }

    It 'leaves a start type that Synergy didn''t turn off: <Case>' -ForEach @(
        @{ Case = 'manual start'; Value = 3 }
        @{ Case = 'automatic start'; Value = 2 }
    ) {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value $Value

        Set-SynergyDefenderCoreService -State Restored -ServicePath $script:coreServicePath

        (Get-TestValueState -Path $script:coreServicePath -Name 'Start').Value | Should -Be $Value
    }

    It 'changes nothing on a Windows without the core service' {
        { Set-SynergyDefenderCoreService -State Restored -ServicePath $script:coreServicePath } | Should -Not -Throw

        Test-Path -LiteralPath $script:coreServicePath | Should -BeFalse
        Should -Invoke Remove-SynergyScheduledTask -ModuleName Synergy.Security -Times 1 -Exactly
    }
}

Describe 'Test-SynergyDefenderPackagePermanent' {
    BeforeAll {
        $script:permanentCbsPath = 'Software\SynergyRewriteTest\Cbs\Packages'

        function Set-TestCbsPackage {
            param([string]$Key, [int]$CurrentState = 112, $OwnerState)
            $package = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey("$script:permanentCbsPath\$Key")
            try {
                $package.SetValue('CurrentState', $CurrentState, [Microsoft.Win32.RegistryValueKind]::DWord)
                if ($null -ne $OwnerState) {
                    $owners = $package.CreateSubKey('Owners')
                    try { $owners.SetValue($Key, [int]$OwnerState, [Microsoft.Win32.RegistryValueKind]::DWord) }
                    finally { $owners.Dispose() }
                }
            }
            finally { $package.Dispose() }
        }

        function Test-TestPackagePermanent {
            Test-SynergyDefenderPackagePermanent -BaseKey ([Microsoft.Win32.Registry]::CurrentUser) -PackagesPath $script:permanentCbsPath
        }
    }

    BeforeEach {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\SynergyRewriteTest\Cbs', $false)
    }

    AfterAll {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\SynergyRewriteTest\Cbs', $false)
    }

    It 'reads <Case> as <Expected>' -ForEach @(
        @{ Case = 'an owner that installed it'; CurrentState = 112; OwnerState = 0x00020070; Expected = $false }
        @{ Case = 'an owner that keeps it permanently'; CurrentState = 112; OwnerState = 0x00020080; Expected = $true }
        @{ Case = 'the permanent CurrentState'; CurrentState = 128; OwnerState = $null; Expected = $true }
        @{ Case = 'no owners'; CurrentState = 112; OwnerState = $null; Expected = $false }
    ) {
        Set-TestCbsPackage -Key 'Z-Atlas-NoDefender-Package~31bf3856ad364e35~amd64~~5.0.0.0' -CurrentState $CurrentState -OwnerState $OwnerState

        Test-TestPackagePermanent | Should -Be $Expected
    }

    It 'ignores other packages and reads no packages as not permanent' {
        Test-TestPackagePermanent | Should -BeFalse
        Set-TestCbsPackage -Key 'Z-Atlas-NoTelemetry-Package~31bf3856ad364e35~amd64~~5.0.0.0' -CurrentState 128 -OwnerState 0x00020080

        Test-TestPackagePermanent | Should -BeFalse
    }
}

Describe 'Restore-SynergyDefenderCoreServiceSnapshot' {
    BeforeAll {
        $script:coreServicePath = "$script:testRoot\MDCoreSvc"
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        Mock Set-SynergyDefenderCoreService -ModuleName Synergy.Security
        $script:coreTaskState = 'Missing'
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.Security { $script:coreTaskState }
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'puts back the start type and the startup task a restore took away' {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value 4
        $script:coreTaskState = 'Enabled'
        $snapshot = Get-SynergyDefenderCoreServiceSnapshot -ServicePath $script:coreServicePath
        $snapshot.Start | Should -Be 4
        $snapshot.TaskEnabled | Should -BeTrue
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value 2

        Restore-SynergyDefenderCoreServiceSnapshot -Snapshot $snapshot

        (Get-TestValueState -Path $script:coreServicePath -Name 'Start').Value | Should -Be 4
        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $State -ceq 'Removed' -and $ServicePath -ceq $script:coreServicePath
        }
    }

    It 'changes nothing that the restore left as it was' {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value 3
        $snapshot = Get-SynergyDefenderCoreServiceSnapshot -ServicePath $script:coreServicePath

        Restore-SynergyDefenderCoreServiceSnapshot -Snapshot $snapshot

        (Get-TestValueState -Path $script:coreServicePath -Name 'Start').Value | Should -Be 3
        Should -Invoke Set-SynergyDefenderCoreService -ModuleName Synergy.Security -Times 0 -Exactly
    }
}

Describe 'Test-SynergyDefenderCoreServiceRemoved' {
    BeforeAll {
        $script:coreServicePath = "$script:testRoot\MDCoreSvc"
    }

    BeforeEach {
        $script:coreTaskState = 'Missing'
        Mock Get-SynergyScheduledTaskState -ModuleName Synergy.Security { $script:coreTaskState }
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    AfterEach {
        Remove-Item -Path $script:testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'has nothing to do on a Windows without the core service' {
        Test-SynergyDefenderCoreServiceRemoved -ServicePath $script:coreServicePath | Should -BeTrue

        Should -Invoke Get-SynergyScheduledTaskState -ModuleName Synergy.Security -Times 0 -Exactly
        Test-Path -LiteralPath $script:coreServicePath | Should -BeFalse
    }

    It 'has nothing to do once the service is off' {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value 4

        Test-SynergyDefenderCoreServiceRemoved -ServicePath $script:coreServicePath | Should -BeTrue

        Should -Invoke Get-SynergyScheduledTaskState -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'gives <Expected> for a service that still starts (<Start>) while the task is <Task>' -ForEach @(
        @{ Start = 2; Task = 'Missing'; Expected = $false }
        @{ Start = 3; Task = 'Disabled'; Expected = $false }
        @{ Start = 2; Task = 'Enabled'; Expected = $true }
    ) {
        Set-TestDword -Path $script:coreServicePath -Name 'Start' -Value $Start
        $script:coreTaskState = $Task

        Test-SynergyDefenderCoreServiceRemoved -ServicePath $script:coreServicePath | Should -Be $Expected

        Should -Invoke Get-SynergyScheduledTaskState -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Path -ceq '\SynergyDisableMDCoreSvc'
        }
        (Get-TestValueState -Path $script:coreServicePath -Name 'Start').Value | Should -Be $Start
    }
}

Describe 'Windows Defender package installer boundary' {
    It 'resolves the installer only beneath the Synergy modules root' {
        $script:defenderModulesRoot = Join-Path $TestDrive 'SynergyModules'
        $entryRoot = New-Item -ItemType Directory -Path (Join-Path $script:defenderModulesRoot 'Scripts\Entry') -Force
        $expectedScript = Join-Path $entryRoot.FullName 'Install-SynergyPackage.ps1'
        Mock Get-SynergyContext -ModuleName Synergy.Security { [pscustomobject]@{ SynergyModulesPath = $script:defenderModulesRoot } }

        { InModuleScope Synergy.Security { Get-SynergyDefenderPackageInstaller } } | Should -Throw '*Install-SynergyPackage.ps1*missing*'

        Set-Content -LiteralPath $expectedScript -Value '' -Encoding Ascii
        $installer = InModuleScope Synergy.Security { Get-SynergyDefenderPackageInstaller }
        $installer.ScriptPath | Should -BeExactly $expectedScript
        [IO.File]::Exists($installer.PowerShellPath) | Should -BeTrue
    }

    It 'runs the installer through Windows PowerShell with the package pattern and returns its exit code' {
        $script:defenderCallRecord = Join-Path $TestDrive 'installer-call.txt'
        $fakeInstaller = Join-Path $TestDrive 'Install-SynergyPackage.ps1'
        @"
param([string[]]`$InstallPackages, [string[]]`$UninstallPackages, [switch]`$NoInteraction)
Set-Content -LiteralPath '$script:defenderCallRecord' -Value @(
    "install=`$(`$InstallPackages -join '|')"
    "uninstall=`$(`$UninstallPackages -join '|')"
    "nointeraction=`$NoInteraction"
)
exit 3
"@ | Set-Content -LiteralPath $fakeInstaller -Encoding UTF8
        $installer = [pscustomobject]@{
            ScriptPath     = $fakeInstaller
            PowerShellPath = Join-Path $PSHOME 'powershell.exe'
        }

        $exitCode = InModuleScope Synergy.Security {
            Invoke-SynergyDefenderPackageInstaller -Operation Uninstall -Installer $i -NoInteraction
        } -Parameters @{ i = $installer }

        $exitCode | Should -Be 3
        Get-Content -LiteralPath $script:defenderCallRecord | Should -Be @(
            'install='
            'uninstall=*Z-Atlas-NoDefender-Package*'
            'nointeraction=True'
        )
    }

    It 'returns only the exit code of a silent installer that prints, and logs what it printed' {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        $fakeInstaller = Join-Path $TestDrive 'Install-SynergyPackage-Printing.ps1'
        @(
            'param([string[]]$InstallPackages, [string[]]$UninstallPackages, [switch]$NoInteraction)'
            "Write-Host ''"
            "Write-Host 'The package change completed.'"
            "Write-Output 'pipeline line'"
            "[Console]::Error.WriteLine('stderr line')"
            'exit 0'
        ) | Set-Content -LiteralPath $fakeInstaller -Encoding UTF8
        $installer = [pscustomobject]@{ ScriptPath = $fakeInstaller; PowerShellPath = Join-Path $PSHOME 'powershell.exe' }

        # The toggle engine runs companions with Stop, under which redirected stderr throws.
        $exitCode = InModuleScope Synergy.Security {
            $ErrorActionPreference = 'Stop'
            Invoke-SynergyDefenderPackageInstaller -Operation Install -Installer $i -NoInteraction
        } -Parameters @{ i = $installer }

        ($exitCode -is [int]) | Should -BeTrue
        $exitCode | Should -Be 0
        foreach ($line in @('The package change completed.', 'pipeline line', 'stderr line')) {
            Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
                $Message -ceq "Package installer: $line"
            }
        }
    }

    It 'completes a silent Defender change whose installer prints before it exits 0' {
        Mock Write-SynergyLog -ModuleName Synergy.Security
        Mock Get-SynergyDefenderPackageNames -ModuleName Synergy.Security { @() }
        Mock Set-SynergyDefenderCoreService -ModuleName Synergy.Security
        $script:printingInstaller = Join-Path $TestDrive 'Install-SynergyPackage-Done.ps1'
        @(
            'param([string[]]$InstallPackages, [string[]]$UninstallPackages, [switch]$NoInteraction)'
            "Write-Host ''"
            "Write-Host 'The package change completed.'"
            'exit 0'
        ) | Set-Content -LiteralPath $script:printingInstaller -Encoding UTF8
        Mock Get-SynergyDefenderPackageInstaller -ModuleName Synergy.Security {
            [pscustomobject]@{ ScriptPath = $script:printingInstaller; PowerShellPath = Join-Path $PSHOME 'powershell.exe' }
        }

        { Set-SynergyDefenderState -State Disable -Silent } | Should -Not -Throw
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Message -like 'Windows Defender Disable requested*'
        }
    }

    It 'gives an interactive installer the console and returns its exit code' {
        $callRecord = Join-Path $TestDrive 'interactive-installer-call.txt'
        $fakeInstaller = Join-Path $TestDrive 'Install-SynergyPackage-Interactive.ps1'
        # What it prints must reach the console, not join the returned exit code.
        @"
param([string[]]`$InstallPackages, [string[]]`$UninstallPackages, [switch]`$NoInteraction)
Set-Content -LiteralPath '$callRecord' -Value @(
    "install=`$(`$InstallPackages -join '|')"
    "nointeraction=`$NoInteraction"
)
Write-Host 'Restart now? ' -NoNewline
Write-Output 'pipeline line'
exit 5
"@ | Set-Content -LiteralPath $fakeInstaller -Encoding UTF8
        $installer = [pscustomobject]@{ ScriptPath = $fakeInstaller; PowerShellPath = Join-Path $PSHOME 'powershell.exe' }

        $exitCode = InModuleScope Synergy.Security {
            Invoke-SynergyDefenderPackageInstaller -Operation Install -Installer $i
        } -Parameters @{ i = $installer }

        ($exitCode -is [int]) | Should -BeTrue
        $exitCode | Should -Be 5
        Get-Content -LiteralPath $callRecord | Should -Be @(
            'install=*Z-Atlas-NoDefender-Package*'
            'nointeraction=False'
        )
    }
}

Describe 'Repair-SynergyWindowsTempPermissions' {
    BeforeAll {
        # What each rule grants, not the SDDL text: on CI's runner, signed in as the
        # built-in Administrator, a descendant's inherited rule came back marked explicit
        # with the same access. A write that reached descendants would change the grants.
        function Get-AccessGrant([string]$Path) {
            @((Get-Acl -LiteralPath $Path).Access | ForEach-Object {
                    '{0}|{1}|{2}|{3}|{4}' -f $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value,
                    [int]$_.FileSystemRights, $_.AccessControlType, $_.InheritanceFlags, $_.PropagationFlags
                } | Sort-Object)
        }
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Security
    }

    AfterEach {
        # The default TEMP rule set grants the test user no read access; hand the
        # directory back to the current user so the test drive can be cleaned.
        if ($script:aclTarget -and (Test-Path -LiteralPath $script:aclTarget)) {
            $acl = Get-Acl -LiteralPath $script:aclTarget
            $acl.SetAccessRuleProtection($false, $false)
            foreach ($rule in @($acl.Access)) {
                [void]$acl.RemoveAccessRuleSpecific($rule)
            }
            $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                        [Security.Principal.WindowsIdentity]::GetCurrent().User,
                        [Security.AccessControl.FileSystemRights]::FullControl,
                        ([Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit),
                        [Security.AccessControl.PropagationFlags]::None,
                        [Security.AccessControl.AccessControlType]::Allow)))
            (New-Object IO.DirectoryInfo($script:aclTarget)).SetAccessControl($acl)
            $script:aclTarget = $null
        }
    }

    It 'replaces only the directory DACL, with exactly the four default TEMP rules' {
        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'TempRoot') -Force
        $script:aclTarget = $target.FullName
        $subdirectory = New-Item -ItemType Directory -Path (Join-Path $target.FullName 'existing') -Force
        $descendants = @(
            (New-Item -ItemType File -Path (Join-Path $target.FullName 'existing.txt') -Force).FullName
            $subdirectory.FullName
            (New-Item -ItemType File -Path (Join-Path $subdirectory.FullName 'nested.txt') -Force).FullName
        )
        $descendantGrants = @($descendants | ForEach-Object { , (Get-AccessGrant $_) })

        InModuleScope Synergy.Security { Set-SynergyWindowsTempRootAcl -Path $p } -Parameters @{ p = $target.FullName }

        $acl = Get-Acl -LiteralPath $target.FullName
        $acl.AreAccessRulesProtected | Should -BeTrue
        $rules = @($acl.Access)
        $rules.Count | Should -Be 4
        @($rules | ForEach-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value } | Sort-Object) |
            Should -Be @('S-1-3-0', 'S-1-5-18', 'S-1-5-32-544', 'S-1-5-32-545')
        $users = $rules | Where-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -ceq 'S-1-5-32-545' }
        [int]$users.FileSystemRights | Should -Be ([int](
                [Security.AccessControl.FileSystemRights]::Synchronize -bor
                [Security.AccessControl.FileSystemRights]::WriteData -bor
                [Security.AccessControl.FileSystemRights]::AppendData -bor
                [Security.AccessControl.FileSystemRights]::ExecuteFile))
        $users.InheritanceFlags | Should -Be ([Security.AccessControl.InheritanceFlags]::ContainerInherit)
        $creatorOwner = $rules | Where-Object { $_.IdentityReference.Translate([Security.Principal.SecurityIdentifier]).Value -ceq 'S-1-3-0' }
        $creatorOwner.PropagationFlags | Should -Be ([Security.AccessControl.PropagationFlags]::InheritOnly)
        # Descendants keep their own DACLs: rewriting them would be the privileged walk of a
        # user-writable tree that the repair avoids. The repair is also idempotent.
        foreach ($index in 0..($descendants.Count - 1)) {
            Get-AccessGrant $descendants[$index] | Should -Be $descendantGrants[$index] -Because $descendants[$index]
        }
        { InModuleScope Synergy.Security { Set-SynergyWindowsTempRootAcl -Path $p } -Parameters @{ p = $target.FullName } } |
            Should -Not -Throw
    }

    It 'keeps the Windows reason when the TEMP DACL cannot be written' {
        Initialize-SynergyNativeType
        $security = New-Object Security.AccessControl.DirectorySecurity
        $security.SetAccessRuleProtection($true, $false)
        $missing = Join-Path $TestDrive 'missing\nested'

        { [Synergy.Native.DirectoryDacl]::SetProtected($missing, $security) } |
            Should -Throw "*Setting the DACL of '$([WildcardPattern]::Escape($missing))' failed: *(Win32 error 3).*"
    }

    It 'requires Administrator rights before touching the Windows TEMP directory' {
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Security { throw '[privilege] This operation requires Administrator rights.' }
        Mock Set-SynergyWindowsTempRootAcl -ModuleName Synergy.Security

        { Repair-SynergyWindowsTempPermissions } | Should -Throw '*requires Administrator*'

        Should -Invoke Set-SynergyWindowsTempRootAcl -ModuleName Synergy.Security -Times 0 -Exactly
    }

    It 'repairs exactly the fixed Windows TEMP root' {
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Security
        Mock Set-SynergyWindowsTempRootAcl -ModuleName Synergy.Security

        Repair-SynergyWindowsTempPermissions

        $expected = Join-Path ([Environment]::GetFolderPath('Windows')) 'Temp'
        Should -Invoke Set-SynergyWindowsTempRootAcl -ModuleName Synergy.Security -Times 1 -Exactly -ParameterFilter {
            $Path -eq $expected
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -Times 1 -Exactly
    }
}

Describe 'Security toggle companions' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Write-SynergyNote -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
    }

    It 'ToggleDefender asks for the state only in an interactive administrator window' {
        Mock Set-SynergyDefenderState -ModuleName Synergy.Toggles
        Mock Read-SynergyDefenderStateChoice -ModuleName Synergy.Toggles { 'Disable' }

        Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName 'Select-SynergyDefenderToggleState' `
            -Toggle (New-ToggleContext -Name 'ToggleDefender' -State 'Run' -Silent $false) | Should -BeExactly 'Disable'
        { Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName 'Select-SynergyDefenderToggleState' `
                -Toggle (New-ToggleContext -Name 'ToggleDefender' -State 'Run' -Silent $true) } |
            Should -Throw '*interactive window*'
        Should -Invoke Set-SynergyDefenderState -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'ToggleDefender applies the chosen <Chosen> state silently inside the broker, then records <Option>' -TestCases @(
        @{ Chosen = 'Disable'; Companion = 'Disable-SynergyDefenderToggle'; Option = 'defender-disable' }
        @{ Chosen = 'Enable'; Companion = 'Enable-SynergyDefenderToggle'; Option = 'defender-enable' }
    ) {
        $script:defenderOrder = [Collections.Generic.List[string]]::new()
        Mock Set-SynergyDefenderState -ModuleName Synergy.Toggles { $script:defenderOrder.Add('state') }
        Mock Set-SynergyStateChoice -ModuleName Synergy.Toggles { $script:defenderOrder.Add("choice:$Option") }
        $script:defenderState = $Chosen

        Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName $Companion `
            -Toggle (New-ToggleContext -Name 'ToggleDefender' -State $Chosen -Silent $true)
        Should -Invoke Set-SynergyDefenderState -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Set-SynergyDefenderState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Silent -and $State -ceq $script:defenderState
        }
        @($script:defenderOrder) | Should -Be @('state', "choice:$Option")
        Should -Invoke Set-SynergyStateChoice -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { -not $Absent }
    }

    It 'ToggleDefender records nothing when the package change fails' {
        Mock Set-SynergyDefenderState -ModuleName Synergy.Toggles { throw 'Package installation failed with exit code 7.' }
        Mock Set-SynergyStateChoice -ModuleName Synergy.Toggles

        { Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName 'Disable-SynergyDefenderToggle' `
                -Toggle (New-ToggleContext -Name 'ToggleDefender' -State 'Disable' -Silent $true) } |
            Should -Throw '*exit code 7*'
        Should -Invoke Set-SynergyStateChoice -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'ToggleDefender still succeeds, with a warning, when Defender changed but the record can''t be written' {
        Mock Set-SynergyDefenderState -ModuleName Synergy.Toggles
        Mock Set-SynergyStateChoice -ModuleName Synergy.Toggles { throw 'Timed out waiting for the Synergy state-document lock.' }

        { Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName 'Enable-SynergyDefenderToggle' `
                -Toggle (New-ToggleContext -Name 'ToggleDefender' -State 'Enable' -Silent $true) } |
            Should -Not -Throw
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like "Couldn't record 'defender-enable'*lock*"
        }
    }

    It 'VbsState replays <State> only while <Case>' -ForEach @(
        @{ State = 'Disable'; Case = 'nothing on the PC refuses it'; Reason = $null; Expected = $true; Log = $null }
        @{ State = 'Disable'; Case = 'policy controls VBS'; Reason = "policy under 'HKLM:\x' controls it (EnableVirtualizationBasedSecurity = 1)"; Expected = $false
            Log = "VBS can't be turned off: policy under 'HKLM:\x' controls it (EnableVirtualizationBasedSecurity = 1)." }
        @{ State = 'Enable'; Case = 'policy controls VBS'; Reason = "policy under 'HKLM:\x' controls it (EnableVirtualizationBasedSecurity = 0)"; Expected = $false
            Log = "VBS can't be turned on: policy under 'HKLM:\x' controls it (EnableVirtualizationBasedSecurity = 0)." }
    ) {
        $script:vbsReason = $Reason
        $script:vbsRequested = $State
        $script:vbsLog = $Log
        Mock Test-SynergyVbsChange -ModuleName Synergy.Toggles { $script:vbsReason }

        Invoke-CompanionFunction -Definition $script:VbsState -FunctionName 'Test-SynergyVbsStateReplayApplicable' `
            -Toggle (New-ToggleContext -Name 'VbsState' -State $State) | Should -Be $Expected
        Should -Invoke Test-SynergyVbsChange -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $State -ceq $script:vbsRequested }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times ([int](-not $Expected)) -Exactly -ParameterFilter {
            $Message -ceq $script:vbsLog
        }
    }

    It 'VbsState declares the replay check for both of its states' {
        foreach ($stateName in @('Disable', 'Enable')) {
            [string]$script:VbsState['States'][$stateName]['ReplayApplicable'] |
                Should -BeExactly 'Test-SynergyVbsStateReplayApplicable' -Because $stateName
        }
    }

    Context 'an update replaying a recorded VbsState choice' {
        BeforeAll {
            $script:vbsReplayRoot = "$script:testRoot\VbsReplay\Services"
        }

        BeforeEach {
            Mock Assert-SynergyPrivilege -ModuleName Synergy.Toggles
            Mock Set-SynergyVbsConfiguration -ModuleName Synergy.Toggles
            Remove-Item -Path "$script:testRoot\VbsReplay" -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -Path "$script:vbsReplayRoot\VbsState" -Force | Out-Null
            New-ItemProperty -LiteralPath "$script:vbsReplayRoot\VbsState" -Name 'state' -Value 0 -PropertyType DWord | Out-Null
        }

        AfterEach {
            Remove-Item -Path "$script:testRoot\VbsReplay" -Recurse -Force -ErrorAction SilentlyContinue
        }

        It 'clears a record that a UEFI lock now refuses, instead of failing the update' {
            Mock Test-SynergyVbsChange -ModuleName Synergy.Toggles { "a UEFI lock protects it, and a registry change can't turn it off" }

            { Invoke-SynergyToggleReapply -StateRoot $script:vbsReplayRoot -TogglesRoot $script:ShippedTogglesRoot } | Should -Not -Throw

            Should -Invoke Set-SynergyVbsConfiguration -ModuleName Synergy.Toggles -Times 0 -Exactly
            Get-SynergyToggleState -Name VbsState -StateRoot $script:vbsReplayRoot | Should -BeNullOrEmpty
            Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
                $Message -like "Toggle 'VbsState' state 'Disable' is no longer applicable.*"
            }
        }

        It 'replays and keeps a record nothing refuses' {
            Mock Test-SynergyVbsChange -ModuleName Synergy.Toggles { $null }

            Invoke-SynergyToggleReapply -StateRoot $script:vbsReplayRoot -TogglesRoot $script:ShippedTogglesRoot

            Should -Invoke Set-SynergyVbsConfiguration -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
                $State -ceq 'Disable' -and -not $SkipWhenPolicyConflicts
            }
            (Get-SynergyToggleState -Name VbsState -StateRoot $script:vbsReplayRoot).State | Should -Be 0
        }
    }

    It 'ToggleDefender refuses a silent request for its public state, which has no choice to apply' {
        Mock Set-SynergyDefenderState -ModuleName Synergy.Toggles

        { Invoke-CompanionFunction -Definition $script:ToggleDefender -FunctionName 'Invoke-SynergyDefenderToggle' `
                -Toggle (New-ToggleContext -Name 'ToggleDefender' -State 'Run' -Silent $true) } |
            Should -Throw '*interactive window*'
        Should -Invoke Set-SynergyDefenderState -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'FixErrors2502and2503 explains the repair in the administrator window before the silent broker runs' {
        $selector = [string]$script:FixErrors2502and2503['States']['Run']['InteractiveState']
        $selector | Should -BeExactly 'Show-SynergyWindowsTempRepairNote' `
            -Because 'the repair runs in the silent TrustedInstaller broker, so only an InteractiveState can show the note'
        Invoke-CompanionFunction -Definition $script:FixErrors2502and2503 -FunctionName $selector `
            -Toggle (New-ToggleContext -Name 'FixErrors2502and2503' -State 'Run' -Silent $false) | Should -BeExactly 'Run'
        Should -Invoke Write-SynergyNote -ModuleName Synergy.Toggles -Times 1 -Exactly
        { Invoke-CompanionFunction -Definition $script:FixErrors2502and2503 -FunctionName $selector `
                -Toggle (New-ToggleContext -Name 'FixErrors2502and2503' -State 'Run' -Silent $true) } |
            Should -Throw '*interactive window*'
    }
}

Describe 'disable-core-isolation install tweak' {
    It 'runs only when the user chose it' {
        (Import-PowerShellDataFile -LiteralPath $script:TweakPath).Option | Should -BeExactly 'disable-core-isolation' `
            -Because 'without the option gate every install would turn off VBS and memory integrity'
    }

    It 'finishes without changes when policy keeps VBS on' {
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Security
        Mock Write-SynergyLog -ModuleName Synergy.Security
        Mock Import-SynergyModule {}
        Mock Get-SynergyContext { [pscustomobject]@{ IsUpgrade = $false } }
        Mock Get-SynergyVbsDwordState -ModuleName Synergy.Security -ParameterFilter { $Name -eq 'EnableVirtualizationBasedSecurity' } {
            [pscustomobject]@{ Exists = $Path -like '*Policies*'; Value = 1 }
        }
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Security { throw 'The tweak wrote a value.' }

        & ($script:TweakPath -replace '\.psd1$', '.ps1')

        Should -Invoke Write-SynergyLog -ModuleName Synergy.Security -ParameterFilter { $Level -eq 'Warning' }
    }

    It 'keeps a VBS choice recorded since the install on an update, but not on a fresh install: upgrade=<Upgrade>' -ForEach @(
        @{ Upgrade = $true; Expected = 0; ExpectedLog = 1 }
        @{ Upgrade = $false; Expected = 1; ExpectedLog = 0 }
    ) {
        Mock Import-SynergyModule {}
        Mock Get-SynergyContext { [pscustomobject]@{ IsUpgrade = $Upgrade } }
        # Enable VBS.cmd was run after installing with VBS off. Only the VbsState record
        # exists, so a lookup under any other name finds nothing.
        Mock Get-SynergyToggleState { $null }
        Mock Get-SynergyToggleState -ParameterFilter { $Name -ceq 'VbsState' } {
            [pscustomobject]@{ Name = 'VbsState'; State = 1 }
        }
        Mock Write-SynergyLog {}
        Mock Set-SynergyVbsConfiguration {}

        & ($script:TweakPath -replace '\.psd1$', '.ps1')

        Should -Invoke Set-SynergyVbsConfiguration -Times $Expected -Exactly
        Should -Invoke Set-SynergyVbsConfiguration -Times $Expected -Exactly -ParameterFilter {
            $State -ceq 'Disable' -and $SkipWhenPolicyConflicts
        }
        Should -Invoke Write-SynergyLog -Times $ExpectedLog -Exactly -ParameterFilter {
            $Message -like '*recorded VbsState choice*'
        }
    }

    It 'disables VBS on an update when no VbsState choice is recorded' {
        Mock Import-SynergyModule {}
        Mock Get-SynergyContext { [pscustomobject]@{ IsUpgrade = $true } }
        Mock Get-SynergyToggleState { $null }
        Mock Set-SynergyVbsConfiguration {}

        & ($script:TweakPath -replace '\.psd1$', '.ps1')

        Should -Invoke Set-SynergyVbsConfiguration -Times 1 -Exactly -ParameterFilter {
            $State -ceq 'Disable' -and $SkipWhenPolicyConflicts
        }
    }
}
