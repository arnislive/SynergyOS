BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    $script:togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
}

# The machine work runs in the silent TrustedInstaller broker, so the warning before
# force-enabling every mitigation can only come from the administrator window.
Describe 'Enable All Mitigations confirmation' {
    BeforeEach {
        Mock Test-SynergyAdmin -ModuleName Synergy.Toggles { $true }
        Mock Test-SynergySystem -ModuleName Synergy.Toggles { $false }
        Mock Test-SynergyTrustedInstaller -ModuleName Synergy.Toggles { $false }
        # The preamble itself runs: a definition-wide Warning would gate every state there.
        Mock Write-SynergyTitle -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Invoke-SynergyTogglePostAction -ModuleName Synergy.Toggles
        Mock Write-SynergyWarning -ModuleName Synergy.Toggles
        $script:confirmed = $false
        $script:confirmedBeforeBroker = $null
        Mock Wait-SynergyContinue -ModuleName Synergy.Toggles { $script:confirmed = $true }
        Mock Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles { $script:confirmedBeforeBroker = $script:confirmed }
    }

    It 'warns and waits in the administrator window before the broker runs' {
        Invoke-SynergyToggle -Name Mitigations -State Enable -TogglesRoot $script:togglesRoot

        Should -Invoke Write-SynergyWarning -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            ($Text -join ' ') -like '*force-enables every security mitigation*'
        }
        Should -Invoke Wait-SynergyContinue -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'Mitigations' -and $State -ceq 'Enable' -and $Silent
        }
        $script:confirmedBeforeBroker | Should -BeTrue
    }

    It 'does not warn during silent replay' {
        Invoke-SynergyToggle -Name Mitigations -State Enable -Silent -TogglesRoot $script:togglesRoot

        Should -Not -Invoke Wait-SynergyContinue -ModuleName Synergy.Toggles
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -ceq 'Enable' -and $Silent
        }
    }

    It 'leaves the other states without a confirmation' -ForEach @(
        @{ Choice = 'Disable' }
        @{ Choice = 'WindowsDefault' }
    ) {
        Invoke-SynergyToggle -Name Mitigations -State $Choice -TogglesRoot $script:togglesRoot

        Should -Not -Invoke Write-SynergyWarning -ModuleName Synergy.Toggles
        Should -Not -Invoke Wait-SynergyContinue -ModuleName Synergy.Toggles
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -ceq $Choice
        }
    }
}
