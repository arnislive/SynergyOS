BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    foreach ($module in 'Synergy.Core', 'Synergy.Registry', 'Synergy.Toggles', 'Synergy.Tweaks') {
        Import-Module (Join-Path $script:SynergyTestModulesRoot "$module\$module.psd1") -Force
    }
    $script:synergyModulesRoot = Split-Path -Parent $script:SynergyTestScriptsRoot
    $script:fileSharing = Get-SynergyToggleDefinition -Name FileSharing -TogglesRoot (Join-Path $script:synergyModulesRoot 'Toggles')

    # Runs the Enable user action the way the engine does: with the engine's own
    # $Toggle context, dot-sourced inside Synergy.Toggles under strict mode.
    function Invoke-NetworkPaneChoice {
        param([bool]$Silent)

        InModuleScope Synergy.Toggles {
            $context = New-SynergyToggleContext -Definition $d -StateName 'Enable' -Silent:$silent -StateRoot 'HKCU:\TestState'
            Invoke-SynergyToggleFunction -Definition $d -FunctionName ([string]$d['States']['Enable']['UserAction']) `
                -Toggle $context -Label 'test'
        } -Parameters @{ d = $script:fileSharing; silent = $Silent }
    }
}

Describe 'Independent Explorer Network choice' {
    BeforeEach {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }
        Mock Invoke-SynergyToggle -ModuleName Synergy.Toggles {}
    }

    It 'does not change visibility during service replay or when the optional choice is declined' {
        Invoke-NetworkPaneChoice -Silent $true
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        Invoke-NetworkPaneChoice -Silent $false
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Invoke-SynergyToggle -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'uses the recording and replay owner when the user requests Network visibility' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
        Invoke-NetworkPaneChoice -Silent $false
        Should -Invoke Invoke-SynergyToggle -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'NetworkNavigationPane' -and $State -ceq 'Enable' -and $StateRoot -eq 'HKCU:\TestState' -and $NoExplorerRestart -and $DeferPostAction
        }
    }

    It 'keeps the fresh hidden default and detects a failed explicit visibility choice' {
        $path = Join-Path $script:SynergyTestScriptsRoot 'Tweaks\qol\explorer\disable-network-navigation-pane.psd1'
        $togglesRoot = Join-Path $script:synergyModulesRoot 'Toggles'
        # Tweak verification looks up recorded toggles under %windir%\SynergyModules by
        # default, so the test supplies the package's own definition.
        $script:networkPane = Get-SynergyToggleDefinition -Name NetworkNavigationPane -TogglesRoot $togglesRoot
        Mock -ModuleName Synergy.Tweaks Get-SynergyToggleDefinition { $script:networkPane } -ParameterFilter { $Name -ceq 'NetworkNavigationPane' }
        Mock -ModuleName Synergy.Tweaks Get-SynergyToggleDefinition { throw "No toggle definition named '$Name' was found." }
        Mock -ModuleName Synergy.Toggles Get-SynergyToggleStateRecords { @{ NetworkNavigationPane = 1 } }
        Mock -ModuleName Synergy.Registry Get-SynergyRegistryValueState {
            [pscustomobject]@{ KeyExists = $true; ValueExists = $true; Kind = 'DWord'; Data = 0 }
        }
        $context = [pscustomobject]@{ IsArm64 = $false; WindowsBuild = 26200; IsUpgrade = $false; Options = @() }
        @(Test-SynergyTweak -Path $path -RegistryScope CurrentUser -Context $context).Count | Should -Be 0

        # The recorded choice owns the value, so tweak verification leaves it to the
        # toggle, which finds Network still hidden.
        @(Test-SynergyTweak -Path $path -RegistryScope CurrentUser -Context $context -RecordedToggleStates @{ NetworkNavigationPane = 1 }).Count | Should -Be 0
        $toggleDrift = @(Test-SynergyToggleDrift -Scope User -TogglesRoot $togglesRoot)
        $toggleDrift.Count | Should -Be 1
        $toggleDrift[0].Toggle | Should -BeExactly 'NetworkNavigationPane'
        $toggleDrift[0].Reason | Should -Be 'value still exists'

        # Without a loadable definition, VerifyWithToggle still expects the recorded choice.
        Mock -ModuleName Synergy.Tweaks Get-SynergyToggleDefinition { throw "No toggle definition named '$Name' was found." } -ParameterFilter { $Name -ceq 'NetworkNavigationPane' }
        $drift = @(Test-SynergyTweak -Path $path -RegistryScope CurrentUser -Context $context -RecordedToggleStates @{ NetworkNavigationPane = 1 })
        $drift.Count | Should -Be 1
        $drift[0].Reason | Should -Be 'value still exists'

        Mock -ModuleName Synergy.Registry Get-SynergyRegistryValueState {
            [pscustomobject]@{ KeyExists = $true; ValueExists = $false; Kind = $null; Data = $null }
        }
        @(Test-SynergyTweak -Path $path -RegistryScope CurrentUser -Context $context -RecordedToggleStates @{ NetworkNavigationPane = 1 }).Count | Should -Be 0
        @(Test-SynergyToggleDrift -Scope User -TogglesRoot $togglesRoot).Count | Should -Be 0
    }
}
