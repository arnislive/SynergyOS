BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    foreach ($module in 'Synergy.Core', 'Synergy.Registry', 'Synergy.Toggles', 'Synergy.Tweaks') {
        Import-Module (Join-Path $script:SynergyTestModulesRoot "$module\$module.psd1") -Force
    }
    $script:choiceContext = [pscustomobject]@{
        IsArm64 = $false; WindowsBuild = 26200; IsUpgrade = $false
        IsInstallStateBacked = $true; Options = @()
    }
    $script:choiceFile = Join-Path $TestDrive 'choice.psd1'
    $healthPath = Join-Path $script:SynergyTestScriptsRoot 'Entry\Test-SynergyHealth.ps1'
    $healthAst = [System.Management.Automation.Language.Parser]::ParseFile($healthPath, [ref]$null, [ref]$null)
    foreach ($functionName in 'Get-SynergyHealthReport', 'Get-SynergyHealthStandaloneTweakPath') {
        $function = $healthAst.Find({
            param($node)
            $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $functionName
        }, $false)
        . ([scriptblock]::Create($function.Extent.Text))
    }
    $script:healthDocument = [pscustomobject]@{
        installedVersion = 'test'; installedAt = 'test'; mode = 'Reapply'
        options = @(); history = @(); toggles = [pscustomobject]@{}
    }
    @'
@{
    Name = 'Choice fixture'
    Registry = @(
        @{ Path = 'HKLM\SOFTWARE\SynergyHealthFixture'; Name = 'Location'; Type = 'String'; Data = 'Deny'; VerifyWithToggle = @{ Name = 'Location'; State = 1; Type = 'String'; Data = 'Allow' } }
        @{ Path = 'HKLM\SOFTWARE\SynergyHealthFixture'; Name = 'Copilot'; Type = 'DWord'; Data = 1; VerifyWithToggle = @{ Name = 'Copilot'; State = 1; Operation = 'Delete' } }
        @{ Path = 'HKLM\SOFTWARE\SynergyHealthFixture'; Name = 'Unrelated'; Type = 'String'; Data = 'Deny' }
    )
}
'@ | Set-Content -LiteralPath $script:choiceFile
}

Describe 'Health expectations for explicitly applied machine choices' {
    BeforeEach {
        Mock -ModuleName Synergy.Registry Get-SynergyRegistryValueState {
            param($Name)
            switch ($Name) {
                'Location' { [pscustomobject]@{ KeyExists = $true; ValueExists = $true; Kind = 'String'; Data = 'Allow' } }
                'Copilot' { [pscustomobject]@{ KeyExists = $true; ValueExists = $false; Kind = $null; Data = $null } }
                'Unrelated' { [pscustomobject]@{ KeyExists = $true; ValueExists = $true; Kind = 'String'; Data = 'Deny' } }
            }
        }
    }

    It 'returns an empty table when no toggle state was recorded' {
        $records = Get-SynergyToggleStateRecords -StateRoot (Join-Path $TestDrive 'missing-state')
        $records | Should -BeOfType [hashtable]
        $records.Count | Should -Be 0
    }

    It 'builds the entry-point report using public commands and forwards the recorded choices' {
        Mock Test-SynergyToggleDrift { @() }
        Mock Get-SynergyToggleStateRecords { @{ Location = 1; Copilot = 1 } }
        Mock Get-SynergyToggleRegistryOwnership { @{ Values = @{ 'HKLM\FIXTURE|' = $true }; Trees = @{} } }
        Mock Test-SynergyTweakCategory { @() }
        Mock Test-SynergyTweakCategory -ParameterFilter { $RegistryScope -eq 'CurrentUser' } {
            [pscustomobject]@{ Tweak = 'user-fixture'; Kind = 'Registry'; Target = 'HKCU\Fixture'; Reason = 'value is missing' }
        }
        $report = Get-SynergyHealthReport -Context $script:choiceContext -Document $script:healthDocument -Categories privacy
        $report.healthy | Should -BeFalse
        @($report.tweakDrift).Count | Should -Be 1
        $report.tweakDrift[0].Tweak | Should -Be 'user-fixture'
        Should -Invoke Get-SynergyToggleStateRecords -Times 1 -Exactly
        Should -Invoke Get-SynergyToggleRegistryOwnership -Times 1 -Exactly -ParameterFilter {
            $IgnoreInvalidDefinitions -and $Records.Location -eq 1 -and $Records.Copilot -eq 1
        }
        Should -Invoke Test-SynergyToggleDrift -Times 1 -Exactly -ParameterFilter {
            @($Scope) -contains 'Machine' -and @($Scope) -contains 'User'
        }
        Should -Invoke Test-SynergyTweakCategory -Times 3 -Exactly
        foreach ($scope in 'Machine', 'ProtectedCurrentUser', 'CurrentUser') {
            Should -Invoke Test-SynergyTweakCategory -Times 1 -Exactly -ParameterFilter {
                $Name -eq 'privacy' -and $RegistryScope -ceq $scope -and
                $RecordedToggleStates.Location -eq 1 -and $RecordedToggleStates.Copilot -eq 1 -and
                $RegistryOwnership['Values'].ContainsKey('HKLM\FIXTURE|')
            }
        }
    }

    It 'is not healthy when only a recorded toggle state drifted' {
        Mock Test-SynergyToggleDrift {
            [pscustomobject]@{ Toggle = 'Location'; State = 1; Scope = 'Machine'; Kind = 'Registry'; Target = 'HKLM\Fixture'; Reason = 'value data differs' }
        }
        Mock Get-SynergyToggleStateRecords { @{} }
        Mock Test-SynergyTweakCategory { @() }
        $report = Get-SynergyHealthReport -Context $script:choiceContext -Document $script:healthDocument -Categories privacy
        $report.healthy | Should -BeFalse
        @($report.toggleDrift).Count | Should -Be 1
        @($report.tweakDrift).Count | Should -Be 0
    }

    It 'checks the Standalone tweaks the install plan ran, in machine scope with the recorded choices' {
        $manifest = @{ Standalone = @(
                @{ Slug = 'scripts/fresh-only'; ParentModes = @('Fresh') }
                @{ Slug = 'qol/nested/upgrade-only'; ParentModes = @('Upgrade') }
            ) }
        $root = Join-Path $TestDrive 'Tweaks'
        @(Get-SynergyHealthStandaloneTweakPath -Context $script:choiceContext -Manifest $manifest -TweaksRoot $root) |
            Should -Be @(Join-Path $root 'scripts\fresh-only.psd1')
        $upgraded = $script:choiceContext.PSObject.Copy()
        $upgraded.IsUpgrade = $true
        @(Get-SynergyHealthStandaloneTweakPath -Context $upgraded -Manifest $manifest -TweaksRoot $root) |
            Should -Be @(Join-Path $root 'qol\nested\upgrade-only.psd1')

        # The fixture's HKLM entries drift only when read in machine scope.
        Mock Test-SynergyToggleDrift { @() }
        Mock Test-SynergyTweakCategory { @() }
        Mock Get-SynergyToggleStateRecords { @{} }
        $report = Get-SynergyHealthReport -Context $script:choiceContext -Document $script:healthDocument -Categories privacy `
            -StandaloneTweakPaths $script:choiceFile
        $report.healthy | Should -BeFalse
        @($report.tweakDrift | Where-Object Tweak -eq 'Choice fixture').Count | Should -Be 2

        Mock Get-SynergyToggleStateRecords { @{ Location = 1; Copilot = 1 } }
        $report = Get-SynergyHealthReport -Context $script:choiceContext -Document $script:healthDocument -Categories privacy `
            -StandaloneTweakPaths $script:choiceFile
        $report.healthy | Should -BeTrue
    }

    It 'reports <Expected> drifted values when the recorded choices are <Label>' -TestCases @(
        @{ Label = 'absent'; Recorded = @{}; Expected = 2 }
        @{ Label = 'enabled'; Recorded = @{ Location = 1; Copilot = 1 }; Expected = 0 }
        @{ Label = 'in another state'; Recorded = @{ Location = 0; Copilot = 0 }; Expected = 2 }
    ) {
        $drift = @(Test-SynergyTweak -Path $script:choiceFile -Context $script:choiceContext -RecordedToggleStates $Recorded)
        $drift.Count | Should -Be $Expected
        if ($Expected) {
            @($drift.Reason) | Should -Contain 'value data differs'
            @($drift.Reason) | Should -Contain 'value is missing'
        }
    }

    It 'still detects a wrong override value and unrelated drift' {
        Mock -ModuleName Synergy.Registry Get-SynergyRegistryValueState {
            [pscustomobject]@{ KeyExists = $true; ValueExists = $true; Kind = 'String'; Data = 'Wrong' }
        }
        $drift = @(Test-SynergyTweak -Path $script:choiceFile -Context $script:choiceContext -RecordedToggleStates @{ Location = 1; Copilot = 1 })
        $drift.Count | Should -Be 3
        ($drift | Where-Object Target -like '*\Copilot').Reason | Should -Be 'value still exists'
    }

    It 'passes recorded choices through manifest category verification' {
        $root = Join-Path $TestDrive 'tree'
        New-Item (Join-Path $root 'Cat') -ItemType Directory -Force | Out-Null
        Copy-Item $script:choiceFile (Join-Path $root 'Cat\choice.psd1')
        "@{ Categories = @( @{ Name = 'Cat'; Tweaks = @('choice') } ) }" | Set-Content (Join-Path $root 'tweaks.manifest.psd1')
        @(Test-SynergyTweakCategory -Name Cat -TweaksRoot $root -Context $script:choiceContext -RecordedToggleStates @{ Location = 1; Copilot = 1 }).Count | Should -Be 0
    }

    It 'validates the supported override declarations' {
        @(Test-SynergyTweakSchema -Path $script:choiceFile).Count | Should -Be 0
    }

    It 'rejects malformed or scope-ambiguous override metadata' -TestCases @(
        @{ Replacement = "VerifyWithToggle = 'Location'" }
        @{ Replacement = "VerifyWithToggle = @{ Name = 'Location'; State = '1'; Type = 'String'; Data = 'Allow' }" }
        @{ Replacement = "VerifyWithToggle = @{ Name = 'Location'; State = 1; Operation = 'DeleteKey' }" }
        @{ Replacement = "VerifyWithToggle = @{ Name = 'Location'; State = 1; Type = 'String' }" }
        @{ Replacement = "SkipVerification = 'Ignore'; VerifyWithToggle = @{ Name = 'Location'; State = 1; Type = 'String'; Data = 'Allow' }" }
    ) {
        param($Replacement)
        $invalid = Join-Path $TestDrive 'invalid.psd1'
        (Get-Content $script:choiceFile -Raw).Replace("VerifyWithToggle = @{ Name = 'Location'; State = 1; Type = 'String'; Data = 'Allow' }", $Replacement) | Set-Content $invalid
        (@(Test-SynergyTweakSchema -Path $invalid).Problem -join "`n") | Should -BeLike '*VerifyWithToggle*'
    }

    It 'verifies a replayed current-user choice in the requested user scope' {
        $userFile = Join-Path $TestDrive 'user.psd1'
        (Get-Content $script:choiceFile -Raw).Replace('HKLM\', 'HKCU\') | Set-Content $userFile
        @(Test-SynergyTweakSchema -Path $userFile).Count | Should -Be 0
        @(Test-SynergyTweak -Path $userFile -RegistryScope CurrentUser -Context $script:choiceContext).Count | Should -Be 2
        @(Test-SynergyTweak -Path $userFile -RegistryScope CurrentUser -Context $script:choiceContext -RecordedToggleStates @{ Location = 1; Copilot = 1 }).Count | Should -Be 0
        Should -Invoke -ModuleName Synergy.Registry Get-SynergyRegistryValueState -ParameterFilter { $Path -like 'HKLM*' } -Times 0 -Exactly
    }

    It 'rejects an override on a registry scope health cannot verify' {
        # The default-user hive is a valid tweak target, so only the override rule rejects this.
        $invalid = Join-Path $TestDrive 'default-user.psd1'
        (Get-Content $script:choiceFile -Raw).Replace(
            "Path = 'HKLM\SOFTWARE\SynergyHealthFixture'; Name = 'Location'",
            "Path = 'HKU\Synergy_DefaultUser\SOFTWARE\SynergyHealthFixture'; Name = 'Location'") | Set-Content $invalid
        (@(Test-SynergyTweakSchema -Path $invalid).Problem -join "`n") | Should -BeLike '*VerifyWithToggle*'
    }
}
