BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:RepoRoot = Split-Path -Parent $PSScriptRoot
    $script:PackageHelperPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Operations\ProcessExplorer-Package.ps1'
    $script:UpgradeStopPath = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts\Install\Tasks\Stop-ProcessExplorerUpgrade.ps1'
    . $script:PackageHelperPath
}

Describe 'Process Explorer package identity' {
    It 'selects the native archive entry for <Architecture>' -TestCases @(
        @{ Architecture = 'X86'; Name = 'procexp.exe' }
        @{ Architecture = 'X64'; Name = 'procexp64.exe' }
        @{ Architecture = 'ARM64'; Name = 'procexp64a.exe' }
    ) {
        Get-SynergyProcessExplorerArchiveName -Architecture $Architecture | Should -BeExactly $Name
    }
}

Describe 'Process Explorer current download' {
    It 'extracts only the native root entry and rejects a non-Microsoft signer' {
        Add-Type -AssemblyName System.IO.Compression -ErrorAction Stop
        Mock Invoke-SynergyLimitedHttpGet {
            $archive = [IO.Compression.ZipArchive]::new($OutputStream, [IO.Compression.ZipArchiveMode]::Create, $true)
            try {
                foreach ($name in @('procexp64.exe', '../outside.exe', 'procexp64a.exe')) {
                    $stream = $archive.CreateEntry($name).Open()
                    try { $stream.WriteByte(42) }
                    finally { $stream.Dispose() }
                }
            }
            finally { $archive.Dispose() }
            $OutputStream.Length
        }
        Mock Get-AuthenticodeSignature {
            [pscustomobject]@{
                Status = [System.Management.Automation.SignatureStatus]::Valid
                SignerCertificate = [pscustomobject]@{ Subject = 'CN=Other Publisher' }
            }
        }
        $stage = Join-Path $TestDrive 'staging'
        New-Item -Path $stage -ItemType Directory | Out-Null

        { Get-SynergyLatestProcessExplorerBinary -StagingPath $stage -ArchiveName 'procexp64.exe' } |
            Should -Throw '*not validly signed by Microsoft*'

        @(Get-ChildItem -LiteralPath $stage).Name | Should -Be 'procexp64.exe'
        Test-Path -LiteralPath (Join-Path $TestDrive 'outside.exe') | Should -BeFalse
        Should -Invoke Invoke-SynergyLimitedHttpGet -Times 1 -Exactly -ParameterFilter {
            $Uri.Host -eq 'download.sysinternals.com' -and $MaximumBytes -eq 32MB -and -not $AllowRedirect
        }
    }
}

Describe 'Process Explorer boot driver protection' {
    It 'rejects disabling pcw at startup type <Start> before publishing any package changes' -TestCases @(
        @{ Start = 0 }
        @{ Start = 1 }
    ) {
        param($Start)
        $script:PcwStart = $Start
        Mock Get-SynergyProcessExplorerLayout {
            [pscustomobject]@{
                StatePath = 'TestDrive:\missing.json'
                IfeoPath = 'TestRegistry:\unused'
                ShortcutPath = 'TestDrive:\missing.lnk'
                PcwPath = 'TestRegistry:\pcw'
            }
        }
        Mock Read-SynergyProcessExplorerState { $null }
        Mock Get-SynergyProcessExplorerDebugger { [pscustomobject]@{ Exists = $false } }
        Mock Get-SynergyProcessExplorerShortcutTarget { $null }
        Mock Get-SynergyProcessExplorerPcwStart { $script:PcwStart }
        Mock Assert-SynergyProcessExplorerInstallOwnership {}
        Mock New-SynergyProtectedStagingDirectory {}
        Mock Invoke-SynergyProcessExplorerPcwStartUpdate {}

        { Install-SynergyProcessExplorerPackageCore -DisablePcw $true } |
            Should -Throw '*boot or system-start driver*'
        Should -Invoke Assert-SynergyProcessExplorerInstallOwnership -Times 0 -Exactly
        Should -Invoke New-SynergyProtectedStagingDirectory -Times 0 -Exactly
        Should -Invoke Invoke-SynergyProcessExplorerPcwStartUpdate -Times 0 -Exactly
    }
}

Describe 'Process Explorer registry provider integration' {
    It 'writes, replaces and removes debugger values without changing unrelated values' {
        # Use Pester's isolated HKCU registry; never touch the real machine IFEO.
        $path = 'TestRegistry:\ProcessExplorerDebugger'
        New-Item -Path $path -Force | Out-Null
        New-ItemProperty -LiteralPath $path -Name 'Unrelated' -Value 7 -PropertyType DWord | Out-Null
        foreach ($kind in @('String', 'ExpandString')) {
            $value = '%SystemRoot%\SynergyModules\Apps\ProcessExplorer\procexp.exe'
            Write-SynergyProcessExplorerDebugger -IfeoPath $path -State ([pscustomobject]@{
                Exists = $true; Value = $value; Kind = $kind
            })
            $actual = Get-SynergyProcessExplorerDebugger -IfeoPath $path
            $actual.Exists | Should -BeTrue
            $actual.Value | Should -BeExactly $value
            $actual.Kind | Should -Be $kind
        }
        $absent = [pscustomobject]@{ Exists = $false; Value = $null; Kind = $null }
        Write-SynergyProcessExplorerDebugger -IfeoPath $path -State $absent
        Write-SynergyProcessExplorerDebugger -IfeoPath $path -State $absent
        (Get-SynergyProcessExplorerDebugger -IfeoPath $path).Exists | Should -BeFalse
        (Get-ItemProperty -LiteralPath $path).Unrelated | Should -Be 7
    }
}

Describe 'Process Explorer ownership state' {
    It 'records only package identity and the pcw value Synergy changed' {
        $state = ConvertTo-SynergyProcessExplorerState -Architecture X64 `
            -PackageVersion '17.21' -InstalledBinarySha256 ('a' * 64) -PcwStart 2 `
            -DisablePcw $true -ExistingState $null

        $state.SchemaVersion | Should -Be 1
        $state.PackageVersion | Should -Be '17.21'
        $state.PcwChanged | Should -BeTrue
        $state.PcwPriorStart | Should -Be 2
        @($state.PSObject.Properties.Name) | Should -Be @(
            'SchemaVersion', 'PackageVersion', 'Architecture',
            'InstalledBinarySha256', 'PcwChanged', 'PcwPriorStart'
        )
    }

    It 'preserves the original pcw value across reinstall' {
        $existing = [pscustomobject]@{ PcwChanged = $true; PcwPriorStart = 3 }
        $state = ConvertTo-SynergyProcessExplorerState -Architecture X64 `
            -PackageVersion '17.21' -InstalledBinarySha256 ('b' * 64) -PcwStart 4 `
            -DisablePcw $true -ExistingState $existing

        $state.PcwChanged | Should -BeTrue
        $state.PcwPriorStart | Should -Be 3
    }

    It 'round-trips the size-limited JSON record' {
        $statePath = Join-Path $TestDrive 'ProcessExplorer\Synergy.ProcessExplorer.State.json'
        $state = ConvertTo-SynergyProcessExplorerState -Architecture ARM64 `
            -PackageVersion '17.21' -InstalledBinarySha256 ('c' * 64) -PcwStart 4 `
            -DisablePcw $false -ExistingState $null

        Write-SynergyProcessExplorerState -StatePath $statePath -State $state
        $actual = Read-SynergyProcessExplorerState -StatePath $statePath

        $actual.Architecture | Should -Be 'ARM64'
        $actual.InstalledBinarySha256 | Should -Be ('c' * 64)
        $actual.PcwChanged | Should -BeFalse
        $actual.PcwPriorStart | Should -BeNullOrEmpty
        @(Get-ChildItem (Split-Path -Parent $statePath) -Force).Count | Should -Be 1
    }

    It 'rejects state that claims pcw ownership without a prior value' {
        $statePath = Join-Path $TestDrive 'invalid.json'
        [IO.File]::WriteAllText($statePath, @'
{"SchemaVersion":1,"PackageVersion":"17.13","Architecture":"X64","InstalledBinarySha256":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","PcwChanged":true,"PcwPriorStart":null}
'@)

        { Read-SynergyProcessExplorerState -StatePath $statePath } |
            Should -Throw '*pcw ownership state is invalid*'
    }
}

Describe 'Process Explorer file publication' {
    It 'publishes checked bytes without leaving transaction artifacts' {
        $source = Join-Path $TestDrive 'source.exe'
        $destination = Join-Path $TestDrive 'package\procexp.exe'
        [IO.File]::WriteAllText($source, 'reviewed-binary')
        [void](New-Item (Split-Path -Parent $destination) -ItemType Directory -Force)
        [IO.File]::WriteAllText($destination, 'old-binary')
        $hash = Get-SynergyProcessExplorerFileSha256 -Path $source

        Copy-SynergyProcessExplorerFile -Source $source -Destination $destination `
            -ExpectedSha256 $hash

        [IO.File]::ReadAllText($destination) | Should -Be 'reviewed-binary'
        @(Get-ChildItem (Split-Path -Parent $destination) -Filter '*.new-*').Count |
            Should -Be 0
    }

    It 'leaves the working binary untouched when copied bytes fail validation' {
        $source = Join-Path $TestDrive 'bad-source.exe'
        $destination = Join-Path $TestDrive 'existing\procexp.exe'
        [void](New-Item (Split-Path -Parent $destination) -ItemType Directory -Force)
        [IO.File]::WriteAllText($source, 'unexpected')
        [IO.File]::WriteAllText($destination, 'working')

        { Copy-SynergyProcessExplorerFile -Source $source -Destination $destination `
                -ExpectedSha256 ('0' * 64) } | Should -Throw '*failed its SHA-256 check*'
        [IO.File]::ReadAllText($destination) | Should -Be 'working'
    }
}

Describe 'Process Explorer integration ownership' {
    BeforeEach {
        $script:Layout = [pscustomobject]@{
            WindowsPath = 'C:\Windows'
            PackagePath = Join-Path $TestDrive 'ProcessExplorer'
            BinaryPath = Join-Path $TestDrive 'ProcessExplorer\procexp.exe'
            StatePath = Join-Path $TestDrive 'ProcessExplorer\Synergy.ProcessExplorer.State.json'
            ShortcutPath = Join-Path $TestDrive 'Process Explorer.lnk'
            IfeoPath = 'HKLM:\Test\taskmgr.exe'
            PcwPath = 'HKLM:\Test\pcw'
        }
        Remove-Item -LiteralPath $script:Layout.PackagePath -Recurse -Force `
            -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $script:Layout.ShortcutPath -Force `
            -ErrorAction SilentlyContinue
    }

    It 'refuses a foreign Task Manager debugger before mutation' {
        $debugger = [pscustomobject]@{
            Exists = $true
            Value = 'C:\Other\task-manager.exe'
            Kind = 'String'
        }

        { Assert-SynergyProcessExplorerInstallOwnership -Layout $Layout `
                -ExistingState $null -Debugger $debugger -ShortcutTarget $null `
                -PcwStart 3 -ExpectedBinarySha256 ('0' * 64) } |
            Should -Throw '*will not replace another Task Manager Debugger*'
    }

    It 'refuses to replace a foreign common Start menu shortcut' {
        [IO.File]::WriteAllText($Layout.ShortcutPath, 'foreign-link')
        $debugger = [pscustomobject]@{ Exists = $false; Value = $null; Kind = $null }

        { Assert-SynergyProcessExplorerInstallOwnership -Layout $Layout `
                -ExistingState $null -Debugger $debugger `
                -ShortcutTarget 'C:\Other\tool.exe' -PcwStart 3 `
                -ExpectedBinarySha256 ('0' * 64) } |
            Should -Throw '*will not replace the existing Start menu shortcut*'
    }

    It 'accepts the verified download when state refresh was interrupted' {
        [void](New-Item $Layout.PackagePath -ItemType Directory -Force)
        [IO.File]::WriteAllText($Layout.BinaryPath, 'new-reviewed-binary')
        $newHash = Get-SynergyProcessExplorerFileSha256 -Path $Layout.BinaryPath
        $existing = [pscustomobject]@{
            PcwChanged = $false
            PcwPriorStart = $null
            InstalledBinarySha256 = ('1' * 64)
        }
        $debugger = [pscustomobject]@{ Exists = $false; Value = $null; Kind = $null }

        {
            Assert-SynergyProcessExplorerInstallOwnership -Layout $Layout `
                -ExistingState $existing -Debugger $debugger -ShortcutTarget $null `
                -PcwStart 3 -ExpectedBinarySha256 $newHash
        } | Should -Not -Throw
    }

    It 'removes only exact Synergy integrations and restores owned pcw state' {
        [IO.File]::WriteAllText($Layout.ShortcutPath, 'synergy-link')
        $state = [pscustomobject]@{ PcwChanged = $true; PcwPriorStart = 2 }
        Mock Get-SynergyProcessExplorerDebugger {
            [pscustomobject]@{ Exists = $true; Value = $script:Layout.BinaryPath; Kind = 'String' }
        }
        Mock Write-SynergyProcessExplorerDebugger {}
        Mock Get-SynergyProcessExplorerShortcutTarget { $script:Layout.BinaryPath }
        Mock Get-SynergyProcessExplorerPcwStart { 4 }
        Mock Invoke-SynergyProcessExplorerPcwStartUpdate {}

        Restore-SynergyProcessExplorerIntegration -Layout $Layout -State $state

        [IO.File]::Exists($Layout.ShortcutPath) | Should -BeFalse
        Should -Invoke Write-SynergyProcessExplorerDebugger -Times 1 -Exactly
        Should -Invoke Invoke-SynergyProcessExplorerPcwStartUpdate -Times 1 -Exactly `
            -ParameterFilter { $Start -eq 2 }
    }

    It 'counts <Name> as Synergy''s Task Manager Debugger' -TestCases @(
        @{ Name = 'the bare path Synergy writes'; Form = 'Bare'; Kind = 'String' }
        @{ Name = 'the quoted capitals Process Explorer writes'; Form = 'Quoted'; Kind = 'String' }
        @{ Name = 'another program in the folder'; Form = 'Sibling'; Kind = 'String' }
        @{ Name = 'an environment variable path'; Form = 'Expand'; Kind = 'ExpandString' }
    ) {
        param($Form, $Kind)
        $env:SYNERGY_TEST_PROCEXP_ROOT = $Layout.PackagePath
        try {
            $value = switch ($Form) {
                'Bare' { $Layout.BinaryPath }
                'Quoted' { '"' + $Layout.BinaryPath.ToUpperInvariant() + '"' }
                'Sibling' { '"' + (Join-Path $Layout.PackagePath 'procexp64.exe') + '" /e' }
                'Expand' { '"%SYNERGY_TEST_PROCEXP_ROOT%\procexp.exe"' }
            }
            $debugger = [pscustomobject]@{ Exists = $true; Value = $value; Kind = $Kind }

            Test-SynergyProcessExplorerDebuggerValue -State $debugger -ExpectedPath $Layout.BinaryPath |
                Should -BeTrue
        }
        finally {
            Remove-Item Env:SYNERGY_TEST_PROCEXP_ROOT -ErrorAction SilentlyContinue
        }
    }

    It 'leaves <Name> to its owner' -TestCases @(
        @{ Name = 'another program'; Value = 'C:\Other\task-manager.exe'; Kind = 'String' }
        @{ Name = 'a Process Explorer elsewhere'; Value = '"C:\Tools\PROCEXP.EXE"'; Kind = 'String' }
        @{ Name = 'a folder that only starts the same'; Value = 'Sibling'; Kind = 'String' }
        @{ Name = 'a relative path'; Value = 'procexp.exe'; Kind = 'String' }
        @{ Name = 'an unclosed quote'; Value = '"C:\Windows'; Kind = 'String' }
        @{ Name = 'an unreadable kind'; Value = 'Bare'; Kind = 'DWord' }
    ) {
        param($Value, $Kind)
        $resolved = switch ($Value) {
            'Sibling' { Join-Path ($Layout.PackagePath + 'Old') 'procexp.exe' }
            'Bare' { $Layout.BinaryPath }
            default { $Value }
        }
        $debugger = [pscustomobject]@{ Exists = $true; Value = $resolved; Kind = $Kind }

        Test-SynergyProcessExplorerDebuggerValue -State $debugger -ExpectedPath $Layout.BinaryPath |
            Should -BeFalse
    }

    It 'removes the Debugger Process Explorer itself wrote, so an update can replace the folder' {
        Mock Get-SynergyProcessExplorerDebugger {
            [pscustomobject]@{
                Exists = $true
                Value = '"' + $script:Layout.BinaryPath.ToUpperInvariant() + '"'
                Kind = 'String'
            }
        }
        Mock Write-SynergyProcessExplorerDebugger {}
        Mock Get-SynergyProcessExplorerShortcutTarget { $null }

        Restore-SynergyProcessExplorerIntegration -Layout $Layout -State $null

        Should -Invoke Write-SynergyProcessExplorerDebugger -Times 1 -Exactly `
            -ParameterFilter { -not $State.Exists }
    }

    It 'leaves newer foreign integration values untouched' {
        [IO.File]::WriteAllText($Layout.ShortcutPath, 'custom-link')
        $state = [pscustomobject]@{ PcwChanged = $true; PcwPriorStart = 2 }
        Mock Get-SynergyProcessExplorerDebugger {
            [pscustomobject]@{ Exists = $true; Value = 'C:\Other\tool.exe'; Kind = 'String' }
        }
        Mock Write-SynergyProcessExplorerDebugger {}
        Mock Get-SynergyProcessExplorerShortcutTarget { 'C:\Other\tool.exe' }
        Mock Get-SynergyProcessExplorerPcwStart { 3 }
        Mock Invoke-SynergyProcessExplorerPcwStartUpdate {}

        Restore-SynergyProcessExplorerIntegration -Layout $Layout -State $state

        [IO.File]::Exists($Layout.ShortcutPath) | Should -BeTrue
        Should -Invoke Write-SynergyProcessExplorerDebugger -Times 0 -Exactly
        Should -Invoke Invoke-SynergyProcessExplorerPcwStartUpdate -Times 0 -Exactly
    }

    It 'retains the package when dependent restoration fails' {
        [void](New-Item $Layout.PackagePath -ItemType Directory -Force)
        [IO.File]::WriteAllText($Layout.BinaryPath, 'working-package')
        $hash = Get-SynergyProcessExplorerFileSha256 -Path $Layout.BinaryPath
        $state = ConvertTo-SynergyProcessExplorerState -Architecture X64 `
            -PackageVersion '17.21' -InstalledBinarySha256 $hash -PcwStart 3 `
            -DisablePcw $false -ExistingState $null
        Write-SynergyProcessExplorerState -StatePath $Layout.StatePath -State $state
        Mock Get-SynergyProcessExplorerLayout { $script:Layout }
        Mock Restore-SynergyProcessExplorerIntegration { throw 'restore failed' }

        { Uninstall-SynergyProcessExplorerPackageCore } | Should -Throw '*restore failed*'
        [IO.File]::Exists($Layout.BinaryPath) | Should -BeTrue
        [IO.File]::Exists($Layout.StatePath) | Should -BeTrue
    }
}

Describe 'Process Explorer toggle caller' {
    BeforeAll {
        $modulesRoot = Join-Path $script:RepoRoot 'package\Executables\SynergyModules\Scripts\Modules'
        Import-Module (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
        Import-Module (Join-Path $modulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
        $script:Definition = Get-SynergyToggleDefinition -Name ProcessExplorer `
            -TogglesRoot (Join-Path $script:RepoRoot 'package\Executables\SynergyModules\Toggles')

        # The companion dot-sources ProcessExplorer-Package.ps1 from $Toggle.OperationsPath;
        # the fake records which package operation ran beside itself.
        $script:OperationsPath = Join-Path $TestDrive 'ToggleOperations'
        [void](New-Item $script:OperationsPath -ItemType Directory -Force)
        $script:CallRecord = Join-Path $script:OperationsPath 'call.txt'
        Set-Content -LiteralPath (Join-Path $script:OperationsPath 'ProcessExplorer-Package.ps1') `
            -Encoding Ascii -Value @'
function Install-SynergyProcessExplorerPackage {
    param([switch]$DisablePcw)
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'call.txt'), "Install:$([bool]$DisablePcw)")
}
function Get-SynergyProcessExplorerLayout {
    [pscustomobject]@{ PcwPath = 'TestRegistry:\pcw' }
}
function Get-SynergyProcessExplorerPcwStart { 0 }
function Uninstall-SynergyProcessExplorerPackage {
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'call.txt'), 'Uninstall')
}
function Write-SynergyProcessExplorerUserPreference {
    [IO.File]::WriteAllText((Join-Path $PSScriptRoot 'call.txt'), 'UserPreference')
}
'@
        $script:ToggleContext = [pscustomobject]@{
            Name              = 'ProcessExplorer'
            State             = 'Enable'
            StateValue        = 1
            Silent            = $true
            JustContext       = $false
            NoExplorerRestart = $false
            ResetServices     = $false
            StateRoot         = 'HKCU:\Software\SynergyRewriteTest\Services'
            LauncherPath      = $null
            WinDir            = $env:SystemRoot
            SynergyModulesPath  = $TestDrive
            ScriptsPath       = (Join-Path $TestDrive 'Scripts')
            ModulesPath       = (Join-Path $TestDrive 'Scripts\Modules')
            OperationsPath    = $script:OperationsPath
            WindowsBuild      = 26100
        }

        function Invoke-ProcessExplorerFunction {
            param([Parameter(Mandatory = $true)][string]$FunctionName)

            InModuleScope Synergy.Toggles {
                Invoke-SynergyToggleFunction -Definition $d -FunctionName $f -Toggle $t -Label 'test'
            } -Parameters @{ d = $script:Definition; f = $FunctionName; t = $script:ToggleContext }
        }
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Remove-Item -LiteralPath $script:CallRecord -Force -ErrorAction SilentlyContinue
    }

    It 'records Enable as state 1' {
        $script:Definition.States['Enable']['StateValue'] | Should -Be 1 `
            -Because 'Stop-ProcessExplorerUpgrade.ps1 preserves and rewrites state 1'
    }

    It 'does not invent consent to disable pcw during silent replay' {
        Invoke-ProcessExplorerFunction -FunctionName $script:Definition.States['Enable']['MachineAction']
        Get-Content -LiteralPath $script:CallRecord | Should -Be 'Install:False'
    }

    It 'runs the <Action> of <State> through its package operation' -TestCases @(
        @{ State = 'Enable'; Action = 'UserAction'; Operation = 'UserPreference' }
        @{ State = 'Disable'; Action = 'MachineAction'; Operation = 'Uninstall' }
    ) {
        Invoke-ProcessExplorerFunction -FunctionName $script:Definition.States[$State][$Action]
        Get-Content -LiteralPath $script:CallRecord | Should -Be $Operation
    }

    It 'installs interactively without offering to disable a boot driver' {
        Mock Read-SynergyYesNo -ModuleName Synergy.Toggles { throw 'No driver prompt expected.' }
        $script:ToggleContext.Silent = $false
        try {
            Invoke-ProcessExplorerFunction -FunctionName $script:Definition.States['Enable']['MachineAction']
            Get-Content -LiteralPath $script:CallRecord | Should -Be 'Install:False'
            Should -Invoke Read-SynergyYesNo -ModuleName Synergy.Toggles -Times 0 -Exactly
        }
        finally { $script:ToggleContext.Silent = $true }
    }
}

Describe 'Process Explorer update replay' {
    BeforeAll {
        $modulesRoot = Join-Path $script:RepoRoot 'package\Executables\SynergyModules\Scripts\Modules'
        Import-Module (Join-Path $modulesRoot 'Synergy.Core\Synergy.Core.psd1') -Force
        Import-Module (Join-Path $modulesRoot 'Synergy.Toggles\Synergy.Toggles.psd1') -Force
        $script:ReplayDefinition = Get-SynergyToggleDefinition -Name ProcessExplorer `
            -TogglesRoot (Join-Path $script:RepoRoot 'package\Executables\SynergyModules\Toggles')

        # The companion dot-sources the package helper beside it. This one keeps the real
        # Debugger read and ownership check, with Task Manager's IFEO key in Pester's
        # isolated registry.
        $tokens = $null
        $errors = $null
        $helperAst = [Management.Automation.Language.Parser]::ParseFile(
            $script:PackageHelperPath, [ref]$tokens, [ref]$errors)
        $realFunctions = foreach ($name in @('Get-SynergyProcessExplorerDebugger', 'Test-SynergyProcessExplorerDebuggerValue')) {
            $helperAst.Find({
                    param($node)
                    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name
                }, $true).Extent.Text
        }
        $script:ReplayBinaryPath = 'C:\Windows\SynergyModules\Apps\ProcessExplorer\procexp.exe'
        $script:ReplayIfeoPath = 'TestRegistry:\taskmgr.exe'
        $operationsPath = Join-Path $TestDrive 'ReplayOperations'
        [void](New-Item $operationsPath -ItemType Directory -Force)
        Set-Content -LiteralPath (Join-Path $operationsPath 'ProcessExplorer-Package.ps1') -Encoding Ascii -Value (@(
                'function Get-SynergyProcessExplorerLayout {'
                "    [pscustomobject]@{ IfeoPath = '$script:ReplayIfeoPath'; BinaryPath = '$script:ReplayBinaryPath' }"
                '}'
            ) + $realFunctions)
        $script:ReplayContext = [pscustomobject]@{
            Name              = 'ProcessExplorer'
            State             = 'Enable'
            StateValue        = 1
            Silent            = $true
            JustContext       = $false
            NoExplorerRestart = $true
            ResetServices     = $false
            StateRoot         = 'HKCU:\Software\SynergyRewriteTest\Services'
            LauncherPath      = $null
            WinDir            = $env:SystemRoot
            SynergyModulesPath  = $TestDrive
            ScriptsPath       = (Join-Path $TestDrive 'Scripts')
            ModulesPath       = (Join-Path $TestDrive 'Scripts\Modules')
            OperationsPath    = $operationsPath
            WindowsBuild      = 26100
        }

        function Test-ProcessExplorerReplay {
            InModuleScope Synergy.Toggles {
                Invoke-SynergyToggleFunction -Definition $d -FunctionName $f -Toggle $t -Label 'replay applicability check'
            } -Parameters @{
                d = $script:ReplayDefinition
                f = [string]$script:ReplayDefinition.States['Enable']['ReplayApplicable']
                t = $script:ReplayContext
            }
        }

        function Set-TestTaskManagerDebugger {
            param([Parameter(Mandatory = $true)][string]$Value)
            [void](New-Item -Path $script:ReplayIfeoPath -Force)
            [void](New-ItemProperty -LiteralPath $script:ReplayIfeoPath -Name 'Debugger' -Value $Value `
                    -PropertyType String -Force)
        }
    }

    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Toggles
        Remove-Item -LiteralPath $script:ReplayIfeoPath -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'checks applicability for Enable only' {
        $script:ReplayDefinition.States['Enable']['ReplayApplicable'] |
            Should -BeExactly 'Test-SynergyProcessExplorerReplayApplicable'
        $script:ReplayDefinition.States['Disable'].Contains('ReplayApplicable') | Should -BeFalse
    }

    It 'replays Enable when Task Manager has no Debugger' {
        Test-ProcessExplorerReplay | Should -BeTrue
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 0
    }

    It 'replays Enable when the Debugger is Synergy''s Process Explorer' {
        Set-TestTaskManagerDebugger -Value $script:ReplayBinaryPath

        Test-ProcessExplorerReplay | Should -BeTrue
    }

    It 'retires Enable and leaves another program''s Task Manager Debugger alone' {
        $launcher = '"C:\Program Files\Example\Task Manager Launcher.exe"'
        Set-TestTaskManagerDebugger -Value $launcher

        Test-ProcessExplorerReplay | Should -BeFalse

        (Get-ItemProperty -LiteralPath $script:ReplayIfeoPath -Name 'Debugger').Debugger | Should -BeExactly $launcher
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Toggles -Times 1 -Exactly -ParameterFilter {
            $Message -like "Task Manager opens '`"C:\Program Files\Example\Task Manager Launcher.exe`"' instead of Synergy's Process Explorer*"
        }
    }
}

Describe 'Process Explorer upgrade teardown' {
    BeforeEach {
        # The script dot-sources the Synergy bootstrap, which replaces PSModulePath for the
        # whole process.
        $script:SavedModulePath = $env:PSModulePath
        $script:UpgradeStateValue = 1
        $script:UpgradeStatePath = 'HKLM:\SOFTWARE\SynergyOS\Services\ProcessExplorer'
        $script:UpgradeUninstallPath = Join-Path `
            ([Environment]::GetFolderPath('Windows')) `
            'SynergyDesktop\6. Advanced Configuration\Process Explorer\Uninstall Process Explorer.cmd'
        $script:FakeUpgradeProcess = [pscustomobject]@{ ExitCode = 0 }
        $script:FakeUpgradeProcess | Add-Member -MemberType ScriptMethod `
            -Name WaitForExit -Value { return $true }

        Mock Test-Path {
            return $LiteralPath -in @($script:UpgradeStatePath, $script:UpgradeUninstallPath)
        }
        Mock Get-Item {
            $key = [pscustomobject]@{ StateValue = $script:UpgradeStateValue }
            $key | Add-Member -MemberType ScriptMethod -Name GetValueNames `
                -Value { return @('state') }
            $key | Add-Member -MemberType ScriptMethod -Name GetValueKind `
                -Value { return [Microsoft.Win32.RegistryValueKind]::DWord }
            $key | Add-Member -MemberType ScriptMethod -Name GetValue `
                -Value { return $this.StateValue }
            return $key
        } -ParameterFilter { $LiteralPath -eq $script:UpgradeStatePath }
        Mock Start-Process { return $script:FakeUpgradeProcess }
        Mock Get-Process { return @() }
        Mock Get-ItemProperty { return $null }
        Mock New-ItemProperty {}
        Mock New-Item {}
    }

    AfterEach {
        $env:PSModulePath = $script:SavedModulePath
    }

    It 'uses the fixed staged cleanup helper instead of the installed desktop launcher and keeps the enabled choice' {
        . $script:UpgradeStopPath
        Should -Invoke Start-Process -Times 1 -Exactly -ParameterFilter {
            $FilePath -like '*WindowsPowerShell*v1.0*powershell.exe' -and
            ($ArgumentList -join ' ') -like '*Invoke-SynergyProcessExplorerCleanup.ps1*' -and
            $ArgumentList -contains '-NonInteractive'
        }
        Should -Invoke Start-Process -Times 0 -Exactly -ParameterFilter { $FilePath -like '*.cmd' }
        Should -Invoke New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $LiteralPath -eq $script:UpgradeStatePath -and
            $Name -eq 'state' -and $PropertyType -eq 'DWord' -and $Value -eq 1
        }
    }

    It 'blocks file removal after cleanup failure and retains the enabled choice' {
        $script:FakeUpgradeProcess.ExitCode = 7
        { . $script:UpgradeStopPath } | Should -Throw '*cleanup failed with exit code 7*'
        Should -Invoke New-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'state' -and $Value -eq 1 }
        Should -Invoke Get-Process -Times 0 -Exactly -ParameterFilter { $Name -contains 'taskmgr' }
    }

    Context 'with Task Manager open' {
        BeforeEach {
            $script:TaskManager = [pscustomobject]@{ Id = 4242; Killed = 0; Exits = $true; KillError = $null }
            $script:TaskManager | Add-Member -MemberType ScriptMethod -Name Kill -Value {
                $this.Killed++
                if ($null -ne $this.KillError) { throw $this.KillError }
            }
            $script:TaskManager | Add-Member -MemberType ScriptMethod -Name WaitForExit -Value { $this.Exits }
            # Open for the first query only: the check after ending it finds none.
            $script:TaskManagerQueries = 0
            Mock Get-Process -ParameterFilter { $Name -contains 'taskmgr' } -MockWith {
                $script:TaskManagerQueries++
                if ($script:TaskManagerQueries -eq 1) { $script:TaskManager }
            }
        }

        It 'ends a running Task Manager and waits for it to exit' {
            . $script:UpgradeStopPath
            $script:TaskManager.Killed | Should -Be 1
        }

        It 'tells the user to close Task Manager when it does not stop' {
            $script:TaskManager.Exits = $false
            $script:TaskManager.KillError = [ComponentModel.Win32Exception]::new(5, 'Access is denied.')
            { . $script:UpgradeStopPath } |
                Should -Throw "*process 4242*didn't stop within ten seconds: Access is denied. Close Task Manager, then try again.*"
        }

        It 'accepts a Task Manager that exits before it is ended' {
            $script:TaskManager.KillError = [InvalidOperationException]::new('exited')
            { . $script:UpgradeStopPath } | Should -Not -Throw
        }
    }
}
