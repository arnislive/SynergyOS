BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = $script:SynergyTestModulesRoot

    Import-Module (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $modulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force

    $script:SynergyModulesPath = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules'
    $script:NVidiaServiceKey = 'HKLM:\SYSTEM\CurrentControlSet\Services\NVDisplay.ContainerLocalSystem'
}

# Runs the real reset core against the installed Services definitions and their real
# applicability checks; only the work each default would do is replaced.
Describe 'Invoke-SynergyServiceDefaultsReset' {
    BeforeEach {
        $script:applied = [Collections.Generic.List[string]]::new()
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Toggles
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Get-SynergyContext -ModuleName Synergy.Toggles {
            [pscustomobject]@{
                WinDir           = [Environment]::GetFolderPath('Windows')
                SynergyModulesPath = $script:SynergyModulesPath
                WindowsBuild     = 26100
            }
        }
        Mock Invoke-SynergyToggleScopedWork -ModuleName Synergy.Toggles {
            $script:applied.Add("$($Toggle.Name):$($Toggle.State)")
        }
        Mock Invoke-SynergyToggleFunction -ModuleName Synergy.Toggles -ParameterFilter { $Label -eq 'context action' }
        Mock Set-SynergyToggleState -ModuleName Synergy.Toggles
    }

    It 'skips the NVIDIA service default on a PC without the NVIDIA driver and applies the rest' {
        Mock Test-Path -ModuleName Synergy.Toggles { $false } -ParameterFilter { $LiteralPath -eq $script:NVidiaServiceKey }

        InModuleScope Synergy.Toggles { Invoke-SynergyServiceDefaultsReset }

        $script:applied | Should -Be @(
            'Bluetooth:Enable'
            'LanmanWorkstation:Enable'
            'NetworkDiscovery:Enable'
            'NVidiaDisplayContainerContextMenu:Disable'
            'Printing:Enable'
            'SuperFetch:Enable'
        )
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 0 -Exactly -ParameterFilter {
            $Name -eq 'NVidiaDisplayContainer'
        }
        Should -Invoke Set-SynergyToggleState -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Name -eq 'SuperFetch' -and $State -eq 1
        }
    }

    It 'applies the NVIDIA service default when the driver is installed' {
        Mock Test-Path -ModuleName Synergy.Toggles { $true } -ParameterFilter { $LiteralPath -eq $script:NVidiaServiceKey }

        InModuleScope Synergy.Toggles { Invoke-SynergyServiceDefaultsReset }

        $script:applied | Should -Contain 'NVidiaDisplayContainer:Enable'
        $script:applied.Count | Should -Be 7
    }
}
