BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module (Join-Path $script:SynergyTestModulesRoot 'Synergy.Software\Synergy.Software.psd1') -Force
}

Describe 'NanaZip Store installation' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Software
        Mock Get-SynergyNanaZipStoreJournal -ModuleName Synergy.Software { [pscustomobject]@{ Pending = $false } }
        Mock Set-SynergyNanaZipStorePending -ModuleName Synergy.Software
        Mock Start-Sleep -ModuleName Synergy.Software
    }


    It 'falls back when Store cannot activate and there is no pending request' {
        Mock New-SynergyNanaZipStoreManager -ModuleName Synergy.Software { throw 'Store unavailable' }
        InModuleScope Synergy.Software { Install-SynergyNanaZipFromStore -DismCommands @{} | Should -BeFalse }
        Should -Invoke Set-SynergyNanaZipStorePending -ModuleName Synergy.Software -Times 0 -Exactly
    }

    It 'does not fall back when a previous request is unresolved and <Failure>' -TestCases @(
        @{ Failure = 'Store cannot activate'; ManagerFails = $true }
        @{ Failure = 'the Store queue cannot be read'; ManagerFails = $false }
    ) {
        Mock Get-SynergyNanaZipStoreJournal -ModuleName Synergy.Software { [pscustomobject]@{ Pending = $true } }
        if ($ManagerFails) {
            Mock New-SynergyNanaZipStoreManager -ModuleName Synergy.Software { throw 'Store unavailable' }
        }
        else {
            Mock New-SynergyNanaZipStoreManager -ModuleName Synergy.Software { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems -ModuleName Synergy.Software { throw 'queue unavailable' }
        }
        InModuleScope Synergy.Software { { Install-SynergyNanaZipFromStore -DismCommands @{} } | Should -Throw '*unknown outcome*' }
    }

    It 'requires provisioning after a completed Store operation' {
        InModuleScope Synergy.Software {
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems { [pscustomobject]@{ ProductId = '9N8G7TSCL18R' } }
            Mock Wait-SynergyNanaZipStoreItems { $true }
            $commands = @{ GetProvisionedPackage = { @() } }
            { Install-SynergyNanaZipFromStore -DismCommands $commands } | Should -Throw '*provisioning could not be verified*'
            Should -Invoke Set-SynergyNanaZipStorePending -Times 0 -Exactly -ParameterFilter { -not $Pending }
        }
    }

    It 'accepts verified provisioning and clears the pending marker' {
        InModuleScope Synergy.Software {
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems { [pscustomobject]@{ ProductId = '9N8G7TSCL18R' } }
            Mock Wait-SynergyNanaZipStoreItems { $true }
            $commands = @{ GetProvisionedPackage = { [pscustomobject]@{ DisplayName = '40174MouriNaruto.NanaZip' } } }
            Install-SynergyNanaZipFromStore -DismCommands $commands | Should -BeTrue
            Should -Invoke Set-SynergyNanaZipStorePending -Times 1 -Exactly -ParameterFilter { -not $Pending }
        }
    }

    It 'never falls back while a deployment is still active' {
        InModuleScope Synergy.Software {
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems { [pscustomobject]@{ ProductId = '9N8G7TSCL18R' } }
            Mock Wait-SynergyNanaZipStoreItems { throw 'still installing' }
            { Install-SynergyNanaZipFromStore -DismCommands @{} } | Should -Throw '*still installing*'
            Should -Invoke Set-SynergyNanaZipStorePending -Times 0 -Exactly -ParameterFilter { -not $Pending }
        }
    }

    It 'records pending state before requesting a fresh installation' {
        InModuleScope Synergy.Software {
            $script:storePending = $false
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems { @() }
            Mock Get-SynergyNanaZipStoreEntitlement
            Mock Set-SynergyNanaZipStorePending { $script:storePending = $Pending }
            Mock Request-SynergyNanaZipStoreInstall {
                $script:storePending | Should -BeTrue
                throw 'lost RPC response'
            }
            { Install-SynergyNanaZipFromStore -DismCommands @{} } | Should -Throw '*lost RPC response*'
            $script:storePending | Should -BeTrue
        }
    }

    It 'falls back on entitlement failure without requesting deployment' {
        InModuleScope Synergy.Software {
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers = $true } }
            Mock Get-SynergyNanaZipStoreItems { @() }
            Mock Get-SynergyNanaZipStoreEntitlement { throw 'network unavailable' }
            Mock Request-SynergyNanaZipStoreInstall { throw 'must not deploy' }
            Install-SynergyNanaZipFromStore -DismCommands @{} | Should -BeFalse
            Should -Invoke Request-SynergyNanaZipStoreInstall -Times 0 -Exactly
        }
    }

    It 'allows fallback only after failed jobs are terminal and removed from the queue' {
        InModuleScope Synergy.Software {
            $script:queueReads = 0
            $manager = [pscustomobject]@{ CanInstallForAllUsers = $true }
            $manager | Add-Member ScriptMethod Cancel { param($ProductId) $ProductId | Should -BeExactly '9N8G7TSCL18R' }
            Mock New-SynergyNanaZipStoreManager { $manager }
            Mock Get-SynergyNanaZipStoreItems {
                $script:queueReads++
                if ($script:queueReads -le 2) { [pscustomobject]@{ ProductId='9N8G7TSCL18R' } }
            }
            Mock Wait-SynergyNanaZipStoreItems { $false }
            Install-SynergyNanaZipFromStore -DismCommands @{ GetProvisionedPackage = { @() } } | Should -BeFalse
            $script:queueReads | Should -Be 3
            Should -Invoke Set-SynergyNanaZipStorePending -Times 1 -Exactly -ParameterFilter { -not $Pending }
        }
    }
}

Describe 'Archive installer Store-first routing' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Software
        Mock Test-Path -ModuleName Synergy.Software -ParameterFilter { $LiteralPath -like '*7-Zip*' } { $false }
        Mock Get-SynergyDismProvisioningCommands -ModuleName Synergy.Software { @{ GetProvisionedPackage = { @() } } }
        Mock Install-SynergyNanaZip -ModuleName Synergy.Software { throw 'download must not start' }
        Mock Get-SynergyPinnedNanaZipReleaseAssets -ModuleName Synergy.Software { throw 'assets must not be fetched' }
    }

    It 'does not download installers when Store succeeds' {
        Mock Install-SynergyNanaZipFromStore -ModuleName Synergy.Software { $true }
        InModuleScope Synergy.Software { Install-SynergyArchiveTool -TempDir 'C:\unused' }
        Should -Invoke Install-SynergyNanaZip -ModuleName Synergy.Software -Times 0 -Exactly
        Should -Invoke Get-SynergyPinnedNanaZipReleaseAssets -ModuleName Synergy.Software -Times 0 -Exactly
    }

    It 'does not start download fallback after an uncertain Store result' {
        Mock Install-SynergyNanaZipFromStore -ModuleName Synergy.Software { throw 'deployment uncertain' }
        InModuleScope Synergy.Software { { Install-SynergyArchiveTool -TempDir 'C:\unused' } | Should -Throw '*deployment uncertain*' }
        Should -Invoke Install-SynergyNanaZip -ModuleName Synergy.Software -Times 0 -Exactly
    }
}

Describe 'Store deployment state handling' {
    It 'waits for every returned item, including dependencies' {
        InModuleScope Synergy.Software {
            Mock Write-SynergyLog
            $done = [pscustomobject]@{}
            $done | Add-Member ScriptMethod GetCurrentStatus { [pscustomobject]@{ InstallState='Completed'; PercentComplete=100; ErrorCode=$null } }
            $done | Add-Member NoteProperty ProductId '9N8G7TSCL18R'
            $active = [pscustomobject]@{ ProductId='dependency' }
            $active | Add-Member ScriptMethod GetCurrentStatus { [pscustomobject]@{ InstallState='Downloading'; PercentComplete=10; ErrorCode=$null } }
            { Wait-SynergyNanaZipStoreItems -Manager @{} -Items @($done,$active) -TimeoutSeconds 0 } | Should -Throw '*still queued or installing*'
            Wait-SynergyNanaZipStoreItems -Manager @{} -Items @($done) | Should -BeTrue
        }
    }
}

Describe 'Stalled NanaZip cancellation before download fallback' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Software
        Mock Start-Sleep -ModuleName Synergy.Software
    }
    It 'waits until every handle reports a terminal state' {
        InModuleScope Synergy.Software {
            $script:reads = 0
            $item = [pscustomobject]@{}
            $item | Add-Member ScriptMethod GetCurrentStatus {
                $script:reads++
                [pscustomobject]@{ InstallState = $(if ($script:reads -lt 3) { 'Installing' } else { 'Canceled' }) }
            }
            $manager = [pscustomobject]@{}
            $manager | Add-Member ScriptMethod Cancel { param($ProductId) $ProductId | Should -BeExactly '9N8G7TSCL18R' }
            Mock Get-SynergyNanaZipStoreItems { @() }
            { Stop-SynergyNanaZipStoreInstall -Manager $manager -Items @($item) -Attempts 3 } | Should -Not -Throw
            $script:reads | Should -Be 3
        }
    }
    It 'waits until the Store queue no longer lists NanaZip' {
        InModuleScope Synergy.Software {
            $script:queueReads = 0
            $item = [pscustomobject]@{}
            $item | Add-Member ScriptMethod GetCurrentStatus { [pscustomobject]@{ InstallState = 'Canceled' } }
            $manager = [pscustomobject]@{}
            $manager | Add-Member ScriptMethod Cancel {}
            Mock Get-SynergyNanaZipStoreItems {
                $script:queueReads++
                if ($script:queueReads -le 2) { [pscustomobject]@{ ProductId = '9N8G7TSCL18R' } }
            }
            { Stop-SynergyNanaZipStoreInstall -Manager $manager -Items @($item) -Attempts 3 } | Should -Not -Throw
            $script:queueReads | Should -Be 3
            Should -Invoke Start-Sleep -Times 2 -Exactly
        }
    }
    It 'refuses fallback while the Store queue still lists NanaZip' {
        InModuleScope Synergy.Software {
            $item = [pscustomobject]@{}
            $item | Add-Member ScriptMethod GetCurrentStatus { [pscustomobject]@{ InstallState = 'Canceled' } }
            $manager = [pscustomobject]@{}
            $manager | Add-Member ScriptMethod Cancel {}
            Mock Get-SynergyNanaZipStoreItems { [pscustomobject]@{ ProductId = '9N8G7TSCL18R' } }
            { Stop-SynergyNanaZipStoreInstall -Manager $manager -Items @($item) -Attempts 2 } | Should -Throw '*not confirmed*'
        }
    }
    It 'refuses fallback when cancellation cannot be confirmed' {
        InModuleScope Synergy.Software {
            $item = [pscustomobject]@{}
            $item | Add-Member ScriptMethod GetCurrentStatus { [pscustomobject]@{ InstallState='Installing' } }
            $manager = [pscustomobject]@{}
            $manager | Add-Member ScriptMethod Cancel {}
            Mock Get-SynergyNanaZipStoreItems { @() }
            { Stop-SynergyNanaZipStoreInstall -Manager $manager -Items @($item) -Attempts 2 } | Should -Throw '*not confirmed*'
        }
    }
    It 'falls back after timeout only once cancellation is confirmed' {
        InModuleScope Synergy.Software {
            Mock Get-SynergyNanaZipStoreJournal { [pscustomobject]@{ Pending=$false } }
            Mock New-SynergyNanaZipStoreManager { [pscustomobject]@{ CanInstallForAllUsers=$true } }
            Mock Get-SynergyNanaZipStoreItems { [pscustomobject]@{ ProductId='9N8G7TSCL18R' } }
            Mock Wait-SynergyNanaZipStoreItems { throw [TimeoutException]::new('Stalled') }
            Mock Stop-SynergyNanaZipStoreInstall {}
            Mock Set-SynergyNanaZipStorePending {}
            Install-SynergyNanaZipFromStore -DismCommands @{ GetProvisionedPackage={ @() } } | Should -BeFalse
            Should -Invoke Stop-SynergyNanaZipStoreInstall -Times 1 -Exactly
            Should -Invoke Set-SynergyNanaZipStorePending -Times 1 -Exactly -ParameterFilter { -not $Pending }
        }
    }
}
