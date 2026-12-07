BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
    $script:CbsRetryPath = Join-Path $script:SynergyTestScriptsRoot 'Operations\CbsRetry.ps1'
    . $script:CbsRetryPath -LibraryOnly
}

Describe 'The CBS retry launcher arguments' {
    It 'needs exactly one of -Recover and -Discard' {
        { & $script:CbsRetryPath } | Should -Throw '*Specify -Recover or -Discard*'
        { & $script:CbsRetryPath -Recover -Discard } | Should -Throw '*Specify -Recover or -Discard*'
    }
}

Describe 'What the Safe Mode retry command says is left to do' {
    BeforeEach {
        $script:statePath = Join-Path $TestDrive 'Recovery\CbsRetry.json'
        $package = Join-Path $TestDrive 'package.cab'
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $package -Path $script:statePath)
        $script:shown = @()
        Mock Invoke-WithSynergyCbsRetryLock { & $Action }
        # Nothing here may change this PC's boot configuration or restart it.
        Mock Invoke-SynergyCbsRetrySafeMode {}
        Mock Read-SynergyYesNo { $false }
        Mock Test-SynergyTrustedInstaller { $false }
        Mock Assert-SynergyPrivilege {}
        Mock Get-CimInstance { [pscustomobject]@{ BootupState = 'Fail-safe boot' } }
        Mock Invoke-SynergyTrustedInstaller { Clear-SynergyCbsRetryState -Path $script:statePath }
        Mock Test-SynergyCbsRetryInstallUnfinished { $false }
        foreach ($command in @('Set-SynergyLogConsoleStyle', 'Write-SynergyTitle', 'Write-SynergyStep',
                'Write-SynergyLog', 'Write-SynergyNotApplied')) {
            Mock -CommandName $command -MockWith {}
        }
        Mock Write-SynergySuccess { $script:shown += $Text }
    }

    It 'says only that Windows starts normally when no install is waiting (<Mode>)' -ForEach @(
        @{ Mode = 'Recover'; Done = 'The packages are installed. Windows starts normally from the next restart.' }
        @{ Mode = 'Discard'; Done = 'The retry was given up. Windows starts normally from the next restart.' }
    ) {
        Invoke-SynergyCbsRetryCommand -Mode $Mode -StatePath $script:statePath | Should -Be 0
        $script:shown | Should -Be @($Done)
    }

    It 'sends the user back to Synergy for the install that armed the retry (<Mode>)' -ForEach @(
        @{ Mode = 'Recover'; Next = '* After the restart, open Synergy to finish installing it.' }
        @{ Mode = 'Discard'; Next = '* After the restart, open Synergy to try installing again.' }
    ) {
        Mock Test-SynergyCbsRetryInstallUnfinished { $true }
        Invoke-SynergyCbsRetryCommand -Mode $Mode -StatePath $script:statePath | Should -Be 0
        $script:shown | Should -BeLike $Next
    }

    It 'offers the restart after giving up only where Safe Mode has no Start menu (<Boot>)' -ForEach @(
        @{ Boot = 'Fail-safe boot'; Asks = 1 }
        @{ Boot = 'Normal boot'; Asks = 0 }
    ) {
        Mock Get-CimInstance { [pscustomobject]@{ BootupState = $Boot } }
        Invoke-SynergyCbsRetryCommand -Mode Discard -StatePath $script:statePath | Should -Be 0
        Should -Invoke Read-SynergyYesNo -Times $Asks -Exactly -ParameterFilter { $Question -ceq 'Restart Windows now?' }
    }
}

Describe 'The CBS retry command' {
    BeforeAll {
        # A copy of the script beside an empty trust bootstrap, so a run keeps the test
        # host's module setup and the Synergy.Core this file imported.
        $harnessScripts = Join-Path $TestDrive 'Scripts'
        $script:CbsRetryEntry = Join-Path $harnessScripts 'Operations\CbsRetry.ps1'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $script:CbsRetryEntry))
        Copy-Item -LiteralPath $script:CbsRetryPath -Destination $script:CbsRetryEntry
        Set-Content -LiteralPath (Join-Path $harnessScripts 'Initialize-SynergyPowerShell.ps1') -Value ''
    }

    BeforeEach {
        # The script runs these mocks from its own script scope, where $script: means the
        # script's variables, so they read the test's through the caller scopes instead.
        $cbsState = Join-Path $TestDrive 'Recovery\CbsRetry.json'
        $cbsPackage = Join-Path $TestDrive 'package.cab'
        if (Test-Path -LiteralPath $cbsState) {
            Remove-Item -LiteralPath $cbsState -Force
        }
        Set-Content -LiteralPath $cbsPackage -Value 'fixture'
        Mock Import-Module {} -ParameterFilter { $Name -like '*\Synergy.Core.psd1' }
        Mock Get-SynergyCbsRetryStatePath { $cbsState }
        Mock Invoke-WithSynergyCbsRetryLock { & $Action }
        Mock Invoke-SynergyCbsRetrySafeMode {}
        Mock Test-SynergyTrustedInstaller { $false }
        Mock Assert-SynergyPrivilege {}
        Mock Get-CimInstance { [pscustomobject]@{ BootupState = 'Fail-safe boot' } }
        Mock Invoke-SynergyTrustedInstaller {}
        Mock Test-SynergyCbsRetryInstallUnfinished { $false }
        Mock Read-SynergyYesNo { $false }
        Mock Start-SynergyPhase {}
        Mock Stop-SynergyPhase {}
        Mock Write-SynergyLog {}
        Mock Get-SynergyInstallLogPath {}
        foreach ($command in @('Set-SynergyLogConsoleStyle', 'Write-SynergyTitle', 'Write-SynergyStep',
                'Write-SynergyNote', 'Write-SynergySuccess', 'Write-SynergyNotApplied')) {
            Mock -CommandName $command -MockWith {}
        }
    }

    It 'refuses a retry that was never armed and says how to give it up' {
        [void](Write-SynergyCbsRetryState -Phase Pending -Packages $cbsPackage -Path $cbsState)
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-SynergyNotApplied -Times 1 -Exactly -ParameterFilter {
            $Reason -like '*Invoke-SynergyCbsRetry.cmd" /discard*'
        }
        Should -Invoke Invoke-SynergyTrustedInstaller -Times 0 -Exactly
    }

    It 'refuses to retry outside Safe Mode' {
        Mock Get-CimInstance { [pscustomobject]@{ BootupState = 'Normal boot' } }
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $cbsPackage -Path $cbsState)
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-SynergyNotApplied -Times 1 -Exactly -ParameterFilter { $Reason -like 'The retry runs in Safe Mode.*' }
        Should -Invoke Invoke-SynergyTrustedInstaller -Times 0 -Exactly
    }

    It 'hands an armed retry in Safe Mode to TrustedInstaller' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $cbsPackage -Path $cbsState)
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Assert-SynergyPrivilege -Times 1 -Exactly -ParameterFilter { $Administrator }
        Should -Invoke Invoke-SynergyTrustedInstaller -Times 1 -Exactly -ParameterFilter { $Operation -ceq 'CbsRetry' }
        Should -Invoke Write-SynergyNotApplied -Times 0 -Exactly
    }

    It 'says what is left to do when the TrustedInstaller run fails with the retry <After>' -ForEach @(
        @{ After = 'Armed' }
        @{ After = 'Pending' }
    ) {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $cbsPackage -Path $cbsState)
        # A run that reached servicing has already left Safe Mode and marked the retry Pending.
        Mock Invoke-SynergyTrustedInstaller {
            [void](Write-SynergyCbsRetryState -Phase $After -Packages $cbsPackage -Path $cbsState)
            throw 'The broker failed.'
        }
        $expectedReason = "The packages didn't install: The broker failed. $(Get-SynergyCbsRetryInstruction -Phase $After)"
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-SynergyNotApplied -Times 1 -Exactly -ParameterFilter { $Reason -ceq $expectedReason }
    }

    It 'says the retry was given up and offers the restart when the TrustedInstaller run removed it' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $cbsPackage -Path $cbsState)
        # A retry servicing refuses for a reason Safe Mode can't change removes its state.
        Mock Invoke-SynergyTrustedInstaller {
            Remove-Item -LiteralPath $cbsState -Force
            throw 'The broker failed.'
        }
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be 1
        Should -Invoke Write-SynergyNotApplied -Times 1 -Exactly -ParameterFilter {
            $Reason -like "The packages didn't install: The broker failed. *the retry was given up and Windows starts normally from the next restart.*"
        }
        Should -Invoke Read-SynergyYesNo -Times 1 -Exactly -ParameterFilter { $Question -ceq 'Restart Windows now?' }
    }

    It 'runs the retry itself with a TrustedInstaller token and exits <ExitCode>' -ForEach @(
        @{ Fails = $false; ExitCode = 0 }
        @{ Fails = $true; ExitCode = 1 }
    ) {
        Mock Test-SynergyTrustedInstaller { $true }
        Mock Invoke-SynergyCbsRetryRecovery { if ($Fails) { throw 'Servicing failed.' } }
        $null = & $script:CbsRetryEntry -Recover
        $LASTEXITCODE | Should -Be $ExitCode
        Should -Invoke Invoke-SynergyCbsRetryRecovery -Times 1 -Exactly
        Should -Invoke Start-SynergyPhase -Times 1 -Exactly -ParameterFilter { $Phase -ceq 'CbsRetry' }
        Should -Invoke Stop-SynergyPhase -Times 1 -Exactly -ParameterFilter { [bool]$Failed -eq $Fails }
        Should -Invoke Invoke-SynergyTrustedInstaller -Times 0 -Exactly
    }

    It 'gives up with /discard whether or not a retry is waiting' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $cbsPackage -Path $cbsState)
        $null = & $script:CbsRetryEntry -Discard
        $LASTEXITCODE | Should -Be 0
        Test-Path -LiteralPath $cbsState | Should -BeFalse
        Should -Invoke Invoke-SynergyCbsRetrySafeMode -Times 1 -Exactly -ParameterFilter { $Mode -ceq 'Exit' }

        $null = & $script:CbsRetryEntry -Discard
        $LASTEXITCODE | Should -Be 0
        Should -Invoke Invoke-SynergyCbsRetrySafeMode -Times 1 -Exactly
        Should -Invoke Write-SynergyNote -Times 1 -Exactly
        Should -Invoke Test-SynergyTrustedInstaller -Times 0 -Exactly
    }
}
