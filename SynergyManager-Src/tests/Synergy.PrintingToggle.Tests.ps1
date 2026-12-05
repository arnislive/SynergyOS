BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    # The companion calls these after Import-SynergyModule (mocked below); load the real
    # modules once so the mocks have a command to shadow inside Synergy.Toggles.
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Services\Synergy.Services.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Shell\Synergy.Shell.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    $script:printing = Get-SynergyToggleDefinition -Name Printing -TogglesRoot $togglesRoot

    # Runs the machine action the way the engine does: with the engine's own $Toggle
    # context, dot-sourced inside Synergy.Toggles under strict mode.
    function Invoke-PrintingMachineAction {
        param([bool]$Silent = $true)

        InModuleScope Synergy.Toggles {
            $context = New-SynergyToggleContext -Definition $d -StateName 'Enable' -Silent:$silent -StateRoot 'HKCU:\Unused'
            Invoke-SynergyToggleFunction -Definition $d -FunctionName ([string]$d['States']['Enable']['MachineAction']) `
                -Toggle $context -Label 'test'
        } -Parameters @{ d = $script:printing; silent = $Silent }
    }
}

Describe 'Enable Printing with optional tools that cannot be added' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Write-SynergyPartial -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Set-SynergyServiceStartup -ModuleName Synergy.Toggles
        Mock Set-SynergySettingsPageVisibility -ModuleName Synergy.Toggles
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { throw 'Silent work must not prompt.' }
        # Windows Update is off: every capability download fails, the features enable.
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles {
            if ($ArgumentList -contains '/Add-Capability') {
                throw 'DISM exited with code 0x800f0954.'
            }
        }
    }

    It 'still enables printing during silent replay and logs the missing console' {
        Invoke-PrintingMachineAction

        Should -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -Times 4 -Exactly -ParameterFilter {
            $ArgumentList -contains '/Enable-Feature'
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*Print.Management.Console*0x800f0954*' -and -not $NoConsole
        }
        Should -Not -Invoke Write-SynergyPartial -ModuleName Synergy.Toggles
    }

    It 'reports each optional tool it could not add as partly done' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }

        Invoke-PrintingMachineAction -Silent $false

        Should -Invoke Write-SynergyPartial -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            ($Text -join ' ') -like '*the Print Management console*'
        }
        Should -Invoke Write-SynergyPartial -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            ($Text -join ' ') -like '*Windows Fax and Scan*'
        }
        # The partial line already tells the user; the diagnostic goes to the log only.
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 2 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $NoConsole
        }
    }

    It 'still fails when a printing feature cannot be enabled' {
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles {
            if ($ArgumentList -contains '/FeatureName:Printing-Foundation-Features') {
                throw 'feature failed'
            }
        }

        { Invoke-PrintingMachineAction } | Should -Throw '*feature failed*'
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles -ParameterFilter {
            $ArgumentList -contains '/Add-Capability'
        }
    }
}
