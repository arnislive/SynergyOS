BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:SafeModePath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Operations\SafeMode.ps1'
    $script:CbsRetryPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Operations\CbsRetry.ps1'
    . $script:SafeModePath -LibraryOnly
    . $script:CbsRetryPath -LibraryOnly
}

Describe 'Synergy Safe Mode configuration reader' {
    It 'binds BCDEdit to System32 and rejects a nonzero native exit code' {
        (Get-SynergySafeModePaths).BcdEdit | Should -BeExactly `
            (Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\bcdedit.exe')
        Mock Get-SynergySafeModePaths {
            [pscustomobject]@{ BcdEdit = (Join-Path $env:SystemRoot 'System32\cmd.exe') }
        }
        { Invoke-SynergyBcdEdit -Arguments @('/d', '/c', 'exit 7') } | Should -Throw '*exit code 7*'
    }

    It 'reads minimal and alternate shell from the current boot entry' {
        Mock Invoke-SynergyBcdEdit { @('identifier {current}', 'safeboot Minimal', 'safebootalternateshell Yes') }
        $result = Get-SynergySafeBootConfiguration
        $result.SafeBoot | Should -BeExactly 'minimal'
        $result.AlternateShellPresent | Should -BeTrue
        $result.AlternateShell | Should -BeTrue
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/enum {current}'
        }
    }

    It 'rejects an unsupported current safeboot value' {
        Mock Invoke-SynergyBcdEdit { 'safeboot DsRepair' }
        { Get-SynergySafeBootConfiguration } | Should -Throw '*Unsupported current safeboot*'
    }
}

Describe 'Synergy Safe Mode configuration' {
    BeforeEach {
        $script:boot = [pscustomobject]@{
            SafeBoot = $null; AlternateShellPresent = $false; AlternateShell = $false
        }
        $script:shell = [pscustomobject]@{ Value = 'explorer.exe'; Kind = 'String' }
        $script:shellState = $null
        $script:shellEvents = @()
        Mock Test-SynergyCbsRetryPending { $false }
        Mock Get-SynergySafeBootConfiguration { $script:boot }
        Mock Get-SynergyWinlogonShell { $script:shell }
        Mock Read-SynergySafeModeShellState { $script:shellState }
        Mock Invoke-SynergyBcdEdit {}
        Mock Clear-SynergySafeModeShellState { $script:shellEvents += 'clear' }
        Mock Set-SynergyWinlogonShell { $script:shellEvents += "shell:$Value" }
    }

    It 'refuses a non-Exit change while a CBS retry is pending' {
        Mock Test-SynergyCbsRetryPending { $true }
        # The refusal names the command that gives up the retry.
        { Set-SynergySafeMode -Mode Minimal } | Should -Throw '*CBS retry is pending*Invoke-SynergyCbsRetry.cmd*/discard*'
        Should -Invoke Get-SynergySafeBootConfiguration -Times 0
    }

    It 'sets minimal boot, removes alternate shell, and restores a Synergy-owned shell' {
        $script:boot = [pscustomobject]@{
            SafeBoot = 'network'; AlternateShellPresent = $true; AlternateShell = $true
        }
        $script:shell = [pscustomobject]@{ Value = 'cmd.exe'; Kind = 'String' }
        $script:shellState = [pscustomobject]@{
            Version = 1; Owner = 'SynergyOS'; OriginalShell = 'explorer.exe'; OriginalKind = 'String'
        }
        Set-SynergySafeMode -Mode Minimal
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/set {current} safeboot minimal'
        }
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/deletevalue {current} safebootalternateshell'
        }
        Should -Invoke Set-SynergyWinlogonShell -Times 1 -ParameterFilter {
            $Value -ceq 'explorer.exe' -and $Kind -ceq 'String'
        }
    }

    It 'maps Networking to the network safeboot value' {
        $script:boot.SafeBoot = 'minimal'
        Set-SynergySafeMode -Mode Networking
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/set {current} safeboot network'
        }
    }

    It 'sets command-prompt Safe Mode in BCD alone and leaves the Winlogon shell for normal boots' {
        Set-SynergySafeMode -Mode CommandPrompt
        Should -Invoke Invoke-SynergyBcdEdit -Times 2 -Exactly
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -Exactly -ParameterFilter {
            ($Arguments -join ' ') -ceq '/set {current} safeboot minimal'
        }
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -Exactly -ParameterFilter {
            ($Arguments -join ' ') -ceq '/set {current} safebootalternateshell yes'
        }
        Should -Invoke Set-SynergyWinlogonShell -Times 0
        Should -Invoke Clear-SynergySafeModeShellState -Times 0
    }

    It 'leaves an already-correct command-prompt configuration unchanged' {
        $script:boot = [pscustomobject]@{
            SafeBoot = 'minimal'; AlternateShellPresent = $true; AlternateShell = $true
        }
        Set-SynergySafeMode -Mode CommandPrompt
        Should -Invoke Invoke-SynergyBcdEdit -Times 0
        Should -Invoke Set-SynergyWinlogonShell -Times 0
    }

    It 'puts back the shell an earlier build replaced for command-prompt Safe Mode' {
        $script:boot = [pscustomobject]@{
            SafeBoot = 'minimal'; AlternateShellPresent = $true; AlternateShell = $true
        }
        $script:shell.Value = 'cmd.exe'
        $script:shellState = [pscustomobject]@{
            Version = 1; Owner = 'SynergyOS'; OriginalShell = 'explorer.exe'; OriginalKind = 'String'
        }
        Set-SynergySafeMode -Mode CommandPrompt
        Should -Invoke Invoke-SynergyBcdEdit -Times 0
        $script:shellEvents -join ',' | Should -BeExactly 'shell:explorer.exe,clear'
    }

    It 'deletes both Safe Mode values and restores the captured shell on Exit' {
        $script:boot = [pscustomobject]@{
            SafeBoot = 'minimal'; AlternateShellPresent = $true; AlternateShell = $true
        }
        $script:shell.Value = 'cmd.exe'
        $script:shellState = [pscustomobject]@{
            Version = 1; Owner = 'SynergyOS'; OriginalShell = 'explorer.exe'; OriginalKind = 'String'
        }
        Set-SynergySafeMode -Mode Exit
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/deletevalue {current} safeboot'
        }
        Should -Invoke Invoke-SynergyBcdEdit -Times 1 -ParameterFilter {
            ($Arguments -join ' ') -ceq '/deletevalue {current} safebootalternateshell'
        }
        # The saved shell is deleted only once it's back, so a failed write can be retried.
        $script:shellEvents -join ',' | Should -BeExactly 'shell:explorer.exe,clear'
    }

    It 'does not overwrite a shell changed by something else' {
        $script:shell.Value = 'powershell.exe'
        $script:shellState = [pscustomobject]@{
            Version = 1; Owner = 'SynergyOS'; OriginalShell = 'explorer.exe'; OriginalKind = 'String'
        }
        Set-SynergySafeMode -Mode Exit
        Should -Invoke Set-SynergyWinlogonShell -Times 0
        Should -Invoke Clear-SynergySafeModeShellState -Times 1
    }
}

Describe 'Synergy CBS retry lifecycle' {
    BeforeEach {
        $script:statePath = Join-Path $TestDrive 'Recovery\CbsRetry.json'
        $script:package = Join-Path $TestDrive 'package.cab'
        if (Test-Path -LiteralPath $script:statePath) {
            Remove-Item -LiteralPath $script:statePath -Force
        }
        Set-Content -LiteralPath $script:package -Value 'fixture'
        $script:events = @()
        Mock Invoke-WithSynergyCbsRetryLock { & $Action }
    }

    It 'rejects malformed state' {
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:statePath))
        Set-Content -LiteralPath $script:statePath -Value '{"Version":1,"Phase":"Other"}'
        { Read-SynergyCbsRetryState -Path $script:statePath } | Should -Throw '*state*invalid*'
    }

    It 'arms command-prompt Safe Mode after publishing Pending state' {
        $safeMode = {
            param($Mode)
            $script:events += "${Mode}:$((Read-SynergyCbsRetryState -Path $script:statePath).Phase)"
        }
        Enable-SynergyCbsRetry -Packages $script:package -StatePath $script:statePath -SafeModeCommand $safeMode
        $script:events | Should -Be @('CommandPrompt:Pending')
        (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Armed'
    }

    It 'does not replace an existing retry' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
        { Enable-SynergyCbsRetry -Packages $script:package -StatePath $script:statePath -SafeModeCommand {} } |
            Should -Throw '*already armed*'
    }

    It 're-arms a Pending retry of the same packages' {
        # A failed Safe Mode retry leaves Pending, and the next toggle run arms it again.
        [void](Write-SynergyCbsRetryState -Phase Pending -Packages $script:package -Path $script:statePath)
        [void](Enable-SynergyCbsRetry -Packages $script:package.ToUpperInvariant() -StatePath $script:statePath `
                -SafeModeCommand { param($Mode) $script:events += $Mode })
        $script:events | Should -Be @('CommandPrompt')
        (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Armed'
    }

    It 'refuses to arm different packages over a Pending retry' {
        [void](Write-SynergyCbsRetryState -Phase Pending -Packages $script:package -Path $script:statePath)
        { Enable-SynergyCbsRetry -Packages (Join-Path $TestDrive 'other.cab') -StatePath $script:statePath `
                -SafeModeCommand { param($Mode) $script:events += $Mode } } |
            Should -Throw '*different CBS retry is already pending*'
        @($script:events).Count | Should -Be 0
        (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Pending'
    }

    It 'restores normal boot before servicing and clears successful state' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
        $safeMode = { param($Mode) $script:events += $Mode }
        $installer = {
            param($Packages, [switch]$LiteralPaths)
            $null = $Packages, $LiteralPaths
            $script:events += 'Install'
            [pscustomobject]@{ FailedPackages = @() }
        }
        Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath `
            -SafeModeCommand $safeMode -Installer $installer
        $script:events | Should -Be @('Exit', 'Install')
        Test-Path -LiteralPath $script:statePath | Should -BeFalse
    }

    It 'keeps Pending state when servicing throws' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
        { Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath `
                -SafeModeCommand {} -Installer { throw 'servicing failed' } } |
            Should -Throw '*servicing failed*'
        (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Pending'
        { Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath -SafeModeCommand {} -Installer {} } |
            Should -Throw '*has not been armed*'
    }

    It 'treats reported failed packages as a failed recovery' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
        $installer = { [pscustomobject]@{ FailedPackages = @($script:package); TrustInstruction = $null } }
        { Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath `
                -SafeModeCommand {} -Installer $installer } | Should -Throw '*still failed*'
        (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Pending'
    }

    It 'gives the retry up when servicing refuses a signature, which another retry cannot change' {
        [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
        $safeMode = { param($Mode) $script:events += $Mode }
        $installer = {
            [pscustomobject]@{
                FailedPackages   = @($script:package)
                TrustInstruction = "Windows didn't accept the signature of package.cab (0x80092004)."
            }
        }
        $failure = $null
        try {
            Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath -SafeModeCommand $safeMode -Installer $installer
        }
        catch { $failure = $_ }
        $failure | Should -Not -BeNullOrEmpty
        $failure.Exception.Message | Should -BeLike "*still failed*didn't accept the signature*0x80092004*"
        Test-SynergyCbsRetryCannotSucceed -Exception $failure.Exception | Should -BeTrue
        $script:events | Should -Be @('Exit')
        Test-Path -LiteralPath $script:statePath | Should -BeFalse
    }

    Context 'The Synergy 0.5 Safe Mode package list' {
        BeforeEach {
            $script:legacyPath = Join-Path $TestDrive 'safeModePackagesToInstall.synergymodule'
            if (Test-Path -LiteralPath $script:legacyPath) {
                Remove-Item -LiteralPath $script:legacyPath -Force
            }
            Mock Get-SynergyCbsRetryStatePath { $script:statePath }
            Mock Get-SynergyLegacyCbsRetryStatePath { $script:legacyPath }
            Mock Get-SynergyLegacyCbsRetryShell { 'explorer.exe' }
            $script:legacyPackage = Join-Path $TestDrive 'Z-Atlas-NoDefender-Package31bf3856ad364e35amd64.cab'
        }

        It 'is not read as a retry in progress' {
            # 0.5 never deleted the list, so it's left behind on PCs where nothing is pending.
            Set-Content -LiteralPath $script:legacyPath -Value $script:legacyPackage
            Read-SynergyCbsRetryState | Should -BeNullOrEmpty
            Test-Path -LiteralPath $script:statePath | Should -BeFalse
        }

        It 'records the packages it named and removes it' {
            Set-Content -LiteralPath $script:legacyPath -Value $script:legacyPackage
            $output = @(Remove-SynergyLegacyCbsRetryList)
            ($output -join ' ') | Should -BeLike "*$($script:legacyPackage)*"
            Test-Path -LiteralPath $script:legacyPath | Should -BeFalse
        }

        It 'removes an empty list without failing' {
            Set-Content -LiteralPath $script:legacyPath -Value ''
            { Remove-SynergyLegacyCbsRetryList } | Should -Not -Throw
            Test-Path -LiteralPath $script:legacyPath | Should -BeFalse
        }

        It 'keeps the list while the Synergy 0.5 retry is still set to run' {
            Mock Get-SynergyLegacyCbsRetryShell {
                $packageScript = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyModules\Scripts\packageInstall.ps1'
                "explorer.exe,cmd /c RunAsTI powershell -NoP -EP Unrestricted -File `"$packageScript`" -SafeMode"
            }
            Set-Content -LiteralPath $script:legacyPath -Value $script:legacyPackage
            { Remove-SynergyLegacyCbsRetryList } | Should -Throw '*Restart Windows to let it finish*'
            Test-Path -LiteralPath $script:legacyPath | Should -BeTrue
        }
    }

    Context 'CBS retry recovery' {
        BeforeAll {
            # 'checks for a TrustedInstaller token' needs the real Assert-SynergyPrivilege.
            Import-Module -Name (Join-Path $script:SynergyTestModulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force

            # Stands in for the installed Synergy.Software command the recovery resolves.
            function Install-SynergyCbsPackage {
                param([string[]]$Packages, [switch]$LiteralPaths)
                $null = $Packages, $LiteralPaths
                $script:events += 'Install'
                [pscustomobject]@{ FailedPackages = @() }
            }
        }

        AfterAll {
            Microsoft.PowerShell.Management\Remove-Item -LiteralPath 'Function:\Install-SynergyCbsPackage' `
                -ErrorAction SilentlyContinue
        }

        BeforeEach {
            $script:safeMode = { param($Mode) $script:events += $Mode }
        }

        It 'checks for a TrustedInstaller token before it leaves Safe Mode' {
            # The Safe Mode command prompt has an administrator token, not TrustedInstaller.
            [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
            { Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath -SafeModeCommand $script:safeMode } |
                Should -Throw '*TrustedInstaller*'
            $script:events | Should -BeNullOrEmpty
            (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Armed'
        }

        It 'leaves Safe Mode and services the packages once the token is TrustedInstaller' {
            Mock Assert-SynergyPrivilege {}
            [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
            Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath -SafeModeCommand $script:safeMode
            Should -Invoke Assert-SynergyPrivilege -Times 1 -Exactly -ParameterFilter { $TrustedInstaller }
            $script:events | Should -Be @('Exit', 'Install')
            Test-Path -LiteralPath $script:statePath | Should -BeFalse
        }

        It 'says how to give up a retry that is not armed' {
            [void](Write-SynergyCbsRetryState -Phase Pending -Packages $script:package -Path $script:statePath)
            { Invoke-SynergyCbsRetryRecovery -StatePath $script:statePath -SafeModeCommand $script:safeMode } |
                Should -Throw '*Invoke-SynergyCbsRetry.cmd" /discard*'
            $script:events | Should -BeNullOrEmpty
        }
    }

    Context 'Giving up a CBS retry' {
        BeforeEach {
            $script:safeMode = { param($Mode) $script:events += $Mode }
            Mock Restore-SynergyCbsRetryPrompt {}
        }

        It 'leaves Safe Mode and removes an armed retry' {
            [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
            Invoke-SynergyCbsRetryDiscard -StatePath $script:statePath -SafeModeCommand $script:safeMode |
                Should -BeTrue
            $script:events | Should -Be @('Exit')
            Test-Path -LiteralPath $script:statePath | Should -BeFalse
        }

        It 'removes state it cannot read' {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:statePath))
            Set-Content -LiteralPath $script:statePath -Value '{"Version":1,"Phase":"Other"}'
            Invoke-SynergyCbsRetryDiscard -StatePath $script:statePath -SafeModeCommand $script:safeMode |
                Should -BeTrue
            Test-Path -LiteralPath $script:statePath | Should -BeFalse
        }

        It 'changes nothing when no retry is waiting' {
            Invoke-SynergyCbsRetryDiscard -StatePath $script:statePath -SafeModeCommand $script:safeMode |
                Should -BeFalse
            $script:events | Should -BeNullOrEmpty
        }

        It 'gives up a retry that was never armed before an update, and says which packages it named' {
            [void](Write-SynergyCbsRetryState -Phase Pending -Packages $script:package -Path $script:statePath)
            $output = @(Clear-SynergyUnarmedCbsRetry -StatePath $script:statePath)
            ($output -join ' ') | Should -BeLike "*$($script:package)*"
            Test-Path -LiteralPath $script:statePath | Should -BeFalse
            Should -Invoke Restore-SynergyCbsRetryPrompt -Times 1 -Exactly
        }

        It 'keeps an armed retry for its Safe Mode recovery' {
            [void](Write-SynergyCbsRetryState -Phase Armed -Packages $script:package -Path $script:statePath)
            Clear-SynergyUnarmedCbsRetry -StatePath $script:statePath | Should -BeNullOrEmpty
            (Read-SynergyCbsRetryState -Path $script:statePath).Phase | Should -BeExactly 'Armed'
        }
    }

    Context 'The CBS retry instruction' {
        It 'names a launcher the Synergy package includes, for both recovering and giving up' {
            $launcher = Join-Path $script:SynergyTestScriptsRoot 'Entry\Invoke-SynergyCbsRetry.cmd'
            Test-Path -LiteralPath $launcher -PathType Leaf | Should -BeTrue
            $installed = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyModules\Scripts\Entry\Invoke-SynergyCbsRetry.cmd'
            Get-SynergyCbsRetryInstruction | Should -BeLike "*run `"$installed`" to retry*`"$installed`" /discard*"
            Get-SynergyCbsRetryInstruction -Phase Pending | Should -BeLike "*`"$installed`" /discard*"
        }
    }
}

Describe 'The CBS retry Safe Mode prompt' {
    BeforeEach {
        $script:prompt = [pscustomobject]@{
            SavedPrompt    = Join-Path $TestDrive 'Recovery\CbsRetryPrompt.json'
            EnvironmentKey = 'TestRegistry:\Environment'
        }
        if (!(Test-Path -LiteralPath $script:prompt.EnvironmentKey)) {
            New-Item -Path $script:prompt.EnvironmentKey -Force | Out-Null
        }
        Remove-ItemProperty -LiteralPath $script:prompt.EnvironmentKey -Name PROMPT -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $script:prompt.SavedPrompt) { Remove-Item -LiteralPath $script:prompt.SavedPrompt -Force }
        function Get-Prompt {
            (Get-ItemProperty -LiteralPath $script:prompt.EnvironmentKey).PSObject.Properties['PROMPT']
        }
    }

    It 'shows the launcher at the prompt, then removes it again' {
        Set-SynergyCbsRetryPrompt -Paths $script:prompt
        $installed = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyModules\Scripts\Entry\Invoke-SynergyCbsRetry.cmd'
        (Get-Prompt).Value | Should -BeLike "*`$_Run `"$installed`" to retry*/discard*`$P`$G"

        Restore-SynergyCbsRetryPrompt -Paths $script:prompt
        Get-Prompt | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:prompt.SavedPrompt | Should -BeFalse
    }

    It "saves the original prompt once, so arming again doesn't save Synergy's own" {
        Set-ItemProperty -LiteralPath $script:prompt.EnvironmentKey -Name PROMPT -Value '$T $P$G'
        Set-SynergyCbsRetryPrompt -Paths $script:prompt
        Set-SynergyCbsRetryPrompt -Paths $script:prompt
        Restore-SynergyCbsRetryPrompt -Paths $script:prompt
        (Get-Prompt).Value | Should -BeExactly '$T $P$G'
    }

    It "removes Synergy's prompt when the saved one is unreadable" {
        Set-ItemProperty -LiteralPath $script:prompt.EnvironmentKey -Name PROMPT -Value '$T $P$G'
        Set-SynergyCbsRetryPrompt -Paths $script:prompt
        Set-Content -LiteralPath $script:prompt.SavedPrompt -Value 'not json'
        Restore-SynergyCbsRetryPrompt -Paths $script:prompt
        Get-Prompt | Should -BeNullOrEmpty
    }

    It 'changes nothing when no prompt was set' {
        Set-ItemProperty -LiteralPath $script:prompt.EnvironmentKey -Name PROMPT -Value '$T $P$G'
        Restore-SynergyCbsRetryPrompt -Paths $script:prompt
        (Get-Prompt).Value | Should -BeExactly '$T $P$G'
    }

    It 'sets the prompt with the Safe Mode the retry arms, and puts it back when the retry leaves' {
        Mock Set-SynergySafeMode {}
        Mock Set-SynergyCbsRetryPrompt {}
        Mock Restore-SynergyCbsRetryPrompt {}
        Invoke-SynergyCbsRetrySafeMode -Mode CommandPrompt
        Should -Invoke Set-SynergyCbsRetryPrompt -Times 1 -Exactly
        Should -Invoke Restore-SynergyCbsRetryPrompt -Times 0 -Exactly
        Invoke-SynergyCbsRetrySafeMode -Mode Exit
        Should -Invoke Restore-SynergyCbsRetryPrompt -Times 1 -Exactly
    }
}
