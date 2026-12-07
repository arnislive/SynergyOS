BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Registry\Synergy.Registry.psd1') -Force
    # The companion resolves these commands after Import-SynergyModule (mocked below); load
    # the real modules once so the mocks have a command to shadow inside Synergy.Toggles.
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Services\Synergy.Services.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Shell\Synergy.Shell.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    Add-Type -AssemblyName System.ServiceProcess

    $togglesRoot = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    $script:windowsUpdates = Get-SynergyToggleDefinition -Name ToggleWindowsUpdates -TogglesRoot $togglesRoot

    function Invoke-WindowsUpdateToggle([string]$State, [string]$FunctionName) {
        $toggle = [pscustomobject]@{ Name = 'ToggleWindowsUpdates'; State = $State; Silent = $true }
        InModuleScope Synergy.Toggles {
            Invoke-SynergyToggleFunction -Definition $d -FunctionName $f -Toggle $t -Label 'test'
        } -Parameters @{ d = $script:windowsUpdates; f = $FunctionName; t = $toggle }
    }
}

Describe 'Enable Windows Updates' {
    BeforeEach {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        $script:serviceManager = 'Synced'
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Remove-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Set-SynergySettingsPageVisibility -ModuleName Synergy.Toggles
        Mock Set-SynergyServiceStartup -ModuleName Synergy.Toggles {
            $script:calls.Add("startup $Name $StartupType")
            [pscustomobject]@{ Name = $Name; Applied = $true; StartupType = $StartupType; ServiceManager = $script:serviceManager }
        }
        Mock Get-ScheduledTask -ModuleName Synergy.Toggles { @() }
        Mock Get-Service -ModuleName Synergy.Toggles {
            [pscustomobject]@{ Name = $Name; Status = [System.ServiceProcess.ServiceControllerStatus]::Stopped }
        }
        Mock Start-Service -ModuleName Synergy.Toggles { $script:calls.Add("start $Name") }
    }

    It 'starts each service once the service manager holds it as manual' {
        # The service manager refuses to start a service it still holds as disabled
        # (error 1058) until Windows restarts; the startup helper tells it first.
        Invoke-WindowsUpdateToggle Enable 'Enable-SynergyWindowsUpdates'

        $script:calls | Should -Be @(
            'startup wuauserv 3', 'start wuauserv'
            'startup UsoSvc 3', 'start UsoSvc'
            'startup WaaSMedicSvc 3', 'start WaaSMedicSvc'
        )
    }

    It 'finishes without starting a service whose startup type the service manager kept' {
        $script:serviceManager = 'Refused'

        { Invoke-WindowsUpdateToggle Enable 'Enable-SynergyWindowsUpdates' } | Should -Not -Throw

        Should -Not -Invoke Start-Service -ModuleName Synergy.Toggles
        Should -Invoke Get-ScheduledTask -ModuleName Synergy.Toggles -Times 1 -Exactly
    }
}

Describe 'Disable Windows Updates' {
    BeforeEach {
        $script:calls = [System.Collections.Generic.List[string]]::new()
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Mock Import-SynergyModule -ModuleName Synergy.Toggles
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Toggles
        Mock Set-SynergySettingsPageVisibility -ModuleName Synergy.Toggles
        Mock Get-ScheduledTask -ModuleName Synergy.Toggles { @() }
        Mock Get-Service -ModuleName Synergy.Toggles {
            [pscustomobject]@{ Name = $Name; Status = [System.ServiceProcess.ServiceControllerStatus]::Running }
        }
        Mock Stop-Service -ModuleName Synergy.Toggles { $script:calls.Add("stop $Name") }
        Mock Set-SynergyServiceStartup -ModuleName Synergy.Toggles { $script:calls.Add("startup $Name $StartupType") }
    }

    It 'stops each service, then disables it through the startup helper, which tells the service manager' {
        Invoke-WindowsUpdateToggle Disable 'Disable-SynergyWindowsUpdates'

        $script:calls | Should -Be @(
            'stop wuauserv', 'startup wuauserv 4'
            'stop UsoSvc', 'startup UsoSvc 4'
            'stop WaaSMedicSvc', 'startup WaaSMedicSvc 4'
        )
    }
}
