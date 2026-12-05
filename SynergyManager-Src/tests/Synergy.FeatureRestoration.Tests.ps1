BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Download\Synergy.Download.psd1') -Force
    $root = Join-Path $script:SynergyTestRepoRoot 'package\Executables\SynergyModules\Toggles'
    . (Join-Path $root 'Advanced\MicrosoftStore.ps1')
    . (Join-Path $root 'General\Widgets.ps1')
    . (Join-Path $root 'General\SystemRestore.ps1')
}

Describe 'User app restoration outcomes' {
    BeforeEach {
        $script:healthy = $false
        Mock Get-AppxPackage { if ($script:healthy) { [pscustomobject]@{ Status = 'Ok' } } }
        Mock Add-AppxPackage { $script:healthy = $true }
        Mock Import-SynergyModule {}
        Mock Get-SynergyTrustedWingetPath { 'TestDrive:\winget.exe' }
        Mock Assert-SynergyTrustedWingetSource {}
        Mock Invoke-SynergyToggleNativeCommand { $script:healthy = $true }
        Mock Start-Process {}
    }

    It 'registers a staged Store family for the current user' {
        Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true })
        Should -Invoke Add-AppxPackage -Times 1 -Exactly -ParameterFilter {
            $RegisterByFamilyName -and $MainPackage -eq 'Microsoft.WindowsStore_8wekyb3d8bbwe'
        }
        Should -Invoke Get-AppxPackage -Times 2 -Exactly -ParameterFilter { -not $AllUsers }
    }

    It 'does not register Store again when it is already healthy' {
        $script:healthy = $true
        Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true })
        Should -Not -Invoke Add-AppxPackage
    }

    It 'downloads the exact Store product when its staged package is gone' {
        Mock Add-AppxPackage { throw 'payload unavailable' }
        Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true })
        Should -Invoke Assert-SynergyTrustedWingetSource -Times 1 -Exactly -ParameterFilter { $Name -eq 'msstore' }
        Should -Invoke Invoke-SynergyToggleNativeCommand -Times 1 -Exactly -ParameterFilter {
            $FilePath -eq 'TestDrive:\winget.exe' -and $ArgumentList -contains '9WZDNCRFJBMP' -and
            $ArgumentList -contains '--exact' -and $ArgumentList -contains 'msstore' -and
            $AllowedExitCodes.Count -eq 1 -and $AllowedExitCodes[0] -eq 0
        }
    }

    It 'rejects a successful download that leaves no healthy Store package' {
        Mock Add-AppxPackage { throw 'payload unavailable' }
        Mock Invoke-SynergyToggleNativeCommand {}
        { Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true }) } | Should -Throw '*healthy*'
    }

    It 'does not download Store through an untrusted source' {
        Mock Add-AppxPackage { throw 'payload unavailable' }
        Mock Assert-SynergyTrustedWingetSource { throw 'untrusted source' }
        { Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true }) } | Should -Throw '*untrusted source*'
        Should -Not -Invoke Invoke-SynergyToggleNativeCommand
    }

    It 'rejects Store registration that leaves no healthy app' {
        Mock Add-AppxPackage {}
        { Register-SynergyMicrosoftStore -Toggle ([pscustomobject]@{ Silent = $true }) } | Should -Throw '*healthy*'
    }

    It 'restores Widgets through the exact trusted Store product before opening settings' {
        Install-SynergyWidgetsUser -Toggle ([pscustomobject]@{ Silent = $false })
        Should -Invoke Assert-SynergyTrustedWingetSource -Times 1 -Exactly -ParameterFilter { $Name -eq 'msstore' }
        Should -Invoke Invoke-SynergyToggleNativeCommand -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -contains '9MSSGKG348SP' -and $ArgumentList -contains '--exact' -and $AllowedExitCodes.Count -eq 1 -and $AllowedExitCodes[0] -eq 0
        }
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter { $FilePath -eq 'ms-settings:taskbar' }
    }

    It 'does not open Widgets settings after an ineffective installation' {
        Mock Invoke-SynergyToggleNativeCommand {}
        { Install-SynergyWidgetsUser -Toggle ([pscustomobject]@{ Silent = $false }) } | Should -Throw '*not healthy*'
        Should -Not -Invoke Start-Process
    }

    It 'restores the missing feed provider even when the Widgets board is healthy' {
        Mock Get-AppxPackage {
            if ($Name -eq 'MicrosoftWindows.Client.WebExperience' -or $script:healthy) {
                [pscustomobject]@{ Status = 'Ok' }
            }
        }
        Install-SynergyWidgetsUser -Toggle ([pscustomobject]@{ Silent = $false })
        Should -Invoke Invoke-SynergyToggleNativeCommand -Times 1 -Exactly -ParameterFilter {
            $ArgumentList -contains '9PC1H9VN18CM' -and $ArgumentList -contains '--exact'
        }
        Should -Invoke Start-Process -Times 1 -Exactly
    }

    It 'does not claim complete restoration when the feed provider remains missing' {
        Mock Get-AppxPackage {
            if ($Name -eq 'MicrosoftWindows.Client.WebExperience') { [pscustomobject]@{ Status = 'Ok' } }
        }
        { Install-SynergyWidgetsUser -Toggle ([pscustomobject]@{ Silent = $false }) } |
            Should -Throw '*Start Experiences App is not healthy*'
        Should -Not -Invoke Start-Process
    }
}

Describe 'System Restore enable outcome' {
    It 'enables Windows volume protection and propagates failure' {
        Mock Enable-ComputerRestore { throw 'protection unavailable' }
        { Enable-SynergyWindowsVolumeProtection -Toggle ([pscustomobject]@{ Silent = $true }) } | Should -Throw '*protection unavailable*'
        Should -Invoke Enable-ComputerRestore -Times 1 -Exactly -ParameterFilter {
            $Drive -eq [IO.Path]::GetPathRoot([Environment]::GetFolderPath('Windows')) -and $ErrorAction -eq 'Stop'
        }
    }
}

Describe 'Explicit enable state scope' {
    BeforeAll {
        Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Privacy\Synergy.Privacy.psd1') -Force
        Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Shell\Synergy.Shell.psd1') -Force
        . (Join-Path $root 'General\Location.ps1')
    }
    BeforeEach {
        Mock Import-SynergyModule {}
        Mock Set-SynergyLocationMachineState {}
        Mock Remove-SynergyRegistryValue {}
        Mock Set-SynergyRegistryValue {}
        Mock Set-SynergySettingsPageVisibility {}
        Mock Read-SynergyYesNo { $false }
        Mock Start-Process {}
    }
    It 'preserves Find My Device when its separate change is declined' {
        Enable-SynergyLocation -Toggle ([pscustomobject]@{ Silent = $false })
        Should -Invoke Set-SynergyLocationMachineState -Times 1 -Exactly -ParameterFilter { $State -ceq 'Enable' }
        Should -Invoke Read-SynergyYesNo -Times 1 -Exactly
        Should -Not -Invoke Remove-SynergyRegistryValue
        Should -Not -Invoke Set-SynergyRegistryValue
        Should -Not -Invoke Set-SynergySettingsPageVisibility
        Should -Not -Invoke Start-Process
    }
    It 'unlocks only the two Synergy Find My Device restrictions after acceptance' {
        Mock Read-SynergyYesNo { $true }
        Enable-SynergyLocation -Toggle ([pscustomobject]@{ Silent = $false })
        Should -Invoke Set-SynergyLocationMachineState -Times 1 -Exactly -ParameterFilter { $State -ceq 'Enable' }
        Should -Invoke Remove-SynergyRegistryValue -Times 2 -Exactly -ParameterFilter {
            $Path -eq 'HKLM:\SOFTWARE\Policies\Microsoft\FindMyDevice' -and $Name -in @('AllowFindMyDevice','LocationSyncEnabled')
        }
        Should -Invoke Set-SynergySettingsPageVisibility -Times 1 -Exactly -ParameterFilter {
            $Operation -eq 'unhide' -and $Page -eq 'findmydevice'
        }
        Should -Not -Invoke Set-SynergyRegistryValue
    }
    It 'never asks about Find My Device in a silent or upgrade re-apply' {
        Mock Read-SynergyYesNo { throw 'Silent re-apply must not prompt.' }
        Enable-SynergyLocation -Toggle ([pscustomobject]@{ Silent = $true })
        Should -Invoke Set-SynergyLocationMachineState -Times 1 -Exactly -ParameterFilter { $State -ceq 'Enable' }
        Should -Invoke Read-SynergyYesNo -Times 0 -Exactly
        Should -Not -Invoke Remove-SynergyRegistryValue
        Should -Not -Invoke Set-SynergySettingsPageVisibility
    }
}
