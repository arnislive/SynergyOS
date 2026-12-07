[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSAvoidGlobalVars',
    '',
    Justification = 'Shell.Application doubles are COM-shaped script methods that resolve their recording state through a global variable.'
)]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute(
    'PSReviewUnusedParameter',
    '',
    Justification = 'Mock doubles declare the parameters of the commands they shadow.'
)]
param()

BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    Import-Module -Name (Join-Path -Path $script:SynergyTestModulesRoot -ChildPath 'Synergy.Core\Synergy.Core.psd1') -Force
    Import-Module -Name (Join-Path -Path $script:SynergyTestModulesRoot -ChildPath 'Synergy.Shell\Synergy.Shell.psd1') -Force

    $script:testRoot = 'HKCU:\Software\SynergyRewriteTest'
    $script:settingsKey = "$script:testRoot\Explorer"
    $script:defaultUserKey = "$script:testRoot\DefaultUser"
    $script:taskbandKey = 'HKCU\Software\SynergyRewriteTest\Taskband'
    $script:tweaksRoot = Join-Path -Path $script:SynergyTestScriptsRoot -ChildPath 'Tweaks'

    function Get-TestRegistryValue {
        param(
            [Parameter(Mandatory = $true)][string]$Path,
            [Parameter(Mandatory = $true)][string]$Name
        )

        $item = Get-ItemProperty -LiteralPath $Path -Name $Name -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            return $null
        }
        return $item.$Name
    }

    function ConvertTo-TestHexString {
        param([Parameter(Mandatory = $true)][byte[]]$Bytes)

        return (($Bytes | ForEach-Object { $_.ToString('X2') }) -join '')
    }
}

AfterAll {
    Remove-Item -Path 'HKCU:\Software\SynergyRewriteTest' -Recurse -Force -ErrorAction SilentlyContinue
}

Describe 'Set-SynergySettingsPageVisibility' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
        Mock Test-SynergyAdmin -ModuleName Synergy.Shell { $true }
        Mock Get-SynergySettingsPageVisibilityKey -ModuleName Synergy.Shell { $script:settingsKey }
        Remove-Item -Path $script:settingsKey -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'preserves an allowlist when hiding and unhiding one page including an empty list' {
        New-Item -Path $script:settingsKey -Force | Out-Null
        Set-ItemProperty -LiteralPath $script:settingsKey -Name SettingsPageVisibility -Value 'showonly:printers;windowsupdate' -Type String
        Set-SynergySettingsPageVisibility -Operation hide -Page printers -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility | Should -Be 'showonly:windowsupdate'
        Set-SynergySettingsPageVisibility -Operation hide -Page windowsupdate -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility | Should -Be 'showonly:'
        Set-SynergySettingsPageVisibility -Operation unhide -Page printers -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility | Should -Be 'showonly:printers'
    }

    It 'requires an administrator token' {
        Mock Test-SynergyAdmin -ModuleName Synergy.Shell { $false }

        { Set-SynergySettingsPageVisibility -Operation hide -Page windowsupdate -NoProcessCleanup } |
            Should -Throw '*Administrator rights*'
        Test-Path -LiteralPath $script:settingsKey | Should -BeFalse
    }

    It 'rejects a page that is not a canonical identifier' {
        { Set-SynergySettingsPageVisibility -Operation hide -Page 'Windows Update' -NoProcessCleanup } |
            Should -Throw '*canonical page identifier*'
        { Set-SynergySettingsPageVisibility -Operation hide -Page ('a' * 257) -NoProcessCleanup } |
            Should -Throw '*canonical page identifier*'
    }

    It 'hides pages cumulatively under the hide: prefix without duplicates' {
        Set-SynergySettingsPageVisibility -Operation hide -Page windowsupdate -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility |
            Should -BeExactly 'hide:windowsupdate'

        Set-SynergySettingsPageVisibility -Operation hide -Page printers -NoProcessCleanup
        Set-SynergySettingsPageVisibility -Operation hide -Page windowsupdate -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility |
            Should -BeExactly 'hide:windowsupdate;printers'
    }

    It 'unhides one page and removes the value with the last page' {
        New-Item -Path $script:settingsKey -Force | Out-Null
        Set-ItemProperty -LiteralPath $script:settingsKey -Name SettingsPageVisibility `
            -Value 'hide:privacy-location;findmydevice' -Type String

        Set-SynergySettingsPageVisibility -Operation unhide -Page privacy-location -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility |
            Should -BeExactly 'hide:findmydevice'

        Set-SynergySettingsPageVisibility -Operation unhide -Page findmydevice -NoProcessCleanup
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility |
            Should -BeNullOrEmpty

        { Set-SynergySettingsPageVisibility -Operation unhide -Page findmydevice -NoProcessCleanup } |
            Should -Not -Throw
    }

    It 'refuses to rewrite a value of an unexpected kind' {
        New-Item -Path $script:settingsKey -Force | Out-Null
        Set-ItemProperty -LiteralPath $script:settingsKey -Name SettingsPageVisibility -Value 1 -Type DWord

        { Set-SynergySettingsPageVisibility -Operation hide -Page printers -NoProcessCleanup } |
            Should -Throw '*unsupported registry value kind*'
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility | Should -Be 1
    }

    It 'closes only Settings in the caller session, and none when cleanup is suppressed' {
        # Typed doubles bind to -InputObject as real processes do; plain objects would bind -Id.
        $currentSession = [Diagnostics.Process]::GetCurrentProcess().SessionId
        $processes = @(
            New-MockObject -Type 'System.Diagnostics.Process' `
                -Properties @{ ProcessName = 'SystemSettings'; Id = 4101; SessionId = $currentSession }
            New-MockObject -Type 'System.Diagnostics.Process' `
                -Properties @{ ProcessName = 'explorer'; Id = 4102; SessionId = $currentSession }
            New-MockObject -Type 'System.Diagnostics.Process' `
                -Properties @{ ProcessName = 'SystemSettings'; Id = 4103; SessionId = $currentSession + 1 }
        )
        Mock Get-Process -ModuleName Synergy.Shell -MockWith { $processes }.GetNewClosure()
        Mock Stop-Process -ModuleName Synergy.Shell

        Set-SynergySettingsPageVisibility -Operation hide -Page printers
        Should -Invoke Stop-Process -ModuleName Synergy.Shell -Times 1 -Exactly
        Should -Invoke Stop-Process -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $InputObject.Id -eq 4101 -and $Force
        }

        Set-SynergySettingsPageVisibility -Operation unhide -Page printers -NoProcessCleanup
        Should -Invoke Get-Process -ModuleName Synergy.Shell -Times 1 -Exactly
        Should -Invoke Stop-Process -ModuleName Synergy.Shell -Times 1 -Exactly
    }

    It 'reports a Settings window that will not close without failing the change' {
        Mock Get-Process -ModuleName Synergy.Shell {
            [pscustomobject]@{ ProcessName = 'SystemSettings'; Id = 4101; SessionId = [Diagnostics.Process]::GetCurrentProcess().SessionId }
        }
        Mock Stop-Process -ModuleName Synergy.Shell { throw 'access denied' }

        { Set-SynergySettingsPageVisibility -Operation hide -Page printers } | Should -Not -Throw
        Get-TestRegistryValue -Path $script:settingsKey -Name SettingsPageVisibility |
            Should -BeExactly 'hide:printers'
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*4101*access denied*'
        }
    }
}

Describe 'Set-SynergyFileAssociations' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
    }

    It 'maps every registered 7-Zip archive handler to OpenWithProgids' {
        Mock Test-SynergyMachineClassRegistration -ModuleName Synergy.Shell { $true }

        $changes = @(InModuleScope Synergy.Shell { Get-SynergyArchiveAssociationChange })
        $handlers = @($changes | Where-Object Path -Like '*\OpenWithProgids')
        $handlers.Count | Should -BeGreaterThan 0
        foreach ($handler in $handlers) {
            $handler.Path -cmatch '^SOFTWARE\\Classes\\\.(?<ext>[0-9a-z]+)\\OpenWithProgids$' | Should -BeTrue
            $handler.Name | Should -BeExactly "7-Zip.$($Matches.ext)"
            $handler.Value | Should -BeExactly ''
            $handler.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::String)
        }

        $options = $changes[-1]
        $options.Path | Should -BeExactly 'SOFTWARE\7-Zip\Options'
        $options.Name | Should -BeExactly 'ContextMenu'
        $options.Value | Should -Be 1073746726
        $options.Kind | Should -Be ([Microsoft.Win32.RegistryValueKind]::DWord)
    }

    It 'plans nothing when no 7-Zip handler is registered on the machine' {
        Mock Test-SynergyMachineClassRegistration -ModuleName Synergy.Shell { $false }

        @(InModuleScope Synergy.Shell { Get-SynergyArchiveAssociationChange }).Count | Should -Be 0
    }

    It 'applies every planned change for the checked user and propagates the first write failure' {
        Mock Test-SynergyMachineClassRegistration -ModuleName Synergy.Shell { $true }
        Mock Assert-SynergyFileAssociationUser -ModuleName Synergy.Shell
        Mock Write-SynergyFileAssociationChange -ModuleName Synergy.Shell
        $planned = @(InModuleScope Synergy.Shell { Get-SynergyArchiveAssociationChange }).Count
        $planned | Should -BeGreaterThan 0

        Set-SynergyFileAssociations | Should -BeNullOrEmpty
        Should -Invoke Write-SynergyFileAssociationChange -ModuleName Synergy.Shell -Times $planned -Exactly
        Should -Invoke Assert-SynergyFileAssociationUser -ModuleName Synergy.Shell -Times 1 -Exactly

        Mock Write-SynergyFileAssociationChange -ModuleName Synergy.Shell { throw 'registry write failed' }
        { Set-SynergyFileAssociations } | Should -Throw '*registry write failed*'
    }

    It 'validates the expected user SID before any registry work' {
        Mock Test-SynergyMachineClassRegistration -ModuleName Synergy.Shell { $true }
        Mock Write-SynergyFileAssociationChange -ModuleName Synergy.Shell

        { Set-SynergyFileAssociations -ExpectedUserSid 'not-a-sid' } |
            Should -Throw "*expected file-association user SID 'not-a-sid' is invalid*"
        { Set-SynergyFileAssociations -ExpectedUserSid 'S-1-5-21-0-0-0-1000' } |
            Should -Throw '*does not match expected SID*'
        Should -Invoke Write-SynergyFileAssociationChange -ModuleName Synergy.Shell -Times 0
    }

    It 'writes a planned value into the current-user hive' {
        InModuleScope Synergy.Shell {
            Write-SynergyFileAssociationChange -Change (New-SynergyFileAssociationChange `
                    -Path 'Software\SynergyRewriteTest\Assoc\.zip\OpenWithProgids' `
                    -Name '7-Zip.zip' -Value '' -Kind String)
            Write-SynergyFileAssociationChange -Change (New-SynergyFileAssociationChange `
                    -Path 'Software\SynergyRewriteTest\Assoc\Options' `
                    -Name 'ContextMenu' -Value 1073746726 -Kind DWord)
        }

        $handler = Get-Item -LiteralPath "$script:testRoot\Assoc\.zip\OpenWithProgids"
        $handler.GetValueKind('7-Zip.zip') | Should -Be ([Microsoft.Win32.RegistryValueKind]::String)
        $handler.GetValue('7-Zip.zip') | Should -BeExactly ''
        Get-TestRegistryValue -Path "$script:testRoot\Assoc\Options" -Name ContextMenu |
            Should -Be 1073746726
    }
}

Describe 'Set-SynergySendToContextMenu' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
        Mock Assert-SynergySendToUser -ModuleName Synergy.Shell { 'S-1-5-21-1-2-3-1001' }
        Mock Get-SynergySendToItem -ModuleName Synergy.Shell {
            [ordered]@{
                'Removable Drives'          = $null
                'Bluetooth'                 = 'C:\SendTo\Bluetooth File Transfer.lnk'
                'Desktop (create shortcut)' = 'C:\SendTo\Desktop.DeskLink'
                'Mail recipient'            = 'C:\SendTo\Mail Recipient.MAPIMail'
                'Documents'                 = 'C:\SendTo\Documents.mydocs'
            }
        }
        Mock Set-SynergySendToItemState -ModuleName Synergy.Shell
    }

    It 'accepts exactly one selection mode' {
        { Set-SynergySendToContextMenu -Disable @('Bluetooth') -Enable @('Documents') } |
            Should -Throw '*exactly one of*'
        { Set-SynergySendToContextMenu -DebloatDefaults -Disable @('Bluetooth') } |
            Should -Throw '*exactly one of*'
        Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 0
    }

    It 'disables the documented default items and skips absent ones' {
        Set-SynergySendToContextMenu -DebloatDefaults

        Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 3 -Exactly -ParameterFilter {
            $Enabled -eq $false
        }
        foreach ($expected in @('Documents', 'Mail recipient', 'Bluetooth')) {
            Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
                $Name -ceq $expected -and $Enabled -eq $false
            }
        }
        Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 0 -ParameterFilter {
            $Name -ceq 'Desktop (create shortcut)' -or $Name -ceq 'Removable Drives'
        }
    }

    It 'enables a selected item through its recorded path' {
        Set-SynergySendToContextMenu -Enable @('Bluetooth')

        Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Name -ceq 'Bluetooth' -and $Path -eq 'C:\SendTo\Bluetooth File Transfer.lnk' -and $Enabled -eq $true
        }
    }

    It 'forwards the caller-supplied user SID' {
        Set-SynergySendToContextMenu -Disable @('Documents') -ExpectedUserSid 'S-1-5-21-1-2-3-1001'

        Should -Invoke Assert-SynergySendToUser -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $ExpectedUserSid -eq 'S-1-5-21-1-2-3-1001'
        }
    }

    It 'rejects an unknown selector before changing anything' {
        { Set-SynergySendToContextMenu -Disable @('Typo') } |
            Should -Throw '*Unsupported Send-To item selector*'
        Should -Invoke Set-SynergySendToItemState -ModuleName Synergy.Shell -Times 0
    }

    It 'resolves known names and wildcard selectors in stable order' {
        InModuleScope Synergy.Shell {
            $known = [string[]]@('Bluetooth', 'Mail recipient', 'Documents')
            @(Resolve-SynergySendToSelectorName -Selector @('Mail*', 'Bluetooth', 'Mail*') -KnownName $known) |
                Should -Be @('Mail recipient', 'Bluetooth')
            { Resolve-SynergySendToSelectorName -Selector @() -KnownName @('Documents') } |
                Should -Throw '*cannot be empty*'
            { Resolve-SynergySendToSelectorName -Selector @(' ') -KnownName @('Documents') } |
                Should -Throw '*cannot be empty or whitespace*'
        }
    }

    It 'interprets the multichoice output as cancel, disable-all or an enabled set' {
        InModuleScope Synergy.Shell {
            $cancelled = ConvertFrom-SynergySendToChoice -Output @() -AvailableName @('Documents') -DisableAllChoice '[all]'
            $cancelled.Cancelled | Should -BeTrue
            @($cancelled.Enabled).Count | Should -Be 0
            (ConvertFrom-SynergySendToChoice -Output @('') -AvailableName @('Documents') -DisableAllChoice '[all]').Cancelled |
                Should -BeTrue

            $none = ConvertFrom-SynergySendToChoice -Output @('[all]') -AvailableName @('Documents', 'Bluetooth') -DisableAllChoice '[all]'
            $none.Cancelled | Should -BeFalse
            @($none.Enabled).Count | Should -Be 0

            $some = ConvertFrom-SynergySendToChoice -Output @('Documents;Bluetooth') -AvailableName @('Documents', 'Bluetooth') -DisableAllChoice '[all]'
            $some.Enabled | Should -Be @('Documents', 'Bluetooth')

            { ConvertFrom-SynergySendToChoice -Output @('Documents;[all]') -AvailableName @('Documents') -DisableAllChoice '[all]' } |
                Should -Throw '*cannot be combined*'
            { ConvertFrom-SynergySendToChoice -Output @('Unknown') -AvailableName @('Documents') -DisableAllChoice '[all]' } |
                Should -Throw '*unsupported item*'
            { ConvertFrom-SynergySendToChoice -Output @('Documents;Documents') -AvailableName @('Documents') -DisableAllChoice '[all]' } |
                Should -Throw '*duplicate item*'
            { ConvertFrom-SynergySendToChoice -Output @('a', 'b') -AvailableName @('a') -DisableAllChoice '[all]' } |
                Should -Throw '*2 output lines*'
        }
    }

}

Describe 'Assert-SynergySendToUser' {
    BeforeEach {
        Mock Initialize-SynergyRegistryIdentityContext -ModuleName Synergy.Shell
    }

    It 'binds the registry engine to the token SID unless the caller names one' {
        $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value

        InModuleScope Synergy.Shell -Parameters @{ Sid = $sid } {
            Assert-SynergySendToUser -ExpectedUserSid $Sid | Should -BeExactly $Sid
            Assert-SynergySendToUser -ExpectedUserSid '' | Should -BeExactly $Sid
            Assert-SynergySendToUser | Should -BeExactly $Sid
            Assert-SynergySendToUser -ExpectedUserSid 'S-1-5-21-1-2-3-2002' | Should -BeExactly $Sid
        }

        Should -Invoke Initialize-SynergyRegistryIdentityContext -ModuleName Synergy.Shell -Times 3 -Exactly -ParameterFilter {
            $CurrentToken -and $ExpectedUserSid -ceq $sid
        }
        # A caller-supplied SID reaches Synergy.Registry unchanged so its mismatch check still runs.
        Should -Invoke Initialize-SynergyRegistryIdentityContext -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $CurrentToken -and $ExpectedUserSid -ceq 'S-1-5-21-1-2-3-2002'
        }
    }
}

Describe 'Send-To item state' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
    }

    It 'hides and unhides a Send-To file through its hidden attribute' {
        $fixture = Join-Path $TestDrive 'Mail Recipient.MAPIMail'
        [IO.File]::WriteAllText($fixture, 'fixture')

        InModuleScope Synergy.Shell -Parameters @{ Fixture = $fixture } {
            Set-SynergySendToItemState -Name 'Mail recipient' -Path $Fixture -Enabled $false
            ((Get-Item -LiteralPath $Fixture -Force).Attributes -band [IO.FileAttributes]::Hidden) |
                Should -Be ([IO.FileAttributes]::Hidden)

            Set-SynergySendToItemState -Name 'Mail recipient' -Path $Fixture -Enabled $true
            ((Get-Item -LiteralPath $Fixture -Force).Attributes -band [IO.FileAttributes]::Hidden) |
                Should -Be 0
        }
    }

    It 'uses the removable-drive policy for its registry-backed item' {
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Shell
        Mock Remove-SynergyRegistryValue -ModuleName Synergy.Shell

        InModuleScope Synergy.Shell {
            Set-SynergySendToItemState -Name 'Removable Drives' -Path $null -Enabled $false
            Set-SynergySendToItemState -Name 'Removable Drives' -Path $null -Enabled $true
        }

        Should -Invoke Set-SynergyRegistryValue -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Path -eq 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -and
            $Name -eq 'NoDrivesInSendToMenu' -and $Type -eq 'DWord' -and $Data -eq 1
        }
        Should -Invoke Remove-SynergyRegistryValue -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Path -eq 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\Explorer' -and
            $Name -eq 'NoDrivesInSendToMenu'
        }
    }
}

Describe 'Shell context-menu argument helpers' {
    It 'quotes <Name> using Windows argv rules' -TestCases @(
        @{ Name = 'an empty value'; Value = ''; Expected = '""' }
        @{ Name = 'a drive root'; Value = 'C:\'; Expected = '"C:\\"' }
        @{ Name = 'a UNC root'; Value = '\\server\share\'; Expected = '"\\server\share\\"' }
        @{
            Name = 'spaces and a trailing separator'
            Value = 'C:\folder with spaces\'
            Expected = '"C:\folder with spaces\\"'
        }
        @{
            Name = 'an embedded quote'
            Value = 'synthetic\value"with-quote\'
            Expected = '"synthetic\value\"with-quote\\"'
        }
    ) {
        ConvertTo-SynergyShellWindowsArgument -Value $Value | Should -BeExactly $Expected
    }

    It 'refuses an argument beyond the Windows command-line length limit' {
        { ConvertTo-SynergyShellWindowsArgument -Value ('a' * 32768) } |
            Should -Throw '*command-line length limit*'
    }

    It 'builds non-recursive and recursive native ownership arguments' {
        $file = Get-SynergyTakeOwnershipArgumentPlan -TargetType File -TargetPath 'C:\file.txt'
        $directory = Get-SynergyTakeOwnershipArgumentPlan -TargetType Directory -TargetPath 'C:\directory' -YesChoice 'Y'
        $drive = Get-SynergyTakeOwnershipArgumentPlan -TargetType Drive -TargetPath 'C:\' -YesChoice 'Y'

        $file.TakeOwnArguments | Should -Be @('/f', 'C:\file.txt')
        $file.IcaclsArguments | Should -Contain '/l'
        foreach ($plan in @($directory, $drive)) {
            $plan.TakeOwnArguments | Should -Contain '/r'
            $plan.TakeOwnArguments | Should -Contain '/SKIPSL'
            $plan.IcaclsArguments | Should -Contain '/l'
        }
        $directory.IcaclsArguments | Should -Contain '/q'
        $drive.IcaclsArguments | Should -Not -Contain '/q'
        { Get-SynergyTakeOwnershipArgumentPlan -TargetType Directory -TargetPath 'C:\directory' } |
            Should -Throw '*localized affirmative choice*'
    }

    It 'skips a directory the administrator cannot list instead of failing the scan' {
        $root = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'ownership-unlistable')
        $locked = New-Item -ItemType Directory -Path (Join-Path $root.FullName 'locked')
        [IO.File]::WriteAllText((Join-Path $root.FullName 'file.txt'), 'x')
        $acl = Get-Acl -LiteralPath $locked.FullName
        $deny = [Security.AccessControl.FileSystemAccessRule]::new(
            [Security.Principal.WindowsIdentity]::GetCurrent().User,
            [Security.AccessControl.FileSystemRights]::ListDirectory,
            [Security.AccessControl.AccessControlType]::Deny
        )
        $acl.AddAccessRule($deny)
        Set-Acl -LiteralPath $locked.FullName -AclObject $acl
        $linkPath = Join-Path $root.FullName 'a-open\link'

        try {
            { [void][IO.Directory]::GetFileSystemEntries($locked.FullName) } | Should -Throw
            { Assert-SynergyTakeOwnershipTree -RootPath $root.FullName } | Should -Not -Throw
            { Assert-SynergyTakeOwnershipTree -RootPath $locked.FullName } | Should -Not -Throw

            # 'a-open' is pushed before 'locked', so the scan reaches it only after skipping 'locked'.
            [void](New-Item -ItemType Directory -Path (Join-Path $root.FullName 'a-open'))
            $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'ownership-unlistable-target')
            [void](New-Item -ItemType Junction -Path $linkPath -Target $target.FullName)
            { Assert-SynergyTakeOwnershipTree -RootPath $root.FullName } |
                Should -Throw '*descendant reparse point*'
        }
        finally {
            if (Test-Path -LiteralPath $linkPath) {
                Remove-Item -LiteralPath $linkPath -Force
            }
            $acl = Get-Acl -LiteralPath $locked.FullName
            [void]$acl.RemoveAccessRule($deny)
            Set-Acl -LiteralPath $locked.FullName -AclObject $acl
        }
    }

    It 'accepts a plain tree and rejects a descendant junction without traversing it' {
        $root = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'ownership-tree')
        [void](New-Item -ItemType Directory -Path (Join-Path $root.FullName 'child'))
        [IO.File]::WriteAllText((Join-Path $root.FullName 'child\file.txt'), 'x')
        { Assert-SynergyTakeOwnershipTree -RootPath $root.FullName } | Should -Not -Throw

        $target = New-Item -ItemType Directory -Path (Join-Path $TestDrive 'junction-target')
        $junctionPath = Join-Path $root.FullName 'junction'
        [void](New-Item -ItemType Junction -Path $junctionPath -Target $target.FullName)

        try {
            { Assert-SynergyTakeOwnershipTree -RootPath $root.FullName } |
                Should -Throw '*descendant reparse point*'
        }
        finally {
            Remove-Item -LiteralPath $junctionPath -Force
        }
    }
}

Describe 'Set-SynergyStartLayout' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
        Mock Get-SynergyStartDefaultUserKey -ModuleName Synergy.Shell { $script:defaultUserKey }
        Mock Get-SynergyStartWindowsVersion -ModuleName Synergy.Shell {
            [pscustomobject]@{ Build = 26100; Revision = 4770 }
        }
        $script:layoutPath = Join-Path $TestDrive 'StartLayout.json'
        Mock Get-SynergyStartLayoutPath -ModuleName Synergy.Shell { $script:layoutPath }
        Set-Content -LiteralPath $script:layoutPath -Encoding UTF8 -Value @'
{ "applyOnce": true, "pinnedList": [ { "packagedAppId": "Microsoft.WindowsCalculator_8wekyb3d8bbwe!App" } ] }
'@
        Remove-Item -Path $script:defaultUserKey -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'accepts the included Start layout' {
        Mock Get-SynergyStartLayoutPath -ModuleName Synergy.Shell {
            Join-Path -Path $script:SynergyTestRepoRoot -ChildPath 'package\Executables\SynergyModules\Other\StartLayout.json'
        }

        { Set-SynergyStartLayout } | Should -Not -Throw
    }

    It 'requires a layout that applies once with at least one pin' {
        Set-Content -LiteralPath $script:layoutPath -Encoding UTF8 -Value '{ "applyOnce": false, "pinnedList": [ { } ] }'
        { Set-SynergyStartLayout } | Should -Throw '*must apply once*'

        Set-Content -LiteralPath $script:layoutPath -Encoding UTF8 -Value '{ "applyOnce": true, "pinnedList": [] }'
        { Set-SynergyStartLayout } | Should -Throw '*must apply once*'

        Set-Content -LiteralPath $script:layoutPath -Encoding UTF8 -Value '{ not json'
        { Set-SynergyStartLayout } | Should -Throw '*Start layout is invalid*'

        Remove-Item -LiteralPath $script:layoutPath -Force
        { Set-SynergyStartLayout } | Should -Throw '*Start layout is missing*'
    }

    It 'removes the default Start advertisements from the default-user hive' {
        $startKey = "$script:defaultUserKey\SOFTWARE\Microsoft\Windows\CurrentVersion\Start"
        New-Item -Path $startKey -Force | Out-Null
        Set-ItemProperty -LiteralPath $startKey -Name Config -Value ([byte[]]@(1, 2, 3)) -Type Binary
        Set-ItemProperty -LiteralPath $startKey -Name Other -Value 1 -Type DWord

        Set-SynergyStartLayout

        Get-TestRegistryValue -Path $startKey -Name Config | Should -BeNullOrEmpty
        Get-TestRegistryValue -Path $startKey -Name Other | Should -Be 1
        { Set-SynergyStartLayout } | Should -Not -Throw
    }

    It 'names the exact build that introduced the 24H2 GPO and warns only below it' {
        InModuleScope Synergy.Shell {
            Test-SynergyStartPinPolicySupported -Build 26100 -Revision 4769 | Should -BeFalse
            Test-SynergyStartPinPolicySupported -Build 26100 -Revision 4770 | Should -BeTrue
            Test-SynergyStartPinPolicySupported -Build 26100 -Revision 9000 | Should -BeTrue
            Test-SynergyStartPinPolicySupported -Build 26200 -Revision 1 | Should -BeTrue
            Test-SynergyStartPinPolicySupported -Build 22631 -Revision 9999 | Should -BeFalse
        }

        Set-SynergyStartLayout
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 0 -ParameterFilter { $Level -eq 'Warning' }

        Mock Get-SynergyStartWindowsVersion -ModuleName Synergy.Shell {
            [pscustomobject]@{ Build = 26100; Revision = 4769 }
        }
        Set-SynergyStartLayout
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*26100.4769*' -and $Message -like '*26100.4770*'
        }
    }
}

Describe 'Set-SynergyTaskbarPins' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
        Mock Test-SynergyTaskbarExecutable -ModuleName Synergy.Shell { $true }
        Mock Stop-Process -ModuleName Synergy.Shell
        $script:appData = Join-Path $TestDrive 'AppData'
        Remove-Item -LiteralPath $script:appData -Recurse -Force -ErrorAction SilentlyContinue
        $script:profileAppData = $script:appData
        $script:taskBarFolder = Join-Path $script:appData 'Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar'
        New-Item -Path $script:taskBarFolder -ItemType Directory -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $script:taskBarFolder 'Stale.lnk'), 'stale')
        Mock Get-SynergyTaskbarProfileTarget -ModuleName Synergy.Shell {
            [pscustomobject]@{
                Sid         = 'S-1-5-21-1-2-3-1001'
                AppData     = $script:profileAppData
                RegistryKey = $script:taskbandKey
            }
        }
        $script:stagedShortcuts = [Collections.Generic.List[string]]::new()
        Mock New-SynergyShortcut -ModuleName Synergy.Shell {
            $script:stagedShortcuts.Add($Destination)
            [IO.File]::WriteAllText($Destination, "shortcut to $Source")
        }
        Remove-Item -Path "$script:testRoot\Taskband" -Recurse -Force -ErrorAction SilentlyContinue
    }

    It 'replaces the pin folder with File Explorer plus the selected browser and writes the Taskband values' {
        Set-SynergyTaskbarPins -Browser 'Brave'

        @(Get-ChildItem -LiteralPath $script:taskBarFolder | ForEach-Object { $_.Name } | Sort-Object) |
            Should -Be @('Brave.lnk', 'File Explorer.lnk')
        $table = InModuleScope Synergy.Shell { Get-SynergyTaskbarShortcutTable }
        ConvertTo-TestHexString -Bytes (Get-TestRegistryValue -Path "$script:testRoot\Taskband" -Name Favorites) |
            Should -Be $table['Brave'].RegFavorites
        ConvertTo-TestHexString -Bytes (Get-TestRegistryValue -Path "$script:testRoot\Taskband" -Name FavoritesResolve) |
            Should -Be $table['Brave'].RegFavoritesResolve
        Should -Invoke New-SynergyShortcut -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Destination -like '*\File Explorer.lnk' -and $AppUserModelId -eq 'Microsoft.Windows.Explorer'
        }
        Should -Invoke New-SynergyShortcut -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Destination -like '*\Brave.lnk' -and $Source -eq $table['Brave'].Path
        }
        Should -Invoke Stop-Process -ModuleName Synergy.Shell -Times 0
    }

    It 'falls back to Microsoft Edge and then to File Explorer alone' {
        Mock Test-SynergyTaskbarExecutable -ModuleName Synergy.Shell { $Path -like '*\msedge.exe' }
        Set-SynergyTaskbarPins -Browser 'Firefox'

        @(Get-ChildItem -LiteralPath $script:taskBarFolder | ForEach-Object { $_.Name } | Sort-Object) |
            Should -Be @('File Explorer.lnk', 'Microsoft Edge.lnk')
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match "'Firefox' is not installed"
        }

        Mock Test-SynergyTaskbarExecutable -ModuleName Synergy.Shell { $false }
        Set-SynergyTaskbarPins -Browser 'Unknown Browser'

        @(Get-ChildItem -LiteralPath $script:taskBarFolder | ForEach-Object { $_.Name }) |
            Should -Be @('File Explorer.lnk')
        $table = InModuleScope Synergy.Shell { Get-SynergyTaskbarShortcutTable }
        ConvertTo-TestHexString -Bytes (Get-TestRegistryValue -Path "$script:testRoot\Taskband" -Name Favorites) |
            Should -Be $table['File Explorer'].RegFavorites
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match "'Unknown Browser' is not a supported taskbar pin"
        }
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -match 'Microsoft Edge is not installed'
        }
    }

    It 'skips a profile without an AppData directory and still removes its staging directory' {
        $script:profileAppData = Join-Path $TestDrive 'missing-appdata'

        Set-SynergyTaskbarPins

        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*skipping taskbar pin cleanup*'
        }
        Test-Path -LiteralPath "$script:testRoot\Taskband" | Should -BeFalse
        (Get-ChildItem -LiteralPath $script:taskBarFolder).Name | Should -Be 'Stale.lnk'
        $script:stagedShortcuts.Count | Should -BeGreaterThan 0
        foreach ($staged in $script:stagedShortcuts) {
            Test-Path -LiteralPath (Split-Path -Parent $staged) | Should -BeFalse
        }
    }

    It 'removes the staging directory even when a Taskband write fails' {
        Mock Set-SynergyRegistryValue -ModuleName Synergy.Shell { throw 'registry write failed' }

        { Set-SynergyTaskbarPins } | Should -Throw '*registry write failed*'
        $script:stagedShortcuts.Count | Should -BeGreaterThan 0
        foreach ($staged in $script:stagedShortcuts) {
            Test-Path -LiteralPath (Split-Path -Parent $staged) | Should -BeFalse
        }
    }

    It 'fails pinning when Windows refuses a Taskband write' {
        # The real Set-SynergyRegistryValue runs, so a Taskband write that allowed an
        # OS-protected refusal would log it and report success with the old pins.
        Mock Write-SynergyLog -ModuleName Synergy.Registry
        $script:taskbandRefusal = InModuleScope Synergy.Registry {
            New-SynergyRegistryValueRefusedRecord -ProviderPath 'HKEY_CURRENT_USER\Software\SynergyRewriteTest\Taskband' `
                -Name 'Favorites' -Cause ([UnauthorizedAccessException]::new('denied'))
        }
        Mock Set-SynergyRegistryValueCore -ModuleName Synergy.Registry { throw $script:taskbandRefusal }

        { Set-SynergyTaskbarPins } | Should -Throw -ErrorId 'SynergyRegistryValueWriteRefused'
        Should -Invoke Set-SynergyRegistryValueCore -ModuleName Synergy.Registry -Times 1 -Exactly
        $script:stagedShortcuts.Count | Should -BeGreaterThan 0
        foreach ($staged in $script:stagedShortcuts) {
            Test-Path -LiteralPath (Split-Path -Parent $staged) | Should -BeFalse
        }
    }

    It 'converts a recorded Taskband hex string to its bytes and rejects malformed data' {
        InModuleScope Synergy.Shell {
            $bytes = ConvertFrom-SynergyTaskbarHexString -Hex 'FF00ab'
            $bytes.GetType() | Should -Be ([byte[]])
            $bytes | Should -Be @([byte]0xFF, [byte]0x00, [byte]0xAB)
            { ConvertFrom-SynergyTaskbarHexString -Hex 'ABC' } | Should -Throw '*even-length hexadecimal*'
            { ConvertFrom-SynergyTaskbarHexString -Hex '0G' } | Should -Throw '*even-length hexadecimal*'
        }
    }
}

Describe 'Add-SynergyMusicVideosToHome' {
    BeforeEach {
        Mock Write-SynergyLog -ModuleName Synergy.Shell
        $global:SynergyShellHomeTest = @{
            Pins        = @()
            Invocations = [Collections.Generic.List[string]]::new()
            HomeMissing = $false
        }
        Mock Get-SynergyShellApplication -ModuleName Synergy.Shell {
            $shell = [pscustomobject]@{}
            $shell | Add-Member -MemberType ScriptMethod -Name Namespace -Value {
                param($Path)

                if ($Path -eq 'shell:::{679f85cb-0220-4080-b29b-5540cc05aab6}') {
                    if ($global:SynergyShellHomeTest.HomeMissing) {
                        return $null
                    }
                    $homeNamespace = [pscustomobject]@{}
                    $homeNamespace | Add-Member -MemberType ScriptMethod -Name Items -Value {
                        @($global:SynergyShellHomeTest.Pins | ForEach-Object { [pscustomobject]@{ Path = $_ } })
                    }
                    return $homeNamespace
                }

                $self = [pscustomobject]@{ Path = $Path }
                $self | Add-Member -MemberType ScriptMethod -Name InvokeVerb -Value {
                    param($Verb)
                    $global:SynergyShellHomeTest.Invocations.Add("$Verb|$($this.Path)")
                }
                return [pscustomobject]@{ Self = $self }
            }
            return $shell
        }
        $script:videosFolder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Videos') -Force).FullName
        $script:musicFolder = (New-Item -ItemType Directory -Path (Join-Path $TestDrive 'Music') -Force).FullName
        $script:missingFolder = Join-Path $TestDrive 'Unavailable\Videos'
        Mock Get-SynergyHomeFolderCandidate -ModuleName Synergy.Shell {
            [pscustomobject]@{ Name = 'Videos'; Path = $script:videosFolder }
            [pscustomobject]@{ Name = 'Music'; Path = $script:musicFolder }
        }
    }

    AfterEach {
        Remove-Variable -Name SynergyShellHomeTest -Scope Global -ErrorAction SilentlyContinue
    }

    It 'pins the Videos and Music folders in order when neither is pinned yet' {
        Add-SynergyMusicVideosToHome

        @($global:SynergyShellHomeTest.Invocations) |
            Should -Be @("pintohome|$script:videosFolder", "pintohome|$script:musicFolder")
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 0 -ParameterFilter { $Level -eq 'Warning' }
    }

    It 'leaves a folder alone that Home already lists' {
        $global:SynergyShellHomeTest.Pins = @($script:videosFolder)

        Add-SynergyMusicVideosToHome

        @($global:SynergyShellHomeTest.Invocations) | Should -Be @("pintohome|$script:musicFolder")
    }

    It 'skips and names a missing folder but still pins the other' {
        Mock Get-SynergyHomeFolderCandidate -ModuleName Synergy.Shell {
            [pscustomobject]@{ Name = 'Videos'; Path = $script:missingFolder }
            [pscustomobject]@{ Name = 'Music'; Path = $script:musicFolder }
        }
        Add-SynergyMusicVideosToHome
        @($global:SynergyShellHomeTest.Invocations) | Should -Be @("pintohome|$script:musicFolder")
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*Videos folder*'
        }

        # Windows reports a known folder that doesn't exist as an empty path.
        $global:SynergyShellHomeTest.Invocations.Clear()
        Mock Get-SynergyHomeFolderCandidate -ModuleName Synergy.Shell {
            [pscustomobject]@{ Name = 'Videos'; Path = $script:videosFolder }
            [pscustomobject]@{ Name = 'Music'; Path = '' }
        }
        Add-SynergyMusicVideosToHome
        @($global:SynergyShellHomeTest.Invocations) | Should -Be @("pintohome|$script:videosFolder")
        Should -Invoke Write-SynergyLog -ModuleName Synergy.Shell -Times 1 -Exactly -ParameterFilter {
            $Level -eq 'Warning' -and $Message -like '*Music folder*'
        }
    }

    It 'fails when the Home namespace cannot be opened' {
        $global:SynergyShellHomeTest.HomeMissing = $true

        { Add-SynergyMusicVideosToHome } | Should -Throw '*File Explorer Home namespace*'
    }
}

Describe 'Synergy.Shell tweak bindings' {
    It 'runs <Definition> as the non-elevated user' -ForEach @(
        @{ Definition = 'scripts\set-file-associations.psd1' }
        @{ Definition = 'qol\explorer\debloat-send-to.psd1' }
    ) {
        $path = Join-Path $script:tweaksRoot $Definition
        $tweak = Import-PowerShellDataFile -LiteralPath $path

        $tweak.RunAs | Should -BeExactly 'User'
    }
}
