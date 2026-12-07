BeforeAll {
    . (Join-Path $PSScriptRoot 'SynergyTestHost.ps1')
    . (Join-Path (Split-Path $PSScriptRoot -Parent) 'app\resources\iso\Desktop-Policy.ps1')
    $source = Join-Path (Split-Path $PSScriptRoot -Parent) 'app\resources\iso\Setup.ps1'
    $script:SetupSource = [IO.File]::ReadAllText($source)
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$errors)
    if ($errors) { throw ($errors | Out-String) }
    # The first-logon account handoff, from the account check to the before-desktop
    # shell block. It prepares the password, resume task and Downloads copy.
    $statements = @($ast.EndBlock.Statements)
    $start = @($statements | Where-Object {
        $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$account'
    })[0].Extent.StartOffset
    $end = @($statements | Where-Object {
        $_ -is [Management.Automation.Language.IfStatementAst] -and $_.Clauses[0].Item1.Extent.Text -eq "`$config.mode -ne 'before-desktop'"
    })[0].Extent.StartOffset
    $script:AccountHandoff = [scriptblock]::Create($ast.Extent.Text.Substring($start, $end - $start))
    # The marker written after the shell block for a configured setup.
    $marker = @($statements | Where-Object {
        $_ -is [Management.Automation.Language.IfStatementAst] -and $_.Clauses[0].Item1.Extent.Text -eq "`$config.mode -ne 'before-desktop'"
    })[0]
    $script:ConfiguredReady = [scriptblock]::Create($marker.Extent.Text)
    $script:ReadConfig = [scriptblock]::Create(@($statements | Where-Object {
        $_ -is [Management.Automation.Language.AssignmentStatementAst] -and $_.Left.Extent.Text -eq '$config'
    })[0].Extent.Text)
}

Describe 'Setup configuration encoding' {
    # Build-Iso leaves non-ASCII characters raw in BOM-less UTF-8. Names are built
    # from code points so this file's own encoding cannot hide a decoding fault.
    It 'reads the account name <Name> exactly as Build-Iso writes it' -ForEach @(
        @{ Name = "Jos$([char]0xE9)" }
        @{ Name = "$([char]0x5C0F)$([char]0x660E)" }
        @{ Name = "$([char]0x41C)$([char]0x430)$([char]0x440)$([char]0x438)$([char]0x44F)" }
    ) {
        $root = $TestDrive
        $written = @{ schema = 2; mode = 'configured'; options = @(); username = $Name; drivers = 'automatic' }
        [IO.File]::WriteAllText((Join-Path $root 'setup.json'), ($written | ConvertTo-Json -Compress), (New-Object Text.UTF8Encoding($false)))
        . $script:ReadConfig
        $config.username | Should -BeExactly $Name
    }
}

Describe 'First-logon security before shell registration' {
    BeforeEach {
        $script:PreviousNativeExitCode = $global:LASTEXITCODE
        $script:identity = [pscustomobject]@{User=[Security.Principal.SecurityIdentifier]::new('S-1-5-21-1-2-3-1001')}
        $script:config = [pscustomobject]@{username='SynergyTest'; mode='before-desktop'}
        $script:root = $TestDrive
        $script:desktopShell = 'owned fixture desktop shell'
        $script:log = Join-Path $TestDrive 'setup.log'
        $script:FakeNet = Join-Path $TestDrive 'net-stub.ps1'
        Set-Content -LiteralPath $script:FakeNet -Value '$global:LASTEXITCODE = 0'
        $script:Operations = [Collections.Generic.List[string]]::new()
        Mock Get-LocalUser { [pscustomobject]@{Name='SynergyTest'} }
        Mock Set-ItemProperty { param($Name) $script:Operations.Add($Name) }
        Mock Remove-ItemProperty { param($Name) $script:Operations.Add($Name) }
        Mock Test-Path { $false }
        Mock Set-LocalUser { $script:Operations.Add('PasswordExpires') }
        Mock Add-Content {}
        Mock Join-Path {
            $script:Operations.Add('RequirePasswordChange')
            $script:FakeNet
        } -ParameterFilter { $ChildPath -eq 'System32\net.exe' }
        # Stops the handoff before it touches the shell key, unless a test lets it through.
        Mock New-Item { throw 'Injected shell registration failure' }
        Mock Register-SynergyDesktopCleanup {}
        Mock Unregister-SynergyDesktopCleanup {}
        Mock New-ItemProperty {}
        $script:ReadPolicyPath = 'Software\SynergySetupSafetyReadTests\' + [guid]::NewGuid().ToString('N')
        [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($script:ReadPolicyPath).Dispose()
        Mock Get-Item { [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:ReadPolicyPath) }
    }
    AfterEach {
        $global:LASTEXITCODE = $script:PreviousNativeExitCode
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree($script:ReadPolicyPath, $false)
    }
    AfterAll {
        [Microsoft.Win32.Registry]::CurrentUser.DeleteSubKeyTree('Software\SynergySetupSafetyReadTests', $false)
    }
    It 'disables automatic logon and requires a password change even when shell registration fails' {
        { & $script:AccountHandoff } | Should -Throw '*shell registration failure*'
        ($script:Operations -join ',') | Should -Be 'AutoAdminLogon,AutoLogonCount,DefaultPassword,PasswordExpires,RequirePasswordChange'
        Should -Invoke Set-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'AutoAdminLogon' -and $Value -eq '0' }
        Should -Invoke Set-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'AutoLogonCount' -and $Value -eq 0 }
    }
    It 'does not register a shell when Windows rejects the native password-change requirement' {
        Set-Content -LiteralPath $script:FakeNet -Value '$global:LASTEXITCODE = 1'
        { & $script:AccountHandoff } | Should -Throw '*require a password change*'
        Should -Invoke New-Item -Times 0 -Exactly
    }
    It 'registers cleanup before setting the shell for the signed-in user only' {
        Mock New-Item {}
        Mock Register-SynergyDesktopCleanup { $script:Operations.Add('RegisterCleanup') }
        & $script:AccountHandoff
        ($script:Operations -join ',') | Should -Be 'AutoAdminLogon,AutoLogonCount,DefaultPassword,PasswordExpires,RequirePasswordChange,RegisterCleanup,Shell'
        # The default profile and other accounts keep the Windows shell, and the
        # existing-shell check reads the key the shell is written to.
        $shellKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Policies\System'
        Should -Invoke New-Item -Times 1 -Exactly -ParameterFilter { $Path -eq $shellKey }
        Should -Invoke Get-Item -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $shellKey }
        Should -Invoke Set-ItemProperty -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $shellKey -and $Name -eq 'Shell' -and $Value -eq $script:desktopShell }
        [IO.File]::ReadAllText((Join-Path $TestDrive 'account-ready')) | Should -Be $script:identity.User.Value
        Should -Invoke Register-SynergyDesktopCleanup -Times 1 -Exactly -ParameterFilter { $Sid -eq $script:identity.User.Value -and $Root -eq $TestDrive }
    }
    It 'removes the cleanup task and ready marker if shell assignment fails' {
        Mock New-Item {}
        Mock Set-ItemProperty { if ($Name -eq 'Shell') { throw 'Injected shell write failure' } }
        { & $script:AccountHandoff } | Should -Throw '*Injected shell write failure*'
        Should -Invoke Register-SynergyDesktopCleanup -Times 1 -Exactly
        Should -Invoke Unregister-SynergyDesktopCleanup -Times 1 -Exactly
        [IO.File]::Exists((Join-Path $TestDrive 'account-ready')) | Should -BeFalse
    }
    It 'refuses to replace an existing shell without recreating its key' {
        $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($script:ReadPolicyPath, $true)
        try { $key.SetValue('Shell', 'existing shell') } finally { $key.Dispose() }
        # New-Item -Force would recreate the existing key empty and hide the shell.
        Mock Test-Path { $true } -ParameterFilter { $LiteralPath -like '*\Policies\System' }
        { & $script:AccountHandoff } | Should -Throw '*custom Windows shell*'
        Should -Invoke New-Item -Times 0 -Exactly
        Should -Invoke Register-SynergyDesktopCleanup -Times 0 -Exactly
        Should -Invoke Add-Content -Times 1 -Exactly -ParameterFilter { $LiteralPath -eq $script:log -and "$Value" -like '*custom Windows shell*' }
    }
    It 'queues the configured setup in the first-logon RunOnce entry and marks it ready' {
        $script:config.mode = 'configured'
        $runOnce = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\RunOnce'
        $command = '"C:\Windows\SynergyISO\SynergyManager.exe" --setup --package "C:\Windows\SynergyISO\SynergyOS.synergypkg"'
        Mock Test-Path { $false }
        Mock New-Item {}
        Mock New-ItemProperty {}
        & $script:ConfiguredReady
        [IO.File]::ReadAllText((Join-Path $TestDrive 'account-ready')) | Should -Be $script:identity.User.Value
        Should -Invoke New-ItemProperty -Times 1 -Exactly -ParameterFilter {
            $LiteralPath -eq $runOnce -and $Name -eq 'Synergy ISO setup' -and $Value -eq $command
        }
        $script:SetupSource | Should -Not -Match 'Copy-SynergyManagerToDownloads'
        $script:SetupSource | Should -Not -Match 'Register-SynergySetupResume'
    }
    It 'never queues the Manager in a registry Run key' {
        $script:SetupSource | Should -Not -Match '(?i)HKLM:\\SOFTWARE\\Microsoft\\Windows\\CurrentVersion\\Run'
        $script:SetupSource | Should -Not -Match '(?i)New-ItemProperty[^\r\n]*(Synergy|Atlas)Manager'
    }
}

Describe 'The drivers choice during ISO setup' {
    BeforeAll {
        $source = Join-Path (Split-Path $PSScriptRoot -Parent) 'app\resources\iso\Setup.ps1'
        $ast = [Management.Automation.Language.Parser]::ParseFile($source, [ref]$null, [ref]$null)
        # The step that applies DriverPolicy.reg.
        $script:DriverStep = [scriptblock]::Create(@($ast.FindAll({
                        param($node)
                        $node -is [Management.Automation.Language.IfStatementAst] -and
                        $node.Clauses[0].Item1.Extent.Text -like '*DriverPolicy.reg*'
                    }, $true))[0].Extent.Text)
        . (Join-Path $script:SynergyTestScriptsRoot 'Preparation\RegistryFile.ps1')
    }
    BeforeEach {
        $script:root = $TestDrive
        $script:log = Join-Path $TestDrive 'setup.log'
        Mock Import-SynergyRegistryFile {}
    }

    It 'applies the staged drivers choice with the shared import, logging to setup.log' {
        Set-Content -LiteralPath (Join-Path $TestDrive 'DriverPolicy.reg') -Value 'Windows Registry Editor Version 5.00'
        & $script:DriverStep
        Should -Invoke Import-SynergyRegistryFile -Times 1 -Exactly -ParameterFilter {
            $Path -eq (Join-Path $TestDrive 'DriverPolicy.reg') -and $Log -eq (Join-Path $TestDrive 'setup.log')
        }
    }

    It 'stops setup with its own message when the drivers choice cannot be applied' {
        Set-Content -LiteralPath (Join-Path $TestDrive 'DriverPolicy.reg') -Value 'Windows Registry Editor Version 5.00'
        Mock Import-SynergyRegistryFile { throw 'DriverPolicy.reg has a line Synergy doesn''t apply: odd' }
        { & $script:DriverStep } | Should -Throw '*could not apply the ISO driver policy*odd*'
    }

    It 'leaves the drivers alone when the media carries no choice' {
        Remove-Item -LiteralPath (Join-Path $TestDrive 'DriverPolicy.reg') -ErrorAction SilentlyContinue
        & $script:DriverStep
        Should -Invoke Import-SynergyRegistryFile -Times 0 -Exactly
    }
}
