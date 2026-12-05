BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    foreach ($module in 'Synergy.Core', 'Synergy.Registry', 'Synergy.Toggles', 'Synergy.Tweaks') {
        Import-Module (Join-Path $script:SynergyTestModulesRoot "$module\$module.psd1") -Force
    }
}

Describe 'Applied toggle defaults' {
    It 'applies and records the three privacy defaults through the toggle engine' {
        Mock -ModuleName Synergy.Tweaks Invoke-SynergyToggleMachineState {}
        Mock -ModuleName Synergy.Tweaks Write-SynergyLog {}
        $context = [pscustomobject]@{ IsUpgrade = $false; IsArm64 = $false; WindowsBuild = 26200 }
        $root = Join-Path $script:SynergyTestScriptsRoot 'Tweaks'
        $manifest = Get-SynergyTweakManifest -Path (Join-Path $root 'tweaks.manifest.psd1')
        @($manifest.Categories | Where-Object Name -eq 'privacy').Tweaks | Should -Contain 'apply-privacy-toggle-defaults'
        $path = Join-Path $root 'privacy\apply-privacy-toggle-defaults.psd1'
        @(Test-SynergyTweakSchema -Path $path).Count | Should -Be 0
        Invoke-SynergyTweak -Path $path -Context $context
        Should -Invoke -ModuleName Synergy.Tweaks Invoke-SynergyToggleMachineState -Times 3 -Exactly
        foreach ($toggleName in 'PhoneLink', 'RecentItems', 'WebSearch') {
            Should -Invoke -ModuleName Synergy.Tweaks Invoke-SynergyToggleMachineState -Times 1 -Exactly -ParameterFilter {
                $Name -ceq $toggleName -and $State -ceq 'Disable'
            }
        }
    }
}
