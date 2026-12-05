BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Shell\Synergy.Shell.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Search\Synergy.Search.psd1') -Force
    $script:choiceRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'

    # Runs a state's machine action the way the engine does: with the engine's own
    # $Toggle context, dot-sourced inside Synergy.Toggles under strict mode, so
    # module-scoped mocks apply and a strict-mode failure shows up here too.
    function Invoke-MachineAction {
        param(
            [Parameter(Mandatory = $true)][string]$Toggle,
            [Parameter(Mandatory = $true)][string]$State,
            [bool]$Silent = $true
        )

        $definition = Get-SynergyToggleDefinition -Name $Toggle -TogglesRoot $script:choiceRoot
        InModuleScope Synergy.Toggles {
            $context = New-SynergyToggleContext -Definition $d -StateName $s -Silent:$silent -StateRoot 'HKCU:\Unused'
            Invoke-SynergyToggleFunction -Definition $d -FunctionName ([string]$d['States'][$s]['MachineAction']) `
                -Toggle $context -Label 'test'
        } -Parameters @{ d = $definition; s = $State; silent = $Silent }
    }
}

Describe 'Independent choices survive toggle replay' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Write-SynergyStep -ModuleName Synergy.Toggles
        Mock Write-SynergyWarning -ModuleName Synergy.Toggles
        Mock Write-SynergySuccess -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { throw 'Silent work must not prompt.' }
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Set-SynergySettingsPageVisibility -ModuleName Synergy.Toggles
        Mock Get-Service -ModuleName Synergy.Toggles { [pscustomobject]@{ Status = 'Stopped' } }
        Mock Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles
        Mock Set-SynergyToggleState -ModuleName Synergy.Toggles
    }

    It 'preserves search location and disabled indexing in silent Web Search enable' {
        Invoke-MachineAction -Toggle WebSearch -State Enable
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'records indexing only after an explicit successful indexing change' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
        Invoke-MachineAction -Toggle WebSearch -State Enable -Silent $false
        Should -Invoke Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -eq 'Full' -and $PreservePowerModes
        }
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'Indexing' -and $State -eq 2 -and $StateRoot -ceq 'HKCU:\Unused'
        }
    }

    It 'preserves power-mode handling when full indexing is replayed' {
        Invoke-MachineAction -Toggle Indexing -State Enable
        Should -Invoke Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $State -eq 'Full' -and $PreservePowerModes
        }
        Should -Not -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles
    }

    It 'preserves independent account consumer and Store policies in silent Phone Link enable' {
        $definition = Get-SynergyToggleDefinition -Name PhoneLink -TogglesRoot $script:choiceRoot
        @($definition.States.Enable.Registry | Where-Object {
            $_.Name -in @('NoConnectedUser', 'DisableWindowsConsumerFeatures', 'AutoDownload')
        }) | Should -HaveCount 0
        Invoke-MachineAction -Toggle PhoneLink -State Enable
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'does not change hibernation when its optional change is declined' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }
        Mock Test-Path -ModuleName Synergy.Toggles { $true } -ParameterFilter { $LiteralPath -like '*\powercfg.exe' }
        Mock Invoke-SynergyToggleNativeCommand -ModuleName Synergy.Toggles
        Mock Invoke-SynergyToggleMachineState -ModuleName Synergy.Toggles
        Invoke-MachineAction -Toggle Sleep -State Disable -Silent $false
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 1 -Exactly
        Should -Invoke Invoke-SynergyToggleMachineState -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'does not change broader policies when every Phone Link enable dependency is declined' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $false }
        Invoke-MachineAction -Toggle PhoneLink -State Enable -Silent $false
        Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 3 -Exactly
        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'does not record indexing if the explicitly requested change fails' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { $true }
        Mock Set-SynergyIndexingMachineState -ModuleName Synergy.Toggles { throw 'indexing failed' }
        { Invoke-MachineAction -Toggle WebSearch -State Enable -Silent $false } | Should -Throw '*indexing failed*'
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 0 -Exactly
    }

    It 'retains user tracking preferences when recent items are unlocked' {
        $definition = Get-SynergyToggleDefinition -Name RecentItems -TogglesRoot $script:choiceRoot
        @($definition.States.Enable.Registry | Where-Object {
            $_.Name -in @('Start_TrackProgs', 'Start_TrackDocs')
        }) | Should -HaveCount 0
    }

    It 'leaves administrator update policies outside the unpause operation' {
        $definition = Get-SynergyToggleDefinition -Name PauseUpdates -TogglesRoot $script:choiceRoot
        @($definition.States.Disable.Registry | Where-Object {
            $_.Path -like '*\Policies\Microsoft\Windows\WindowsUpdate'
        }) | Should -HaveCount 0
    }

    It 'rejects old full-network-repair records before resolving any executable work' {
        $definition = Get-SynergyToggleDefinition -Name DefaultSynergyNetwork -TogglesRoot $script:choiceRoot
        InModuleScope Synergy.Toggles -Parameters @{ root = $script:choiceRoot; definition = $definition } {
            foreach ($state in $definition.States.Values) {
                Test-SynergyToggleRecordsState -Definition $definition -StateEntry $state | Should -BeFalse
            }
            Mock Get-ItemProperty { [pscustomobject]@{ state = 0 } }
            Mock Get-SynergyToggleReplayDefinition { $definition }
            Mock Get-SynergyToggleStateWork { throw 'Network repair must never resolve to replay work.' }
            $key = [pscustomobject]@{ PSPath = 'HKCU:\Unused'; PSChildName = 'DefaultSynergyNetwork' }
            $key | Add-Member ScriptMethod GetValueKind {
                param($name)
                if ($name -ne 'state') { throw 'Unexpected registry value queried.' }
                [Microsoft.Win32.RegistryValueKind]::DWord
            }
            try {
                Resolve-SynergyToggleReplayRecord -Subkey $key -TogglesRoot $root
                throw 'Expected a stale record.'
            }
            catch {
                $_.Exception.Data['SynergyToggleReplayRecordDisposition'] | Should -BeExactly 'Stale' -Because $_.Exception.Message
            }
            Should -Invoke Get-SynergyToggleStateWork -Times 0 -Exactly
        }
    }
}
