Describe 'Upgrade registry choice preservation' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
        . (Join-Path $script:SynergyTestScriptsRoot 'Modules\Synergy.Tweaks\Domain\Invoke.ps1')
        function Get-SynergyToggleDefinition { param($Name) throw "Test must provide a definition for '$Name'." }
    }
    It 'keeps new policy entries and excludes an existing toggle target across path spellings' {
        Mock Get-SynergyToggleDefinition { @{ States = @{ Enabled = @{ StateValue = 1; Registry = @(@{ Path = 'HKCU:\\Software\\Example'; Name = 'Choice'; Data = 1 }) } } } }
        $entries = @(
            @{ Path = 'HKCU\Software\Example'; Name = 'Choice'; Type = 'DWord'; Data = 0 }
            @{ Path = 'HKLM\Software\Example'; Name = 'NewPolicy'; Type = 'DWord'; Data = 1 }
        )
        $result = @(Get-SynergyUpgradeRegistryEntries -Entries $entries -Records @{ Example = 1 })
        $result.Count | Should -Be 1
        $result[0].Name | Should -BeExactly 'NewPolicy'
    }
    It 'preserves a chosen value when a default would delete its parent key' {
        Mock Get-SynergyToggleDefinition { @{ States = @{ Enabled = @{ StateValue = 1; Registry = @(@{ Path = 'HKCU\Software\Example\Child'; Name = 'Choice'; Data = 1 }) } } } }
        $entries = @(
            @{ Path = 'HKCU\Software\Example'; Operation = 'DeleteKey' }
            @{ Path = 'HKCU\Software\ExampleSibling'; Operation = 'DeleteKey' }
        )
        $result = @(Get-SynergyUpgradeRegistryEntries -Entries $entries -Records @{ Example = 1 })
        $result.Count | Should -Be 1
        $result[0].Path | Should -BeExactly 'HKCU\Software\ExampleSibling'
    }
    It 'does not recreate descendants of a key owned by a chosen toggle' {
        Mock Get-SynergyToggleDefinition { @{ States = @{ Disabled = @{ StateValue = 0; Registry = @(@{ Path = 'HKCU\Software\Example'; Operation = 'DeleteKey' }) } } } }
        $entries = @(@{ Path = 'HKCU\Software\Example\Child'; Name = 'Value'; Type = 'DWord'; Data = 1 })
        @(Get-SynergyUpgradeRegistryEntries -Entries $entries -Records @{ Example = 0 }).Count | Should -Be 0
    }
    It 'honors an explicit unlock override instead of restoring a restrictive policy' {
        Mock Get-SynergyToggleDefinition { @{ States = @{ Enabled = @{ StateValue = 1 } } } }
        $entries = @(@{ Path = 'HKLM\Software\Example'; Name = 'Policy'; Type = 'DWord'; Data = 1; VerifyWithToggle = @{Name='Example';State=1;Operation='Delete'} })
        $result = @(Get-SynergyUpgradeRegistryEntries -Entries $entries -Records @{ Example = 1 })
        $result[0].Operation | Should -BeExactly 'Delete'
        $result[0].ContainsKey('Data') | Should -BeFalse
        $entries[0].Data | Should -Be 1
    }
    It 'applies new defaults when no choices were recorded' {
        Mock Get-SynergyToggleDefinition { throw 'No definition should be requested' }
        $entries = @(@{ Path = 'HKLM\Software\Example'; Name = 'NewPolicy'; Type = 'DWord'; Data = 1 })
        @(Get-SynergyUpgradeRegistryEntries -Entries $entries -Records @{}).Count | Should -Be 1
        Should -Invoke Get-SynergyToggleDefinition -Times 0
    }
}
Describe 'Legacy registry reader on Windows PowerShell' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
        $taskPath = Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Import-SynergyLegacyChoices.ps1'
        $tokens = $null
        $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseFile($taskPath, [ref]$tokens, [ref]$errors)
        $reader = $ast.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Read-SynergyLegacyRegistryValue' }, $true)
        . ([scriptblock]::Create($reader.Extent.Text))
        # The task reads the installing user's hive through HKEY_USERS; this user's
        # own loaded hive stands in for it.
        $script:userSid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
        $script:userKey = 'Software\SynergyRewriteTest\LegacyReader'
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:userKey)
        try { $key.SetValue('Choice', 1, [Microsoft.Win32.RegistryValueKind]::DWord) }
        finally { $key.Dispose() }
    }
    AfterAll {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($script:userKey, $false)
    }
    It 'reads an existing machine value' {
        $result = Read-SynergyLegacyRegistryValue -Path 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'ProductName'
        $result.KeyExists | Should -BeTrue
        $result.Exists | Should -BeTrue
        $result.Value | Should -Not -BeNullOrEmpty
    }
    It 'distinguishes an absent value from an absent key' {
        $result = Read-SynergyLegacyRegistryValue -Path 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' -Name 'SynergyLegacyReaderMissingValue-20260906'
        $result.KeyExists | Should -BeTrue
        $result.Exists | Should -BeFalse
        $result = Read-SynergyLegacyRegistryValue -Path 'HKLM\SOFTWARE\SynergyLegacyReaderMissingKey-20260906' -Name 'Missing'
        $result.KeyExists | Should -BeFalse
    }
    It 'rejects registry roots outside the migration scope' {
        Read-SynergyLegacyRegistryValue -Path 'HKU\OtherUser' -Name 'Value' | Should -BeNullOrEmpty
    }
    It 'reads a user value from the installing user hive' {
        $path = 'HKCU:\' + $script:userKey
        $result = Read-SynergyLegacyRegistryValue -Path $path -Name 'Choice' -UserSid $script:userSid
        $result.KeyExists | Should -BeTrue
        $result.Exists | Should -BeTrue
        $result.Kind | Should -BeExactly 'DWord'
        $result.Value | Should -BeOfType [int]
        $result.Value | Should -Be 1
        $result = Read-SynergyLegacyRegistryValue -Path $path -Name 'Missing' -UserSid $script:userSid
        $result.KeyExists | Should -BeTrue
        $result.Exists | Should -BeFalse
        (Read-SynergyLegacyRegistryValue -Path "$path\Missing" -Name 'Choice' -UserSid $script:userSid).KeyExists |
            Should -BeFalse
    }
    It 'does not fall back to the process user hive' {
        $path = 'HKCU:\' + $script:userKey
        (Read-SynergyLegacyRegistryValue -Path $path -Name 'Choice' -UserSid 'S-1-5-21-1-2-3-1001').KeyExists |
            Should -BeFalse
        Read-SynergyLegacyRegistryValue -Path $path -Name 'Choice' | Should -BeNullOrEmpty
    }
}

Describe 'Partial legacy choice capture' {
    BeforeAll {
        . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
        Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
        . (Join-Path $script:SynergyTestScriptsRoot 'Install\Tasks\Import-SynergyLegacyChoices.ps1') -LibraryOnly
        $script:Bluetooth = Get-SynergyToggleDefinition -Name Bluetooth -TogglesRoot (Join-Path (Split-Path -Parent $script:SynergyTestScriptsRoot) 'Toggles')
    }
    BeforeEach {
        $script:CapturedChoices = @{}
        $script:ChoiceContext = [pscustomobject]@{ SynergyModulesPath = $TestDrive; InteractiveUserSid = 'S-1-5-21-1-2-3-1001'; IsArm64 = $false }
        Mock Initialize-SynergyToggleStateStore {}
        Mock Get-SynergyToggleStateRecords { @{ Existing = 0; RecentItems = 0; Sleep = 0 } }
        Mock Get-ChildItem { @('Existing', 'Missing', 'Absent', 'Ambiguous') | ForEach-Object { [pscustomobject]@{ BaseName = $_ } } }
        Mock Get-SynergyToggleDefinition {
            $states = @{ Enable = @{ Name = 'Enable'; StateValue = 1; Registry = @(@{ Path = 'HKLM\Example'; Name = $Name; Type = 'DWord'; Data = 1 }) } }
            if ($Name -eq 'Ambiguous') { $states.Disable = @{ Name = 'Disable'; StateValue = 0; Registry = @(@{ Path = 'HKLM\Example'; Name = $Name; Data = 1 }) } }
            @{ Name = $Name; States = $states }
        }
        Mock Test-SynergyArchMatch { $true }
        Mock Read-SynergyLegacyRegistryValue {
            if ($Name -eq 'ActivePowerScheme') {
                return @{ KeyExists = $true; Exists = $true; Kind = 'String'; Value = '01234567-0123-0123-0123-012345678901' }
            }
            if ($Name -in @('Missing', 'Ambiguous', 'Start_TrackDocs', 'ACSettingIndex')) {
                return @{ KeyExists = $true; Exists = $true; Kind = 'DWord'; Value = 1 }
            }
            return @{ KeyExists = $false; Exists = $false; Value = $null }
        }
        Mock Set-SynergyToggleState { $script:CapturedChoices[$Name] = $State }
        Mock Write-SynergyLog {}
    }
    It 'captures a missing observable choice even when other choices are recorded' {
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.Count | Should -Be 1
        $script:CapturedChoices.Missing | Should -Be 1
        Should -Invoke Get-SynergyToggleDefinition -Times 4
        Should -Invoke Read-SynergyLegacyRegistryValue -Times 0 -ParameterFilter { $Name -eq 'Existing' }
    }
    It 'never replaces recorded Recent Items or Sleep choices with live observations' {
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.ContainsKey('RecentItems') | Should -BeFalse
        $script:CapturedChoices.ContainsKey('Sleep') | Should -BeFalse
    }
    It 'does not invent a choice from absent values or two matching states' {
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.ContainsKey('Absent') | Should -BeFalse
        $script:CapturedChoices.ContainsKey('Ambiguous') | Should -BeFalse
    }
    It 'reads the installing user hive instead of the privileged process user' {
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        Should -Invoke Read-SynergyLegacyRegistryValue -Times 1 -ParameterFilter {
            $Name -eq 'Start_TrackDocs' -and $UserSid -eq 'S-1-5-21-1-2-3-1001'
        }
    }
    It 'does not infer a DWORD choice from a string with the same text' {
        Mock Read-SynergyLegacyRegistryValue { @{ KeyExists = $true; Exists = $true; Kind = 'String'; Value = '1' } }
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.ContainsKey('Missing') | Should -BeFalse
    }
    It 'captures an unrecorded Sleep choice from the active power plan' {
        Mock Get-SynergyToggleStateRecords { @{ Existing = 0; RecentItems = 0 } }
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.Sleep | Should -Be 1
        Should -Invoke Read-SynergyLegacyRegistryValue -Times 1 -ParameterFilter {
            $Name -eq 'ACSettingIndex' -and
            $Path -like '*\01234567-0123-0123-0123-012345678901\238c9fa8-0aad-41ed-83f4-97be242c8f20\abfc2519-3608-4c2a-94ea-171b0ed546ab'
        }
    }
    It 'tolerates an absent active power plan when capturing missing choices' {
        Mock Get-SynergyToggleStateRecords { @{ Existing = 0; RecentItems = 0 } }
        Mock Read-SynergyLegacyRegistryValue { @{ KeyExists = $true; Exists = $false; Value = $null } } -ParameterFilter { $Name -eq 'ActivePowerScheme' }
        { Import-SynergyLegacyChoices -Context $script:ChoiceContext } | Should -Not -Throw
        $script:CapturedChoices.ContainsKey('Sleep') | Should -BeFalse
    }
    It 'leaves a matching state that also changes services or runs actions unrecorded' {
        Mock Get-SynergyToggleDefinition {
            $enable = @{ Name = 'Enable'; StateValue = 1; Registry = @(@{ Path = 'HKLM\Example'; Name = $Name; Type = 'DWord'; Data = 1 }) }
            if ($Name -eq 'Missing') { $enable.Services = @(@{ Name = 'ExampleService'; StartupType = 3 }); $enable.MachineAction = 'Enable-Example' }
            @{ Name = $Name; States = @{ Enable = $enable } }
        }
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.ContainsKey('Missing') | Should -BeFalse
    }
    It 'does not adopt Bluetooth from the policy value Windows itself sets' {
        Mock Get-SynergyToggleDefinition { $script:Bluetooth }
        Mock Get-ChildItem { [pscustomobject]@{ BaseName = 'Bluetooth' } }
        # PolicyManager\default\Connectivity\AllowBluetooth\value is 2 on a stock PC.
        Mock Read-SynergyLegacyRegistryValue { @{ KeyExists = $true; Exists = $true; Kind = 'DWord'; Value = 2 } } -ParameterFilter { $Path -like '*AllowBluetooth' }
        Import-SynergyLegacyChoices -Context $script:ChoiceContext
        $script:CapturedChoices.ContainsKey('Bluetooth') | Should -BeFalse
    }
}
