BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $modulesRoot = $script:SynergyTestModulesRoot
    Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    $coreModule = Get-Module -Name Synergy.Core
    & $coreModule { Initialize-SynergyNativeType }
}

Describe 'Native compiler scratch directory cleanup' {
    BeforeEach {
        $scratch = Join-Path $TestDrive ('compiler-' + [guid]::NewGuid().ToString('N'))
        [void][IO.Directory]::CreateDirectory($scratch)
        Mock Write-Warning -ModuleName Synergy.Core
    }

    It 'retries a sharing violation and removes the directory once the file is released' {
        $fileLock = [IO.File]::Open((Join-Path $scratch 'locked.tmp'), 'CreateNew', 'ReadWrite', 'None')
        try {
            Mock Start-Sleep -ModuleName Synergy.Core { $fileLock.Dispose() }

            & $coreModule { param($path) Remove-SynergyNativeCompilerDirectory -Path $path } $scratch

            Test-Path -LiteralPath $scratch | Should -BeFalse
            Should -Invoke Start-Sleep -ModuleName Synergy.Core -Times 1 -Exactly
            Should -Invoke Write-Warning -ModuleName Synergy.Core -Times 0 -Exactly
        }
        finally {
            $fileLock.Dispose()
        }
    }

    It 'warns after bounded retries when a file remains locked' {
        $scratchFile = Join-Path $scratch 'locked.tmp'
        $fileLock = [IO.File]::Open($scratchFile, 'CreateNew', 'ReadWrite', 'None')
        try {
            Mock Start-Sleep -ModuleName Synergy.Core

            { & $coreModule { param($path) Remove-SynergyNativeCompilerDirectory -Path $path } $scratch } | Should -Not -Throw

            Test-Path -LiteralPath $scratchFile | Should -BeTrue
            Should -Invoke Start-Sleep -ModuleName Synergy.Core -Times 2 -Exactly
            Should -Invoke Write-Warning -ModuleName Synergy.Core -Times 1 -Exactly -ParameterFilter {
                $Message -like 'Could not remove the protected compiler directory*'
            }
        }
        finally {
            $fileLock.Dispose()
        }
    }
}

Describe 'Get-SynergyContext install state' {
    BeforeEach {
        & $coreModule { $script:SynergyContext = $null }
    }

    It 'maps the active install state and selected options into the shared context' {
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'Windows'
        [void][IO.Directory]::CreateDirectory($windowsPath)
        $transactionId = '31f30158-28ea-4e0c-86b5-d8f3e33b81f5'
        # Install states that older Synergy releases wrote also carry isOobe, which the
        # context ignores.
        $state = [pscustomobject]@{
            mode          = 'Upgrade'
            isOobe        = $true
            targetVersion = '0.5.1'
            userSid       = 'S-1-5-21-1-2-3-1001'
            userSessionId = 7
            transactionId = $transactionId
            options       = @('defender-disable', 'browser-brave')
        }
        $observedPaths = [Collections.Generic.List[string]]::new()
        $stateReader = {
            param($path)
            [void]$observedPaths.Add($path)
            return $state
        }.GetNewClosure()

        $context = Get-SynergyContext -Refresh -WindowsPath $windowsPath `
            -StateReader $stateReader -WindowsBuildReader { 26100 }

        $observedPaths | Should -HaveCount 1
        $observedPaths[0] | Should -BeExactly (
            Join-Path -Path $windowsPath -ChildPath 'SynergyOS\Install\active.json'
        )
        $context.IsInstallStateBacked | Should -BeTrue
        $context.Mode | Should -BeExactly 'Upgrade'
        $context.IsUpgrade | Should -BeTrue
        $context.PSObject.Properties['IsOobe'] | Should -BeNullOrEmpty
        $context.TargetVersion | Should -BeExactly '0.5.1'
        $context.InteractiveUserSid | Should -BeExactly 'S-1-5-21-1-2-3-1001'
        $context.InteractiveUserSessionId | Should -Be 7
        $context.TransactionId | Should -BeExactly $transactionId
        $context.Options | Should -Be @('defender-disable', 'browser-brave')
        Test-SynergyOption -Name 'defender-disable' | Should -BeTrue
        Test-SynergyOption -Name 'browser-firefox' | Should -BeFalse
    }

    It 'keeps the orchestrator install-state commands loaded while reading active state' {
        $stateManifest = Join-Path -Path $modulesRoot `
            -ChildPath 'Synergy.InstallState\Synergy.InstallState.psd1'
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'ModuleLifetimeWindows'
        $statePath = Join-Path -Path $windowsPath -ChildPath 'SynergyOS\Install\active.json'
        try {
            Import-Module -Name $stateManifest -Force -DisableNameChecking
            $started = Start-SynergyInstallState -TargetVersion '0.6.0' -Mode Fresh `
                -StatePath $statePath
            $before = Get-Module -Name Synergy.InstallState

            $context = Get-SynergyContext -Refresh -WindowsPath $windowsPath `
                -WindowsBuildReader { 26200 }

            $context.IsInstallStateBacked | Should -BeTrue
            $context.TransactionId | Should -BeExactly ([string]$started.transactionId)
            # Command lookup would autoload a torn-down module again from PSModulePath,
            # so check the function table and the module instance directly.
            Test-Path -LiteralPath Function:\Invoke-SynergyInstallStep | Should -BeTrue
            [object]::ReferenceEquals($before, (Get-Module -Name Synergy.InstallState)) | Should -BeTrue
        }
        finally {
            Remove-Module -Name Synergy.InstallState -Force -ErrorAction SilentlyContinue
        }
    }

    It 'reads the update path from the install state: <Choices> on <Mode>' -TestCases @(
        @{ Mode = 'Upgrade'; Choices = 'ChooseAgain'; Expected = 'ChooseAgain'; ChoosingAgain = $true }
        @{ Mode = 'Reapply'; Choices = 'ChooseAgain'; Expected = 'ChooseAgain'; ChoosingAgain = $true }
        @{ Mode = 'Reapply'; Choices = 'Keep'; Expected = 'Keep'; ChoosingAgain = $false }
        # A first installation applies every choice and a Rebase keeps them, whatever is stored.
        @{ Mode = 'Fresh'; Choices = 'ChooseAgain'; Expected = 'ChooseAgain'; ChoosingAgain = $false }
        @{ Mode = 'Rebase'; Choices = 'ChooseAgain'; Expected = 'ChooseAgain'; ChoosingAgain = $false }
        # An install state written before the path existed.
        @{ Mode = 'Upgrade'; Choices = $null; Expected = 'Keep'; ChoosingAgain = $false }
    ) {
        param($Mode, $Choices, $Expected, $ChoosingAgain)
        $state = [ordered]@{
            mode = $Mode; targetVersion = '0.6.0'; userSid = $null; userSessionId = $null
            transactionId = '31f30158-28ea-4e0c-86b5-d8f3e33b81f5'; options = @()
        }
        if ($null -ne $Choices) { $state.choices = $Choices }
        $state = [pscustomobject]$state
        $context = Get-SynergyContext -Refresh -WindowsPath (Join-Path $TestDrive 'Windows') `
            -StateReader { $state }.GetNewClosure() -WindowsBuildReader { 26200 }
        $context.Choices | Should -BeExactly $Expected
        $context.IsChoosingAgain | Should -Be $ChoosingAgain
    }

    It 'reads the version an update starts from when the install state <Case>' -TestCases @(
        @{ Case = 'records it'; Stored = '0.6.2'; Expected = '0.6.2' }
        @{ Case = 'has none'; Stored = $null; Expected = $null }
        @{ Case = 'has a blank one'; Stored = ' '; Expected = $null }
    ) {
        $state = [ordered]@{
            mode = 'Upgrade'; targetVersion = '0.6.3'; userSid = $null; userSessionId = $null
            transactionId = '31f30158-28ea-4e0c-86b5-d8f3e33b81f5'; options = @()
        }
        if ($null -ne $Stored) { $state.fromVersion = $Stored }
        $state = [pscustomobject]$state
        $context = Get-SynergyContext -Refresh -WindowsPath (Join-Path $TestDrive 'Windows') `
            -StateReader { $state }.GetNewClosure() -WindowsBuildReader { 26200 }
        $context.FromVersion | Should -Be $Expected

        # Outside an install there is no update to start from.
        $document = [pscustomobject]@{ installedVersion = '0.6.3'; mode = 'Upgrade'; options = @(); history = @() }
        $after = Get-SynergyContext -Refresh -WindowsPath (Join-Path $TestDrive 'Windows') -StateReader { $null } `
            -DocumentReader { $document }.GetNewClosure() -WindowsBuildReader { 26200 }
        $after.FromVersion | Should -BeNullOrEmpty
    }

    It 'refuses an update path it doesn''t know' {
        $state = [pscustomobject]@{ mode = 'Upgrade'; targetVersion = '0.6.0'; userSid = $null; userSessionId = $null; transactionId = 'x'; options = @(); choices = 'Sometimes' }
        $reader = { $state }.GetNewClosure()
        { Get-SynergyContext -Refresh -WindowsPath (Join-Path $TestDrive 'Windows') -StateReader $reader -WindowsBuildReader { 26200 } } |
            Should -Throw "*choices value 'Sometimes' is invalid*"
    }

    It 'never chooses again outside an install' {
        $document = [pscustomobject]@{ installedVersion = '0.6.0'; mode = 'Reapply'; options = @(); history = @() }
        $context = Get-SynergyContext -Refresh -WindowsPath (Join-Path $TestDrive 'Windows') -StateReader { $null } `
            -DocumentReader { $document }.GetNewClosure() -WindowsBuildReader { 26200 }
        $context.Choices | Should -BeExactly 'Keep'
        $context.IsChoosingAgain | Should -BeFalse
    }

    It 'uses published completion flags after active state is archived' {
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'FlagBackedWindows'
        $flagsPath = Join-Path -Path $windowsPath -ChildPath 'SynergyModules\Flags'
        [void][IO.Directory]::CreateDirectory($flagsPath)
        [IO.File]::WriteAllText((Join-Path $flagsPath 'Upgrade.flag'), '')
        [IO.File]::WriteAllText((Join-Path $flagsPath 'option-browser-firefox.flag'), '')

        $context = Get-SynergyContext -Refresh -WindowsPath $windowsPath `
            -StateReader { $null } -DocumentReader { $null } -WindowsBuildReader { 19045 }

        $context.IsInstallStateBacked | Should -BeFalse
        $context.IsStateDocumentBacked | Should -BeFalse
        $context.Mode | Should -BeExactly 'Legacy'
        $context.IsUpgrade | Should -BeTrue
        $context.TargetVersion | Should -BeNullOrEmpty
        $context.InteractiveUserSid | Should -BeNullOrEmpty
        $context.InteractiveUserSessionId | Should -BeNullOrEmpty
        $context.TransactionId | Should -BeNullOrEmpty
        $context.Options | Should -BeNullOrEmpty
        Test-SynergyOption -Name 'browser-firefox' | Should -BeTrue
        Test-SynergyOption -Name 'browser-brave' | Should -BeFalse
    }
}

Describe 'Write-SynergyLog fallback' {
    It 'routes unelevated diagnostics away from the protected machine log' {
        Mock Test-SynergyAdmin { $false } -ModuleName Synergy.Core
        Mock Get-SynergyContext { throw 'Unelevated logging must not resolve the machine log' } -ModuleName Synergy.Core
        Mock Test-Path { $true } -ModuleName Synergy.Core

        $expected = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'SynergyOS\Logs\install\synergy-install.log'
        Get-SynergyInstallLogPath | Should -BeExactly $expected
    }

    It 'keeps elevated diagnostics in the protected machine log without reading install state' {
        & $coreModule { $script:SynergyContext = $null }
        Mock Test-SynergyAdmin { $true } -ModuleName Synergy.Core
        Mock Get-SynergyContext { throw 'Elevated logging must not read the install-state documents' } -ModuleName Synergy.Core
        Mock Test-Path { $true } -ModuleName Synergy.Core

        $expected = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyModules\Logs\install\synergy-install.log'
        Get-SynergyInstallLogPath | Should -BeExactly $expected
    }

    It 'keeps elevated diagnostics in the log folder of a context that is already loaded' {
        # Elevated entry scripts load the context before anything logs.
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'LoadedContextWindows'
        [void][IO.Directory]::CreateDirectory($windowsPath)
        Get-SynergyContext -Refresh -WindowsPath $windowsPath -StateReader { $null } `
            -DocumentReader { $null } -WindowsBuildReader { 26100 } | Out-Null
        try {
            Mock Test-SynergyAdmin { $true } -ModuleName Synergy.Core
            Mock Get-SynergyContext { throw 'Elevated logging must not reload the context' } -ModuleName Synergy.Core
            Mock Test-Path { $true } -ModuleName Synergy.Core

            $expected = Join-Path $windowsPath 'SynergyModules\Logs\install\synergy-install.log'
            Get-SynergyInstallLogPath | Should -BeExactly $expected
        }
        finally {
            & $coreModule { $script:SynergyContext = $null }
        }
    }

    It 'returns no log path instead of throwing when the log folder is unavailable' {
        Mock Test-SynergyAdmin { $false } -ModuleName Synergy.Core
        Mock Test-Path { $false } -ModuleName Synergy.Core
        Mock New-Item { throw 'simulated access denial' } -ModuleName Synergy.Core

        Get-SynergyInstallLogPath | Should -BeNullOrEmpty
    }

    It 'does not turn a log access failure into a terminating error under strict callers' {
        Mock Write-SynergyLogFile { throw 'simulated log access denial' } -ModuleName Synergy.Core

        {
            $ErrorActionPreference = 'Stop'
            Write-SynergyLog -Message 'best-effort diagnostic'
        } | Should -Not -Throw

        Should -Invoke Write-SynergyLogFile -ModuleName Synergy.Core -Times 1
    }
}

Describe 'Get-SynergyUserProcessCommandLine' {
    It 'quotes the executable and appends the raw arguments after one space: <Expected>' -TestCases @(
        @{ FilePath = 'C:\Program Files\x.exe'; Arguments = ''; Expected = '"C:\Program Files\x.exe"' }
        @{ FilePath = 'C:\x.exe'; Arguments = '-Flag "va lue"'; Expected = '"C:\x.exe" -Flag "va lue"' }
    ) {
        Get-SynergyUserProcessCommandLine -FilePath $FilePath -Arguments $Arguments |
            Should -BeExactly $Expected
    }
}

Describe 'Get-SynergyUserSessionHelperStage' {
    It 'names the stage for session-helper exit code <ExitCode>' -TestCases @(
        @{ ExitCode = 10; Expected = 'bootstrap' }
        @{ ExitCode = 12; Expected = 'process stop' }
        @{ ExitCode = 17; Expected = 'operation selection' }
    ) {
        Get-SynergyUserSessionHelperStage -ExitCode $ExitCode | Should -BeExactly $Expected
    }

    It 'returns $null for an exit code the session helper never uses' {
        $null -eq (Get-SynergyUserSessionHelperStage -ExitCode 1) | Should -BeTrue
    }
}

Describe 'Invoke-SynergyAsUser' {
    # Mocks only: the CreateProcessAsUser path must never launch anything from a test.
    It 'throws when the caller is not SYSTEM' {
        Mock Test-SynergySystem { $false } -ModuleName Synergy.Core

        { Invoke-SynergyAsUser -FilePath 'C:\Windows\System32\cmd.exe' } |
            Should -Throw -ExpectedMessage '*must run as SYSTEM*'
    }
}

Describe 'Invoke-SynergyTrustedInstaller' {
    BeforeEach {
        Mock Assert-SynergyPrivilege -ModuleName Synergy.Core
        Mock Get-SynergyContext {
            [pscustomobject]@{
                WinDir = [Environment]::GetFolderPath('Windows')
                SynergyModulesPath = 'C:\Windows\SynergyModules'
            }
        } -ModuleName Synergy.Core
        Mock Invoke-SynergyHiddenProcess {
            [pscustomobject]@{ ExitCode = 0; StandardOutput = ''; StandardError = '' }
        } -ModuleName Synergy.Core
    }

    It 'exports only the closed operation API and takes no raw command parameters' {
        $command = Get-Command Invoke-SynergyTrustedInstaller
        $command.Parameters.Keys | Should -Contain 'Operation'
        foreach ($forbidden in @(
                'CommandLine', 'Command', 'Executable', 'ScriptPath', 'ArgumentList',
                'Arguments', 'InputPath'
            )) {
            $command.Parameters.Keys | Should -Not -Contain $forbidden
        }
        $commonParameters = @(
            'Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction',
            'ProgressAction', 'ErrorVariable', 'WarningVariable', 'InformationVariable',
            'OutVariable', 'OutBuffer', 'PipelineVariable'
        )
        $operationParameters = @($command.Parameters.Keys |
            Where-Object { $_ -cnotin $commonParameters } |
            Sort-Object)
        $expectedParameters = @(
            'Operation', 'Name', 'State', 'Silent', 'JustContext', 'NoExplorerRestart', 'MachineOnly',
            'RestoreSource', 'InstallPhase', 'PackageRoot', 'TimeoutSeconds'
        ) | Sort-Object
        $operationParameters | Should -Be $expectedParameters
    }

    It 'rejects incomplete typed operations before asking for elevation' {
        { Invoke-SynergyTrustedInstaller -Operation Toggle } |
            Should -Throw -ExpectedMessage '*requires typed -Name and -State*'
        { Invoke-SynergyTrustedInstaller -Operation ResetServices } |
            Should -Throw -ExpectedMessage '*requires a typed -RestoreSource*'
        { Invoke-SynergyTrustedInstaller -Operation RegistryImport } | Should -Throw
        Should -Invoke Assert-SynergyPrivilege -ModuleName Synergy.Core -Times 0 -Exactly
    }

    It 'rejects every operation input outside the selected operation schema' {
        { Invoke-SynergyTrustedInstaller -Operation Toggle -Name Test -State Enable `
                -RestoreSource ToggleDefaults } |
            Should -Throw -ExpectedMessage "*Toggle does not accept*'-RestoreSource'*"
        { Invoke-SynergyTrustedInstaller -Operation ResetServices -RestoreSource ToggleDefaults `
                -Name Test } |
            Should -Throw -ExpectedMessage "*ResetServices does not accept*'-Name'*"
        { Invoke-SynergyTrustedInstaller -Operation ResetServices -RestoreSource ToggleDefaults `
                -MachineOnly } |
            Should -Throw -ExpectedMessage "*ResetServices does not accept*'-MachineOnly'*"
        { Invoke-SynergyTrustedInstaller -Operation Install -Name Test -InstallPhase Run `
                -PackageRoot 'C:\Windows\SynergyOS\Staging\candidate\Executables' } |
            Should -Throw -ExpectedMessage "*Install does not accept*'-Name'*"
        { Invoke-SynergyTrustedInstaller -Operation Toggle -Name Test -State Enable -InstallPhase Run } |
            Should -Throw -ExpectedMessage "*Toggle does not accept*'-InstallPhase'*"
    }

    It 'passes only typed operation arguments to the fixed checked broker' {
        Invoke-SynergyTrustedInstaller -Operation Toggle -Name TestToggle -State Enable `
            -JustContext -TimeoutSeconds 42 | Out-Null

        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Core -Times 1 -Exactly `
            -ParameterFilter {
                $FilePath -like '*\System32\WindowsPowerShell\v1.0\powershell.exe' -and
                @($ArgumentList | Where-Object {
                        $_ -like '*\Scripts\Entry\Invoke-SynergyTrustedInstallerBroker.ps1'
                    }).Count -eq 1 -and
                $ArgumentList -contains 'TestToggle' -and
                $ArgumentList -contains 'Enable' -and
                $ArgumentList -contains '-JustContext' -and
                $TimeoutSeconds -eq 57 -and
                $Wait -and $CaptureOutput -and
                $null -eq $AllowedExitCode
            }
    }

    It 'uses the candidate broker for fresh install <Phase>' -TestCases @(
        @{ Phase = 'Capture' }
        @{ Phase = 'Run' }
    ) {
        $staged = Join-Path ([Environment]::GetFolderPath('Windows')) 'SynergyOS\Staging\candidate\Executables'
        $broker = Join-Path $staged 'SynergyModules\Scripts\Entry\Invoke-SynergyTrustedInstallerBroker.ps1'

        Invoke-SynergyTrustedInstaller -Operation Install -InstallPhase $Phase -PackageRoot $staged | Out-Null

        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Core -Times 1 -Exactly `
            -ParameterFilter {
                $arguments = @($ArgumentList)
                $arguments[[array]::IndexOf($arguments, '-File') + 1] -eq $broker -and
                $arguments[[array]::IndexOf($arguments, '-Operation') + 1] -ceq 'Install' -and
                $arguments[[array]::IndexOf($arguments, '-InstallPhase') + 1] -ceq $Phase -and
                $arguments[[array]::IndexOf($arguments, '-PackageRoot') + 1] -eq $staged
            }
    }

    It 'rejects install roots outside staging before starting a broker' {
        foreach ($staged in @('relative', 'C:\Users\Public\staged',
                'C:\Windows\SynergyOS\Staging-other\staged', 'C:\Windows\SynergyOS\Staging\..\staged')) {
            { Invoke-SynergyTrustedInstaller -Operation Install -InstallPhase Capture -PackageRoot $staged } | Should -Throw
        }
        Should -Not -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Core
    }

    It 'runs the input-free CbsRetry operation through the installed broker' {
        Invoke-SynergyTrustedInstaller -Operation CbsRetry -TimeoutSeconds 3600 | Out-Null

        Should -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Core -Times 1 -Exactly `
            -ParameterFilter {
                $arguments = @($ArgumentList)
                $fileIndex = [array]::IndexOf($arguments, '-File')
                $arguments[$fileIndex + 1] -eq 'C:\Windows\SynergyModules\Scripts\Entry\Invoke-SynergyTrustedInstallerBroker.ps1' -and
                ($arguments[($fileIndex + 2)..($arguments.Count - 1)] -join ' ') -ceq '-Operation CbsRetry -TimeoutSeconds 3600' -and
                $TimeoutSeconds -eq 3615
            }
    }

    It 'rejects every operation input for CbsRetry' {
        { Invoke-SynergyTrustedInstaller -Operation CbsRetry -Name Test } |
            Should -Throw -ExpectedMessage "*CbsRetry does not accept*'-Name'*"
        { Invoke-SynergyTrustedInstaller -Operation CbsRetry -RestoreSource ToggleDefaults } |
            Should -Throw -ExpectedMessage "*CbsRetry does not accept*'-RestoreSource'*"
        { Invoke-SynergyTrustedInstaller -Operation CbsRetry -InstallPhase Run } |
            Should -Throw -ExpectedMessage "*CbsRetry does not accept*'-InstallPhase'*"
        Should -Not -Invoke Invoke-SynergyHiddenProcess -ModuleName Synergy.Core
    }
}

Describe 'Synergy privilege identity split' {
    It 'distinguishes LocalSystem from strict TrustedInstaller evidence' {
        Mock Get-SynergyCurrentUserSid { 'S-1-5-18' } -ModuleName Synergy.Core
        Mock Get-SynergyCurrentTokenEvidence {
            [pscustomobject]@{ IsSystem = $true; IsTrustedInstaller = $false }
        } -ModuleName Synergy.Core

        Test-SynergySystem | Should -BeTrue
        Test-SynergyTrustedInstaller | Should -BeFalse
    }

    It 'fails closed when token evidence cannot be resolved' {
        Mock Get-SynergyCurrentUserSid { throw 'identity failed' } -ModuleName Synergy.Core
        Mock Get-SynergyCurrentTokenEvidence { throw 'translation failed' } -ModuleName Synergy.Core

        Test-SynergySystem | Should -BeFalse
        Test-SynergyTrustedInstaller | Should -BeFalse
    }
}

Describe 'Assert-SynergyPrivilege' {
    # Mocked probes take both branches of every guard whether or not Pester runs elevated.
    It 'allows -<Switch> when <Probe> confirms it' -TestCases @(
        @{ Switch = 'Administrator'; Probe = 'Test-SynergyAdmin' }
        @{ Switch = 'System'; Probe = 'Test-SynergySystem' }
        @{ Switch = 'TrustedInstaller'; Probe = 'Test-SynergyTrustedInstaller' }
    ) {
        param($Switch, $Probe)
        Mock -CommandName $Probe -ModuleName Synergy.Core -MockWith { $true }
        $privilege = @{ $Switch = $true }

        { Assert-SynergyPrivilege @privilege } | Should -Not -Throw
        Should -Invoke -CommandName $Probe -ModuleName Synergy.Core -Times 1 -Exactly
    }

    It 'rejects -<Switch> when <Probe> denies it' -TestCases @(
        @{ Switch = 'Administrator'; Probe = 'Test-SynergyAdmin'; Message = '*requires Administrator rights*' }
        @{ Switch = 'System'; Probe = 'Test-SynergySystem'; Message = '*requires LocalSystem*' }
        @{
            Switch = 'TrustedInstaller'; Probe = 'Test-SynergyTrustedInstaller'
            Message = '*requires a TrustedInstaller service token*'
        }
    ) {
        param($Switch, $Probe, $Message)
        Mock -CommandName $Probe -ModuleName Synergy.Core -MockWith { $false }
        $privilege = @{ $Switch = $true }

        { Assert-SynergyPrivilege @privilege } | Should -Throw -ExpectedMessage $Message
    }
}

Describe 'Import-SynergyModule' {
    It 'imports a sibling module from inside another module scope so its commands reach the caller' {
        # Companion functions run inside Synergy.Toggles and import Synergy.Appx or
        # Synergy.Download this way; the import must land in the caller-visible session.
        Import-Module -Name (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
        Remove-Module -Name Synergy.Download -Force -ErrorAction SilentlyContinue

        & (Get-Module -Name Synergy.Toggles) { Import-SynergyModule -Name Synergy.Download }

        # Command lookup would autoload Synergy.Download from PSModulePath even if
        # nothing was imported, so check the session's modules and functions.
        $imported = @(Get-Module -Name Synergy.Download)
        $imported | Should -HaveCount 1
        $imported[0].ModuleBase | Should -Be (Join-Path -Path $modulesRoot -ChildPath 'Synergy.Download')
        Test-Path -LiteralPath Function:\Get-SynergyTrustedWingetPath | Should -BeTrue
    }

    It 'rejects a name outside the Synergy module family and a missing manifest' {
        { Import-SynergyModule -Name 'Pester' } | Should -Throw
        { Import-SynergyModule -Name 'Synergy.DoesNotExist' } | Should -Throw '*manifest*is missing*'
    }
}

Describe 'Get-SynergyContext machine state document' {
    BeforeEach {
        & $coreModule { $script:SynergyContext = $null }
    }

    It 'reads installed version, mode and options from the state document after an install' {
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'Windows'
        [void][IO.Directory]::CreateDirectory($windowsPath)
        $document = [pscustomobject]@{
            installedVersion = '0.6.0'; mode = 'Upgrade'; isOobe = $false; isInteractive = $true
            options = @('defender-enable')
        }

        $context = Get-SynergyContext -WindowsPath $windowsPath -StateReader { $null } `
            -DocumentReader { $document } -WindowsBuildReader { 26100 }

        $context.IsInstallStateBacked | Should -BeFalse
        $context.IsStateDocumentBacked | Should -BeTrue
        $context.InstalledVersion | Should -Be '0.6.0'
        $context.Mode | Should -BeExactly 'Upgrade'
        $context.IsUpgrade | Should -BeTrue
        $context.PSObject.Properties['IsOobe'] | Should -BeNullOrEmpty
        @($context.Options) | Should -Be @('defender-enable')
        $context.StateDocumentPath | Should -Be (Join-Path $windowsPath 'SynergyOS\state.json')
    }

    It 'stays Legacy when the state document has no recorded mode' {
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'Windows'
        [void][IO.Directory]::CreateDirectory($windowsPath)
        $document = [pscustomobject]@{
            installedVersion = $null; mode = $null; isOobe = $false; isInteractive = $false; options = @()
        }

        $context = Get-SynergyContext -WindowsPath $windowsPath -StateReader { $null } `
            -DocumentReader { $document } -WindowsBuildReader { 26100 }

        $context.IsStateDocumentBacked | Should -BeTrue
        $context.Mode | Should -BeExactly 'Legacy'
    }

    It 'still counts as an update after a Reapply of an updated install, but not of a fresh one' -TestCases @(
        @{ First = 'Upgrade'; Expected = $true }
        @{ First = 'Rebase'; Expected = $true }
        @{ First = 'Fresh'; Expected = $false }
    ) {
        param($First, $Expected)
        $windowsPath = Join-Path -Path $TestDrive -ChildPath 'Windows'
        [void][IO.Directory]::CreateDirectory($windowsPath)
        $document = [pscustomobject]@{
            installedVersion = '0.6.0'; mode = 'Reapply'; isOobe = $false; isInteractive = $true; options = @()
            history = @(
                [pscustomobject]@{ version = '0.6.0'; mode = $First; completedAt = '2026-10-01T00:00:00Z'; transactionId = 'a' }
                [pscustomobject]@{ version = '0.6.0'; mode = 'Reapply'; completedAt = '2026-10-02T00:00:00Z'; transactionId = 'b' }
            )
        }

        $context = Get-SynergyContext -WindowsPath $windowsPath -StateReader { $null } `
            -DocumentReader { $document } -WindowsBuildReader { 26100 }

        $context.IsUpgrade | Should -Be $Expected
    }
}

Describe 'Native assembly loader seam' {
    It 'rejects an absent or unsigned prebuilt Synergy.Native.dll' {
        InModuleScope Synergy.Core {
            Test-SynergyNativeAssembly -Path (Join-Path $TestDrive 'absent.dll') | Should -BeFalse
            $unsigned = Join-Path $TestDrive 'Synergy.Native.dll'
            [IO.File]::WriteAllBytes($unsigned, [byte[]](0x4D, 0x5A, 0, 0))
            Test-SynergyNativeAssembly -Path $unsigned | Should -BeFalse
        }
    }

    It 'rejects a symbolic link to a validly signed file' {
        $signed = Join-Path -Path ([Environment]::SystemDirectory) -ChildPath 'kernel32.dll'
        $link = Join-Path $TestDrive 'Linked\Synergy.Native.dll'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $link))
        # Windows PowerShell's New-Item needs Administrator rights for a symbolic link;
        # mklink also works unelevated in Developer Mode.
        $null = cmd.exe /d /c mklink "$link" "$signed"
        if (-not (Test-Path -LiteralPath $link -PathType Leaf)) {
            Set-ItResult -Skipped -Because 'this host cannot create file symbolic links'
            return
        }

        InModuleScope Synergy.Core -Parameters @{ Signed = $signed; Link = $link } {
            param($Signed, $Link)
            Test-SynergyNativeAssembly -Path $Signed | Should -BeTrue
            Test-SynergyNativeAssembly -Path $Link | Should -BeFalse
        }
    }
}
