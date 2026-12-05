BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = Join-Path -Path $PSScriptRoot -ChildPath '..\package\Executables\SynergyModules\Scripts\Modules'
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Registry\Synergy.Registry.psd1') -Force
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Tweaks\Synergy.Tweaks.psd1') -Force

    $script:testRoot = 'HKCU:\Software\SynergyRewriteTest'

    function New-TestContextMock {
        param(
            [bool]$IsArm64 = $false,
            [bool]$IsUpgrade = $false,
            [int]$WindowsBuild = 26100,
            [bool]$IsInstallStateBacked = $false,
            [string]$InteractiveUserSid = 'S-1-5-21-1-2-3-1001',
            [AllowNull()][string]$FromVersion = $null
        )

        [pscustomobject]@{
            WinDir           = 'C:\Windows'
            SynergyModulesPath = 'C:\Windows\SynergyModules'
            FlagsPath        = 'C:\Windows\SynergyModules\Flags'
            LogsPath         = Join-Path -Path $TestDrive -ChildPath 'Logs'
            IsArm64          = $IsArm64
            WindowsBuild     = $WindowsBuild
            IsUpgrade        = $IsUpgrade
            IsInstallStateBacked = $IsInstallStateBacked
            InteractiveUserSid = $InteractiveUserSid
            FromVersion      = $FromVersion
        }
    }
}

AfterAll {
    Remove-Item -Path 'HKCU:\Software\SynergyRewriteTest' -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Test-SynergyTweakSchema' {
    It 'accepts a fully-populated valid tweak' {
        $companion = Join-Path -Path $TestDrive -ChildPath 'companion.ps1'
        Set-Content -Path $companion -Value 'Write-Output "companion"'

        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'valid.psd1'
        @'
@{
    Name           = 'Valid Tweak'
    Description    = 'A tweak exercising every schema key.'
    Option         = 'defender-disable'
    Arch           = 'X64'
    OnUpgrade      = 'Both'
    MinBuild       = 22000
    MaxBuild       = 26200
    Registry       = @(
        @{ Path = 'HKLM:\SOFTWARE\Test'; Name = 'Value'; Type = 'DWord'; Data = 1; AllowOsProtected = $true }
        @{ Path = 'HKCU\Software\Test'; Name = 'Old'; Operation = 'Delete'; IgnoreErrors = $true; AllowOsProtected = $false }
        @{ Path = 'HKLM:\SOFTWARE\TestKey'; Operation = 'AddKey'; Arch = 'ARM64' }
        @{ Path = 'HKLM:\SOFTWARE\Marker'; Name = 'Flag'; Type = 'None' }
    )
    PostUserRegistryRefresh = 'ExplorerRefresh'
    Services       = @(
        @{ Name = 'TestSvc'; StartupType = 4; IgnoreErrors = $false }
        @{ Name = 'TestSvc'; Operation = 'Stop' }
    )
    ScheduledTasks = @(
        @{ Path = '\Microsoft\Windows\Test\Task'; Operation = 'Disable'; IgnoreErrors = $false }
    )
    Run            = @(
        @{ Exe = 'C:\Windows\System32\whoami.exe'; Args = @('/all'); Wait = $true; IgnoreErrors = $false }
        @{ Exe = '{windir}\System32\dism.exe'; Args = @('/Online'); AllowedExitCodes = @(0, 3010) }
    )
    RemovePaths    = @(
        @{ Path = '{windir}\Test'; Arch = 'X64'; IgnoreErrors = $false }
    )
    Script         = 'companion.ps1'
}
'@ | Set-Content -Path $tweakFile

        $problems = @(Test-SynergyTweakSchema -Path $tweakFile)
        $problems | Should -BeNullOrEmpty
    }

    It 'reports Oobe as an unknown top-level key' {
        $companion = Join-Path -Path $TestDrive -ChildPath 'oobe-companion.ps1'
        Set-Content -Path $companion -Value 'Write-Output "companion"'
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'oobe-gate.psd1'
        @'
@{
    Name   = 'Per-user companion'
    Oobe   = $false
    RunAs  = 'User'
    Script = 'oobe-companion.ps1'
}
'@ | Set-Content -Path $tweakFile

        $problems = @(Test-SynergyTweakSchema -Path $tweakFile)
        @($problems | ForEach-Object { $_.Problem }) | Should -Be @("Unknown top-level key 'Oobe'.")
    }

    It 'reports problems for an invalid tweak' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'invalid.psd1'
        @'
@{
    Description = 'No name, bad option, broken entries.'
    Option      = 'not-a-real-option'
    Arch        = 'X86'
    OnUpgrade   = 'Sometimes'
    RunAs       = 'UserElevated'
    MinBuild    = 'notanumber'
    Bogus       = $true
    PostUserRegistryRefresh = 'explorerrefresh'
    Registry    = @(
        @{ Name = 'MissingPath'; Type = 'DWord'; Data = 1 }
        @{ Path = 'HKLM:\SOFTWARE\Test'; Name = 'BadType'; Type = 'SuperString' }
        @{ Path = 'HKLM:\SOFTWARE\Test'; Name = 'NoData'; Type = 'DWord' }
        @{ Path = 'HKU\S-1-5-21-1-2-3-1001\Software\X'; Name = 'Value'; Type = 'DWord'; Data = 1 }
        @{ Path = 'HKXX\Software\X'; Operation = 'AddKey' }
        @{ Path = 'HKLM:\SOFTWARE\Test'; Name = 'Value'; Type = 'DWord'; Data = 1; Sneaky = $true }
    )
    Services    = @(
        @{ StartupType = 9; IgnoreErrors = 'yes' }
    )
    ScheduledTasks = @(
        @{ Path = '\Microsoft\Windows\Test\Task'; IgnoreErrors = 'yes' }
    )
    Run         = @(
        @{ Exe = 'C:\Windows\System32\whoami.exe'; Args = '/all'; AllowedExitCodes = @('0', 1641); RunAs = 'UserElevated' }
        @{ Exe = 'tool.exe'; RunAs = 'User'; Wait = $false; IgnoreErrors = $true }
    )
    RemovePaths = @(
        @{ Path = 'C:\Test'; IgnoreErrors = 'yes' }
    )
    Script      = 'does-not-exist.ps1'
}
'@ | Set-Content -Path $tweakFile

        $problems = @(Test-SynergyTweakSchema -Path $tweakFile)
        $problemText = @($problems | ForEach-Object { $_.Problem }) -join "`n"

        $problemText | Should -Match "Unknown top-level key 'Bogus'"
        $problemText | Should -Match "Missing or empty 'Name'"
        $problemText | Should -Match "Unknown 'Option'"
        $problemText | Should -Match "'Arch' must be"
        $problemText | Should -Match "'OnUpgrade' must be"
        $problemText | Should -Match "'MinBuild' must be an integer"
        $problemText | Should -Match "'RunAs' must be 'User'"
        $problemText | Should -Match "'PostUserRegistryRefresh' must be exactly one of"
        $problemText | Should -Match 'requires at least one ambient HKCU Registry entry'
        $problemText | Should -Match 'Registry entry is missing its Path'
        $problemText | Should -Match 'targets an explicit user hive'
        $problemText | Should -Match "Registry entry path 'HKXX\\Software\\X' does not resolve"
        $problemText | Should -Match "Registry entry has an unknown key 'Sneaky'"
        $problemText | Should -Match "needs a Type"
        $problemText | Should -Match "is missing its Data"
        $problemText | Should -Match 'Service entry is missing its Name'
        $problemText | Should -Match 'integer StartupType between 0 and 4'
        $problemText | Should -Match "Service entry 'IgnoreErrors' must be a boolean"
        $problemText | Should -Match "ScheduledTasks entry 'IgnoreErrors' must be a boolean"
        $problemText | Should -Match "Run entry 'Args' must be an array"
        $problemText | Should -Match "AllowedExitCodes.*unique integer exit-code set"
        $problemText | Should -Match "AllowedExitCodes.*only supported for the exact.*dism\.exe"
        $problemText | Should -Match "Run entry has an unknown key 'RunAs'"
        $problemText | Should -Match "Run entry 'Wait' can only be"
        $problemText | Should -Match "RemovePaths entry 'IgnoreErrors' must be a boolean"
        $problemText | Should -Match 'does not exist next to the tweak file'
    }

    It 'reports <Case>' -ForEach @(
        @{ Case = 'Once without Since'; Keys = "OnUpgrade = 'Once'"; Problem = "needs 'Since'" }
        @{ Case = 'Since without Once'; Keys = "OnUpgrade = 'Skip'; Since = '0.6.0'"; Problem = "'Since' applies only" }
        @{ Case = 'a Since that is not a version'; Keys = "OnUpgrade = 'Once'; Since = '0.6'"; Problem = "'Since' must be a Synergy version" }
    ) {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath "once-$([guid]::NewGuid().ToString('N')).psd1"
        "@{ Name = 'Preference'; $Keys; Registry = @(@{ Path = 'HKCU\Software\SynergyRewriteTest'; Name = 'Value'; Type = 'DWord'; Data = 1 }) }" |
            Set-Content -Path $tweakFile

        $problems = @(Test-SynergyTweakSchema -Path $tweakFile)

        (@($problems | ForEach-Object { $_.Problem }) -join "`n") | Should -Match ([regex]::Escape($Problem))
    }

    It 'accepts a preference with OnUpgrade Once and its Since version' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'once-valid.psd1'
        "@{ Name = 'Preference'; OnUpgrade = 'Once'; Since = '0.6.3'; Registry = @(@{ Path = 'HKCU\Software\SynergyRewriteTest'; Name = 'Value'; Type = 'DWord'; Data = 1 }) }" |
            Set-Content -Path $tweakFile

        @(Test-SynergyTweakSchema -Path $tweakFile) | Should -HaveCount 0
    }

    It 'reports a file that does not parse as a data file' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'broken.psd1'
        Set-Content -Path $tweakFile -Value '@{ Name = "Broken"; Code = (Get-Date) }'

        $problems = @(Test-SynergyTweakSchema -Path $tweakFile)
        @($problems).Count | Should -BeGreaterThan 0
        $problems[0].Problem | Should -Match 'does not load'
    }

    It 'validates a directory recursively and skips the manifest' {
        $tweaksDir = Join-Path -Path $TestDrive -ChildPath 'TweaksDir\sub'
        New-Item -Path $tweaksDir -ItemType Directory -Force | Out-Null
        Set-Content -Path (Join-Path -Path $tweaksDir -ChildPath 'bad.psd1') -Value '@{ Description = "no name" }'
        Set-Content -Path (Join-Path -Path $TestDrive -ChildPath 'TweaksDir\tweaks.manifest.psd1') -Value '@{ Categories = @() }'

        $problems = @(Test-SynergyTweakSchema -Path (Join-Path -Path $TestDrive -ChildPath 'TweaksDir'))
        @($problems).Count | Should -Be 1
        $problems[0].Path | Should -Match 'bad\.psd1$'
    }
}

Describe 'Included tweak definitions' {
    BeforeAll {
        $script:shippedTweaksRoot = (Resolve-Path (Join-Path -Path $PSScriptRoot -ChildPath '..\package\Executables\SynergyModules\Scripts\Tweaks')).Path
    }

    It 'every included tweak passes schema validation' {
        $problems = @(Test-SynergyTweakSchema -Path $script:shippedTweaksRoot)
        $report = @($problems | ForEach-Object { "$($_.Path): $($_.Problem)" }) -join "`n"
        $report | Should -BeNullOrEmpty
    }

    # The schema checks only that a Toggle entry looks like a name and a state. A toggle
    # renamed or left without that state would fail the tweak's whole category during install,
    # and so would a state spelt in another case: the engine passes the tweak's spelling on,
    # and companions match it case-sensitively.
    It 'names an installed toggle state in every Toggle entry' {
        Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1')
        $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
        $references = @(Get-ChildItem -LiteralPath $script:shippedTweaksRoot -Filter '*.psd1' -File -Recurse |
                Where-Object Name -cne 'tweaks.manifest.psd1' |
                ForEach-Object {
                    $slug = $_.FullName.Substring($script:shippedTweaksRoot.Length + 1) -replace '\\', '/' -replace '\.psd1$', ''
                    $tweak = Import-PowerShellDataFile -LiteralPath $_.FullName
                    foreach ($entry in @($tweak['Toggle'] | Where-Object { $null -ne $_ })) {
                        [pscustomobject]@{ Slug = $slug; Name = [string]$entry['Name']; State = [string]$entry['State'] }
                    }
                })

        $references.Count | Should -BeGreaterThan 0
        foreach ($reference in $references) {
            $because = "$($reference.Slug) applies toggle $($reference.Name) state $($reference.State)"
            try {
                $definition = Get-SynergyToggleDefinition -Name $reference.Name -TogglesRoot $togglesRoot
            }
            catch {
                throw "$because, which has no installed definition: $($_.Exception.Message)"
            }
            [string]$definition['Name'] | Should -BeExactly $reference.Name -Because $because
            @($definition['States'].Keys) -ccontains $reference.State | Should -BeTrue -Because $because
        }
    }

    It 'disables and stops PCA before disabling the task its service re-enables' {
        $script:pcaOperations = New-Object 'Collections.Generic.List[string]'
        Mock -ModuleName Synergy.Tweaks Invoke-SynergyRegistryEntries {}
        Mock -ModuleName Synergy.Tweaks Invoke-SynergyServiceEntries {
            param($Entries)
            foreach ($entry in $Entries) {
                if ($entry.Operation -eq 'Stop') {
                    $script:pcaOperations.Add("Stop:$($entry.Name)")
                }
                else {
                    $script:pcaOperations.Add("Change:$($entry.Name):$($entry.StartupType)")
                }
            }
        }
        Mock -ModuleName Synergy.Tweaks Invoke-SynergyScheduledTaskEntries {
            param($Entries)
            foreach ($entry in $Entries) { $script:pcaOperations.Add("Task:$($entry.Path)") }
        }
        Invoke-SynergyTweak -Path (Join-Path $script:shippedTweaksRoot 'privacy\disable-pca.psd1') `
            -RegistryScope Machine -Context (New-TestContextMock)
        @($script:pcaOperations) | Should -Be @(
            'Change:PcaSvc:4', 'Stop:PcaSvc',
            'Task:\Microsoft\Windows\Application Experience\PcaPatchDbTask'
        )
    }

    It 'disables and stops DiagTrack before cleaning its logs in <Mode> mode' -ForEach @(
        @{ Mode = 'Fresh'; IsUpgrade = $false; IsRebase = $false }
        @{ Mode = 'Upgrade'; IsUpgrade = $true; IsRebase = $false }
        @{ Mode = 'Reapply'; IsUpgrade = $true; IsRebase = $false }
        @{ Mode = 'Rebase'; IsUpgrade = $true; IsRebase = $true }
    ) {
        $script:telemetryOperations = New-Object 'Collections.Generic.List[string]'
        Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Privacy\Synergy.Privacy.psd1')
        Mock Get-SynergyToggleStateRecords -ModuleName Synergy.Tweaks { @{} }
        Mock Invoke-SynergyRegistryEntries -ModuleName Synergy.Tweaks {}
        Mock Invoke-SynergyServiceEntries -ModuleName Synergy.Tweaks {
            param($Entries)
            foreach ($entry in $Entries) {
                if ($entry.Operation -eq 'Stop') {
                    $script:telemetryOperations.Add("Stop:$($entry.Name)")
                }
                else {
                    $script:telemetryOperations.Add("Change:$($entry.Name):$($entry.StartupType)")
                }
            }
        }
        Mock Import-SynergyModule -ModuleName Synergy.Tweaks {}
        Mock Clear-SynergyTelemetryLogFiles -ModuleName Synergy.Tweaks {
            $script:telemetryOperations.Add('Clean logs')
        }
        $context = New-TestContextMock -IsUpgrade $IsUpgrade
        $context | Add-Member -NotePropertyName IsRebase -NotePropertyValue $IsRebase
        Invoke-SynergyTweak -Path (Join-Path $script:shippedTweaksRoot 'privacy\telemetry\disallow-data-collection.psd1') `
            -RegistryScope Machine -Context $context

        @($script:telemetryOperations) | Should -Be @('Change:DiagTrack:4', 'Stop:DiagTrack', 'Clean logs')
    }

    It 'points the editable Windows 11 Start pin policy at the installed layout file' {
        $synergyModules = Join-Path -Path $script:shippedTweaksRoot -ChildPath '..\..'
        $definition = Import-PowerShellDataFile -LiteralPath (Join-Path $script:shippedTweaksRoot `
                'qol\config-start-menu.psd1')
        $policyEntries = @($definition.Registry | Where-Object {
                $_.Path -eq 'HKLM\SOFTWARE\Policies\Microsoft\Windows\Explorer' -and
                $_.Name -like 'ConfigureStartPins*'
            })

        $policyEntries.Count | Should -Be 2
        ($policyEntries | Where-Object Name -eq 'ConfigureStartPins').Data | Should -Be 1
        $pathEntry = $policyEntries | Where-Object Name -eq 'ConfigureStartPinsJSON'
        # Windows reads the path unexpanded from a plain String value.
        $pathEntry.Type | Should -BeExactly 'ExpandString'
        $pathEntry.Data | Should -Match '^%SystemRoot%\\SynergyModules\\'
        $packaged = Join-Path $synergyModules ($pathEntry.Data -replace '^%SystemRoot%\\SynergyModules\\', '')
        Test-Path -LiteralPath $packaged -PathType Leaf | Should -BeTrue -Because $pathEntry.Data
    }
}

Describe 'Test-SynergyTweakApplicable' {
    BeforeEach {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock }
        Mock -CommandName Test-SynergyOption -ModuleName Synergy.Tweaks -MockWith { $true }
    }

    It 'gates on the selected option' {
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Option = 'defender-disable' } | Should -BeTrue

        Mock -CommandName Test-SynergyOption -ModuleName Synergy.Tweaks -MockWith { $false }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Option = 'defender-disable' } | Should -BeFalse
    }

    It 'gates on architecture' {
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Arch = 'X64' } | Should -BeTrue
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Arch = 'ARM64' } | Should -BeFalse

        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -IsArm64 $true }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Arch = 'ARM64' } | Should -BeTrue
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; Arch = 'X64' } | Should -BeFalse
    }

    # A missing OnUpgrade means Both.
    It 'gates OnUpgrade <Label>: fresh <Fresh>, upgrade <Upgrade>, Rebase <Rebase>' -ForEach @(
        @{ Label = 'missing'; Gates = @{}; Fresh = $true; Upgrade = $true; Rebase = $true }
        @{ Label = 'Both'; Gates = @{ OnUpgrade = 'Both' }; Fresh = $true; Upgrade = $true; Rebase = $true }
        @{ Label = 'Skip'; Gates = @{ OnUpgrade = 'Skip' }; Fresh = $true; Upgrade = $false; Rebase = $false }
        @{ Label = 'Skip with OnRebase Run'; Gates = @{ OnUpgrade = 'Skip'; OnRebase = 'Run' }; Fresh = $true; Upgrade = $false; Rebase = $true }
        @{ Label = 'Only'; Gates = @{ OnUpgrade = 'Only' }; Fresh = $false; Upgrade = $true; Rebase = $true }
    ) {
        $tweak = @{ Name = 'T' } + $Gates
        $rebaseContext = New-TestContextMock -IsUpgrade $true
        $rebaseContext | Add-Member -NotePropertyName IsRebase -NotePropertyValue $true

        Test-SynergyTweakApplicable -Tweak $tweak -Context (New-TestContextMock) | Should -Be $Fresh
        Test-SynergyTweakApplicable -Tweak $tweak -Context (New-TestContextMock -IsUpgrade $true) | Should -Be $Upgrade
        Test-SynergyTweakApplicable -Tweak $tweak -Context $rebaseContext | Should -Be $Rebase
    }

    # A preference applies on fresh installs and on the update that first includes it.
    It 'gates OnUpgrade Once on an update from <From>: <Applies>' -ForEach @(
        @{ From = '0.6.1'; Applies = $true }
        @{ From = '0.5.0'; Applies = $true }
        @{ From = '0.6.2'; Applies = $false }
        @{ From = '0.6.3'; Applies = $false }
        @{ From = '0.6.2-rc.1'; Applies = $false }
        @{ From = '0.6.2+3f2504e0-4f89-41d3-9a0c-0305e82c3301'; Applies = $false }
        @{ From = ''; Applies = $false }
        @{ From = 'not a version'; Applies = $false }
    ) {
        $tweak = @{ Name = 'T'; OnUpgrade = 'Once'; Since = '0.6.2' }
        $update = New-TestContextMock -IsUpgrade $true -FromVersion $From

        Test-SynergyTweakApplicable -Tweak $tweak -Context (New-TestContextMock) | Should -BeTrue
        Test-SynergyTweakApplicable -Tweak $tweak -Context $update | Should -Be $Applies
    }

    It 'says why an update leaves a preference alone' {
        $tweak = @{ Name = 'T'; OnUpgrade = 'Once'; Since = '0.4.1' }
        # A context from before FromVersion existed counts as unknown too.
        $legacy = New-TestContextMock -IsUpgrade $true
        $legacy.PSObject.Properties.Remove('FromVersion')
        $contexts = @(
            (New-TestContextMock -IsUpgrade $true -FromVersion '0.6.1')
            (New-TestContextMock -IsUpgrade $true)
            $legacy
        )

        $reasons = @(InModuleScope Synergy.Tweaks -Parameters @{ Tweak = $tweak; Contexts = $contexts } {
                param($Tweak, $Contexts)
                foreach ($context in $Contexts) { Get-SynergyTweakSkipReason -Tweak $Tweak -Context $context }
            })

        $reasons | Should -HaveCount 3
        $reasons[0] | Should -BeLike '*applied once*0.6.1 already included*'
        $reasons[1] | Should -BeLike '*applied once*unknown*'
        $reasons[2] | Should -BeLike '*unknown*'
    }

    It 'gates on MinBuild inclusively (legacy builds: [>=N])' {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 22621 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MinBuild = 22000 } | Should -BeTrue
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MinBuild = 26200 } | Should -BeFalse

        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 22000 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MinBuild = 22000 } | Should -BeTrue

        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 19045 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MinBuild = 22000 } | Should -BeFalse
    }

    It 'gates on MaxBuild inclusively (legacy builds: [<N] / [<=N])' {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 19045 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MaxBuild = 21999 } | Should -BeTrue

        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 21999 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MaxBuild = 21999 } | Should -BeTrue

        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 22621 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MaxBuild = 21999 } | Should -BeFalse
    }

    It 'does not enforce build gates when the build could not be read (WindowsBuild = 0)' {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock -WindowsBuild 0 }
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MinBuild = 22000 } | Should -BeTrue
        Test-SynergyTweakApplicable -Tweak @{ Name = 'T'; MaxBuild = 19999 } | Should -BeTrue
    }
}

Describe 'Invoke-SynergyTweak' {
    BeforeEach {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock }
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Registry -MockWith { New-TestContextMock }
        Mock -CommandName Test-SynergyOption -ModuleName Synergy.Tweaks -MockWith { $true }
        Mock -CommandName Write-SynergyLog -ModuleName Synergy.Tweaks
        Mock -CommandName Write-SynergyLog -ModuleName Synergy.Registry
    }

    It 'records the explicit keyboard choice on fresh installs and upgrades: <Choice>, upgrade=<Upgrade>' -ForEach @(
        @{ Choice = 'keyboard-shortcuts'; Expected = 'Enable'; Upgrade = $false }
        @{ Choice = 'keyboard-selector'; Expected = 'Disable'; Upgrade = $false }
        @{ Choice = 'keyboard-single'; Expected = 'Disable'; Upgrade = $false }
        @{ Choice = 'keyboard-shortcuts'; Expected = 'Enable'; Upgrade = $true }
        @{ Choice = 'keyboard-selector'; Expected = 'Disable'; Upgrade = $true }
        @{ Choice = 'keyboard-single'; Expected = 'Disable'; Upgrade = $true }
    ) {
        Mock Get-SynergyContext -ModuleName Synergy.Tweaks {
            $context = New-TestContextMock -IsUpgrade $Upgrade
            $context | Add-Member -NotePropertyName Options -NotePropertyValue @($Choice)
            $context
        }
        Mock Import-SynergyModule -ModuleName Synergy.Tweaks
        Mock Get-SynergyToggleState -ModuleName Synergy.Tweaks { $null }
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks

        Invoke-SynergyTweak -Path (Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\qol\set-keyboard-switching.psd1')

        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -Times 1 -Exactly `
            -ParameterFilter { $Name -ceq 'KeyboardShortcuts' -and $State -ceq $Expected }
    }

    It 'keeps a keyboard choice recorded since the install on an update, but not on a fresh install: upgrade=<Upgrade>' -ForEach @(
        @{ Upgrade = $true; Expected = 'Enable' }
        @{ Upgrade = $false; Expected = 'Disable' }
    ) {
        Mock Get-SynergyContext -ModuleName Synergy.Tweaks {
            $context = New-TestContextMock -IsUpgrade $Upgrade
            $context | Add-Member -NotePropertyName Options -NotePropertyValue @('keyboard-single')
            $context
        }
        Mock Import-SynergyModule -ModuleName Synergy.Tweaks
        # Enable Language Shortcuts.cmd was run after installing with one layout.
        Mock Get-SynergyToggleState -ModuleName Synergy.Tweaks { [pscustomobject]@{ Name = 'KeyboardShortcuts'; State = 1 } }
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks

        Invoke-SynergyTweak -Path (Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\qol\set-keyboard-switching.psd1')

        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -Times 1 -Exactly `
            -ParameterFilter { $Name -ceq 'KeyboardShortcuts' -and $State -ceq $Expected }
    }

    It 'keeps a mitigations choice recorded since the install on an update, but not on a fresh install: upgrade=<Upgrade>' -ForEach @(
        @{ Upgrade = $true; Expected = 'WindowsDefault' }
        @{ Upgrade = $false; Expected = 'Disable' }
    ) {
        Mock Get-SynergyContext -ModuleName Synergy.Tweaks {
            $context = New-TestContextMock -IsUpgrade $Upgrade
            $context | Add-Member -NotePropertyName Options -NotePropertyValue @('mitigations-disable')
            $context
        }
        Mock Get-SynergyContext -ModuleName Synergy.Toggles {
            [pscustomobject]@{ SynergyModulesPath = Join-Path $script:SynergyTestScriptsRoot '..' }
        }
        # Set Windows Default Mitigations.cmd was run after installing with mitigations off.
        Mock Get-SynergyToggleState -ModuleName Synergy.Tweaks { [pscustomobject]@{ Name = 'Mitigations'; State = 1 } }
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks

        Invoke-SynergyTweak -Path (Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\scripts\disable-mitigations.psd1')

        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -Times 1 -Exactly `
            -ParameterFilter { $Name -ceq 'Mitigations' -and $State -ceq $Expected }
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -Times 0 -Exactly
    }

    It 'keeps existing keyboard settings when an older options snapshot has no keyboard choice' {
        Mock Get-SynergyContext -ModuleName Synergy.Tweaks {
            $context = New-TestContextMock
            $context | Add-Member -NotePropertyName Options -NotePropertyValue @('defender-enable')
            $context
        }
        Mock Import-SynergyModule -ModuleName Synergy.Tweaks
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks

        Invoke-SynergyTweak -Path (Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\qol\set-keyboard-switching.psd1')

        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -Times 0 -Exactly
    }

    It 'rejects conflicting keyboard choices before recording any changes' {
        Mock Get-SynergyContext -ModuleName Synergy.Tweaks {
            $context = New-TestContextMock
            $context | Add-Member -NotePropertyName Options -NotePropertyValue @('keyboard-shortcuts', 'keyboard-single')
            $context
        }
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks

        { Invoke-SynergyTweak -Path (Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\qol\set-keyboard-switching.psd1') } |
            Should -Throw '*exactly one keyboard*'

        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -Times 0 -Exactly
    }

    It 'applies a registry-only tweak through the ambient HKCU path when unelevated' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'registry-tweak.psd1'
        @'
@{
    Name     = 'Registry Tweak'
    Registry = @(
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\Tweak'; Name = 'Applied'; Type = 'DWord'; Data = 1 }
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\Tweak'; Name = 'ArmOnly'; Type = 'DWord'; Data = 2; Arch = 'ARM64' }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        $key = Get-Item -Path "$script:testRoot\Tweak"
        $key.GetValue('Applied') | Should -Be 1
        $key.GetValue('ArmOnly', $null) | Should -BeNullOrEmpty
    }

    It 'uses the passed option snapshot without rereading machine install state in the user pass' {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith {
            throw 'The exact-user registry pass must not reread machine install state.'
        }
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Registry -MockWith {
            throw 'Synergy.Registry must receive architecture explicitly in the exact-user pass.'
        }
        Mock -CommandName Test-SynergyOption -ModuleName Synergy.Tweaks -MockWith {
            throw 'Option gates must use the injected protected snapshot.'
        }

        $marker = Join-Path -Path $TestDrive -ChildPath 'registry-only-script.txt'
        $companion = Join-Path -Path $TestDrive -ChildPath 'registry-only.ps1'
        "Set-Content -LiteralPath '$marker' -Value 'unexpected'" | Set-Content -Path $companion
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'explicit-context.psd1'
        @'
@{
    Name     = 'Explicit Context Tweak'
    Option   = 'selected-option'
    Registry = @(
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\ExplicitContext'; Name = 'Applied'; Type = 'DWord'; Data = 1 }
    )
    Script   = 'registry-only.ps1'
}
'@ | Set-Content -Path $tweakFile

        $explicitContext = [pscustomobject]@{
            WinDir = 'C:\Windows'; SynergyModulesPath = 'C:\Windows\SynergyModules'
            IsArm64 = $false; WindowsBuild = 26100; IsUpgrade = $false
            IsInstallStateBacked = $true; Options = @('selected-option')
        }
        Invoke-SynergyTweak -Path $tweakFile -RegistryScope CurrentUser `
            -RegistryOnly -Context $explicitContext

        (Get-Item "$script:testRoot\ExplicitContext").GetValue('Applied') | Should -Be 1
        Test-Path -LiteralPath $marker | Should -BeFalse
        Should -Invoke Get-SynergyContext -ModuleName Synergy.Tweaks -Times 0 -Exactly
        Should -Invoke Get-SynergyContext -ModuleName Synergy.Registry -Times 0 -Exactly
        Should -Invoke Test-SynergyOption -ModuleName Synergy.Tweaks -Times 0 -Exactly
    }

    It 'runs a RunAs=User companion script via Invoke-SynergyAsUser instead of in-process' {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith {
            New-TestContextMock -IsInstallStateBacked $true
        }
        Mock -CommandName Invoke-SynergyAsUser -ModuleName Synergy.Tweaks -MockWith { 0 }
        $marker = Join-Path -Path $TestDrive -ChildPath 'runas-should-not-run.txt'
        $companion = Join-Path -Path $TestDrive -ChildPath 'runas.ps1'
        "New-Item -Path '$($marker -replace "'", "''")' -Force | Out-Null" | Set-Content -Path $companion
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'runas-tweak.psd1'
        @'
@{
    Name   = 'RunAs Tweak'
    RunAs  = 'User'
    Script = 'runas.ps1'
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        # The engine must delegate to Invoke-SynergyAsUser (mocked) and NOT dot-source the
        # companion into the current process.
        Should -Invoke -CommandName Invoke-SynergyAsUser -ModuleName Synergy.Tweaks -Times 1 `
            -ParameterFilter {
                $Arguments -match '-ExpectedUserSid S-1-5-21-1-2-3-1001$'
            }
        Test-Path -LiteralPath $marker | Should -BeFalse

        Mock -CommandName Invoke-SynergyAsUser -ModuleName Synergy.Tweaks -MockWith { 9 }
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw '*exited with code 9*'
    }

    It 'runs a companion without RunAs in-process' {
        Mock -CommandName Invoke-SynergyAsUser -ModuleName Synergy.Tweaks -MockWith { 0 }
        $marker = Join-Path -Path $TestDrive -ChildPath 'inproc.txt'
        $companion = Join-Path -Path $TestDrive -ChildPath 'inproc.ps1'
        "New-Item -Path '$marker' -Force | Out-Null" | Set-Content -Path $companion
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'inproc-tweak.psd1'
        @'
@{
    Name   = 'In-Process Tweak'
    Script = 'inproc.ps1'
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Should -Invoke -CommandName Invoke-SynergyAsUser -ModuleName Synergy.Tweaks -Times 0
        Test-Path $marker | Should -BeTrue

        "throw 'companion failure marker'" | Set-Content -Path $companion
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw '*companion failure marker*'

        "@{ Name = 'Bad authority'; RunAs = 'UserElevated'; Script = 'inproc.ps1' }" |
            Set-Content -Path $tweakFile
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw '*unsupported companion RunAs*'
    }

    It 'expands {windir} independently in exact Run entry argv elements' {
        [AppDomain]::CurrentDomain.SetData('SynergyTweaksExpandedRun', $null)
        Mock -CommandName Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -MockWith {
            [AppDomain]::CurrentDomain.SetData('SynergyTweaksExpandedRun', [pscustomobject]@{
                FilePath        = $FilePath
                ArgumentList    = [string[]]$ArgumentList
                AllowedExitCode = [int[]]$AllowedExitCode
            })
        }
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'run-tweak.psd1'
        @'
@{
    Name = 'Run Tweak'
    Run  = @(
        @{ Exe = '{windir}\System32\example.exe'; Args = @('{windir}\path with spaces\', 'embedded"quote', '') }
    )
}
'@ | Set-Content -Path $tweakFile

        # Unlike the real Windows directory, so the expansion must come from the context.
        $context = New-TestContextMock
        $context.WinDir = 'X:\SynergyWin'
        Invoke-SynergyTweak -Path $tweakFile -Context $context

        $captured = [AppDomain]::CurrentDomain.GetData('SynergyTweaksExpandedRun')
        $captured.FilePath | Should -BeExactly 'X:\SynergyWin\System32\example.exe'
        @($captured.ArgumentList) | Should -BeExactly @('X:\SynergyWin\path with spaces\', 'embedded"quote', '')
        @($captured.AllowedExitCode) | Should -Be @(0)
    }

    It 'passes the narrowly declared reboot-required exit contract only to DISM' {
        Mock -CommandName Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'dism-exit-contract.psd1'
        @'
@{
    Name = 'DISM exit contract'
    Run = @(
        @{ Exe = '{windir}\System32\dism.exe'; Args = @('/Online'); AllowedExitCodes = @(0, 3010) }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Should -Invoke -CommandName Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks `
            -Times 1 -Exactly -ParameterFilter {
                $FilePath -eq 'C:\Windows\System32\dism.exe' -and
                @($AllowedExitCode).Count -eq 2 -and
                $AllowedExitCode -contains 0 -and
                $AllowedExitCode -contains 3010
            }

        $wrongExeFile = Join-Path -Path $TestDrive -ChildPath 'wrong-exe-exit-contract.psd1'
        "@{ Name = 'Wrong executable'; Run = @( @{ Exe = 'C:\Windows\System32\whoami.exe'; AllowedExitCodes = @(0, 3010) } ) }" |
            Set-Content -Path $wrongExeFile
        { Invoke-SynergyTweak -Path $wrongExeFile } |
            Should -Throw '*AllowedExitCodes is restricted*'
    }

    It 'propagates a required machine Run failure by default' {
        Mock -CommandName Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -MockWith {
            throw "'C:\Windows\System32\failure.exe' exited with disallowed code 17."
        }
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'failed-machine-run.psd1'
        @'
@{
    Name = 'Failed Machine Run'
    Run = @(
        @{ Exe = 'C:\Windows\System32\failure.exe'; Wait = $true }
    )
}
'@ | Set-Content -Path $tweakFile

        { Invoke-SynergyTweak -Path $tweakFile } |
            Should -Throw '*disallowed code 17*'
    }

    It 'retains explicit IgnoreErrors for a reviewed optional machine Run' {
        Mock -CommandName Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -MockWith {
            throw "'C:\Windows\System32\optional.exe' exited with disallowed code 17."
        }
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'optional-machine-run.psd1'
        @'
@{
    Name = 'Optional Machine Run'
    Run = @(
        @{ Exe = 'C:\Windows\System32\optional.exe'; Wait = $true; IgnoreErrors = $true }
    )
}
'@ | Set-Content -Path $tweakFile

        { Invoke-SynergyTweak -Path $tweakFile } | Should -Not -Throw
        Should -Invoke -CommandName Write-SynergyLog -ModuleName Synergy.Tweaks -Times 1 -Exactly `
            -ParameterFilter {
                $Level -eq 'Warning' -and
                $Message -like "Ignored Run entry failure (executable: 'C:\Windows\System32\optional.exe'):*disallowed code 17*"
            }
    }

    It 'warns and continues when Windows cannot rebuild performance counters during upgrade' {
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks
        Mock Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks {
            throw 'Unable to rebuild performance counter settings from system backup store; error code is 3.'
        } -ParameterFilter { $FilePath -eq 'C:\Windows\System32\lodctr.exe' }
        $tweakFile = Join-Path $script:SynergyTestScriptsRoot 'Tweaks\misc\rebuild-perf-counters.psd1'

        { Invoke-SynergyTweak -Path $tweakFile -Context (New-TestContextMock -IsUpgrade $true -WindowsBuild 26300) } |
            Should -Not -Throw

        Should -Invoke Write-SynergyLog -ModuleName Synergy.Tweaks -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*System32\lodctr.exe*error code is 3*'
        }
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq 'C:\Windows\SysWOW64\lodctr.exe' -and $ArgumentList[0] -eq '/R'
        }
        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Tweaks -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq 'C:\Windows\System32\wbem\winmgmt.exe' -and $ArgumentList[0] -eq '/resyncperf'
        }
    }

    It 'routes scheduled task entries through the missing-task-tolerant Synergy.TasksProcs helpers' {
        Mock -CommandName Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs
        Mock -CommandName Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'scheduled-task-routing.psd1'
        @'
@{
    Name = 'Scheduled Task Routing'
    ScheduledTasks = @(
        @{ Path = '\Microsoft\Windows\Test\UnwantedTask' }
        @{ Path = '\Microsoft\Windows\Test\WantedTask'; Operation = 'Enable' }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Should -Invoke -CommandName Disable-SynergyScheduledTask -ModuleName Synergy.TasksProcs `
            -Times 1 -Exactly -ParameterFilter {
                $Path -eq '\Microsoft\Windows\Test\UnwantedTask'
            }
        Should -Invoke -CommandName Enable-SynergyScheduledTask -ModuleName Synergy.TasksProcs `
            -Times 1 -Exactly -ParameterFilter {
                $Path -eq '\Microsoft\Windows\Test\WantedTask'
            }
    }

    It 'routes service startup changes through the checked Synergy.Services helper' {
        Mock -CommandName Set-SynergyServiceStartup -ModuleName Synergy.Services
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'service-startup.psd1'
        @'
@{
    Name = 'Service Startup'
    Services = @(
        @{ Name = 'TestSvc'; StartupType = 4 }
        @{ Name = 'OptionalDrv'; StartupType = 3; AllowMissing = $true }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Should -Invoke -CommandName Set-SynergyServiceStartup -ModuleName Synergy.Services `
            -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'TestSvc' -and $StartupType -eq 4 -and -not $AllowMissing
            }
        Should -Invoke -CommandName Set-SynergyServiceStartup -ModuleName Synergy.Services `
            -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'OptionalDrv' -and $StartupType -eq 3 -and $AllowMissing
            }

        Mock -CommandName Set-SynergyServiceStartup -ModuleName Synergy.Services -MockWith {
            throw "Service or driver 'TestSvc' did not retain startup type '4'."
        }
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw '*did not retain startup type*'
    }

    It 'applies a Toggle entry through the toggle engine machine state with the declared name and state' {
        Mock -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'toggle-routing.psd1'
        @'
@{
    Name = 'Toggle Routing'
    Toggle = @(
        @{ Name = 'FileSharing'; State = 'Disable' }
        @{ Name = 'Indexing'; State = 'Minimal' }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Should -Invoke -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks `
            -Times 2 -Exactly
        Should -Invoke -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks `
            -Times 1 -Exactly -ParameterFilter {
                $Name -ceq 'FileSharing' -and $State -ceq 'Disable'
            }
        Should -Invoke -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks `
            -Times 1 -Exactly -ParameterFilter {
                $Name -ceq 'Indexing' -and $State -ceq 'Minimal'
            }

        Mock -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks -MockWith {
            throw "Toggle 'FileSharing' machine state failed."
        }
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw '*machine state failed*'
        # Invocation counts accumulate across both runs: the failing run reached the
        # first entry again and must not have continued to the second.
        Should -Invoke -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks `
            -Times 2 -Exactly -ParameterFilter { $Name -ceq 'FileSharing' }
        Should -Invoke -CommandName Invoke-SynergyToggleMachineState -ModuleName Synergy.Tweaks `
            -Times 1 -Exactly -ParameterFilter { $Name -ceq 'Indexing' }
    }

    It 'limits RemovePaths to the Windows directory and propagates required removal failures' {
        $targetPath = Join-Path -Path $TestDrive -ChildPath 'protected-removal'
        New-Item -Path $targetPath -ItemType Directory -Force | Out-Null
        Mock -CommandName Remove-Item -ModuleName Synergy.Tweaks -MockWith {
            throw 'path access denied'
        } -ParameterFilter { $LiteralPath -eq $targetPath }
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'failed-removal.psd1'
        @'
@{
    Name = 'Failed RemovePaths'
    RemovePaths = @(
        @{ Path = '{windir}\protected-removal' }
    )
}
'@ | Set-Content -Path $tweakFile

        $context = New-TestContextMock
        $context.WinDir = $TestDrive
        { Invoke-SynergyTweak -Path $tweakFile -Context $context } |
            Should -Throw '*path access denied*'

        $outsideTweak = Join-Path -Path $TestDrive -ChildPath 'outside-removal.psd1'
        @'
@{
    Name = 'Outside RemovePaths'
    RemovePaths = @(
        @{ Path = '{windir}\..\outside' }
    )
}
'@ | Set-Content -Path $outsideTweak

        { Invoke-SynergyTweak -Path $outsideTweak -Context $context } |
            Should -Throw '*resolves outside the Windows directory*'
    }

    It 'skips a tweak whose option is not selected' {
        Mock -CommandName Test-SynergyOption -ModuleName Synergy.Tweaks -MockWith { $false }

        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'gated-tweak.psd1'
        @'
@{
    Name     = 'Gated Tweak'
    Option   = 'defender-disable'
    Registry = @(
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\Gated'; Name = 'Applied'; Type = 'DWord'; Data = 1 }
    )
}
'@ | Set-Content -Path $tweakFile

        Invoke-SynergyTweak -Path $tweakFile

        Test-Path -Path "$script:testRoot\Gated" | Should -BeFalse
        Should -Invoke -CommandName Write-SynergyLog -ModuleName Synergy.Tweaks -Times 1 -Exactly -ParameterFilter { $Message -like "Skipping tweak 'Gated Tweak'*" }
    }

    It 'throws on a missing tweak file' {
        { Invoke-SynergyTweak -Path (Join-Path -Path $TestDrive -ChildPath 'missing.psd1') } | Should -Throw '*not found*'
    }

    It 'throws on a tweak without a Name' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'nameless.psd1'
        Set-Content -Path $tweakFile -Value '@{ Description = "nameless" }'
        { Invoke-SynergyTweak -Path $tweakFile } | Should -Throw "*no 'Name' key*"
    }
}

Describe 'Get-SynergyTweakManifest and Invoke-SynergyTweakCategory' {
    BeforeEach {
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Tweaks -MockWith { New-TestContextMock }
        Mock -CommandName Get-SynergyContext -ModuleName Synergy.Registry -MockWith { New-TestContextMock }
        Mock -CommandName Write-SynergyLog -ModuleName Synergy.Tweaks
        Mock -CommandName Write-SynergyLog -ModuleName Synergy.Registry

        $script:tweaksRoot = Join-Path -Path $TestDrive -ChildPath 'Tweaks'
        $categoryDir = Join-Path -Path $script:tweaksRoot -ChildPath 'testing\sub'
        New-Item -Path $categoryDir -ItemType Directory -Force | Out-Null

        @'
@{
    Categories = @(
        @{
            Name   = 'testing'
            Tweaks = @(
                'first-tweak'
                'sub/second-tweak'
                'missing-tweak'
            )
        }
    )
}
'@ | Set-Content -Path (Join-Path -Path $script:tweaksRoot -ChildPath 'tweaks.manifest.psd1')

        @'
@{
    Name     = 'First Tweak'
    Registry = @(
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\Category'; Name = 'First'; Type = 'DWord'; Data = 1 }
    )
}
'@ | Set-Content -Path (Join-Path -Path $script:tweaksRoot -ChildPath 'testing\first-tweak.psd1')

        @'
@{
    Name     = 'Second Tweak'
    Registry = @(
        @{ Path = 'HKCU:\Software\SynergyRewriteTest\Category'; Name = 'Second'; Type = 'DWord'; Data = 2 }
    )
}
'@ | Set-Content -Path (Join-Path -Path $script:tweaksRoot -ChildPath 'testing\sub\second-tweak.psd1')
    }

    It 'resolves only applicable post-user-registry refreshes in declaration order without duplicates' {
        @'
@{
    Categories = @(
        @{
            Name = 'testing'
            Tweaks = @('first-tweak', 'sub/second-tweak', 'third-tweak')
        }
    )
}
'@ | Set-Content -Path (Join-Path $script:tweaksRoot 'tweaks.manifest.psd1')

        '@{ Name = ''First''; PostUserRegistryRefresh = ''ExplorerRefresh'' }' |
            Set-Content -Path (Join-Path $script:tweaksRoot 'testing\first-tweak.psd1')
        '@{ Name = ''Upgrade''; OnUpgrade = ''Only''; PostUserRegistryRefresh = ''SearchShellRefresh'' }' |
            Set-Content -Path (Join-Path $script:tweaksRoot 'testing\sub\second-tweak.psd1')
        '@{ Name = ''Duplicate''; PostUserRegistryRefresh = ''ExplorerRefresh'' }' |
            Set-Content -Path (Join-Path $script:tweaksRoot 'testing\third-tweak.psd1')

        $fresh = @(Get-SynergyTweakCategoryPostUserRegistryRefresh -Name testing `
                -TweaksRoot $script:tweaksRoot -Context (New-TestContextMock))
        $upgrade = @(Get-SynergyTweakCategoryPostUserRegistryRefresh -Name testing `
                -TweaksRoot $script:tweaksRoot -Context (New-TestContextMock -IsUpgrade $true))

        $fresh | Should -Be @('ExplorerRefresh')
        $upgrade | Should -Be @('ExplorerRefresh', 'SearchShellRefresh')
    }

    It 'throws on a missing manifest' {
        { Get-SynergyTweakManifest -Path (Join-Path -Path $TestDrive -ChildPath 'nope.psd1') } | Should -Throw '*not found*'
    }

    It 'applies a category in order and fails when a manifest-listed tweak is missing' {
        { Invoke-SynergyTweakCategory -Name 'testing' -TweaksRoot $script:tweaksRoot } |
            Should -Throw '*Tweak file not found*missing-tweak.psd1*'

        $key = Get-Item -Path "$script:testRoot\Category"
        $key.GetValue('First') | Should -Be 1
        $key.GetValue('Second') | Should -Be 2
    }

    It 'throws on an unknown category' {
        { Invoke-SynergyTweakCategory -Name 'nope' -TweaksRoot $script:tweaksRoot } | Should -Throw '*not defined*'
    }

}

Describe 'Test-SynergyTweakSchema AllowOsProtected' {
    It 'rejects a non-boolean declaration and key operations' {
        $tweakFile = Join-Path -Path $TestDrive -ChildPath 'os-protected.psd1'
        @'
@{
    Name     = 'Protected'
    Registry = @(
        @{ Path = 'HKLM:\SOFTWARE\Test'; Name = 'V'; Type = 'DWord'; Data = 1; AllowOsProtected = 'yes' }
        @{ Path = 'HKLM:\SOFTWARE\TestKey'; Operation = 'AddKey'; AllowOsProtected = $true }
    )
}
'@ | Set-Content -Path $tweakFile

        $problemText = @(Test-SynergyTweakSchema -Path $tweakFile | ForEach-Object { $_.Problem }) -join "`n"
        $problemText | Should -Match "'AllowOsProtected' must be a boolean"
        $problemText | Should -Match "applies only to 'Set' and 'Delete'"
    }
}

Describe 'Local Group Policy declaration schema' {
    It 'accepts only explicit machine DWORD policy writes' -TestCases @(
        @{ Path = 'HKLM\Software\Policies\Test'; Type = 'DWord'; Flag = '$true'; Valid = $true }
        @{ Path = 'HKCU\Software\Policies\Test'; Type = 'DWord'; Flag = '$true'; Valid = $false }
        @{ Path = 'HKLM\Software\Test'; Type = 'DWord'; Flag = '$true'; Valid = $false }
        @{ Path = 'HKLM\Software\Policies\Test'; Type = 'String'; Flag = '$true'; Valid = $false }
        @{ Path = 'HKLM\Software\Policies\Test'; Type = 'DWord'; Flag = "'false'"; Valid = $false }
    ) {
        param($Path, $Type, $Flag, $Valid)
        $file = Join-Path $TestDrive 'policy.psd1'
        Set-Content -LiteralPath $file -Value "@{ Name = 'Policy'; Registry = @(@{ Path = '$Path'; Name = 'Policy'; Type = '$Type'; Data = 0; UseGroupPolicy = $Flag }) }"
        $problems = @(Test-SynergyTweakSchema -Path $file)
        if ($Valid) { $problems.Count | Should -Be 0 }
        else { ($problems.Problem -join '; ') | Should -Match 'UseGroupPolicy' }
    }
}

Describe 'Registry verification exclusions in tweak schemas' {
    It 'requires a non-empty reason string' -TestCases @(
        @{ Value = "'Windows recreates this cache.'"; Valid = $true }
        @{ Value = '$true'; Valid = $false }
        @{ Value = "''"; Valid = $false }
        @{ Value = "' '"; Valid = $false }
    ) {
        param($Value, $Valid)
        $path = Join-Path $TestDrive 'verification.psd1'
        Set-Content -LiteralPath $path -Value "@{ Name = 'Transient'; Registry = @(@{ Path = 'HKCU\Software\Test'; Operation = 'DeleteKey'; SkipVerification = $Value }) }"
        $problems = @(Test-SynergyTweakSchema -Path $path)
        if ($Valid) { $problems.Count | Should -Be 0 }
        else { ($problems.Problem -join '; ') | Should -Match 'non-empty reason string' }
    }
}

Describe 'Configure Time Servers' {
    # PCs tweaked beyond Synergy can have Windows Time disabled; the tweak must still finish.
    It 'never stops the install when Windows Time can''t start or reload' {
        $path = Join-Path $PSScriptRoot '..\package\Executables\SynergyModules\Scripts\Tweaks\misc\config-time.psd1'
        @(Test-SynergyTweakSchema -Path $path).Count | Should -Be 0
        $tweak = Import-PowerShellDataFile -LiteralPath $path
        @($tweak.Services | Where-Object { -not $_.IgnoreErrors }).Count | Should -Be 0
        @($tweak.Run | Where-Object { -not $_.IgnoreErrors }).Count | Should -Be 0
        # The servers themselves are registry values, which need no running service.
        @($tweak.Registry | Where-Object Name -eq 'NtpServer').Count | Should -Be 1
    }
}
