BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Search\Synergy.Search.psd1') -Force
    $script:indexRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
}
Describe 'Interactive indexing across the TrustedInstaller boundary' {
    BeforeEach {
        Mock Test-SynergyAdmin -ModuleName Synergy.Toggles { $true }
        Mock Test-SynergySystem -ModuleName Synergy.Toggles { $false }
        Mock Test-SynergyTrustedInstaller -ModuleName Synergy.Toggles { $false }
        Mock Show-SynergyTogglePreamble -ModuleName Synergy.Toggles {}
        Mock Invoke-SynergyTogglePostAction -ModuleName Synergy.Toggles {}
        Mock Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles {}
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
    }
    It 'passes the yes choice as a fixed state to a silent broker' {
        Invoke-SynergyToggle -Name Indexing -State Enable -TogglesRoot $script:indexRoot
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'Indexing' -and $State -ceq 'EnableRespectPowerModes' -and $Silent
        }
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly
    }
    It 'passes the no choice without substituting the preserved value' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }
        Invoke-SynergyToggle -Name Indexing -State Enable -TogglesRoot $script:indexRoot
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -ceq 'EnableIgnorePowerModes' -and $Silent
        }
    }
    It 'does not prompt or select an explicit power choice during silent replay' {
        Invoke-SynergyToggle -Name Indexing -State Enable -Silent -TogglesRoot $script:indexRoot
        Should -Not -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles
        Should -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter { $State -ceq 'Enable' -and $Silent }
    }
    It 'keeps the administrator relaunch interactive' {
        Mock Test-SynergyAdmin -ModuleName Synergy.Toggles { $false }
        Mock Invoke-SynergyToggleElevatedChild -ModuleName Synergy.Toggles {}
        Invoke-SynergyToggle -Name Indexing -State Enable -TogglesRoot $script:indexRoot
        # Invoke-Toggle.ps1 reads any of these spellings as silent, and the child must
        # still get the public state so it asks the power-mode question itself.
        Should -Invoke Invoke-SynergyToggleElevatedChild -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $stateIndex = [array]::IndexOf($ArgumentList, '-State')
            @($ArgumentList | Where-Object { $_ -match '^[/-](silent|quiet)$' }).Count -eq 0 -and
                $stateIndex -ge 0 -and $ArgumentList[$stateIndex + 1].Trim('"') -ceq 'Enable'
        }
        Should -Not -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles
    }
    It 'rejects an unrecognized selector result before dispatch' {
        Mock Invoke-SynergyToggleFunction -ModuleName Synergy.Toggles { 'UnknownState' }
        { Invoke-SynergyToggle -Name Indexing -State Enable -TogglesRoot $script:indexRoot } | Should -Throw '*exactly one installed state name*'
        Should -Not -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles
    }
    It 'does not dispatch after a cancelled selector' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { throw 'selection cancelled' }
        { Invoke-SynergyToggle -Name Indexing -State Enable -TogglesRoot $script:indexRoot } | Should -Throw '*selection cancelled*'
        Should -Not -Invoke Invoke-SynergyTrustedInstaller -ModuleName Synergy.Toggles
    }
}
Describe 'Selected indexing records reflect completed work' {
    BeforeAll {
        $script:indexing = Get-SynergyToggleDefinition -Name Indexing -TogglesRoot $script:indexRoot

        # Runs the broker's machine action for a fixed internal state the way the
        # engine does: dot-sourced inside Synergy.Toggles under strict mode.
        function Invoke-SelectedIndexing {
            param([Parameter(Mandatory = $true)][string]$State)

            InModuleScope Synergy.Toggles {
                $context = New-SynergyToggleContext -Definition $d -StateName $s -Silent -StateRoot 'HKCU:\Unused'
                Invoke-SynergyToggleFunction -Definition $d -FunctionName ([string]$d['States'][$s]['MachineAction']) `
                    -Toggle $context -Label 'test'
            } -Parameters @{ d = $script:indexing; s = $State }
        }
    }
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles
        Mock Set-SynergyToggleState -ModuleName Synergy.Toggles
    }
    It 'applies the explicit value and keeps the existing replay record' -ForEach @(
        @{ Choice = 'EnableRespectPowerModes'; Value = 1 }
        @{ Choice = 'EnableIgnorePowerModes'; Value = 0 }
    ) {
        Invoke-SelectedIndexing -State $Choice
        Should -Invoke Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -ceq 'Full' -and $RespectPowerModes -eq $Value -and -not $PreservePowerModes
        }
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'Indexing' -and $State -eq 2 -and $StateRoot -ceq 'HKCU:\Unused'
        }
    }
    It 'does not overwrite a record if preset application fails' {
        Mock Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles { throw 'preset failed' }
        { Invoke-SelectedIndexing -State EnableRespectPowerModes } | Should -Throw '*preset failed*'
        Should -Not -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles
    }
}
