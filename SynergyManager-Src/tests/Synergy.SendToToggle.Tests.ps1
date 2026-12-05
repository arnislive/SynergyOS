BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Shell\Synergy.Shell.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force

    $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    $script:SendTo = Get-SynergyToggleDefinition -Name SendToContextMenu -TogglesRoot $togglesRoot

    # Runs the companion as the engine does (dot-sourced into the module scope under
    # strict mode), so module-scoped mocks, including private engine helpers, apply.
    function Invoke-SendToChooser {
        param([bool]$Silent)

        $toggle = [pscustomobject]@{ Name = 'SendToContextMenu'; State = 'Debloat'; Silent = $Silent }
        InModuleScope Synergy.Toggles {
            Invoke-SynergyToggleFunction -Definition $d -FunctionName 'Invoke-SynergySendToContextMenuChooser' `
                -Toggle $t -Label 'test'
        } -Parameters @{ d = $script:SendTo; t = $toggle }
    }
}

Describe 'Send To companion' {
    BeforeEach {
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Write-SynergyPartial -ModuleName Synergy.Toggles
        Mock Write-SynergyNextStep -ModuleName Synergy.Toggles
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
        # Like the real function, only the interactive dialog reports whether it applied.
        Mock Set-SynergySendToContextMenu -ModuleName Synergy.Toggles { if (-not $DebloatDefaults) { $true } }
        Mock Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles
        # An elevated window skips the restart question, so the test host's own token
        # mustn't decide these cases.
        Mock Test-SynergyAdmin -ModuleName Synergy.Toggles { $false }
        Mock Test-SynergySystem -ModuleName Synergy.Toggles { $false }
    }

    It 'applies the Synergy defaults silently without asking or restarting Explorer' {
        @(Invoke-SendToChooser -Silent $true).Count | Should -Be 0

        Should -Invoke Set-SynergySendToContextMenu -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $DebloatDefaults }
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'restarts Explorer through the engine helper after an applied choice' {
        @(Invoke-SendToChooser -Silent $false).Count | Should -Be 0

        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $DefaultYes }
        Should -Invoke Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles -Times 1 -Exactly `
            -ParameterFilter { $Operation -ceq 'ExplorerRefresh' }
        Should -Invoke Write-SynergyPartial -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Write-SynergyNextStep -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'gives restart guidance instead of asking when run as <Account>' -ForEach @(
        @{ Account = 'an administrator'; Elevated = 'Test-SynergyAdmin' }
        @{ Account = 'SYSTEM'; Elevated = 'Test-SynergySystem' }
    ) {
        Mock $Elevated -ModuleName Synergy.Toggles { $true }

        Invoke-SendToChooser -Silent $false

        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Write-SynergyNextStep -ModuleName Synergy.Toggles -Times 1 -Exactly
    }

    It 'neither asks nor restarts Explorer when the dialog is cancelled' {
        Mock Set-SynergySendToContextMenu -ModuleName Synergy.Toggles { $false }

        Invoke-SendToChooser -Silent $false

        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'leaves Explorer alone when the restart is declined' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }

        Invoke-SendToChooser -Silent $false

        Should -Invoke Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'reports a failed Explorer restart as partly done instead of not applied' {
        Mock Invoke-SynergyToggleCurrentSessionShellRefresh -ModuleName Synergy.Toggles {
            throw 'Current-session toggle shell refresh exited with code 14.'
        }

        { Invoke-SendToChooser -Silent $false } | Should -Not -Throw

        Should -Invoke Write-SynergyPartial -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Level -ceq 'Warning' -and $Message -like '*exited with code 14*'
        }
    }
}
