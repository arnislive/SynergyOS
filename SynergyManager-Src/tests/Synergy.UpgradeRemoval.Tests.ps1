BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    $script:RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
    $script:ScriptsRoot = Join-Path $script:RepoRoot `
        'package\Executables\SynergyModules\Scripts'
    $script:PreviousInstallScript = Join-Path $script:ScriptsRoot `
        'Install\Tasks\Remove-PreviousSynergyInstall.ps1'
    $script:VersionSpecificScript = Join-Path $script:ScriptsRoot `
        'Tweaks\misc\delete-windows-specific-files.ps1'
    $script:TrustBootstrap = Join-Path $script:ScriptsRoot `
        'Initialize-SynergyPowerShell.ps1'
    $script:PowerShell51 = [IO.Path]::Combine(
        [Environment]::SystemDirectory,
        'WindowsPowerShell',
        'v1.0',
        'powershell.exe'
    )

    # Both executors hard-code the live Windows directory. Rehost them against a
    # TestDrive root through an environment hook, and fail if that anchor drifts.
    $script:WindowsPathExpression = "[Environment]::GetFolderPath('Windows')"
    function ConvertTo-RehostedRemovalScript {
        param([Parameter(Mandatory = $true)][string]$Path)

        $source = [IO.File]::ReadAllText($Path)
        if (-not $source.Contains($script:WindowsPathExpression)) {
            throw "The removal script '$Path' no longer anchors on the Windows directory expression this harness rewrites."
        }
        return $source.Replace($script:WindowsPathExpression, '$env:SYNERGY_TEST_WINDIR')
    }

    $harnessRoot = Join-Path $TestDrive 'Harness'
    # Remove-PreviousSynergyInstall.ps1 resolves the trust bootstrap two levels above
    # itself, so the harness mirrors the installed Install\Tasks layout.
    $null = New-Item -Path (Join-Path $harnessRoot 'Install\Tasks') -ItemType Directory -Force
    $script:RehostedPreviousInstall = Join-Path $harnessRoot `
        'Install\Tasks\Remove-PreviousSynergyInstall.ps1'
    [IO.File]::WriteAllText(
        $script:RehostedPreviousInstall,
        (ConvertTo-RehostedRemovalScript -Path $script:PreviousInstallScript)
    )
    Copy-Item -LiteralPath $script:TrustBootstrap `
        -Destination (Join-Path $harnessRoot 'Initialize-SynergyPowerShell.ps1')

    $script:VersionSpecificBlock = [scriptblock]::Create(
        (ConvertTo-RehostedRemovalScript -Path $script:VersionSpecificScript)
    )

    function Invoke-PreviousInstallRemoval {
        param([Parameter(Mandatory = $true)][string]$WindowsRoot)

        $env:SYNERGY_TEST_WINDIR = $WindowsRoot
        $savedPreference = $ErrorActionPreference
        try {
            # Capture expected native failures under CI's Stop preference.
            $ErrorActionPreference = 'Continue'
            $output = & $script:PowerShell51 -NoProfile -NoLogo -NonInteractive `
                -ExecutionPolicy Bypass -File $script:RehostedPreviousInstall 2>&1
            return [pscustomobject]@{
                ExitCode = $LASTEXITCODE
                Output   = ($output | Out-String)
            }
        }
        finally {
            $ErrorActionPreference = $savedPreference
            Remove-Item Env:\SYNERGY_TEST_WINDIR -ErrorAction SilentlyContinue
        }
    }

    function New-UpgradeWindowsFixture {
        param([Parameter(Mandatory = $true)][string]$Name)

        $windowsRoot = Join-Path $TestDrive $Name
        foreach ($child in @(
                'SynergyDesktop\1. Software'
                'SynergyModules\Scripts'
                'UnrelatedComponent'
            )) {
            $null = New-Item -Path (Join-Path $windowsRoot $child) -ItemType Directory -Force
        }
        [IO.File]::WriteAllText((Join-Path $windowsRoot 'SynergyDesktop\1. Software\launcher.cmd'), 'x')
        [IO.File]::WriteAllText((Join-Path $windowsRoot 'SynergyModules\Scripts\helper.ps1'), 'x')
        [IO.File]::WriteAllText((Join-Path $windowsRoot 'UnrelatedComponent\keep.dat'), 'x')
        [IO.File]::WriteAllText((Join-Path $windowsRoot 'notepad.exe.txt'), 'x')
        return $windowsRoot
    }
}

Describe 'Previous-install file removal' {
    It 'preserves device service backups byte for byte while removing old code' {
        $windowsRoot = New-UpgradeWindowsFixture -Name 'WinDirBackups'
        $other = Join-Path $windowsRoot 'SynergyModules\Other'
        $null = New-Item -Path $other -ItemType Directory
        foreach ($name in @('winServices.reg', 'synergyServices.reg')) {
            [IO.File]::WriteAllText((Join-Path $other $name), "original $name")
        }
        [IO.File]::WriteAllText((Join-Path $other 'old-helper.cmd'), 'old code')

        $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot

        $result.ExitCode | Should -Be 0 -Because $result.Output
        foreach ($name in @('winServices.reg', 'synergyServices.reg')) {
            [IO.File]::ReadAllText((Join-Path $other $name)) | Should -BeExactly "original $name"
        }
        Test-Path (Join-Path $other 'old-helper.cmd') | Should -BeFalse
        Test-Path (Join-Path $windowsRoot 'SynergyModules\Scripts') | Should -BeFalse
        Test-Path (Join-Path $windowsRoot 'SynergyDesktop') | Should -BeFalse
        Test-Path (Join-Path $windowsRoot 'UnrelatedComponent\keep.dat') | Should -BeTrue
    }

    It 'keeps the logs byte for byte on every update, with or without service backups: backups <Backups>' -TestCases @(
        @{ Backups = $false }, @{ Backups = $true }
    ) {
        param($Backups)
        $windowsRoot = New-UpgradeWindowsFixture -Name "WinDirLogs$Backups"
        $logs = Join-Path $windowsRoot 'SynergyModules\Logs'
        $null = New-Item -Path (Join-Path $logs 'install') -ItemType Directory -Force
        $bytes = [byte[]](0xEF, 0xBB, 0xBF, 0x5B, 0x30, 0x5D, 0x0D, 0x0A, 0x00, 0xFF)
        [IO.File]::WriteAllBytes((Join-Path $logs 'install\synergy-install.log'), $bytes)
        [IO.File]::WriteAllText((Join-Path $logs 'install\20261001-101500-Tweaks-qol-Admin.log'), 'an earlier install')
        if ($Backups) {
            $null = New-Item -Path (Join-Path $windowsRoot 'SynergyModules\Other') -ItemType Directory
            [IO.File]::WriteAllText((Join-Path $windowsRoot 'SynergyModules\Other\winServices.reg'), 'original')
            [IO.File]::WriteAllText((Join-Path $windowsRoot 'SynergyModules\Other\old-helper.cmd'), 'old code')
        }

        $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot

        $result.ExitCode | Should -Be 0 -Because $result.Output
        [IO.File]::ReadAllBytes((Join-Path $logs 'install\synergy-install.log')) | Should -Be $bytes
        [IO.File]::ReadAllText((Join-Path $logs 'install\20261001-101500-Tweaks-qol-Admin.log')) | Should -BeExactly 'an earlier install'
        $expected = if ($Backups) { @('Logs', 'Other') } else { @('Logs') }
        @(Get-ChildItem -LiteralPath (Join-Path $windowsRoot 'SynergyModules') -Force | ForEach-Object Name | Sort-Object) |
            Should -Be $expected -Because 'old code still goes'
        if ($Backups) {
            Test-Path (Join-Path $windowsRoot 'SynergyModules\Other\winServices.reg') | Should -BeTrue
            Test-Path (Join-Path $windowsRoot 'SynergyModules\Other\old-helper.cmd') | Should -BeFalse
        }
        Test-Path -LiteralPath (Join-Path $windowsRoot 'SynergyDesktop') | Should -BeFalse
    }

    It 'refuses to keep the logs through a reparse point' {
        $windowsRoot = New-UpgradeWindowsFixture -Name 'WinDirLogsJunction'
        $elsewhere = Join-Path $TestDrive 'LogsElsewhere'
        $null = New-Item -Path $elsewhere -ItemType Directory -Force
        [IO.File]::WriteAllText((Join-Path $elsewhere 'keep.txt'), 'not Synergy''s')
        try {
            New-Item -Path (Join-Path $windowsRoot 'SynergyModules\Logs') -ItemType Junction -Value $elsewhere -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this host cannot create junctions'
            return
        }

        $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'reparse point'
        Test-Path -LiteralPath (Join-Path $elsewhere 'keep.txt') | Should -BeTrue
    }

    It 'removes both Synergy folders and leaves every sibling intact' {
        $windowsRoot = New-UpgradeWindowsFixture -Name 'WinDirFull'

        $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot

        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $windowsRoot 'SynergyDesktop') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $windowsRoot 'SynergyModules') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $windowsRoot 'UnrelatedComponent\keep.dat') |
            Should -BeTrue
        Test-Path -LiteralPath (Join-Path $windowsRoot 'notepad.exe.txt') | Should -BeTrue
    }

    It 'succeeds when no previous Synergy files exist' {
        $windowsRoot = Join-Path $TestDrive 'WinDirClean'
        $null = New-Item -Path (Join-Path $windowsRoot 'UnrelatedComponent') `
            -ItemType Directory -Force

        $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot

        $result.ExitCode | Should -Be 0 -Because $result.Output
        Test-Path -LiteralPath (Join-Path $windowsRoot 'UnrelatedComponent') | Should -BeTrue
    }

    It 'fails explicitly when a Synergy file cannot be deleted' {
        $windowsRoot = New-UpgradeWindowsFixture -Name 'WinDirLocked'
        $lockedPath = Join-Path $windowsRoot 'SynergyModules\Scripts\locked.dat'
        [IO.File]::WriteAllText($lockedPath, 'locked')
        $lock = [IO.File]::Open(
            $lockedPath,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            [IO.FileShare]::Read
        )
        try {
            $result = Invoke-PreviousInstallRemoval -WindowsRoot $windowsRoot
        }
        finally {
            $lock.Dispose()
        }

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'locked\.dat'
        Test-Path -LiteralPath $lockedPath | Should -BeTrue
    }

    It 'fails explicitly when the Windows directory is unavailable' {
        $result = Invoke-PreviousInstallRemoval `
            -WindowsRoot (Join-Path $TestDrive 'DoesNotExist')

        $result.ExitCode | Should -Not -Be 0
        $result.Output | Should -Match 'is not available'
    }
}

Describe 'Previous-install items whose permissions refuse removal' {
    BeforeAll {
        Import-Module -Name (Join-Path $script:ScriptsRoot 'Modules\Synergy.Core\Synergy.Core.psd1') -Force
        Initialize-SynergyNativeType
        . $script:PreviousInstallScript -LibraryOnly

        $script:Self = [Security.Principal.WindowsIdentity]::GetCurrent().User

        # Gives only the current account the rights listed, on this item alone: a folder's
        # DACL isn't propagated, so a hard link under it keeps its own. Taking ownership
        # stands in for the privilege TrustedInstaller enables.
        function Set-TestOnlyAccess {
            param([string]$Path, [Security.AccessControl.FileSystemRights]$Rights)
            $isDirectory = Test-Path -LiteralPath $Path -PathType Container
            $security = if ($isDirectory) { New-Object Security.AccessControl.DirectorySecurity } else { New-Object Security.AccessControl.FileSecurity }
            $security.SetAccessRuleProtection($true, $false)
            $inherit = if ($isDirectory) { [Security.AccessControl.InheritanceFlags]'ContainerInherit, ObjectInherit' } else { [Security.AccessControl.InheritanceFlags]::None }
            $security.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule(
                        $script:Self, $Rights, $inherit, [Security.AccessControl.PropagationFlags]::None,
                        [Security.AccessControl.AccessControlType]::Allow)))
            if ($isDirectory) { [Synergy.Native.DirectoryDacl]::SetProtected($Path, $security) } else { [IO.File]::SetAccessControl($Path, $security) }
        }

        function New-RefusedFixture {
            param([string]$Name)
            $root = Join-Path $TestDrive $Name
            $refused = New-Item -ItemType Directory -Path (Join-Path $root 'SynergyModules\Scripts\Refused') -Force
            [IO.File]::WriteAllText((Join-Path $refused.FullName 'helper.ps1'), 'old code')
            $refusing = [Security.AccessControl.FileSystemRights]'ReadAndExecute, TakeOwnership'
            Set-TestOnlyAccess -Path (Join-Path $refused.FullName 'helper.ps1') -Rights $refusing
            Set-TestOnlyAccess -Path $refused.FullName -Rights $refusing
            return $refused.FullName
        }
    }

    AfterEach {
        # Lets TestDrive clean up whatever a test left refused.
        Get-ChildItem -LiteralPath $TestDrive -Recurse -Force -ErrorAction SilentlyContinue |
            Sort-Object -Property FullName -Descending |
            ForEach-Object { try { Set-TestOnlyAccess -Path $_.FullName -Rights FullControl } catch { $null = $_ } }
    }

    It 'tells a refusal for its permissions from a file in use' {
        $denied = try { throw [UnauthorizedAccessException]::new('Access to the path is denied.') } catch { $_ }
        # How Windows PowerShell's Remove-Item -Force reports a refused delete.
        $forced = New-Object Management.Automation.ErrorRecord(
            [ArgumentException]::new('Zugriff verweigert'),
            'RemoveFileSystemItemArgumentError,Microsoft.PowerShell.Commands.RemoveItemCommand',
            [Management.Automation.ErrorCategory]::InvalidArgument, $null)
        $inUse = New-Object Management.Automation.ErrorRecord(
            [IO.IOException]::new('The process cannot access the file because it is being used by another process.', -2147024864),
            'RemoveFileSystemItemIOError,Microsoft.PowerShell.Commands.RemoveItemCommand',
            [Management.Automation.ErrorCategory]::WriteError, $null)

        Test-SynergyRemovalAccessDenied -ErrorRecord $denied | Should -BeTrue
        Test-SynergyRemovalAccessDenied -ErrorRecord $forced | Should -BeTrue
        Test-SynergyRemovalAccessDenied -ErrorRecord $inUse | Should -BeFalse
    }

    It 'takes back an item whose permissions refuse its removal, then removes it' {
        Mock Enable-SynergyOwnershipPrivilege {}
        $refused = New-RefusedFixture -Name 'Refused'
        { Remove-Item -LiteralPath $refused -Recurse -Force -ErrorAction Stop } | Should -Throw

        $output = @(Remove-SynergyPreviousInstallItem -Path $refused)

        Test-Path -LiteralPath $refused | Should -BeFalse
        ($output -join ' ') | Should -BeLike "Windows refused access to '*', so Synergy takes ownership of '$refused'*"
        Should -Invoke Enable-SynergyOwnershipPrivilege -Times 1 -Exactly
    }

    It 'leaves the security of a hard-linked file alone and still removes the link' {
        Mock Enable-SynergyOwnershipPrivilege {}
        $refused = New-RefusedFixture -Name 'RefusedLink'
        $windowsFile = Join-Path $TestDrive 'WinSxS-manifest.txt'
        [IO.File]::WriteAllText($windowsFile, 'a Windows manifest')
        Set-TestOnlyAccess -Path $refused -Rights FullControl
        try {
            New-Item -ItemType HardLink -Path (Join-Path $refused 'manifest.txt') -Value $windowsFile -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this host cannot create hard links'
            return
        }
        # As a WinSxS manifest, the linked file lets this account only read it.
        Set-TestOnlyAccess -Path $windowsFile -Rights ReadAndExecute
        Set-TestOnlyAccess -Path $refused -Rights 'ReadAndExecute, TakeOwnership'
        $before = (Get-Acl -LiteralPath $windowsFile).Sddl

        $null = Remove-SynergyPreviousInstallItem -Path $refused

        Test-Path -LiteralPath $refused | Should -BeFalse
        (Get-Acl -LiteralPath $windowsFile).Sddl | Should -BeExactly $before
        [IO.File]::ReadAllText($windowsFile) | Should -BeExactly 'a Windows manifest'
    }

    It 'refuses to take ownership through a reparse point' {
        Mock Enable-SynergyOwnershipPrivilege {}
        $refused = New-RefusedFixture -Name 'RefusedJunction'
        $elsewhere = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'NotSynergy') -Force
        [IO.File]::WriteAllText((Join-Path $elsewhere.FullName 'keep.txt'), 'not Synergy''s')
        Set-TestOnlyAccess -Path $refused -Rights FullControl
        try {
            New-Item -ItemType Junction -Path (Join-Path $refused 'link') -Value $elsewhere.FullName -ErrorAction Stop | Out-Null
        }
        catch {
            Set-ItResult -Skipped -Because 'this host cannot create junctions'
            return
        }
        Set-TestOnlyAccess -Path $refused -Rights 'ReadAndExecute, TakeOwnership'
        $before = (Get-Acl -LiteralPath $elsewhere.FullName).Sddl

        { Grant-SynergyPreviousInstallAccess -Path $refused } |
            Should -Throw -ExpectedMessage "Refusing to take ownership through a reparse point at '$refused\link'."
        (Get-Acl -LiteralPath $elsewhere.FullName).Sddl | Should -BeExactly $before
        Test-Path -LiteralPath (Join-Path $elsewhere.FullName 'keep.txt') | Should -BeTrue
    }

    It 'stops, naming the item, when the removal is still refused' {
        Mock Enable-SynergyOwnershipPrivilege {}
        Mock Grant-SynergyPreviousInstallAccess {}
        $refused = New-RefusedFixture -Name 'StillRefused'

        { Remove-SynergyPreviousInstallItem -Path $refused } |
            Should -Throw -ExpectedMessage "Synergy couldn't remove '*' from the previous Synergy install, even after taking ownership of '$refused'*Delete it yourself*"
        Test-Path -LiteralPath $refused | Should -BeTrue
    }
}

Describe 'Synergy file copy' {
    BeforeAll {
        # Copy-SynergyPackage.ps1 finds the staged files four levels above itself and
        # the trust bootstrap two levels above, so the harness mirrors that layout.
        $script:CopyScript = Join-Path $script:ScriptsRoot 'Install\Tasks\Copy-SynergyPackage.ps1'
        $script:Staged = Join-Path $TestDrive 'Staged\Executables'
        $tasks = Join-Path $script:Staged 'SynergyModules\Scripts\Install\Tasks'
        $null = New-Item -Path $tasks, (Join-Path $script:Staged 'SynergyDesktop\1. Software'), (Join-Path $script:Staged 'Themes'), (Join-Path $script:Staged 'SynergyModules\Logs'), (Join-Path $script:Staged 'SynergyModules\Wallpapers') -ItemType Directory -Force
        [IO.File]::WriteAllText((Join-Path $tasks 'Copy-SynergyPackage.ps1'), (ConvertTo-RehostedRemovalScript -Path $script:CopyScript))
        Copy-Item -LiteralPath $script:TrustBootstrap -Destination (Join-Path $script:Staged 'SynergyModules\Scripts\Initialize-SynergyPowerShell.ps1')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyModules\Logs\install-run.log'), 'the staged copy, still being written')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyModules\Scripts\new.ps1'), 'new code')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyDesktop\1. Software\launcher.cmd'), 'new launcher')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'Themes\synergy.theme'), 'theme')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyModules\Wallpapers\wallpaper.jpg'), 'default')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyModules\Wallpapers\dark.png'), 'dark')
        [IO.File]::WriteAllText((Join-Path $script:Staged 'SynergyModules\Wallpapers\light.png'), 'light')
    }

    It 'copies Synergy''s new files without copying the staged logs over the machine''s' {
        $windowsRoot = Join-Path $TestDrive 'CopyWindows'
        $null = New-Item -Path (Join-Path $windowsRoot 'SynergyModules\Logs') -ItemType Directory -Force
        [IO.File]::WriteAllText((Join-Path $windowsRoot 'SynergyModules\Logs\install-run.log'), 'the machine''s own')

        $env:SYNERGY_TEST_WINDIR = $windowsRoot
        $savedPreference = $ErrorActionPreference
        try {
            $ErrorActionPreference = 'Continue'
            $output = & $script:PowerShell51 -NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass `
                -File (Join-Path $script:Staged 'SynergyModules\Scripts\Install\Tasks\Copy-SynergyPackage.ps1') 2>&1
            $exitCode = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = $savedPreference
            Remove-Item Env:\SYNERGY_TEST_WINDIR -ErrorAction SilentlyContinue
        }

        $exitCode | Should -Be 0 -Because ($output | Out-String)
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'SynergyModules\Logs\install-run.log')) | Should -BeExactly 'the machine''s own'
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'SynergyModules\Scripts\new.ps1')) | Should -BeExactly 'new code'
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'SynergyDesktop\1. Software\launcher.cmd')) | Should -BeExactly 'new launcher'
        Test-Path -LiteralPath (Join-Path $windowsRoot 'Resources\Themes\synergy.theme') | Should -BeTrue
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'Web\Wallpaper\SynergyOS\wallpaper.jpg')) | Should -BeExactly 'default'
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'Web\Wallpaper\SynergyOS\dark.png')) | Should -BeExactly 'dark'
        [IO.File]::ReadAllText((Join-Path $windowsRoot 'Web\Wallpaper\SynergyOS\light.png')) | Should -BeExactly 'light'
    }

    It 'creates no Logs folder for a first installation' {
        $windowsRoot = Join-Path $TestDrive 'CopyFreshWindows'
        $null = New-Item -Path $windowsRoot -ItemType Directory -Force
        $env:SYNERGY_TEST_WINDIR = $windowsRoot
        try {
            & $script:PowerShell51 -NoProfile -NoLogo -NonInteractive -ExecutionPolicy Bypass `
                -File (Join-Path $script:Staged 'SynergyModules\Scripts\Install\Tasks\Copy-SynergyPackage.ps1') 2>&1 | Out-Null
            $LASTEXITCODE | Should -Be 0
        }
        finally { Remove-Item Env:\SYNERGY_TEST_WINDIR -ErrorAction SilentlyContinue }
        Test-Path -LiteralPath (Join-Path $windowsRoot 'SynergyModules\Scripts\new.ps1') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $windowsRoot 'SynergyModules\Logs') | Should -BeFalse
    }
}

Describe 'Version-specific file removal' {
    BeforeEach {
        $script:windowsRoot = Join-Path $TestDrive ('VsWinDir-' + [Guid]::NewGuid().ToString('N'))
        $script:startMenuRoot = Join-Path $script:windowsRoot `
            'SynergyDesktop\4. Interface Tweaks\Start Menu'
        $env:SYNERGY_TEST_WINDIR = $script:windowsRoot
    }

    AfterEach {
        Remove-Item Env:\SYNERGY_TEST_WINDIR -ErrorAction SilentlyContinue
    }

    It 'removes only Open-Shell entries from the Start Menu folder' {
        $null = New-Item -Path $script:startMenuRoot -ItemType Directory -Force
        $null = New-Item -Path (Join-Path $script:startMenuRoot 'Open-Shell Skins') `
            -ItemType Directory -Force
        [IO.File]::WriteAllText(
            (Join-Path $script:startMenuRoot 'Open-Shell Skins\skin.txt'), 'x')
        [IO.File]::WriteAllText(
            (Join-Path $script:startMenuRoot 'Enable Open-Shell.cmd'), 'x')
        [IO.File]::WriteAllText(
            (Join-Path $script:startMenuRoot 'Keep Start Tweak.cmd'), 'x')
        $sibling = Join-Path $script:windowsRoot `
            'SynergyDesktop\4. Interface Tweaks\Taskbar\Open-Shell lookalike.cmd'
        $null = New-Item -Path (Split-Path -Parent $sibling) -ItemType Directory -Force
        [IO.File]::WriteAllText($sibling, 'x')

        & $script:VersionSpecificBlock

        Test-Path -LiteralPath (Join-Path $script:startMenuRoot 'Open-Shell Skins') |
            Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:startMenuRoot 'Enable Open-Shell.cmd') |
            Should -BeFalse
        Test-Path -LiteralPath (Join-Path $script:startMenuRoot 'Keep Start Tweak.cmd') |
            Should -BeTrue
        Test-Path -LiteralPath $sibling | Should -BeTrue
    }

    It 'returns quietly when the Start Menu folder is absent' {
        $null = New-Item -Path (Join-Path $script:windowsRoot 'SynergyDesktop') `
            -ItemType Directory -Force

        { & $script:VersionSpecificBlock } | Should -Not -Throw
    }

    It 'reports an undeletable Open-Shell entry as a terminating error' {
        $null = New-Item -Path $script:startMenuRoot -ItemType Directory -Force
        $lockedPath = Join-Path $script:startMenuRoot 'Open-Shell locked.cmd'
        [IO.File]::WriteAllText($lockedPath, 'locked')
        $keeper = Join-Path $script:startMenuRoot 'Keep Start Tweak.cmd'
        [IO.File]::WriteAllText($keeper, 'x')
        $lock = [IO.File]::Open(
            $lockedPath,
            [IO.FileMode]::Open,
            [IO.FileAccess]::Read,
            [IO.FileShare]::Read
        )
        try {
            { & $script:VersionSpecificBlock } | Should -Throw
        }
        finally {
            $lock.Dispose()
        }

        Test-Path -LiteralPath $lockedPath | Should -BeTrue
        Test-Path -LiteralPath $keeper | Should -BeTrue
    }
}
